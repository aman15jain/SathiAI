import type { PrismaClient } from '@prisma/client';
import type { FullProfile, NotificationPreferences, UpdateProfileInput, UsersRepository } from './users.types';

export class PrismaUsersRepository implements UsersRepository {
  constructor(private readonly prisma: PrismaClient) {}

  async getFullProfile(userId: string): Promise<FullProfile | null> {
    const user = await this.prisma.user.findUnique({
      where: { id: userId },
      include: { elderProfile: true, caregiverProfile: true },
    });
    if (!user) return null;
    return {
      id: user.id,
      email: user.email,
      role: user.role,
      preferredLanguage: user.preferredLanguage,
      fullName: user.elderProfile?.fullName ?? user.caregiverProfile?.fullName ?? null,
      phone: user.elderProfile?.phone ?? user.caregiverProfile?.phone ?? null,
      notifyOnMissedDose: user.caregiverProfile?.notifyOnMissedDose,
    };
  }

  async getNotificationPreferences(userId: string): Promise<NotificationPreferences> {
    const profile = await this.prisma.caregiverProfile.findUnique({ where: { userId }, select: { notifyOnMissedDose: true } });
    return { notifyOnMissedDose: profile?.notifyOnMissedDose ?? true };
  }

  async updateNotificationPreferences(userId: string, input: NotificationPreferences): Promise<NotificationPreferences> {
    const profile = await this.prisma.caregiverProfile.findUnique({ where: { userId }, select: { id: true } });
    if (!profile) return { notifyOnMissedDose: true };
    const updated = await this.prisma.caregiverProfile.update({
      where: { userId },
      data: { notifyOnMissedDose: input.notifyOnMissedDose },
      select: { notifyOnMissedDose: true },
    });
    return { notifyOnMissedDose: updated.notifyOnMissedDose };
  }

  async updateProfile(userId: string, input: UpdateProfileInput): Promise<void> {
    const profileData = {
      ...(input.fullName !== undefined ? { fullName: input.fullName } : {}),
      ...(input.phone !== undefined ? { phone: input.phone } : {}),
    };
    await this.prisma.$transaction(async (tx) => {
      const user = await tx.user.findUnique({ where: { id: userId }, select: { role: true } });
      if (!user) return;
      if (input.preferredLanguage !== undefined) {
        await tx.user.update({ where: { id: userId }, data: { preferredLanguage: input.preferredLanguage } });
      }
      if (Object.keys(profileData).length === 0) return;
      if (user.role === 'ELDER') await tx.elderProfile.updateMany({ where: { userId }, data: profileData });
      if (user.role === 'CAREGIVER') await tx.caregiverProfile.updateMany({ where: { userId }, data: profileData });
    });
  }
}
