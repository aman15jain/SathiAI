import { randomUUID } from 'node:crypto';
import {
  SlotTakenError,
  type BookingFilter,
  type BookingRecord,
  type BookingUpdate,
  type CareServiceType,
  type CreateBookingInput,
  type FindCaregiversRepository,
  type ProfessionalRecord,
  type RatingSummary,
  type ReviewRecord,
  type UpdateProfessionalInput,
  type WeeklySlot,
} from '../../src/modules/findCaregivers/findCaregivers.types';
import type { InMemoryAuthRepository } from './inMemoryAuth';

type StoredBooking = Omit<BookingRecord, 'professionalName' | 'elderName' | 'bookedByName' | 'reviewed'>;
type StoredReview = Omit<ReviewRecord, 'authorName'>;

/**
 * In-memory stand-in for PrismaFindCaregiversRepository. A PROFESSIONAL registered through the
 * fake auth repository gets an (unlisted, unverified) profile on first access, like the real
 * registration transaction creates one.
 */
export class InMemoryFindCaregiversRepository implements FindCaregiversRepository {
  readonly profiles = new Map<string, Omit<ProfessionalRecord, 'fullName'>>();
  readonly bookings = new Map<string, StoredBooking>();
  readonly reviews = new Map<string, StoredReview>();
  readonly favorites = new Map<string, string[]>();

  constructor(private readonly auth: InMemoryAuthRepository) {}

  private stored(userId: string): Omit<ProfessionalRecord, 'fullName'> | null {
    let p = this.profiles.get(userId);
    if (!p && this.auth.users.get(userId)?.role === 'PROFESSIONAL') {
      const now = new Date();
      p = {
        userId,
        phone: null,
        headline: null,
        about: null,
        primaryService: 'ELDER_CARE',
        serviceTypes: [],
        skills: [],
        city: null,
        hourlyRatePaise: null,
        yearsExperience: null,
        isListed: false,
        verifiedAt: null,
        services: [],
        availability: [],
        createdAt: now,
        updatedAt: now,
      };
      this.profiles.set(userId, p);
    }
    return p ?? null;
  }

  private full(p: Omit<ProfessionalRecord, 'fullName'>): ProfessionalRecord {
    return { ...p, fullName: this.auth.profiles.get(p.userId) ?? 'Professional', services: [...p.services], availability: [...p.availability] };
  }

  private allProfessionals(): ProfessionalRecord[] {
    for (const u of this.auth.users.values()) if (u.role === 'PROFESSIONAL') this.stored(u.id);
    return [...this.profiles.values()].map((p) => this.full(p));
  }

  async findProfessional(userId: string): Promise<ProfessionalRecord | null> {
    const p = this.stored(userId);
    return p ? this.full(p) : null;
  }

  async listPublished(serviceType?: CareServiceType): Promise<ProfessionalRecord[]> {
    return this.allProfessionals()
      .filter((p) => p.isListed && p.verifiedAt != null)
      .filter((p) => !serviceType || p.primaryService === serviceType || p.serviceTypes.includes(serviceType))
      .sort((a, b) => a.fullName.localeCompare(b.fullName));
  }

  async listUnverified(): Promise<ProfessionalRecord[]> {
    return this.allProfessionals().filter((p) => p.verifiedAt == null);
  }

  private save(userId: string, change: Partial<ProfessionalRecord>): ProfessionalRecord {
    const p = this.stored(userId)!;
    const { fullName, ...rest } = change;
    if (fullName !== undefined) this.auth.profiles.set(userId, fullName);
    const next = { ...p, ...rest, updatedAt: new Date() };
    this.profiles.set(userId, next);
    return this.full(next);
  }

  async updateProfessional(userId: string, input: UpdateProfessionalInput): Promise<ProfessionalRecord> {
    return this.save(userId, input);
  }

  async replaceServices(userId: string, services: { title: string; description: string | null }[]): Promise<ProfessionalRecord> {
    const existing = this.stored(userId)!.services;
    return this.save(userId, { services: services.map((s, i) => ({ id: existing[i]?.id ?? randomUUID(), ...s })) });
  }

  async replaceAvailability(userId: string, slots: WeeklySlot[]): Promise<ProfessionalRecord> {
    return this.save(userId, { availability: [...slots].sort((a, b) => a.weekday - b.weekday || a.startMinute - b.startMinute) });
  }

  async setVerified(userId: string, verifiedAt: Date | null): Promise<ProfessionalRecord> {
    return this.save(userId, { verifiedAt });
  }

  async ratingSummaries(professionalIds: string[]): Promise<Record<string, RatingSummary>> {
    const out: Record<string, RatingSummary> = {};
    for (const id of professionalIds) {
      const ratings = [...this.reviews.values()].filter((r) => r.professionalId === id).map((r) => r.rating);
      if (ratings.length) out[id] = { average: Math.round((ratings.reduce((a, b) => a + b, 0) / ratings.length) * 10) / 10, count: ratings.length };
    }
    return out;
  }

