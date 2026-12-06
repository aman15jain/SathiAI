import { randomBytes } from 'node:crypto';
import { AppError } from '../../common/errors/AppError';
import { logger } from '../../config/logger';
import type { FamilyLinkWithNames, FamilyRepository } from '../family/family.types';
import { pushToUser } from '../push/pushDispatcher';
import type { NotificationsService } from '../notifications/notifications.service';
import type { ProfilePhoto, UsersRepository } from '../users/users.types';
import { AttachmentSigner, validateUpload, type AttachmentKind } from './communication.attachments';
import type { CardSources, CardView } from './communication.cards';
import {
  callView,
  MAX_MESSAGE_LENGTH,
  messageView,
  NO_REALTIME,
  type CallHistoryEntry,
  type CallMedia,
  type CallRecord,
  type CallView,
  type CommunicationEvents,
  type CommunicationRepository,
  type ContactView,
  type AttachmentRecord,
  type MessageCardType,
  type MessageKind,
  type MessageRecord,
  type MessageView,
} from './communication.types';

export const RING_TIMEOUT_MS = 45_000;
/** How long a dropped connection may take to come back before its calls are ended. */
export const RECONNECT_GRACE_MS = 15_000;
export const SIGNAL_KINDS = ['offer', 'answer', 'ice', 'renegotiate'] as const;
export type SignalKind = (typeof SIGNAL_KINDS)[number];

interface Timers {
  setTimeout(fn: () => void, ms: number): unknown;
  clearTimeout(handle: unknown): void;
}

export interface CommunicationDeps {
  repo: CommunicationRepository;
  family: Pick<FamilyRepository, 'isAcceptedLink' | 'listForUser'>;
  notifications: Pick<NotificationsService, 'notify' | 'list' | 'markRead'>;
  /** Signs attachment download URLs. Defaults to a per-process random key (URLs then don't survive a restart). */
  signer?: AttachmentSigner;
  /** Live data for smart cards. Without it no cards can be sent and existing ones show as unavailable. */
  cards?: CardSources;
  /** Profile photos of contacts. Without it contacts show initials only. */
  photos?: Pick<UsersRepository, 'getPhoto' | 'photoVersions'>;
  now?: () => Date;
  timers?: Timers;
  ringTimeoutMs?: number;
  reconnectGraceMs?: number;
}

/**
 * Family communication: text messages and one-to-one WebRTC calls between an elder and a
 * caregiver with an ACCEPTED family link. The link is re-checked on every message, every new
 * call and every answer, so revoking a link stops communication immediately.
 *
 * Calls are peer-to-peer: this service only keeps call metadata and relays signalling
 * (offer/answer/ICE) between the two participants of a call. No audio or video passes through
 * the server and nothing is recorded.
 */
export class CommunicationService {
  private events: CommunicationEvents = NO_REALTIME;
  private readonly now: () => Date;
  private readonly timers: Timers;
  private readonly ringTimeoutMs: number;
  private readonly reconnectGraceMs: number;
  private readonly ringTimers = new Map<string, unknown>();
  private readonly disconnectTimers = new Map<string, unknown>();
  private readonly signer: AttachmentSigner;

  constructor(private readonly deps: CommunicationDeps) {
    this.now = deps.now ?? (() => new Date());
    this.signer = deps.signer ?? new AttachmentSigner(randomBytes(32).toString('hex'), () => this.now().getTime());
    this.timers = deps.timers ?? { setTimeout: (fn, ms) => setTimeout(fn, ms).unref(), clearTimeout: (h) => clearTimeout(h as NodeJS.Timeout) };
    this.ringTimeoutMs = deps.ringTimeoutMs ?? RING_TIMEOUT_MS;
    this.reconnectGraceMs = deps.reconnectGraceMs ?? RECONNECT_GRACE_MS;
  }

  /** Called once by the Socket.IO gateway. */
  attachEvents(events: CommunicationEvents): void {
    this.events = events;
  }

  // ---------- Authorization ----------

  async canCommunicate(a: string, b: string): Promise<boolean> {
    if (a === b) return false;
    const [ab, ba] = await Promise.all([this.deps.family.isAcceptedLink(a, b), this.deps.family.isAcceptedLink(b, a)]);
    return ab || ba;
  }

