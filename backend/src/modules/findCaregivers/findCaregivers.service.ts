import type { FamilyAccessCheck } from '../../common/access/elderScope';
import type { AuditLogger } from '../../common/audit/auditLog';
import { AppError } from '../../common/errors/AppError';
import type { AppRole } from '../../common/middleware/authenticate';
import { addDays, appTimeZone, parseDayKey } from '../../common/utils/dateRange';
import type { FamilyRepository } from '../family/family.types';
import type { CreateNotificationInput } from '../notifications/notifications.types';
import type { ProfilePhoto, UsersRepository } from '../users/users.types';
import { BOOKING_HORIZON_DAYS, SLOT_MINUTES, buildDaySlots, slotProblem, slotStart, type DaySlots } from './slots';
import {
  SlotTakenError,
  type BookingRecord,
  type CareServiceType,
  type FindCaregiversRepository,
  type ProfessionalRecord,
  type RatingSummary,
  type ReviewRecord,
  type UpdateProfessionalInput,
  type WeeklySlot,
} from './findCaregivers.types';

export interface Viewer {
  userId: string;
  role: AppRole;
}

export interface FindCaregiversDeps {
  repo: FindCaregiversRepository;
  family: Pick<FamilyRepository, 'listForUser' | 'isAcceptedLink'>;
  access: FamilyAccessCheck;
  photos: Pick<UsersRepository, 'getPhoto' | 'photoVersions'>;
  notifications: { notify(input: CreateNotificationInput): Promise<unknown> };
  audit: AuditLogger;
  now?: () => Date;
}

const SERVICE_LABELS: Record<CareServiceType, string> = {
  NURSING: 'Nursing',
  ELDER_CARE: 'Elder Care',
  PHYSIOTHERAPY: 'Physiotherapy',
  COMPANION: 'Companion Care',
  OTHER: 'Other care',
};