  async listReviews(professionalId: string, limit: number, before?: Date): Promise<ReviewRecord[]> {
    return [...this.reviews.values()]
      .filter((r) => r.professionalId === professionalId && (!before || r.createdAt < before))
      .sort((a, b) => b.createdAt.getTime() - a.createdAt.getTime())
      .slice(0, limit)
      .map((r) => ({ ...r, authorName: r.authorId ? (this.auth.profiles.get(r.authorId) ?? null) : null }));
  }

  async createReview(input: { bookingId: string; professionalId: string; authorId: string; rating: number; comment: string | null }): Promise<ReviewRecord> {
    const r: StoredReview = { id: randomUUID(), ...input, createdAt: new Date() };
    this.reviews.set(r.id, r);
    return { ...r, authorName: this.auth.profiles.get(input.authorId) ?? null };
  }

  async favoriteIds(userId: string): Promise<string[]> {
    return [...(this.favorites.get(userId) ?? [])];
  }

  async addFavorite(userId: string, professionalId: string): Promise<void> {
    const list = this.favorites.get(userId) ?? [];
    if (!list.includes(professionalId)) this.favorites.set(userId, [professionalId, ...list]);
  }

  async removeFavorite(userId: string, professionalId: string): Promise<void> {
    this.favorites.set(userId, (this.favorites.get(userId) ?? []).filter((id) => id !== professionalId));
  }

  private view(b: StoredBooking): BookingRecord {
    const name = (id: string | null) => (id ? (this.auth.profiles.get(id) ?? null) : null);
    return {
      ...b,
      professionalName: name(b.professionalId) ?? 'Caregiver',
      elderName: name(b.elderId),
      bookedByName: name(b.bookedById),
      reviewed: [...this.reviews.values()].some((r) => r.bookingId === b.id),
    };
  }

  /** Mirrors the partial unique index: one active booking per professional and start time. */
  private assertFree(professionalId: string, startAt: Date, exceptId?: string): void {
    const clash = [...this.bookings.values()].some(
      (b) => b.id !== exceptId && b.professionalId === professionalId && b.status !== 'CANCELLED' && b.startAt.getTime() === startAt.getTime(),
    );
    if (clash) throw new SlotTakenError();
  }

  async createBooking(input: CreateBookingInput): Promise<BookingRecord> {
    this.assertFree(input.professionalId, input.startAt);
    const now = new Date();
    const b: StoredBooking = {
      id: randomUUID(),
      ...input,
      paymentMethod: 'DIRECT',
      paymentStatus: 'UNPAID',
      paidAt: null,
      status: 'CONFIRMED',
      cancelledAt: null,
      cancelledById: null,
      cancelReason: null,
      completedAt: null,
      reminderSentAt: null,
      createdAt: now,
      updatedAt: now,
    };
    this.bookings.set(b.id, b);
    return this.view(b);
  }

  async findBooking(id: string): Promise<BookingRecord | null> {
    const b = this.bookings.get(id);
    return b ? this.view(b) : null;
  }

  async listBookings(filter: BookingFilter): Promise<BookingRecord[]> {
    return [...this.bookings.values()]
      .filter((b) => !filter.professionalId || b.professionalId === filter.professionalId)
      .filter((b) => !filter.elderIds || filter.elderIds.includes(b.elderId))
      .filter((b) => !filter.statuses || filter.statuses.includes(b.status))
      .filter((b) => !filter.from || b.startAt >= filter.from)
      .filter((b) => !filter.before || b.startAt < filter.before)
      .sort((a, b) => (filter.newestFirst ? -1 : 1) * (a.startAt.getTime() - b.startAt.getTime()))
      .slice(0, filter.limit ?? 100)
      .map((b) => this.view(b));
  }

  async takenStarts(professionalId: string, from: Date, to: Date): Promise<Date[]> {
    return [...this.bookings.values()].filter((b) => b.professionalId === professionalId && b.status !== 'CANCELLED' && b.startAt >= from && b.startAt < to).map((b) => b.startAt);
  }

  async updateBooking(id: string, update: BookingUpdate): Promise<BookingRecord> {
    const b = this.bookings.get(id)!;
    if (update.startAt) this.assertFree(b.professionalId, update.startAt, id);
    const next = { ...b, ...update, updatedAt: new Date() };
    this.bookings.set(id, next);
    return this.view(next);
  }

  async dueReminders(now: Date, until: Date): Promise<BookingRecord[]> {
    return [...this.bookings.values()]
      .filter((b) => b.status === 'CONFIRMED' && b.reminderSentAt == null && b.startAt > now && b.startAt <= until)
      .map((b) => this.view(b));
  }
}