  async assertCanCommunicate(userId: string, otherId: string): Promise<void> {
    if (!(await this.canCommunicate(userId, otherId))) {
      throw AppError.forbidden('You can only contact family members linked to your account');
    }
  }

  /** The people this user may contact: the other side of every ACCEPTED family link. */
  async contacts(userId: string): Promise<ContactView[]> {
    const links = (await this.deps.family.listForUser(userId)) as FamilyLinkWithNames[];
    const accepted = links.filter((l) => l.status === 'ACCEPTED' && (l.elderId === userId || l.caregiverId === userId));
    const [unread, photos] = await Promise.all([
      this.deps.repo.unreadCounts(userId),
      this.deps.photos?.photoVersions(accepted.map((l) => (l.caregiverId === userId ? l.elderId : l.caregiverId))) ?? ({} as Record<string, Date>),
    ]);
    return Promise.all(
      accepted.map(async (l) => {
        const isElderSide = l.caregiverId === userId;
        const otherId = isElderSide ? l.elderId : l.caregiverId;
        const name = (isElderSide ? l.elderName ?? l.elderEmail : l.caregiverName ?? l.caregiverEmail) || 'Family member';
        const [last] = await this.deps.repo.listMessages(userId, otherId, { limit: 1 });
        return {
          userId: otherId,
          name,
          role: isElderSide ? ('ELDER' as const) : ('CAREGIVER' as const),
          online: this.events.isOnline(otherId),
          unread: unread[otherId] ?? 0,
          lastMessage: last ? { body: last.body, fromMe: last.senderId === userId, createdAt: last.createdAt.toISOString(), kind: last.kind } : null,
          photoUpdatedAt: photos[otherId]?.toISOString() ?? null,
        };
      }),
    );
  }

  /** A family member's profile photo, for someone with an ACCEPTED link to them. */
  async contactPhoto(userId: string, otherId: string): Promise<ProfilePhoto> {
    await this.assertCanCommunicate(userId, otherId);
    const photo = await this.deps.photos?.getPhoto(otherId);
    if (!photo) throw AppError.notFound('No photo');
    return photo;
  }

  // ---------- Messages ----------

  async sendMessage(senderId: string, recipientId: string, rawBody: string): Promise<MessageView> {
    const body = rawBody.trim();
    if (!body) throw AppError.badRequest('Message cannot be empty');
    if (body.length > MAX_MESSAGE_LENGTH) throw AppError.badRequest(`Message is too long (max ${MAX_MESSAGE_LENGTH} characters)`);
    await this.assertCanCommunicate(senderId, recipientId);

    const created = await this.deps.repo.createMessage({ senderId, recipientId, body });
    return this.deliver(created);
  }

  /**
   * A photo, video, voice note or file, with an optional caption. The bytes are checked by their
   * signature against the allow-list for `kind` (see communication.attachments.ts).
   */
  async sendAttachment(
    senderId: string,
    recipientId: string,
    kind: AttachmentKind,
    data: Buffer,
    options: { fileName?: string; durationMs?: number; caption?: string } = {},
  ): Promise<MessageView> {
    await this.assertCanCommunicate(senderId, recipientId);
    const upload = validateUpload(kind, data, options.fileName, options.durationMs);
    const caption = (options.caption ?? '').trim();
    if (caption.length > MAX_MESSAGE_LENGTH) throw AppError.badRequest(`Caption is too long (max ${MAX_MESSAGE_LENGTH} characters)`);
    const created = await this.deps.repo.createMessage({ senderId, recipientId, body: caption, kind, attachment: { ...upload, data } });
    return this.deliver(created);
  }

