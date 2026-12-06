import type { PrismaClient } from '@prisma/client';
import type { FullProfile, NotificationPreferences, ProfilePhoto, ProfilePhotoType, UpdateProfileInput, UsersRepository } from './users.types';

export class PrismaUsersRepository implements UsersRepository {
  constructor(private readonly prisma: PrismaClient) {}

  async getFullProfile(userId: string): Promise<FullProfile | null> {
    const user = await this.prisma.user.findUnique({
      where: { id: userId },
      // Only the photo's timestamp: the image bytes are never loaded with the profile.
      include: { elderProfile: true, caregiverProfile: true, professionalProfile: { select: { fullName: true, phone: true } }, photo: { select: { updatedAt: true } } },
    });
    if (!user) return null;
    return {
      id: user.id,
      email: user.email,
      role: user.role,
      preferredLanguage: user.preferredLanguage,
      fullName: user.elderProfile?.fullName ?? user.caregiverProfile?.fullName ?? user.professionalProfile?.fullName ?? null,
      phone: user.elderProfile?.phone ?? user.caregiverProfile?.phone ?? user.professionalProfile?.phone ?? null,
      notifyOnMissedDose: user.caregiverProfile?.notifyOnMissedDose,
      memberSince: user.createdAt.toISOString(),
      photoUpdatedAt: user.photo?.updatedAt.toISOString() ?? null,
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
      if (user.role === 'PROFESSIONAL') await tx.professionalProfile.updateMany({ where: { userId }, data: profileData });
    });
  }

  async getPhoto(userId: string): Promise<ProfilePhoto | null> {
    const photo = await this.prisma.userPhoto.findUnique({ where: { userId } });
    if (!photo) return null;
    return { mimeType: photo.mimeType, data: Buffer.from(photo.data), updatedAt: photo.updatedAt };
  }

  async photoVersions(userIds: string[]): Promise<Record<string, Date>> {
    if (userIds.length === 0) return {};
    const rows = await this.prisma.userPhoto.findMany({ where: { userId: { in: userIds } }, select: { userId: true, updatedAt: true } });
    return Object.fromEntries(rows.map((r) => [r.userId, r.updatedAt]));
  }

  async setPhoto(userId: string, photo: { mimeType: ProfilePhotoType; data: Buffer }): Promise<void> {
    // A plain ArrayBuffer-backed copy: what Prisma's Bytes type accepts.
    const data = new Uint8Array(photo.data);
    await this.prisma.userPhoto.upsert({
      where: { userId },
      create: { userId, mimeType: photo.mimeType, data },
      update: { mimeType: photo.mimeType, data },
    });
  }

  async deletePhoto(userId: string): Promise<boolean> {
    const { count } = await this.prisma.userPhoto.deleteMany({ where: { userId } });
    return count > 0;
  }
}