/** e.g. "Tue, 7 Oct, 9:00 am" in the app's timezone, for notification text. */
function when(date: Date): string {
  return new Intl.DateTimeFormat('en-IN', { timeZone: appTimeZone(), weekday: 'short', day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' }).format(date);
}

const families: AppRole[] = ['ELDER', 'CAREGIVER'];

/** What every signed-in family member sees on a caregiver card. */
export interface ProfessionalSummary {
  id: string;
  fullName: string;
  headline: string | null;
  primaryService: CareServiceType;
  serviceTypes: CareServiceType[];
  skills: string[];
  city: string | null;
  hourlyRatePaise: number | null;
  yearsExperience: number | null;
  verified: boolean;
  rating: RatingSummary;
  isFavorite: boolean;
  photoUpdatedAt: string | null;
  /** Has a rate and at least one weekly slot. */
  bookable: boolean;
}

export interface ProfessionalDetail extends ProfessionalSummary {
  about: string | null;
  phone: string | null;
  services: { id: string; title: string; description: string | null }[];
  availability: WeeklySlot[];
  reviews: ReviewView[];
}

export interface ReviewView {
  id: string;
  rating: number;
  comment: string | null;
  authorName: string;
  createdAt: Date;
}

export interface BookingView extends Omit<BookingRecord, 'reminderSentAt'> {
  professional: { id: string; headline: string | null; phone: string | null; city: string | null; verified: boolean; yearsExperience: number | null; rating: RatingSummary; photoUpdatedAt: string | null };
  /** What the viewer may do with it (the API enforces the same rules). */
  can: { cancel: boolean; reschedule: boolean; edit: boolean; complete: boolean; markPaid: boolean; review: boolean };
}

/** Own listing for the professional, with what's still missing before families can see it. */
export interface OwnProfessionalProfile extends ProfessionalDetail {
  isListed: boolean;
  verifiedAt: Date | null;
  /** Shown to families only when listed AND verified. */
  visibleToFamilies: boolean;
  missing: string[];
}

function bookable(p: ProfessionalRecord): boolean {
  return p.hourlyRatePaise != null && p.hourlyRatePaise > 0 && p.availability.length > 0;
}

function published(p: ProfessionalRecord | null): p is ProfessionalRecord {
  return p != null && p.isListed && p.verifiedAt != null;
}

function missingForListing(p: ProfessionalRecord): string[] {
  const missing: string[] = [];
  if (!p.headline) missing.push('headline');
  if (p.hourlyRatePaise == null || p.hourlyRatePaise <= 0) missing.push('hourlyRate');
  if (p.availability.length === 0) missing.push('availability');
  if (p.serviceTypes.length === 0) missing.push('serviceTypes');
  if (!p.city) missing.push('city');
  return missing;
}

function reviewView(r: ReviewRecord): ReviewView {
  return { id: r.id, rating: r.rating, comment: r.comment, authorName: r.authorName ?? 'SathiAI user', createdAt: r.createdAt };
}

/**
 * Find Caregivers: verified professionals list their own services and weekly slots; elders and
 * linked family caregivers search, save and book them. SathiAI never moves money: the family pays
 * the professional directly and the professional marks the booking paid. Only the booking's own
 * elder, a caregiver with an ACCEPTED link to that elder, and the booked professional can see a
 * booking (anyone else gets 404, so ids can't be probed).
 */
export class FindCaregiversService {
  constructor(private readonly deps: FindCaregiversDeps) {}

  private now(): Date {
    return this.deps.now?.() ?? new Date();
  }

  // --- Browsing (elders and family caregivers) --------------------------------------------

  private async summaries(viewer: Viewer, list: ProfessionalRecord[]): Promise<ProfessionalSummary[]> {
    const ids = list.map((p) => p.userId);
    const [ratings, photos, favorites] = await Promise.all([
      this.deps.repo.ratingSummaries(ids),
      this.deps.photos.photoVersions(ids),
      families.includes(viewer.role) ? this.deps.repo.favoriteIds(viewer.userId) : Promise.resolve([] as string[]),
    ]);
    const fav = new Set(favorites);
    return list.map((p) => ({
      id: p.userId,
      fullName: p.fullName,
      headline: p.headline,
      primaryService: p.primaryService,
      serviceTypes: p.serviceTypes,
      skills: p.skills,
      city: p.city,
      hourlyRatePaise: p.hourlyRatePaise,
      yearsExperience: p.yearsExperience,
      verified: p.verifiedAt != null,
      rating: ratings[p.userId] ?? { average: null, count: 0 },
      isFavorite: fav.has(p.userId),
      photoUpdatedAt: photos[p.userId]?.toISOString() ?? null,
      bookable: bookable(p),
    }));
  }

  /** Published (listed + verified) professionals matching a free-text query and service filter. */
  async search(viewer: Viewer, query: { q?: string; service?: CareServiceType; favoritesOnly?: boolean; limit?: number }): Promise<ProfessionalSummary[]> {
    let list = await this.deps.repo.listPublished(query.service);
    const terms = (query.q ?? '').toLowerCase().split(/\s+/).filter(Boolean);
    if (terms.length) {
      list = list.filter((p) => {
        const haystack = [p.fullName, p.headline, p.city, p.about, ...p.skills, ...p.services.map((s) => s.title), SERVICE_LABELS[p.primaryService], ...p.serviceTypes.map((t) => SERVICE_LABELS[t])]
          .filter(Boolean)
          .join(' ')
          .toLowerCase();
        return terms.every((t) => haystack.includes(t));
      });
    }
    let out = await this.summaries(viewer, list);
    if (query.favoritesOnly) out = out.filter((p) => p.isFavorite);
    // Best rated first (more reviews break ties); unrated last, then by name.
    out.sort((a, b) => (b.rating.average ?? -1) - (a.rating.average ?? -1) || b.rating.count - a.rating.count || a.fullName.localeCompare(b.fullName));
    return out.slice(0, query.limit ?? 50);
  }

  /** A professional families may see: published, or the professional themself, or an admin. */
  private async visible(viewer: Viewer, id: string): Promise<ProfessionalRecord> {
    const p = await this.deps.repo.findProfessional(id);
    if (published(p) || (p && (viewer.userId === id || viewer.role === 'ADMIN'))) return p!;
    throw AppError.notFound('Caregiver not found');
  }

  private async detailOf(viewer: Viewer, p: ProfessionalRecord): Promise<ProfessionalDetail> {
    const [summary] = await this.summaries(viewer, [p]);
    const reviews = await this.deps.repo.listReviews(p.userId, 3);
    return {
      ...summary!,
      about: p.about,
      phone: p.phone,
      services: p.services,
      availability: p.availability,
      reviews: reviews.map(reviewView),
    };
  }

  async detail(viewer: Viewer, id: string): Promise<ProfessionalDetail> {
    return this.detailOf(viewer, await this.visible(viewer, id));
  }

  async reviews(viewer: Viewer, id: string, limit = 20, before?: Date): Promise<ReviewView[]> {
    await this.visible(viewer, id);
    return (await this.deps.repo.listReviews(id, limit, before)).map(reviewView);
  }

  /** Open slots for `days` days from `fromDate` (default today), with taken ones marked unavailable. */
  async slots(viewer: Viewer, id: string, fromDate?: string, days = 7): Promise<DaySlots[]> {
    const p = await this.visible(viewer, id);
    const now = this.now();
    const from = fromDate ? parseDayKey(fromDate) : addDays(now, 0);
    const taken = await this.deps.repo.takenStarts(id, from, addDays(from, days));
    return buildDaySlots(p.availability, taken, now, days, fromDate);
  }

  async photo(viewer: Viewer, id: string): Promise<ProfilePhoto> {
    await this.visible(viewer, id);
    const photo = await this.deps.photos.getPhoto(id);
    if (!photo) throw AppError.notFound('No photo');
    return photo;
  }

  async setFavorite(viewer: Viewer, id: string, favorite: boolean): Promise<void> {
    if (favorite) {
      const p = await this.deps.repo.findProfessional(id);
      if (!published(p)) throw AppError.notFound('Caregiver not found');
      await this.deps.repo.addFavorite(viewer.userId, id);
    } else {
      await this.deps.repo.removeFavorite(viewer.userId, id);
    }
  }

  // --- The professional's own listing ---------------------------------------------------

  private async own(userId: string): Promise<ProfessionalRecord> {
    const p = await this.deps.repo.findProfessional(userId);
    if (!p) throw AppError.notFound('Professional profile not found');
    return p;
  }

  private async ownView(viewer: Viewer, p: ProfessionalRecord): Promise<OwnProfessionalProfile> {
    return { ...(await this.detailOf(viewer, p)), isListed: p.isListed, verifiedAt: p.verifiedAt, visibleToFamilies: published(p), missing: missingForListing(p) };
  }

  async myProfile(viewer: Viewer): Promise<OwnProfessionalProfile> {
    return this.ownView(viewer, await this.own(viewer.userId));
  }

  async updateMyProfile(viewer: Viewer, input: UpdateProfessionalInput): Promise<OwnProfessionalProfile> {
    const current = await this.own(viewer.userId);
    if (input.isListed === true) {
      // Publishing needs everything a family needs to decide and book.
      const missing = missingForListing({ ...current, ...input } as ProfessionalRecord);
      if (missing.length) throw AppError.badRequest(`Add these before publishing your profile: ${missing.join(', ')}`, { missing });
    }
    const updated = await this.deps.repo.updateProfessional(viewer.userId, input);
    await this.deps.audit.log({ actorId: viewer.userId, action: 'PROFESSIONAL_PROFILE_UPDATED', targetType: 'ProfessionalProfile', targetId: viewer.userId, metadata: { fields: Object.keys(input) } });
    return this.ownView(viewer, updated);
  }

  async setMyServices(viewer: Viewer, services: { title: string; description: string | null }[]): Promise<OwnProfessionalProfile> {
    await this.own(viewer.userId);
    const updated = await this.deps.repo.replaceServices(viewer.userId, services);
    await this.deps.audit.log({ actorId: viewer.userId, action: 'PROFESSIONAL_PROFILE_UPDATED', targetType: 'ProfessionalProfile', targetId: viewer.userId, metadata: { fields: ['services'] } });
    return this.ownView(viewer, updated);
  }

  async setMyAvailability(viewer: Viewer, slots: WeeklySlot[]): Promise<OwnProfessionalProfile> {
    const current = await this.own(viewer.userId);
    if (slots.length === 0 && current.isListed) throw AppError.badRequest('Keep at least one time slot while your profile is published, or unpublish it first');
    const unique = [...new Map(slots.map((s) => [`${s.weekday}:${s.startMinute}`, s])).values()];
    const updated = await this.deps.repo.replaceAvailability(viewer.userId, unique);
    await this.deps.audit.log({ actorId: viewer.userId, action: 'PROFESSIONAL_PROFILE_UPDATED', targetType: 'ProfessionalProfile', targetId: viewer.userId, metadata: { fields: ['availability'], slots: unique.length } });
    return this.ownView(viewer, updated);
  }

  // --- Admin verification ---------------------------------------------------------------

  async verificationQueue(viewer: Viewer): Promise<OwnProfessionalProfile[]> {
    const list = await this.deps.repo.listUnverified();
    return Promise.all(list.map((p) => this.ownView(viewer, p)));
  }

  async setVerification(viewer: Viewer, id: string, verified: boolean): Promise<OwnProfessionalProfile> {
    await this.own(id);
    const updated = await this.deps.repo.setVerified(id, verified ? this.now() : null, verified ? viewer.userId : null);
    await this.deps.audit.log({ actorId: viewer.userId, action: 'PROFESSIONAL_VERIFICATION_CHANGED', targetType: 'ProfessionalProfile', targetId: id, metadata: { verified } });
    if (verified) {
      await this.deps.notifications.notify({
        recipientId: id,
        type: 'CARE_BOOKING',
        title: 'Your profile is verified',
        body: updated.isListed ? 'Families can now find and book you.' : 'Publish your profile so families can find and book you.',
      });
    }
    return this.ownView(viewer, updated);
  }

  // --- Bookings -------------------------------------------------------------------------

  /** Which side of a booking the viewer is on; anyone else gets 404. */
  private async side(viewer: Viewer, b: BookingRecord): Promise<'professional' | 'family'> {
    if (viewer.role === 'PROFESSIONAL' && b.professionalId === viewer.userId) return 'professional';
    if (viewer.role === 'ELDER' && b.elderId === viewer.userId) return 'family';
    if (viewer.role === 'CAREGIVER' && (await this.deps.family.isAcceptedLink(b.elderId, viewer.userId))) return 'family';
    throw AppError.notFound('Booking not found');
  }

  private async load(viewer: Viewer, id: string): Promise<{ booking: BookingRecord; side: 'professional' | 'family' }> {
    const booking = await this.deps.repo.findBooking(id);
    if (!booking) throw AppError.notFound('Booking not found');
    return { booking, side: await this.side(viewer, booking) };
  }

  private async views(viewer: Viewer, bookings: BookingRecord[], sideOf: (b: BookingRecord) => 'professional' | 'family'): Promise<BookingView[]> {
    const ids = [...new Set(bookings.map((b) => b.professionalId))];
    const [ratings, photos, profiles] = await Promise.all([
      this.deps.repo.ratingSummaries(ids),
      this.deps.photos.photoVersions(ids),
      Promise.all(ids.map((id) => this.deps.repo.findProfessional(id))),
    ]);
    const byId = new Map(profiles.filter((p): p is ProfessionalRecord => p != null).map((p) => [p.userId, p]));
    const now = this.now().getTime();
    return bookings.map((b) => {
      const p = byId.get(b.professionalId);
      const side = sideOf(b);
      const upcoming = b.status === 'CONFIRMED' && b.startAt.getTime() > now;
      const { reminderSentAt: _r, ...rest } = b;
      return {
        ...rest,
        professional: {
          id: b.professionalId,
          headline: p?.headline ?? null,
          phone: p?.phone ?? null,
          city: p?.city ?? null,
          verified: p?.verifiedAt != null,
          yearsExperience: p?.yearsExperience ?? null,
          rating: ratings[b.professionalId] ?? { average: null, count: 0 },
          photoUpdatedAt: photos[b.professionalId]?.toISOString() ?? null,
        },
        can: {
          cancel: upcoming,
          reschedule: side === 'family' && upcoming,
          edit: side === 'family' && upcoming,
          complete: side === 'professional' && b.status === 'CONFIRMED' && b.startAt.getTime() <= now,
          markPaid: side === 'professional' && b.status !== 'CANCELLED' && b.paymentStatus === 'UNPAID',
          review: side === 'family' && b.status === 'COMPLETED' && !b.reviewed,
        },
      };
    });
  }

  private async view(viewer: Viewer, booking: BookingRecord, side: 'professional' | 'family'): Promise<BookingView> {
    return (await this.views(viewer, [booking], () => side))[0]!;
  }

  /** The elder a family member books for: an elder books for themself, a caregiver for a linked elder. */
  private async elderFor(viewer: Viewer, elderId: string | undefined): Promise<string> {
    if (viewer.role === 'ELDER') {
      if (elderId && elderId !== viewer.userId) throw AppError.forbidden('You can only book for yourself');
      return viewer.userId;
    }
    if (viewer.role === 'CAREGIVER') {
      if (!elderId) throw AppError.badRequest('Choose which loved one this booking is for');
      await this.deps.access.assertCaregiverCanAccessElder(viewer.userId, elderId);
      return elderId;
    }
    throw AppError.forbidden();
  }

  private assertSlot(p: ProfessionalRecord, date: string, startMinute: number): Date {
    const problem = slotProblem(p.availability, date, startMinute, this.now());
    if (problem) throw AppError.badRequest(problem);
    return slotStart(date, startMinute);
  }

  async createBooking(
    viewer: Viewer,
    input: { professionalId: string; elderId?: string; serviceId?: string | null; date: string; startMinute: number; address: string; notes?: string | null },
  ): Promise<BookingView> {
    const elderId = await this.elderFor(viewer, input.elderId);
    const p = await this.deps.repo.findProfessional(input.professionalId);
    if (!published(p)) throw AppError.notFound('Caregiver not found');
    if (!bookable(p)) throw AppError.badRequest('This caregiver is not taking bookings yet');
    let service = p.services.find((s) => s.id === input.serviceId) ?? null;
    if (input.serviceId && !service) throw AppError.badRequest('Choose one of the services this caregiver offers');
    if (!service && p.services.length > 0) {
      if (p.services.length > 1) throw AppError.badRequest('Choose which service you need');
      service = p.services[0]!;
    }
    const startAt = this.assertSlot(p, input.date, input.startMinute);
    const rate = p.hourlyRatePaise!;
    let booking: BookingRecord;
    try {
      booking = await this.deps.repo.createBooking({
        professionalId: p.userId,
        elderId,
        bookedById: viewer.userId,
        serviceId: service?.id ?? null,
        serviceTitle: service?.title ?? p.headline ?? SERVICE_LABELS[p.primaryService],
        serviceDescription: service?.description ?? null,
        startAt,
        endAt: new Date(startAt.getTime() + SLOT_MINUTES * 60_000),
        address: input.address,
        notes: input.notes ?? null,
        hourlyRatePaise: rate,
        totalPaise: Math.round((rate * SLOT_MINUTES) / 60),
      });
    } catch (e) {
      if (e instanceof SlotTakenError) throw AppError.conflict('That time was just booked by someone else. Please choose another slot.');
      throw e;
    }
    await this.deps.audit.log({ actorId: viewer.userId, action: 'CARE_BOOKING_CREATED', targetType: 'CareBooking', targetId: booking.id, metadata: { professionalId: p.userId, elderId } });
    await this.deps.notifications.notify({
      recipientId: p.userId,
      type: 'CARE_BOOKING',
      title: 'New booking',
      body: `${booking.elderName ?? 'A family'} booked ${booking.serviceTitle} for ${when(startAt)}.`,
      data: { bookingId: booking.id },
    });
    if (viewer.userId !== elderId) {
      await this.deps.notifications.notify({
        recipientId: elderId,
        type: 'CARE_BOOKING',
        title: 'A care visit was booked for you',
        body: `${booking.bookedByName ?? 'Your family'} booked ${booking.professionalName} for ${when(startAt)}.`,
        data: { bookingId: booking.id },
      });
    }
    return this.view(viewer, booking, 'family');
  }

  async listBookings(viewer: Viewer, query: { elderId?: string; scope?: 'upcoming' | 'past' | 'all' }): Promise<BookingView[]> {
    const now = this.now();
    const scope = query.scope ?? 'all';
    const timeFilter =
      scope === 'upcoming'
        ? { from: new Date(now.getTime() - SLOT_MINUTES * 60_000), statuses: ['CONFIRMED' as const] }
        : scope === 'past'
          ? { before: now, newestFirst: true }
          : { newestFirst: true };
    let side: 'professional' | 'family' = 'family';
    let elderIds: string[] | undefined;
    let professionalId: string | undefined;
    if (viewer.role === 'PROFESSIONAL') {
      side = 'professional';
      professionalId = viewer.userId;
    } else if (viewer.role === 'ELDER') {
      if (query.elderId && query.elderId !== viewer.userId) throw AppError.forbidden('You can only see your own bookings');
      elderIds = [viewer.userId];
    } else if (viewer.role === 'CAREGIVER') {
      if (query.elderId) {
        await this.deps.access.assertCaregiverCanAccessElder(viewer.userId, query.elderId);
        elderIds = [query.elderId];
      } else {
        const links = await this.deps.family.listForUser(viewer.userId);
        elderIds = links.filter((l) => l.status === 'ACCEPTED' && l.caregiverId === viewer.userId).map((l) => l.elderId);
        if (elderIds.length === 0) return [];
      }
    } else {
      throw AppError.forbidden();
    }
    const bookings = await this.deps.repo.listBookings({ professionalId, elderIds, ...timeFilter, limit: 100 });
    return this.views(viewer, bookings, () => side);
  }

  async getBooking(viewer: Viewer, id: string): Promise<BookingView> {
    const { booking, side } = await this.load(viewer, id);
    return this.view(viewer, booking, side);
  }

  /** The address of the elder's most recent booking, to prefill the next one. */
  async lastAddress(viewer: Viewer, elderId?: string): Promise<string | null> {
    const id = await this.elderFor(viewer, elderId);
    const [latest] = await this.deps.repo.listBookings({ elderIds: [id], newestFirst: true, limit: 1 });
    return latest?.address ?? null;
  }

  private assertUpcoming(b: BookingRecord, what: string): void {
    if (b.status !== 'CONFIRMED') throw AppError.conflict(`Only a confirmed booking can be ${what}`);
    if (b.startAt.getTime() <= this.now().getTime()) throw AppError.conflict(`This visit has already started, so it can't be ${what}`);
  }

  async updateBooking(viewer: Viewer, id: string, input: { address?: string; notes?: string | null }): Promise<BookingView> {
    const { booking, side } = await this.load(viewer, id);
    if (side !== 'family') throw AppError.forbidden('Only the family can change the visit details');
    this.assertUpcoming(booking, 'changed');
    const updated = await this.deps.repo.updateBooking(id, input);
    await this.deps.audit.log({ actorId: viewer.userId, action: 'CARE_BOOKING_UPDATED', targetType: 'CareBooking', targetId: id, metadata: { fields: Object.keys(input) } });
    if (input.address !== undefined && input.address !== booking.address) {
      await this.deps.notifications.notify({
        recipientId: booking.professionalId,
        type: 'CARE_BOOKING',
        title: 'Visit address changed',
        body: `The address for ${when(booking.startAt)} is now: ${input.address}`,
        data: { bookingId: id },
      });
    }
    return this.view(viewer, updated, side);
  }

  async reschedule(viewer: Viewer, id: string, input: { date: string; startMinute: number }): Promise<BookingView> {
    const { booking, side } = await this.load(viewer, id);
    if (side !== 'family') throw AppError.forbidden('Only the family can reschedule a visit');
    this.assertUpcoming(booking, 'rescheduled');
    const p = await this.own(booking.professionalId);
    const startAt = this.assertSlot(p, input.date, input.startMinute);
    if (startAt.getTime() === booking.startAt.getTime()) return this.view(viewer, booking, side);
    let updated: BookingRecord;
    try {
      updated = await this.deps.repo.updateBooking(id, { startAt, endAt: new Date(startAt.getTime() + SLOT_MINUTES * 60_000), reminderSentAt: null });
    } catch (e) {
      if (e instanceof SlotTakenError) throw AppError.conflict('That time was just booked by someone else. Please choose another slot.');
      throw e;
    }
    await this.deps.audit.log({ actorId: viewer.userId, action: 'CARE_BOOKING_RESCHEDULED', targetType: 'CareBooking', targetId: id, metadata: { from: booking.startAt.toISOString(), to: startAt.toISOString() } });
    await this.deps.notifications.notify({
      recipientId: booking.professionalId,
      type: 'CARE_BOOKING',
      title: 'Booking rescheduled',
      body: `${booking.elderName ?? 'A family'} moved their visit from ${when(booking.startAt)} to ${when(startAt)}.`,
      data: { bookingId: id },
    });
    return this.view(viewer, updated, side);
  }

  async cancel(viewer: Viewer, id: string, reason?: string | null): Promise<BookingView> {
    const { booking, side } = await this.load(viewer, id);
    this.assertUpcoming(booking, 'cancelled');
    const updated = await this.deps.repo.updateBooking(id, { status: 'CANCELLED', cancelledAt: this.now(), cancelledById: viewer.userId, cancelReason: reason ?? null });
    await this.deps.audit.log({ actorId: viewer.userId, action: 'CARE_BOOKING_CANCELLED', targetType: 'CareBooking', targetId: id, metadata: { by: side } });
    const recipients = side === 'family' ? [booking.professionalId] : [...new Set([booking.elderId, booking.bookedById].filter((x): x is string => x != null))];
    for (const recipientId of recipients) {
      await this.deps.notifications.notify({
        recipientId,
        type: 'CARE_BOOKING',
        title: 'Booking cancelled',
        body:
          side === 'family'
            ? `${booking.elderName ?? 'The family'} cancelled the visit on ${when(booking.startAt)}.`
            : `${booking.professionalName} cancelled the visit on ${when(booking.startAt)}.${reason ? ` Reason: ${reason}` : ''}`,
        data: { bookingId: id },
      });
    }
    return this.view(viewer, updated, side);
  }

  async complete(viewer: Viewer, id: string): Promise<BookingView> {
    const { booking, side } = await this.load(viewer, id);
    if (side !== 'professional') throw AppError.forbidden('Only the caregiver can mark a visit complete');
    if (booking.status !== 'CONFIRMED') throw AppError.conflict('Only a confirmed booking can be completed');
    if (booking.startAt.getTime() > this.now().getTime()) throw AppError.conflict("This visit hasn't started yet");
    const updated = await this.deps.repo.updateBooking(id, { status: 'COMPLETED', completedAt: this.now() });
    await this.deps.audit.log({ actorId: viewer.userId, action: 'CARE_BOOKING_COMPLETED', targetType: 'CareBooking', targetId: id });
    for (const recipientId of new Set([booking.elderId, booking.bookedById].filter((x): x is string => x != null))) {
      await this.deps.notifications.notify({
        recipientId,
        type: 'CARE_BOOKING',
        title: 'Visit completed',
        body: `${booking.professionalName} marked the visit on ${when(booking.startAt)} as done. You can now leave a review.`,
        data: { bookingId: id },
      });
    }
    return this.view(viewer, updated, side);
  }

  async markPaid(viewer: Viewer, id: string): Promise<BookingView> {
    const { booking, side } = await this.load(viewer, id);
    if (side !== 'professional') throw AppError.forbidden('Only the caregiver who was paid can confirm the payment');
    if (booking.status === 'CANCELLED') throw AppError.conflict('A cancelled booking has nothing to pay');
    if (booking.paymentStatus === 'PAID') return this.view(viewer, booking, side);
    const updated = await this.deps.repo.updateBooking(id, { paymentStatus: 'PAID', paidAt: this.now() });
    await this.deps.audit.log({ actorId: viewer.userId, action: 'CARE_BOOKING_PAID', targetType: 'CareBooking', targetId: id });
    return this.view(viewer, updated, side);
  }

  async review(viewer: Viewer, id: string, input: { rating: number; comment?: string | null }): Promise<ReviewView> {
    const { booking, side } = await this.load(viewer, id);
    if (side !== 'family') throw AppError.forbidden('Only the family that booked the visit can review it');
    if (booking.status !== 'COMPLETED') throw AppError.conflict('You can review a visit once the caregiver marks it complete');
    if (booking.reviewed) throw AppError.conflict('This visit has already been reviewed');
    const review = await this.deps.repo.createReview({ bookingId: id, professionalId: booking.professionalId, authorId: viewer.userId, rating: input.rating, comment: input.comment ?? null });
    await this.deps.audit.log({ actorId: viewer.userId, action: 'CARE_REVIEW_ADDED', targetType: 'CareReview', targetId: review.id, metadata: { bookingId: id, rating: input.rating } });
    return reviewView(review);
  }
}

export { BOOKING_HORIZON_DAYS };