  /**
   * Shares a smart card. Its reference must belong to the elder of this conversation; what the
   * card shows is read live each time (resolveCard), never copied into the message.
   */
  async sendCard(senderId: string, recipientId: string, type: MessageCardType, refId?: string): Promise<MessageView> {
    await this.assertCanCommunicate(senderId, recipientId);
    const cards = this.requireCards();
    const elderId = await this.pairElder(senderId, recipientId);
    let body: string;
    let ref: string;
    if (type === 'MEDICATION_REMINDER') {
      const dose = refId ? await cards.dose(refId) : null;
      if (!dose || dose.elderId !== elderId) throw AppError.notFound('That dose was not found');
      body = `Medication reminder: ${dose.medicineName}`;
      ref = dose.id;
    } else if (type === 'SAFETY_ALERT') {
      const concern = refId ? await cards.concern(elderId, refId) : null;
      if (!concern) throw AppError.notFound('That safety alert was not found');
      body = `Safety alert: ${concern.title}`;
      ref = concern.id;
    } else {
      // The elder's own wearable-sharing choice decides whether health data is shared at all.
      if (!(await cards.healthShared(elderId))) throw AppError.forbidden('Health data sharing with family is turned off in Wearables');
      if (!(await cards.health(elderId))) throw AppError.notFound('There is no health data for today yet');
      body = 'Health update';
      ref = elderId;
    }
    const created = await this.deps.repo.createMessage({ senderId, recipientId, body: body.slice(0, MAX_MESSAGE_LENGTH), kind: 'CARD', cardType: type, cardRefId: ref });
    return this.deliver(created);
  }

  /** What can be shared as a card in the conversation with `otherId` right now. */
  async cardOptions(userId: string, otherId: string): Promise<{
    elderId: string;
    doses: Awaited<ReturnType<CardSources['todaysDoses']>>;
    concerns: Awaited<ReturnType<CardSources['openConcerns']>>;
    health: { available: boolean; reason: 'NOT_SHARED' | 'NO_DATA' | null };
  }> {
    await this.assertCanCommunicate(userId, otherId);
    const elderId = await this.pairElder(userId, otherId);
    const cards = this.deps.cards;
    if (!cards) return { elderId, doses: [], concerns: [], health: { available: false, reason: 'NO_DATA' } };
    const [doses, concerns, shared] = await Promise.all([cards.todaysDoses(elderId), cards.openConcerns(elderId), cards.healthShared(elderId)]);
    const health = !shared
      ? { available: false, reason: 'NOT_SHARED' as const }
      : (await cards.health(elderId))
        ? { available: true, reason: null }
        : { available: false, reason: 'NO_DATA' as const };
    return { elderId, doses, concerns, health };
  }

  /** The live content of a card message, as `viewerId` may see it now. */
  async resolveCard(viewerId: string, messageId: string): Promise<CardView> {
    const m = await this.deps.repo.findMessage(messageId);
    if (!m || (m.senderId !== viewerId && m.recipientId !== viewerId) || m.kind !== 'CARD' || !m.cardType || !m.cardRefId) {
      throw AppError.notFound('Message not found');
    }
    const otherId = m.senderId === viewerId ? m.recipientId : m.senderId;
    await this.assertCanCommunicate(viewerId, otherId);
    const type = m.cardType;
    const cards = this.deps.cards;
    if (!cards) return { type, available: false, reason: 'NO_DATA' };
    const elderId = await this.pairElder(viewerId, otherId);
    if (type === 'MEDICATION_REMINDER') {
      const dose = await cards.dose(m.cardRefId);
      return dose && dose.elderId === elderId ? { type, available: true, dose } : { type, available: false, reason: 'NOT_FOUND' };
    }
    if (type === 'SAFETY_ALERT') {
      const concern = await cards.concern(elderId, m.cardRefId);
      return concern ? { type, available: true, concern } : { type, available: false, reason: 'NOT_FOUND' };
    }
    if (m.cardRefId !== elderId) return { type, available: false, reason: 'NOT_FOUND' };
    // Sharing can be turned off after the card was sent: a caregiver then no longer sees it.
    if (viewerId !== elderId && !(await cards.healthShared(elderId))) return { type, available: false, reason: 'NOT_SHARED' };
    const health = await cards.health(elderId);
    return health ? { type, available: true, health } : { type, available: false, reason: 'NO_DATA' };
  }

