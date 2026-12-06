import type { Role } from '@prisma/client';

export interface FullProfile {
  id: string;
  email: string;
  role: Role;
  preferredLanguage: string;
  fullName: string | null;
  /** Optional contact number from Edit Profile (Phase 15). */
  phone: string | null;
  /** Only meaningful for a CAREGIVER; undefined for an ELDER/ADMIN. */
  notifyOnMissedDose?: boolean;
  /** When the account was created (ISO 8601) — the profile's "member since". */
  memberSince: string;
  /** When the profile photo was last changed (ISO 8601), or null when there is none. The app
   * fetches GET /api/users/me/photo only when this is set, and refetches when it changes. */
  photoUpdatedAt: string | null;
}

export interface NotificationPreferences {
  notifyOnMissedDose: boolean;
}

/** The app's supported UI/voice languages. Keep in sync with Flutter's AppLanguage. */
export const SUPPORTED_LANGUAGES = ['en', 'hi'] as const;
export type SupportedLanguage = (typeof SUPPORTED_LANGUAGES)[number];

/** Edit Profile. `phone: null` clears it; an omitted field is left unchanged. */
export interface UpdateProfileInput {
  fullName?: string;
  phone?: string | null;
  preferredLanguage?: SupportedLanguage;
}

/** Image types a profile photo may be. The bytes are checked too, not just the header. */
export const PROFILE_PHOTO_TYPES = ['image/jpeg', 'image/png', 'image/webp'] as const;
export type ProfilePhotoType = (typeof PROFILE_PHOTO_TYPES)[number];

/** Upload cap. The app resizes to ~720px before sending, which is far below this. */
export const PROFILE_PHOTO_MAX_BYTES = 2 * 1024 * 1024;

export interface ProfilePhoto {
  mimeType: string;
  data: Buffer;
  updatedAt: Date;
}

export interface UsersRepository {
  getFullProfile(userId: string): Promise<FullProfile | null>;
  /** Defaults to `{ notifyOnMissedDose: true }` for a user with no caregiver profile — callers
   * that only care about this one flag (e.g. MissedDoseService) never need to special-case role. */
  getNotificationPreferences(userId: string): Promise<NotificationPreferences>;
  /** No-op for a user with no caregiver profile (an elder has nothing to update here). */
  updateNotificationPreferences(userId: string, input: NotificationPreferences): Promise<NotificationPreferences>;
  /** Updates the user row (language) and the role's profile row (name, phone) together. */
  updateProfile(userId: string, input: UpdateProfileInput): Promise<void>;
  getPhoto(userId: string): Promise<ProfilePhoto | null>;
  /** When each of these users' photos last changed (users without a photo are left out). Never loads the images. */
  photoVersions(userIds: string[]): Promise<Record<string, Date>>;
  /** Creates or replaces the user's photo. */
  setPhoto(userId: string, photo: { mimeType: ProfilePhotoType; data: Buffer }): Promise<void>;
  /** Returns false when there was no photo to remove. */
  deletePhoto(userId: string): Promise<boolean>;
}
