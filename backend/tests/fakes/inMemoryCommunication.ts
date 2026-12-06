import { randomUUID } from 'node:crypto';
import type { AttachmentRecord, CallRecord, CommunicationRepository, MessageRecord, NewMessage } from '../../src/modules/communication/communication.types';

export class InMemoryCommunicationRepository implements CommunicationRepository {
  messages: MessageRecord[] = [];
  /** Attachment bytes by attachment id. */
  attachmentData = new Map<string, Buffer>();
  calls = new Map<string, CallRecord>();
  /** Lets tests order messages/calls deterministically. */
  clock = () => new Date();

  async createMessage(input: NewMessage): Promise<MessageRecord> {
    const id = randomUUID();
    const createdAt = this.clock();
    const a = input.attachment;
    let attachment: MessageRecord['attachment'] = null;
    if (a) {
      attachment = { id: randomUUID(), messageId: id, mimeType: a.mimeType, fileName: a.fileName, sizeBytes: a.sizeBytes, durationMs: a.durationMs, createdAt };
      this.attachmentData.set(attachment.id, Buffer.from(a.data));
    }
    const m: MessageRecord = {
      id,
      senderId: input.senderId,
      recipientId: input.recipientId,
      body: input.body,
      kind: input.kind ?? 'TEXT',
      cardType: input.cardType ?? null,
      cardRefId: input.cardRefId ?? null,
      deliveredAt: input.deliveredAt ?? null,
      readAt: null,
      createdAt,
      attachment,
    };
    this.messages.push(m);
    return m;
  }

  async findMessage(id: string): Promise<MessageRecord | null> {
    return this.messages.find((m) => m.id === id) ?? null;
  }

  async findAttachment(id: string): Promise<AttachmentRecord | null> {
    const m = this.messages.find((x) => x.attachment?.id === id);
    const data = this.attachmentData.get(id);
    if (!m?.attachment || !data) return null;
    return { ...m.attachment, data, senderId: m.senderId, recipientId: m.recipientId };
  }

  async searchMessages(userId: string, peerIds: string[], query: string, limit: number): Promise<MessageRecord[]> {
    const q = query.toLowerCase();
    return this.messages
      .filter((m) => {
        const peer = m.senderId === userId ? m.recipientId : m.recipientId === userId ? m.senderId : null;
        if (!peer || !peerIds.includes(peer)) return false;
        return m.body.toLowerCase().includes(q) || (m.attachment?.fileName.toLowerCase().includes(q) ?? false);
      })
      .sort((x, y) => y.createdAt.getTime() - x.createdAt.getTime())
      .slice(0, limit);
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
