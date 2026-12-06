import type { Prisma, PrismaClient } from '@prisma/client';
import type { AttachmentRecord, CallRecord, CommunicationRepository, MessageRecord, NewMessage } from './communication.types';
import { OPEN_CALL_STATUSES } from './communication.types';

/** Attachment details without the bytes: listing messages never loads file contents. */
const ATTACHMENT_META = {
  select: { id: true, messageId: true, mimeType: true, fileName: true, sizeBytes: true, durationMs: true, createdAt: true },
} satisfies Prisma.DirectMessage$attachmentArgs;
const WITH_ATTACHMENT = { attachment: ATTACHMENT_META } satisfies Prisma.DirectMessageInclude;

const pair = (a: string, b: string): Prisma.DirectMessageWhereInput[] => [
  { senderId: a, recipientId: b },
  { senderId: b, recipientId: a },
];

export class PrismaCommunicationRepository implements CommunicationRepository {
  constructor(private readonly prisma: PrismaClient) {}

  createMessage(input: NewMessage): Promise<MessageRecord> {
    const { attachment, ...message } = input;
    return this.prisma.directMessage.create({
      data: {
        ...message,
        ...(attachment ? { attachment: { create: { ...attachment, data: new Uint8Array(attachment.data) } } } : {}),
      },
      include: WITH_ATTACHMENT,
    });
  }

  listMessages(a: string, b: string, options: { before?: Date; limit: number }): Promise<MessageRecord[]> {
    return this.prisma.directMessage.findMany({
      where: { OR: pair(a, b), ...(options.before ? { createdAt: { lt: options.before } } : {}) },
      orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
      take: options.limit,
      include: WITH_ATTACHMENT,
    });
  }

  findMessage(id: string): Promise<MessageRecord | null> {
    return this.prisma.directMessage.findUnique({ where: { id }, include: WITH_ATTACHMENT });
  }

  async findAttachment(id: string): Promise<AttachmentRecord | null> {
    const row = await this.prisma.messageAttachment.findUnique({
      where: { id },
      include: { message: { select: { senderId: true, recipientId: true } } },
    });
    if (!row) return null;
    const { message, ...attachment } = row;
    return { ...attachment, data: Buffer.from(attachment.data), senderId: message.senderId, recipientId: message.recipientId };
  }

  searchMessages(userId: string, peerIds: string[], query: string, limit: number): Promise<MessageRecord[]> {
    if (peerIds.length === 0) return Promise.resolve([]);
    return this.prisma.directMessage.findMany({
      where: {
        OR: peerIds.flatMap((p) => pair(userId, p)),
        AND: [{ OR: [{ body: { contains: query, mode: 'insensitive' } }, { attachment: { fileName: { contains: query, mode: 'insensitive' } } }] }],
      },
      orderBy: { createdAt: 'desc' },
      take: limit,
      include: WITH_ATTACHMENT,
    });
  }

  async markDelivered(recipientId: string, at: Date, senderId?: string): Promise<number> {
    const res = await this.prisma.directMessage.updateMany({
      where: { recipientId, deliveredAt: null, ...(senderId ? { senderId } : {}) },
      data: { deliveredAt: at },
    });
    return res.count;
  }

  async markRead(recipientId: string, senderId: string, at: Date): Promise<number> {
    await this.prisma.directMessage.updateMany({ where: { recipientId, senderId, deliveredAt: null }, data: { deliveredAt: at } });
    const res = await this.prisma.directMessage.updateMany({ where: { recipientId, senderId, readAt: null }, data: { readAt: at } });
    return res.count;
  }

  async unreadCounts(recipientId: string): Promise<Record<string, number>> {
    const rows = await this.prisma.directMessage.groupBy({ by: ['senderId'], where: { recipientId, readAt: null }, _count: { _all: true } });
    return Object.fromEntries(rows.map((r) => [r.senderId, r._count._all]));
  }

  createCall(input: Parameters<CommunicationRepository['createCall']>[0]): Promise<CallRecord> {
    return this.prisma.callSession.create({ data: input });
  }

  findCall(id: string): Promise<CallRecord | null> {
    return this.prisma.callSession.findUnique({ where: { id } });
  }

  updateCall(id: string, data: Parameters<CommunicationRepository['updateCall']>[1]): Promise<CallRecord> {
    return this.prisma.callSession.update({ where: { id }, data });
  }

  listCalls(userId: string, limit: number): Promise<CallRecord[]> {
    return this.prisma.callSession.findMany({
      where: { OR: [{ callerId: userId }, { calleeId: userId }] },
      orderBy: { createdAt: 'desc' },
      take: limit,
    });
  }

  listOpenCalls(userId: string): Promise<CallRecord[]> {
    return this.prisma.callSession.findMany({
      where: { status: { in: OPEN_CALL_STATUSES }, OR: [{ callerId: userId }, { calleeId: userId }] },
    });
  }
}