  /**
   * An attachment for a signed download URL. The signature proves who asked for it; the
   * participant and the family link are checked again, so a revoked link stops downloads too.
   */
  async attachmentContent(attachmentId: string, viewerId: string, exp: number, sig: string): Promise<AttachmentRecord> {
    if (!this.signer.verify(attachmentId, viewerId, exp, sig)) throw AppError.forbidden('This link has expired. Please reopen the chat.');
    const a = await this.deps.repo.findAttachment(attachmentId);
    if (!a || (a.senderId !== viewerId && a.recipientId !== viewerId)) throw AppError.notFound('File not found');
    if (!(await this.canCommunicate(a.senderId, a.recipientId))) throw AppError.notFound('File not found');
    return a;
  }

  /** Contacts whose name matches, and messages (text, captions, file names) with linked family members. */
  async search(userId: string, rawQuery: string): Promise<{ contacts: ContactView[]; messages: (MessageView & { peerId: string; peerName: string })[] }> {
    const query = rawQuery.trim();
    if (query.length < 2) return { contacts: [], messages: [] };
    const contacts = await this.contacts(userId);
    const names = new Map(contacts.map((c) => [c.userId, c.name]));
    const needle = query.toLowerCase();
    const rows = await this.deps.repo.searchMessages(userId, [...names.keys()], query, 30);
    return {
      contacts: contacts.filter((c) => c.name.toLowerCase().includes(needle)),
      messages: rows.map((m) => {
        const peerId = m.senderId === userId ? m.recipientId : m.senderId;
        return { ...this.view(m, userId), peerId, peerName: names.get(peerId) ?? 'Family member' };
      }),
    };
  }

  /** "Typing…" for the other participant. Nothing is stored. */
  async typing(userId: string, otherId: string, typing: boolean): Promise<void> {
    await this.assertCanCommunicate(userId, otherId);
    this.events.emitToUser(otherId, 'typing', { userId, typing });
  }

  /** Oldest first, so the chat screen can render top to bottom. */
  async listMessages(userId: string, otherId: string, before?: Date, limit = 50): Promise<MessageView[]> {
    await this.assertCanCommunicate(userId, otherId);
    await this.deps.repo.markDelivered(userId, this.now(), otherId);
    const rows = await this.deps.repo.listMessages(userId, otherId, { before, limit: Math.min(Math.max(limit, 1), 100) });
    return rows.reverse().map((m) => this.view(m, userId));
  }

  async markRead(userId: string, otherId: string): Promise<number> {
    await this.assertCanCommunicate(userId, otherId);
    const at = this.now();
    const count = await this.deps.repo.markRead(userId, otherId, at);
    if (count > 0) this.events.emitToUser(otherId, 'message:read', { by: userId, readAt: at.toISOString() });
    await this.clearMessageNotifications(userId, otherId);
    return count;
  }

  async unread(userId: string): Promise<{ total: number; byUser: Record<string, number> }> {
    const byUser = await this.deps.repo.unreadCounts(userId);
    return { total: Object.values(byUser).reduce((a, b) => a + b, 0), byUser };
  }

  // ---------- Calls ----------

  async startCall(callerId: string, calleeId: string, media: CallMedia): Promise<{ call: CallView; available: boolean }> {
    await this.assertCanCommunicate(callerId, calleeId);
    await this.expireStaleCalls(callerId);
    await this.expireStaleCalls(calleeId);
    if ((await this.deps.repo.listOpenCalls(callerId)).length > 0) throw AppError.conflict('You are already on a call');

    if (!this.events.isOnline(calleeId)) {
      // Never pretend to ring someone who can't receive it: record it as missed right away.
      const call = await this.deps.repo.createCall({ callerId, calleeId, media, status: 'MISSED', endReason: 'UNAVAILABLE', endedAt: this.now() });
      await this.notifyMissed(call);
      return { call: callView(call), available: false };
    }
    if ((await this.deps.repo.listOpenCalls(calleeId)).length > 0) {
      const call = await this.deps.repo.createCall({ callerId, calleeId, media, status: 'MISSED', endReason: 'BUSY', endedAt: this.now() });
      await this.notifyMissed(call);
      throw AppError.conflict('They are on another call right now');
    }

    const call = await this.deps.repo.createCall({ callerId, calleeId, media });
    const callerName = await this.nameOf(calleeId, callerId);
    this.events.emitToUser(calleeId, 'call:incoming', { call: callView(call), caller: { userId: callerId, name: callerName } });
    // The socket only reaches an open app; a push rings the phone when the app is backgrounded or closed.
    void pushToUser(calleeId, {
      title: media === 'VIDEO' ? 'Incoming video call' : 'Incoming call',
      body: `${callerName} is calling you`,
      data: { type: 'INCOMING_CALL', callId: call.id, callerId, media },
      urgent: true,
    });
    this.ringTimers.set(
      call.id,
      this.timers.setTimeout(() => void this.ringTimeout(call.id), this.ringTimeoutMs),
    );
    return { call: callView(call), available: true };
  }

