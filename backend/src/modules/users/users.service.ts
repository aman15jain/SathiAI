import type { Role } from '@prisma/client';
import type { AuditLogger } from '../../common/audit/auditLog';
import { AppError } from '../../common/errors/AppError';
import type { FullProfile, NotificationPreferences, UpdateProfileInput, UsersRepository } from './users.types';

export class UsersService {
  constructor(
    private readonly repo: UsersRepository,
    private readonly audit?: AuditLogger,
  ) {}

  async me(userId: string): Promise<FullProfile> {
    const profile = await this.repo.getFullProfile(userId);
    if (!profile) throw AppError.notFound('User not found');
    return profile;
  }

  /** Caregiver-only: an elder has no notification preferences to set. */
  async updateNotificationPreferences(userId: string, role: Role, input: NotificationPreferences): Promise<NotificationPreferences> {
    if (role !== 'CAREGIVER') throw AppError.forbidden('Only caregiver accounts have notification preferences');
    return this.repo.updateNotificationPreferences(userId, input);
  }

  /** Edit Profile (both roles, own account only). Returns the refreshed profile. */
  async updateProfile(userId: string, input: UpdateProfileInput): Promise<FullProfile> {
    await this.me(userId);
    await this.repo.updateProfile(userId, input);
    // Field names only: never the name/phone values themselves.
    await this.audit?.log({ actorId: userId, action: 'PROFILE_UPDATED', targetType: 'User', targetId: userId, metadata: { fields: Object.keys(input) } });
    return this.me(userId);
  }
}
