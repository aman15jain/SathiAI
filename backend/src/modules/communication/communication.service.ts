import { AppError } from '../../common/errors/AppError';
import { logger } from '../../config/logger';
import type { FamilyLinkWithNames, FamilyRepository } from '../family/family.types';
import { pushToUser } from '../push/pushDispatcher';
import type { NotificationsService } from '../notifications/notifications.service';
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
  notifications: Pick<NotificationsService, 'notify'>;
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

  constructor(private readonly deps: CommunicationDeps) {
    this.now = deps.now ?? (() => new Date());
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
    const unread = await this.deps.repo.unreadCounts(userId);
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
          lastMessage: last ? { body: last.body, fromMe: last.senderId === userId, createdAt: last.createdAt.toISOString() } : null,
        };
      }),
    );
  }

  // ---------- Messages ----------

  async sendMessage(senderId: string, recipientId: string, rawBody: string): Promise<MessageView> {
    const body = rawBody.trim();
    if (!body) throw AppError.badRequest('Message cannot be empty');
    if (body.length > MAX_MESSAGE_LENGTH) throw AppError.badRequest(`Message is too long (max ${MAX_MESSAGE_LENGTH} characters)`);
    await this.assertCanCommunicate(senderId, recipientId);

    const created = await this.deps.repo.createMessage({ senderId, recipientId, body });
    let view = messageView(created);
    if (this.events.isOnline(recipientId)) {
      await this.deps.repo.markDelivered(recipientId, this.now(), senderId);
      view = { ...view, deliveredAt: this.now().toISOString() };
    }
    this.events.emitToUser(recipientId, 'message:new', view);
    this.events.emitToUser(senderId, 'message:new', view);
    return view;
  }

  /** Oldest first, so the chat screen can render top to bottom. */
  async listMessages(userId: string, otherId: string, before?: Date, limit = 50): Promise<MessageView[]> {
    await this.assertCanCommunicate(userId, otherId);
    await this.deps.repo.markDelivered(userId, this.now(), otherId);
    const rows = await this.deps.repo.listMessages(userId, otherId, { before, limit: Math.min(Math.max(limit, 1), 100) });
    return rows.reverse().map(messageView);
  }

  async markRead(userId: string, otherId: string): Promise<number> {
    await this.assertCanCommunicate(userId, otherId);
    const at = this.now();
    const count = await this.deps.repo.markRead(userId, otherId, at);
    if (count > 0) this.events.emitToUser(otherId, 'message:read', { by: userId, readAt: at.toISOString() });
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