  async acceptCall(userId: string, callId: string): Promise<CallView> {
    const call = await this.participantCall(userId, callId);
    if (call.calleeId !== userId) throw AppError.forbidden('Only the person being called can answer');
    if (call.status !== 'RINGING') throw AppError.conflict('This call is no longer ringing');
    await this.assertCanCommunicate(call.callerId, call.calleeId);
    this.clearRing(callId);
    const updated = await this.deps.repo.updateCall(callId, { status: 'ONGOING', answeredAt: this.now() });
    const view = callView(updated);
    this.events.emitToUser(call.callerId, 'call:accepted', { call: view });
    // Other devices of the callee stop ringing.
    this.events.emitToUser(call.calleeId, 'call:answered-elsewhere', { call: view });
    return view;
  }

  async rejectCall(userId: string, callId: string): Promise<CallView> {
    const call = await this.participantCall(userId, callId);
    if (call.calleeId !== userId) throw AppError.forbidden('Only the person being called can decline');
    if (call.status !== 'RINGING') throw AppError.conflict('This call is no longer ringing');
    return this.finish(call, 'REJECTED', 'REJECTED');
  }

  /** Hang up (ONGOING), cancel (caller while RINGING) or report a failure. */
  async endCall(userId: string, callId: string, failed = false, reason?: string): Promise<CallView> {
    const call = await this.participantCall(userId, callId);
    if (call.status !== 'RINGING' && call.status !== 'ONGOING') return callView(call);
    if (failed) return this.finish(call, 'FAILED', reason?.slice(0, 60) ?? 'FAILED');
    if (call.status === 'RINGING') {
      if (call.calleeId === userId) return this.finish(call, 'REJECTED', 'REJECTED');
      const view = await this.finish(call, 'CANCELLED', 'CANCELLED');
      await this.notifyMissed(call);
      return view;
    }
    return this.finish(call, 'ENDED', 'HANGUP');
  }

  /** Relays WebRTC signalling to the other participant of an open call. */
  async relaySignal(userId: string, callId: string, kind: SignalKind, payload: unknown): Promise<void> {
    const call = await this.participantCall(userId, callId);
    if (call.status !== 'RINGING' && call.status !== 'ONGOING') throw AppError.conflict('This call has ended');
    const other = call.callerId === userId ? call.calleeId : call.callerId;
    this.events.emitToUser(other, 'call:signal', { callId, kind, payload, from: userId });
  }

  async history(userId: string, limit = 30): Promise<CallHistoryEntry[]> {
    const calls = await this.deps.repo.listCalls(userId, Math.min(Math.max(limit, 1), 100));
    const links = (await this.deps.family.listForUser(userId)) as FamilyLinkWithNames[];
    const names = new Map<string, string>();
    for (const l of links) {
      names.set(l.elderId, l.elderName ?? l.elderEmail);
      names.set(l.caregiverId, l.caregiverName ?? l.caregiverEmail);
    }
    return calls.map((c) => {
      const outgoing = c.callerId === userId;
      const otherUserId = outgoing ? c.calleeId : c.callerId;
      return {
        ...callView(c),
        direction: outgoing ? 'OUTGOING' : 'INCOMING',
        otherUserId,
        otherName: names.get(otherUserId) ?? 'Family member',
        missed: !outgoing && (c.status === 'MISSED' || c.status === 'CANCELLED'),
      };
    });
  }

  // ---------- Connection lifecycle (from the gateway) ----------

