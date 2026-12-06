import type { CallMedia, CallSession, CallStatus, DirectMessage, MessageAttachment, MessageCardType, MessageKind } from '@prisma/client';

/** An attachment's details without its bytes (what listing messages loads). */
export type AttachmentMeta = Omit<MessageAttachment, 'data'>;
export type MessageRecord = DirectMessage & { attachment: AttachmentMeta | null };
export type AttachmentRecord = AttachmentMeta & { data: Buffer; senderId: string; recipientId: string };
export type CallRecord = CallSession;
export type { CallMedia, CallStatus, MessageCardType, MessageKind };

export interface NewAttachment {
  mimeType: string;
  fileName: string;
  sizeBytes: number;
  durationMs: number | null;
  data: Buffer;
}

export interface NewMessage {
  senderId: string;
  recipientId: string;
  body: string;
  deliveredAt?: Date | null;
  kind?: MessageKind;
  cardType?: MessageCardType | null;
  cardRefId?: string | null;
  attachment?: NewAttachment;
}

export const MAX_MESSAGE_LENGTH = 1000;
export const OPEN_CALL_STATUSES: CallStatus[] = ['RINGING', 'ONGOING'];

export interface CommunicationRepository {
  /** Creates the message and (when given) its attachment together. */
  createMessage(input: NewMessage): Promise<MessageRecord>;
  /** Messages between two users, newest first. */
  listMessages(a: string, b: string, options: { before?: Date; limit: number }): Promise<MessageRecord[]>;
  findMessage(id: string): Promise<MessageRecord | null>;
  /** The attachment with its bytes and the two participants of its message. */
  findAttachment(id: string): Promise<AttachmentRecord | null>;
  /** Messages between `userId` and any of `peerIds` whose text contains `query` (case-insensitive), newest first. */
  searchMessages(userId: string, peerIds: string[], query: string, limit: number): Promise<MessageRecord[]>;
  /** Marks undelivered messages to `recipientId` (optionally only from `senderId`) as delivered. */
  markDelivered(recipientId: string, at: Date, senderId?: string): Promise<number>;
  markRead(recipientId: string, senderId: string, at: Date): Promise<number>;
  /** Unread messages for `recipientId`, counted per sender. */
  unreadCounts(recipientId: string): Promise<Record<string, number>>;

  createCall(input: { callerId: string; calleeId: string; media: CallMedia; status?: CallStatus; endReason?: string | null; endedAt?: Date | null }): Promise<CallRecord>;
  findCall(id: string): Promise<CallRecord | null>;
  updateCall(id: string, data: { status: CallStatus; answeredAt?: Date; endedAt?: Date; endReason?: string | null }): Promise<CallRecord>;
  listCalls(userId: string, limit: number): Promise<CallRecord[]>;
  listOpenCalls(userId: string): Promise<CallRecord[]>;
}

/** Real-time delivery, implemented by the Socket.IO gateway. A no-op in REST-only tests. */
export interface CommunicationEvents {
  /** Returns true when the user had at least one connected socket. */
  emitToUser(userId: string, event: string, payload: unknown): boolean;
  isOnline(userId: string): boolean;
}

export const NO_REALTIME: CommunicationEvents = {
  emitToUser: () => false,
  isOnline: () => false,
};

export interface ContactView {
  userId: string;
  name: string;
  role: 'ELDER' | 'CAREGIVER';
  online: boolean;
  unread: number;
  lastMessage: { body: string; fromMe: boolean; createdAt: string; kind: MessageKind } | null;
  /** When their profile photo last changed, or null (GET /contacts/:userId/photo serves it). */
  photoUpdatedAt: string | null;
}

export interface AttachmentView {
  id: string;
  mimeType: string;
  fileName: string;
  sizeBytes: number;
  durationMs: number | null;
  /** Short-lived signed download URL (relative to the API base), valid for this viewer only. */
  url: string;
  urlExpiresAt: string;
}

export interface MessageView {
  id: string;
  senderId: string;
  recipientId: string;
  body: string;
  createdAt: string;
  deliveredAt: string | null;
  readAt: string | null;
  kind: MessageKind;
  attachment: AttachmentView | null;
  /** For a CARD message: what to fetch from GET /messages/:id/card (the content is live). */
  card: { type: MessageCardType; refId: string } | null;
}

/** Signs an attachment download URL for one viewer. */
export type AttachmentUrlSigner = (attachmentId: string, viewerId: string) => { url: string; expiresAt: string };

export interface CallView {
  id: string;
  callerId: string;
  calleeId: string;
  media: CallMedia;
  status: CallStatus;
  endReason: string | null;
  createdAt: string;
  answeredAt: string | null;
  endedAt: string | null;
  durationSeconds: number | null;
}

export interface CallHistoryEntry extends CallView {
  direction: 'OUTGOING' | 'INCOMING';
  otherUserId: string;
  otherName: string;
  missed: boolean;
}

/** The message as `viewerId` sees it (attachment URLs are signed for that viewer). */
export function messageView(m: MessageRecord, viewerId: string, sign: AttachmentUrlSigner): MessageView {
  const a = m.attachment;
  const signed = a ? sign(a.id, viewerId) : null;
  return {
    id: m.id,
    senderId: m.senderId,
    recipientId: m.recipientId,
    body: m.body,
    createdAt: m.createdAt.toISOString(),
    deliveredAt: m.deliveredAt?.toISOString() ?? null,
    readAt: m.readAt?.toISOString() ?? null,
    kind: m.kind,
    attachment:
      a && signed
        ? { id: a.id, mimeType: a.mimeType, fileName: a.fileName, sizeBytes: a.sizeBytes, durationMs: a.durationMs, url: signed.url, urlExpiresAt: signed.expiresAt }
        : null,
    card: m.kind === 'CARD' && m.cardType && m.cardRefId ? { type: m.cardType, refId: m.cardRefId } : null,
  };
}

export function callView(c: CallRecord): CallView {
  return {
    id: c.id,
    callerId: c.callerId,
    calleeId: c.calleeId,
    media: c.media,
    status: c.status,
    endReason: c.endReason,
    createdAt: c.createdAt.toISOString(),
    answeredAt: c.answeredAt?.toISOString() ?? null,
    endedAt: c.endedAt?.toISOString() ?? null,
    durationSeconds: c.answeredAt && c.endedAt ? Math.max(0, Math.round((c.endedAt.getTime() - c.answeredAt.getTime()) / 1000)) : null,
  };
}
