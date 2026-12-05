import type { CallMedia, CallSession, CallStatus, DirectMessage } from '@prisma/client';

export type MessageRecord = DirectMessage;
export type CallRecord = CallSession;
export type { CallMedia, CallStatus };

export const MAX_MESSAGE_LENGTH = 1000;
export const OPEN_CALL_STATUSES: CallStatus[] = ['RINGING', 'ONGOING'];

export interface CommunicationRepository {
  createMessage(input: { senderId: string; recipientId: string; body: string; deliveredAt?: Date | null }): Promise<MessageRecord>;
  /** Messages between two users, newest first. */
  listMessages(a: string, b: string, options: { before?: Date; limit: number }): Promise<MessageRecord[]>;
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
  lastMessage: { body: string; fromMe: boolean; createdAt: string } | null;
}

export interface MessageView {
  id: string;
  senderId: string;
  recipientId: string;
  body: string;
  createdAt: string;
  deliveredAt: string | null;
  readAt: string | null;
}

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

export function messageView(m: MessageRecord): MessageView {
  return {
    id: m.id,
    senderId: m.senderId,
    recipientId: m.recipientId,
    body: m.body,
    createdAt: m.createdAt.toISOString(),
    deliveredAt: m.deliveredAt?.toISOString() ?? null,
    readAt: m.readAt?.toISOString() ?? null,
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
