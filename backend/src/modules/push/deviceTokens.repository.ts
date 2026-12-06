import type { PrismaClient } from '@prisma/client';
import type { DeviceTokenRepository } from './push.types';

export class PrismaDeviceTokenRepository implements DeviceTokenRepository {
  constructor(private readonly prisma: PrismaClient) {}

  async upsert(userId: string, token: string, platform: string): Promise<void> {
    await this.prisma.deviceToken.upsert({
      where: { token },
      create: { userId, token, platform },
      update: { userId, platform },
    });
  }

  async remove(userId: string, token: string): Promise<void> {
    await this.prisma.deviceToken.deleteMany({ where: { userId, token } });
  }

  async removeTokens(tokens: string[]): Promise<void> {
    await this.prisma.deviceToken.deleteMany({ where: { token: { in: tokens } } });
  }

  async listTokens(userId: string): Promise<string[]> {
    const rows = await this.prisma.deviceToken.findMany({ where: { userId }, select: { token: true } });
    return rows.map((r) => r.token);
  }
}
