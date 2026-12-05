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

export interface UsersRepository {
  getFullProfile(userId: string): Promise<FullProfile | null>;
  /** Defaults to `{ notifyOnMissedDose: true }` for a user with no caregiver profile — callers
   * that only care about this one flag (e.g. MissedDoseService) never need to special-case role. */
  getNotificationPreferences(userId: string): Promise<NotificationPreferences>;
  /** No-op for a user with no caregiver profile (an elder has nothing to update here). */
  updateNotificationPreferences(userId: string, input: NotificationPreferences): Promise<NotificationPreferences>;
  /** Updates the user row (language) and the role's profile row (name, phone) together. */
  updateProfile(userId: string, input: UpdateProfileInput): Promise<void>;
}
