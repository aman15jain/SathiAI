import { Prisma, type PrismaClient } from '@prisma/client';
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
} from './findCaregivers.types';

const profileInclude = {
  services: { orderBy: [{ sortOrder: 'asc' }, { title: 'asc' }] },
  availability: { orderBy: [{ weekday: 'asc' }, { startMinute: 'asc' }] },
} satisfies Prisma.ProfessionalProfileInclude;
type ProfileRow = Prisma.ProfessionalProfileGetPayload<{ include: typeof profileInclude }>;

function toProfessional(row: ProfileRow): ProfessionalRecord {
  return {
    userId: row.userId,
    fullName: row.fullName,
    phone: row.phone,
    headline: row.headline,
    about: row.about,
    primaryService: row.primaryService,
    serviceTypes: row.serviceTypes,
    skills: row.skills,
    city: row.city,
    hourlyRatePaise: row.hourlyRatePaise,
    yearsExperience: row.yearsExperience,
    isListed: row.isListed,
    verifiedAt: row.verifiedAt,
    services: row.services.map((s) => ({ id: s.id, title: s.title, description: s.description })),
    availability: row.availability.map((a) => ({ weekday: a.weekday, startMinute: a.startMinute })),
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
  };
}

const nameSelect = {
  elderProfile: { select: { fullName: true } },
  caregiverProfile: { select: { fullName: true } },
  professionalProfile: { select: { fullName: true } },
} satisfies Prisma.UserSelect;
type NameRow = Prisma.UserGetPayload<{ select: typeof nameSelect }> | null;
const nameOf = (u: NameRow) => u?.elderProfile?.fullName ?? u?.caregiverProfile?.fullName ?? u?.professionalProfile?.fullName ?? null;

const bookingInclude = {
  professional: { select: nameSelect },
  elder: { select: nameSelect },
  bookedBy: { select: nameSelect },
  review: { select: { id: true } },
} satisfies Prisma.CareBookingInclude;
type BookingRow = Prisma.CareBookingGetPayload<{ include: typeof bookingInclude }>;

function toBooking(row: BookingRow): BookingRecord {
  const { professional, elder, bookedBy, review, ...rest } = row;
  return {
    ...rest,
    professionalName: nameOf(professional) ?? 'Caregiver',
    elderName: nameOf(elder),
    bookedByName: nameOf(bookedBy),
    reviewed: review != null,
  };
}

const reviewInclude = { author: { select: nameSelect } } satisfies Prisma.CareReviewInclude;
type ReviewRow = Prisma.CareReviewGetPayload<{ include: typeof reviewInclude }>;
function toReview(row: ReviewRow): ReviewRecord {
  const { author, ...rest } = row;
  return { ...rest, authorName: nameOf(author) };
}

/** A unique violation on the active-slot index: someone else holds that start time. */
function isSlotConflict(e: unknown): boolean {
  return e instanceof Prisma.PrismaClientKnownRequestError && e.code === 'P2002';
}

export class PrismaFindCaregiversRepository implements FindCaregiversRepository {
  constructor(private readonly prisma: PrismaClient) {}

  async findProfessional(userId: string): Promise<ProfessionalRecord | null> {
    const row = await this.prisma.professionalProfile.findUnique({ where: { userId }, include: profileInclude });
    return row ? toProfessional(row) : null;
  }

  async listPublished(serviceType?: CareServiceType): Promise<ProfessionalRecord[]> {
    const rows = await this.prisma.professionalProfile.findMany({
      where: {
        isListed: true,
        verifiedAt: { not: null },
        user: { isActive: true },
        ...(serviceType ? { OR: [{ primaryService: serviceType }, { serviceTypes: { has: serviceType } }] } : {}),
      },
      include: profileInclude,
      orderBy: { fullName: 'asc' },
      take: 500,
    });
    return rows.map(toProfessional);
  }

  async listUnverified(): Promise<ProfessionalRecord[]> {
    const rows = await this.prisma.professionalProfile.findMany({ where: { verifiedAt: null }, include: profileInclude, orderBy: { createdAt: 'asc' }, take: 200 });
    return rows.map(toProfessional);
  }

  async updateProfessional(userId: string, input: UpdateProfessionalInput): Promise<ProfessionalRecord> {
    return toProfessional(await this.prisma.professionalProfile.update({ where: { userId }, data: input, include: profileInclude }));
  }

  async replaceServices(userId: string, services: { title: string; description: string | null }[]): Promise<ProfessionalRecord> {
    // Existing services are updated in place (by position) rather than deleted, so a booking that
    // points at one keeps its link; only surplus ones are removed (bookings keep their copied title).
    return this.prisma.$transaction(async (tx) => {
      const existing = await tx.professionalService.findMany({ where: { professionalId: userId }, orderBy: [{ sortOrder: 'asc' }, { title: 'asc' }] });
      for (let i = 0; i < services.length; i++) {
        const data = { title: services[i]!.title, description: services[i]!.description, sortOrder: i };
        if (existing[i]) await tx.professionalService.update({ where: { id: existing[i]!.id }, data });
        else await tx.professionalService.create({ data: { ...data, professionalId: userId } });
      }
      const surplus = existing.slice(services.length).map((s) => s.id);
      if (surplus.length) await tx.professionalService.deleteMany({ where: { id: { in: surplus } } });
      await tx.professionalProfile.update({ where: { userId }, data: { updatedAt: new Date() } });
      return toProfessional((await tx.professionalProfile.findUnique({ where: { userId }, include: profileInclude }))!);
    });
  }

