import { randomUUID } from 'node:crypto';
import type { CallRecord, CommunicationRepository, MessageRecord } from '../../src/modules/communication/communication.types';

export class InMemoryCommunicationRepository implements CommunicationRepository {
  messages: MessageRecord[] = [];
  calls = new Map<string, CallRecord>();
  /** Lets tests order messages/calls deterministically. */
  clock = () => new Date();

  async createMessage(input: { senderId: string; recipientId: string; body: string; deliveredAt?: Date | null }): Promise<MessageRecord> {
    const m: MessageRecord = { id: randomUUID(), senderId: input.senderId, recipientId: input.recipientId, body: input.body, deliveredAt: input.deliveredAt ?? null, readAt: null, createdAt: this.clock() };
    this.messages.push(m);
    return m;
  }

  async listMessages(a: string, b: string, options: { before?: Date; limit: number }): Promise<MessageRecord[]> {
    return this.messages
      .filter((m) => ((m.senderId === a && m.recipientId === b) || (m.senderId === b && m.recipientId === a)) && (!options.before || m.createdAt < options.before))
      .sort((x, y) => y.createdAt.getTime() - x.createdAt.getTime() || this.messages.indexOf(y) - this.messages.indexOf(x))
      .slice(0, options.limit);
  }

  async markDelivered(recipientId: string, at: Date, senderId?: string): Promise<number> {
    let n = 0;
    for (const m of this.messages) {
      if (m.recipientId === recipientId && !m.deliveredAt && (!senderId || m.senderId === senderId)) {
        m.deliveredAt = at;
        n++;
      }
    }
    return n;
  }

  async markRead(recipientId: string, senderId: string, at: Date): Promise<number> {
    let n = 0;
    for (const m of this.messages) {
      if (m.recipientId === recipientId && m.senderId === senderId) {
        m.deliveredAt ??= at;
        if (!m.readAt) {
          m.readAt = at;
          n++;
        }
      }
    }
    return n;
  }

  async unreadCounts(recipientId: string): Promise<Record<string, number>> {
    const out: Record<string, number> = {};
    for (const m of this.messages) if (m.recipientId === recipientId && !m.readAt) out[m.senderId] = (out[m.senderId] ?? 0) + 1;
    return out;
  }

  async createCall(input: Parameters<CommunicationRepository['createCall']>[0]): Promise<CallRecord> {
    const c: CallRecord = {
      id: randomUUID(),
      callerId: input.callerId,
      calleeId: input.calleeId,
      media: input.media,
      status: input.status ?? 'RINGING',
      endReason: input.endReason ?? null,
      answeredAt: null,
      endedAt: input.endedAt ?? null,
      createdAt: this.clock(),
    };
    this.calls.set(c.id, c);
    return c;
  }

  async findCall(id: string): Promise<CallRecord | null> {
    return this.calls.get(id) ?? null;
  }

  async updateCall(id: string, data: Parameters<CommunicationRepository['updateCall']>[1]): Promise<CallRecord> {
    const c = this.calls.get(id);
    if (!c) throw new Error('call not found');
    const updated: CallRecord = { ...c, status: data.status, answeredAt: data.answeredAt ?? c.answeredAt, endedAt: data.endedAt ?? c.endedAt, endReason: data.endReason ?? c.endReason };
    this.calls.set(id, updated);
    return updated;
  }

  async listCalls(userId: string, limit: number): Promise<CallRecord[]> {
    return [...this.calls.values()]
      .filter((c) => c.callerId === userId || c.calleeId === userId)
      .sort((a, b) => b.createdAt.getTime() - a.createdAt.getTime())
      .slice(0, limit);
  }

  async listOpenCalls(userId: string): Promise<CallRecord[]> {
    return [...this.calls.values()].filter((c) => (c.status === 'RINGING' || c.status === 'ONGOING') && (c.callerId === userId || c.calleeId === userId));
  }
}