  async onUserConnected(userId: string): Promise<CallView[]> {
    const pending = this.disconnectTimers.get(userId);
    if (pending !== undefined) {
      this.timers.clearTimeout(pending);
      this.disconnectTimers.delete(userId);
    }
    await this.deps.repo.markDelivered(userId, this.now());
    // Calls still open for this user (e.g. after a short network drop) so the app can resume.
    const open = await this.deps.repo.listOpenCalls(userId);
    return open.map(callView);
  }

  onUserDisconnected(userId: string): void {
    if (this.disconnectTimers.has(userId)) return;
    this.disconnectTimers.set(
      userId,
      this.timers.setTimeout(() => {
        this.disconnectTimers.delete(userId);
        if (this.events.isOnline(userId)) return;
        void this.endCallsAfterDisconnect(userId);
      }, this.reconnectGraceMs),
    );
  }

  // ---------- internals ----------

  private view(m: MessageRecord, viewerId: string): MessageView {
    return messageView(m, viewerId, (id, viewer) => this.signer.sign(id, viewer));
  }

  /** Marks delivery, pushes the message to both people (each with their own signed URLs), and notifies an offline recipient. */
  private async deliver(created: MessageRecord): Promise<MessageView> {
    const { senderId, recipientId } = created;
    let message = created;
    if (this.events.isOnline(recipientId)) {
      const at = this.now();
      await this.deps.repo.markDelivered(recipientId, at, senderId);
      message = { ...created, deliveredAt: at };
      this.events.emitToUser(recipientId, 'message:new', this.view(message, recipientId));
    } else {
      await this.notifyNewMessage(message);
    }
    const own = this.view(message, senderId);
    this.events.emitToUser(senderId, 'message:new', own);
    return own;
  }

  /**
   * In-app notice for a message that arrived while the recipient had the app closed. One unread
   * notice per sender: further messages don't pile up more of them.
   */
  private async notifyNewMessage(m: MessageRecord): Promise<void> {
    try {
      const unread = await this.deps.notifications.list(m.recipientId, true);
      if (unread.some((n) => n.type === 'NEW_MESSAGE' && (n.data as { senderId?: string } | null)?.senderId === m.senderId)) return;
      const name = await this.nameOf(m.recipientId, m.senderId);
      await this.deps.notifications.notify({
        recipientId: m.recipientId,
        type: 'NEW_MESSAGE',
        title: `New message from ${name}`,
        body: previewOf(m.kind, m.body),
        data: { senderId: m.senderId, messageId: m.id },
      });
    } catch (err) {
      logger.error({ err }, 'new-message notification failed');
    }
  }

  /** Once the conversation is read, its "new message" notices are read too. */
  private async clearMessageNotifications(userId: string, senderId: string): Promise<void> {
    try {
      const unread = await this.deps.notifications.list(userId, true);
      for (const n of unread) {
        if (n.type === 'NEW_MESSAGE' && (n.data as { senderId?: string } | null)?.senderId === senderId) {
          await this.deps.notifications.markRead(userId, n.id);
        }
      }
    } catch (err) {
      logger.error({ err }, 'clearing message notifications failed');
    }
  }

  /** The elder of an elder–caregiver pair (the two must already be known to be linked). */
  private async pairElder(a: string, b: string): Promise<string> {
    if (await this.deps.family.isAcceptedLink(a, b)) return a;
    if (await this.deps.family.isAcceptedLink(b, a)) return b;
    throw AppError.forbidden('You can only contact family members linked to your account');
  }

  private requireCards(): CardSources {
    if (!this.deps.cards) throw AppError.notFound('Cards are not available');
    return this.deps.cards;
  }

  private async endCallsAfterDisconnect(userId: string): Promise<void> {
    try {
      for (const call of await this.deps.repo.listOpenCalls(userId)) {
        if (call.status === 'RINGING' && call.callerId === userId) {
          await this.finish(call, 'CANCELLED', 'CONNECTION_LOST');
          await this.notifyMissed(call);
        } else {
          await this.finish(call, 'FAILED', 'CONNECTION_LOST');
        }
      }
    } catch (err) {
      logger.error({ err }, 'ending calls after a disconnect failed');
    }
  }