  async replaceAvailability(userId: string, slots: WeeklySlot[]): Promise<ProfessionalRecord> {
    return this.prisma.$transaction(async (tx) => {
      await tx.professionalAvailability.deleteMany({ where: { professionalId: userId } });
      if (slots.length) await tx.professionalAvailability.createMany({ data: slots.map((s) => ({ ...s, professionalId: userId })) });
      await tx.professionalProfile.update({ where: { userId }, data: { updatedAt: new Date() } });
      return toProfessional((await tx.professionalProfile.findUnique({ where: { userId }, include: profileInclude }))!);
    });
  }

  async setVerified(userId: string, verifiedAt: Date | null, verifiedById: string | null): Promise<ProfessionalRecord> {
    return toProfessional(await this.prisma.professionalProfile.update({ where: { userId }, data: { verifiedAt, verifiedById }, include: profileInclude }));
  }

  async ratingSummaries(professionalIds: string[]): Promise<Record<string, RatingSummary>> {
    if (professionalIds.length === 0) return {};
    const rows = await this.prisma.careReview.groupBy({
      by: ['professionalId'],
      where: { professionalId: { in: professionalIds } },
      _avg: { rating: true },
      _count: { _all: true },
    });
    return Object.fromEntries(
      rows.map((r) => [r.professionalId, { average: r._avg.rating == null ? null : Math.round(r._avg.rating * 10) / 10, count: r._count._all }]),
    );
  }

  async listReviews(professionalId: string, limit: number, before?: Date): Promise<ReviewRecord[]> {
    const rows = await this.prisma.careReview.findMany({
      where: { professionalId, ...(before ? { createdAt: { lt: before } } : {}) },
      include: reviewInclude,
      orderBy: { createdAt: 'desc' },
      take: limit,
    });
    return rows.map(toReview);
  }

  async createReview(input: { bookingId: string; professionalId: string; authorId: string; rating: number; comment: string | null }): Promise<ReviewRecord> {
    return toReview(await this.prisma.careReview.create({ data: input, include: reviewInclude }));
  }

  async favoriteIds(userId: string): Promise<string[]> {
    const rows = await this.prisma.favoriteProfessional.findMany({ where: { userId }, select: { professionalId: true }, orderBy: { createdAt: 'desc' } });
    return rows.map((r) => r.professionalId);
  }

  async addFavorite(userId: string, professionalId: string): Promise<void> {
    await this.prisma.favoriteProfessional.upsert({ where: { userId_professionalId: { userId, professionalId } }, create: { userId, professionalId }, update: {} });
  }

  async removeFavorite(userId: string, professionalId: string): Promise<void> {
    await this.prisma.favoriteProfessional.deleteMany({ where: { userId, professionalId } });
  }

  async createBooking(input: CreateBookingInput): Promise<BookingRecord> {
    try {
      return toBooking(await this.prisma.careBooking.create({ data: input, include: bookingInclude }));
    } catch (e) {
      if (isSlotConflict(e)) throw new SlotTakenError();
      throw e;
    }
  }

  async findBooking(id: string): Promise<BookingRecord | null> {
    const row = await this.prisma.careBooking.findUnique({ where: { id }, include: bookingInclude });
    return row ? toBooking(row) : null;
  }

  async listBookings(filter: BookingFilter): Promise<BookingRecord[]> {
    const rows = await this.prisma.careBooking.findMany({
      where: {
        ...(filter.professionalId ? { professionalId: filter.professionalId } : {}),
        ...(filter.elderIds ? { elderId: { in: filter.elderIds } } : {}),
        ...(filter.statuses ? { status: { in: filter.statuses } } : {}),
        ...(filter.from || filter.before ? { startAt: { ...(filter.from ? { gte: filter.from } : {}), ...(filter.before ? { lt: filter.before } : {}) } } : {}),
      },
      include: bookingInclude,
      orderBy: { startAt: filter.newestFirst ? 'desc' : 'asc' },
      take: filter.limit ?? 100,
    });
    return rows.map(toBooking);
  }

  async takenStarts(professionalId: string, from: Date, to: Date): Promise<Date[]> {
    const rows = await this.prisma.careBooking.findMany({
      where: { professionalId, status: { not: 'CANCELLED' }, startAt: { gte: from, lt: to } },
      select: { startAt: true },
    });
    return rows.map((r) => r.startAt);
  }

  async updateBooking(id: string, update: BookingUpdate): Promise<BookingRecord> {
    try {
      return toBooking(await this.prisma.careBooking.update({ where: { id }, data: update, include: bookingInclude }));
    } catch (e) {
      if (isSlotConflict(e)) throw new SlotTakenError();
      throw e;
    }
  }

  async dueReminders(now: Date, until: Date): Promise<BookingRecord[]> {
    const rows = await this.prisma.careBooking.findMany({
      where: { status: 'CONFIRMED', reminderSentAt: null, startAt: { gt: now, lte: until } },
      include: bookingInclude,
      orderBy: { startAt: 'asc' },
      take: 200,
    });
    return rows.map(toBooking);
  }
}
