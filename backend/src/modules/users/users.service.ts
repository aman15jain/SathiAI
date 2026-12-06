import type { Role } from '@prisma/client';
import type { AuditLogger } from '../../common/audit/auditLog';
import { AppError } from '../../common/errors/AppError';
import {
  PROFILE_PHOTO_MAX_BYTES,
  type FullProfile,
  type NotificationPreferences,
  type ProfilePhoto,
  type ProfilePhotoType,
  type UpdateProfileInput,
  type UsersRepository,
} from './users.types';

/**
 * The image type the bytes actually are (by their signature), or null for anything else. The
 * request's Content-Type is not trusted on its own: a photo is stored as what its bytes say.
 */
export function detectPhotoType(data: Buffer): ProfilePhotoType | null {
  if (data.length >= 3 && data[0] === 0xff && data[1] === 0xd8 && data[2] === 0xff) return 'image/jpeg';
  if (data.length >= 8 && data.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))) return 'image/png';
  if (data.length >= 12 && data.toString('ascii', 0, 4) === 'RIFF' && data.toString('ascii', 8, 12) === 'WEBP') return 'image/webp';
  return null;
}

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

  /** The user's own photo. 404 when none has been uploaded. */
  async getPhoto(userId: string): Promise<ProfilePhoto> {
    const photo = await this.repo.getPhoto(userId);
    if (!photo) throw AppError.notFound('No profile photo yet');
    return photo;
  }

  /** Saves (or replaces) the user's own photo and returns the refreshed profile. */
  async setPhoto(userId: string, data: Buffer): Promise<FullProfile> {
    if (data.length === 0) throw AppError.badRequest('Please choose a photo to upload.');
    if (data.length > PROFILE_PHOTO_MAX_BYTES) throw new AppError(413, 'PAYLOAD_TOO_LARGE', 'That photo is too large. Please choose a smaller one.');
    const mimeType = detectPhotoType(data);
    if (!mimeType) throw new AppError(415, 'UNSUPPORTED_MEDIA_TYPE', 'Please choose a JPEG, PNG or WebP photo.');
    await this.me(userId);
    await this.repo.setPhoto(userId, { mimeType, data });
    // Never the image itself: only that the photo changed.
    await this.audit?.log({ actorId: userId, action: 'PROFILE_UPDATED', targetType: 'User', targetId: userId, metadata: { fields: ['photo'] } });
    return this.me(userId);
  }

  /** Removes the user's own photo (a no-op when there is none) and returns the refreshed profile. */
  async deletePhoto(userId: string): Promise<FullProfile> {
    await this.me(userId);
    const removed = await this.repo.deletePhoto(userId);
    if (removed) {
      await this.audit?.log({ actorId: userId, action: 'PROFILE_UPDATED', targetType: 'User', targetId: userId, metadata: { fields: ['photo'], removed: true } });
    }
    return this.me(userId);
  }
}