  private async ringTimeout(callId: string): Promise<void> {
    this.ringTimers.delete(callId);
    try {
      const call = await this.deps.repo.findCall(callId);
      if (!call || call.status !== 'RINGING') return;
      await this.finish(call, 'MISSED', 'NO_ANSWER');
      await this.notifyMissed(call);
    } catch (err) {
      logger.error({ err }, 'call ring timeout failed');
    }
  }

  /** Open calls left behind by a restart (their timers are gone) are closed before new ones. */
  private async expireStaleCalls(userId: string): Promise<void> {
    const cutoff = this.now().getTime() - this.ringTimeoutMs - 5_000;
    for (const call of await this.deps.repo.listOpenCalls(userId)) {
      if (call.status === 'RINGING' && !this.ringTimers.has(call.id) && call.createdAt.getTime() < cutoff) {
        await this.deps.repo.updateCall(call.id, { status: 'MISSED', endedAt: this.now(), endReason: 'EXPIRED' });
      } else if (call.status === 'ONGOING' && (!this.events.isOnline(call.callerId) || !this.events.isOnline(call.calleeId)) && !this.hasGrace(call)) {
        await this.deps.repo.updateCall(call.id, { status: 'FAILED', endedAt: this.now(), endReason: 'CONNECTION_LOST' });
      }
    }
  }

  private hasGrace(call: CallRecord): boolean {
    return this.disconnectTimers.has(call.callerId) || this.disconnectTimers.has(call.calleeId);
  }

  private async finish(call: CallRecord, status: 'ENDED' | 'MISSED' | 'REJECTED' | 'CANCELLED' | 'FAILED', reason: string): Promise<CallView> {
    this.clearRing(call.id);
    const updated = await this.deps.repo.updateCall(call.id, { status, endedAt: this.now(), endReason: reason });
    const view = callView(updated);
    this.events.emitToUser(call.callerId, 'call:ended', { call: view });
    this.events.emitToUser(call.calleeId, 'call:ended', { call: view });
    return view;
  }

  private clearRing(callId: string): void {
    const t = this.ringTimers.get(callId);
    if (t !== undefined) {
      this.timers.clearTimeout(t);
      this.ringTimers.delete(callId);
    }
  }

  private async participantCall(userId: string, callId: string): Promise<CallRecord> {
    const call = await this.deps.repo.findCall(callId);
    // Same 404 for "doesn't exist" and "not yours", so call ids can't be probed.
    if (!call || (call.callerId !== userId && call.calleeId !== userId)) throw AppError.notFound('Call not found');
    return call;
  }

  private async notifyMissed(call: CallRecord): Promise<void> {
    try {
      const name = await this.nameOf(call.calleeId, call.callerId);
      await this.deps.notifications.notify({
        recipientId: call.calleeId,
        type: 'MISSED_CALL',
        title: call.media === 'VIDEO' ? 'Missed video call' : 'Missed call',
        body: `You missed a call from ${name}.`,
        data: { callId: call.id, callerId: call.callerId, media: call.media },
      });
      this.events.emitToUser(call.calleeId, 'call:missed', { call: callView(call), caller: { userId: call.callerId, name } });
    } catch (err) {
      logger.error({ err }, 'missed-call notification failed');
    }
  }

  /** The display name of `userId`, as seen from `viewerId`'s family links. */
  private async nameOf(viewerId: string, userId: string): Promise<string> {
    const links = (await this.deps.family.listForUser(viewerId)) as FamilyLinkWithNames[];
    for (const l of links) {
      if (l.elderId === userId) return l.elderName ?? l.elderEmail;
      if (l.caregiverId === userId) return l.caregiverName ?? l.caregiverEmail;
    }
    return 'Family member';
  }
}

/** A short line for a notification or a list preview. */
export function previewOf(kind: MessageKind, body: string): string {
  const label: Partial<Record<MessageKind, string>> = { IMAGE: 'Photo', VIDEO: 'Video', VOICE: 'Voice message', FILE: 'File' };
  const text = body.trim();
  const preview = kind === 'TEXT' || kind === 'CARD' ? text : text ? `${label[kind]}: ${text}` : label[kind] ?? '';
  return preview.length > 120 ? `${preview.slice(0, 117)}...` : preview;
}
