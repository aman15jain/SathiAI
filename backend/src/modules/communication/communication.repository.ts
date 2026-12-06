import type { PrismaClient } from '@prisma/client';
import type { CallRecord, CommunicationRepository, MessageRecord } from './communication.types';
import { OPEN_CALL_STATUSES } from './communication.types';

export class PrismaCommunicationRepository implements CommunicationRepository {
  constructor(private readonly prisma: PrismaClient) {}

  createMessage(input: { senderId: string; recipientId: string; body: string; deliveredAt?: Date | null }): Promise<MessageRecord> {
    return this.prisma.directMessage.create({ data: input });
  }

  listMessages(a: string, b: string, options: { before?: Date; limit: number }): Promise<MessageRecord[]> {
    return this.prisma.directMessage.findMany({
      where: {
        OR: [
          { senderId: a, recipientId: b },
          { senderId: b, recipientId: a },
        ],
        ...(options.before ? { createdAt: { lt: options.before } } : {}),
      },
      orderBy: { createdAt: 'desc' },
      take: options.limit,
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
