import type { FullProfile, NotificationPreferences, ProfilePhoto, ProfilePhotoType, UpdateProfileInput, UsersRepository } from '../../src/modules/users/users.types';
import type { InMemoryAuthRepository } from './inMemoryAuth';

export class InMemoryUsersRepository implements UsersRepository {
  readonly notificationPreferences = new Map<string, NotificationPreferences>();
  readonly phones = new Map<string, string | null>();
  readonly photos = new Map<string, ProfilePhoto>();

  constructor(private readonly auth: InMemoryAuthRepository) {}

  async getFullProfile(userId: string): Promise<FullProfile | null> {
    const user = this.auth.users.get(userId);
    if (!user) return null;
    return {
      id: user.id,
      email: user.email,
      role: user.role,
      preferredLanguage: user.preferredLanguage,
      fullName: this.auth.profiles.get(userId) ?? null,
      phone: this.phones.get(userId) ?? null,
      notifyOnMissedDose: user.role === 'CAREGIVER' ? this.getPreferencesSync(userId).notifyOnMissedDose : undefined,
      memberSince: user.createdAt.toISOString(),
      photoUpdatedAt: this.photos.get(userId)?.updatedAt.toISOString() ?? null,
    };
  }

  async getNotificationPreferences(userId: string): Promise<NotificationPreferences> {
    return this.getPreferencesSync(userId);
  }

  async updateNotificationPreferences(userId: string, input: NotificationPreferences): Promise<NotificationPreferences> {
    this.notificationPreferences.set(userId, input);
    return input;
  }

  async updateProfile(userId: string, input: UpdateProfileInput): Promise<void> {
    const user = this.auth.users.get(userId);
    if (!user) return;
    if (input.preferredLanguage !== undefined) user.preferredLanguage = input.preferredLanguage;
    if (input.fullName !== undefined) this.auth.profiles.set(userId, input.fullName);
    if (input.phone !== undefined) this.phones.set(userId, input.phone);
  }

  async getPhoto(userId: string): Promise<ProfilePhoto | null> {
    return this.photos.get(userId) ?? null;
  }

  async photoVersions(userIds: string[]): Promise<Record<string, Date>> {
    const out: Record<string, Date> = {};
    for (const id of userIds) {
      const p = this.photos.get(id);
      if (p) out[id] = p.updatedAt;
    }
    return out;
  }

  async setPhoto(userId: string, photo: { mimeType: ProfilePhotoType; data: Buffer }): Promise<void> {
    this.photos.set(userId, { mimeType: photo.mimeType, data: Buffer.from(photo.data), updatedAt: new Date() });
  }

  async deletePhoto(userId: string): Promise<boolean> {
    return this.photos.delete(userId);
  }

  private getPreferencesSync(userId: string): NotificationPreferences {
    return this.notificationPreferences.get(userId) ?? { notifyOnMissedDose: true };
  }
}
