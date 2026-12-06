import type { CareBookingStatus, CarePaymentStatus, CareServiceType } from '@prisma/client';

export type { CareBookingStatus, CarePaymentStatus, CareServiceType };

/** Find Caregivers: one service a professional offers. */
export interface ProfessionalServiceRecord {
  id: string;
  title: string;
  description: string | null;
}

/** A weekly one-hour slot, in APP_TIMEZONE local time (weekday 0 = Sunday). */
export interface WeeklySlot {
  weekday: number;
  startMinute: number;
}

/** A professional's whole listing, as stored. `userId` is the professional's id everywhere in the API. */
export interface ProfessionalRecord {
  userId: string;
  fullName: string;
  phone: string | null;
  headline: string | null;
  about: string | null;
  primaryService: CareServiceType;
  serviceTypes: CareServiceType[];
  skills: string[];
  city: string | null;
  hourlyRatePaise: number | null;
  yearsExperience: number | null;
  isListed: boolean;
  verifiedAt: Date | null;
  services: ProfessionalServiceRecord[];
  availability: WeeklySlot[];
  createdAt: Date;
  updatedAt: Date;
}

export interface RatingSummary {
  /** Rounded to one decimal; null when there are no reviews yet. */
  average: number | null;
  count: number;
}

export interface ReviewRecord {
  id: string;
  bookingId: string;
  professionalId: string;
  authorId: string | null;
  authorName: string | null;
  rating: number;
  comment: string | null;
  createdAt: Date;
}

export interface BookingRecord {
  id: string;
  professionalId: string;
  professionalName: string;
  elderId: string;
  elderName: string | null;
  bookedById: string | null;
  bookedByName: string | null;
  serviceId: string | null;
  serviceTitle: string;
  serviceDescription: string | null;
  startAt: Date;
  endAt: Date;
  address: string;
  notes: string | null;
  hourlyRatePaise: number;
  totalPaise: number;
  paymentMethod: string;
  paymentStatus: CarePaymentStatus;
  paidAt: Date | null;
  status: CareBookingStatus;
  cancelledAt: Date | null;
  cancelledById: string | null;
  cancelReason: string | null;
  completedAt: Date | null;
  reminderSentAt: Date | null;
  createdAt: Date;
  updatedAt: Date;
  /** Whether a review was already left for this booking. */
  reviewed: boolean;
}

export interface UpdateProfessionalInput {
  fullName?: string;
  phone?: string | null;
  headline?: string | null;
  about?: string | null;
  primaryService?: CareServiceType;
  serviceTypes?: CareServiceType[];
  skills?: string[];
  city?: string | null;
  hourlyRatePaise?: number | null;
  yearsExperience?: number | null;
  isListed?: boolean;
}

export interface CreateBookingInput {
  professionalId: string;
  elderId: string;
  bookedById: string;
  serviceId: string | null;
  serviceTitle: string;
  serviceDescription: string | null;
  startAt: Date;
  endAt: Date;
  address: string;
  notes: string | null;
  hourlyRatePaise: number;
  totalPaise: number;
}

export type BookingUpdate = Partial<
  Pick<
    BookingRecord,
    'startAt' | 'endAt' | 'address' | 'notes' | 'status' | 'cancelledAt' | 'cancelledById' | 'cancelReason' | 'completedAt' | 'paymentStatus' | 'paidAt' | 'reminderSentAt'
  >
>;

export interface BookingFilter {
  professionalId?: string;
  elderIds?: string[];
  /** Bookings starting at or after this instant. */
  from?: Date;
  /** Bookings starting before this instant. */
  before?: Date;
  statuses?: CareBookingStatus[];
  newestFirst?: boolean;
  limit?: number;
}

/** Thrown by the repository when another active booking already holds that professional's slot. */
export class SlotTakenError extends Error {
  constructor() {
    super('That time slot was just booked by someone else');
    this.name = 'SlotTakenError';
  }
}

export interface FindCaregiversRepository {
  findProfessional(userId: string): Promise<ProfessionalRecord | null>;
  /** Listed AND verified profiles, optionally of one service type. Text search happens in the service. */
  listPublished(serviceType?: CareServiceType): Promise<ProfessionalRecord[]>;
  /** Profiles waiting for an admin (not verified yet), oldest first. */
  listUnverified(): Promise<ProfessionalRecord[]>;
  updateProfessional(userId: string, input: UpdateProfessionalInput): Promise<ProfessionalRecord>;
  replaceServices(userId: string, services: { title: string; description: string | null }[]): Promise<ProfessionalRecord>;
  replaceAvailability(userId: string, slots: WeeklySlot[]): Promise<ProfessionalRecord>;
  setVerified(userId: string, verifiedAt: Date | null, verifiedById: string | null): Promise<ProfessionalRecord>;

  ratingSummaries(professionalIds: string[]): Promise<Record<string, RatingSummary>>;
  listReviews(professionalId: string, limit: number, before?: Date): Promise<ReviewRecord[]>;
  createReview(input: { bookingId: string; professionalId: string; authorId: string; rating: number; comment: string | null }): Promise<ReviewRecord>;

  favoriteIds(userId: string): Promise<string[]>;
  addFavorite(userId: string, professionalId: string): Promise<void>;
  removeFavorite(userId: string, professionalId: string): Promise<void>;

  /** Throws SlotTakenError when the slot is already held by another active booking. */
  createBooking(input: CreateBookingInput): Promise<BookingRecord>;
  findBooking(id: string): Promise<BookingRecord | null>;
  listBookings(filter: BookingFilter): Promise<BookingRecord[]>;
  /** Start times of this professional's active (not cancelled) bookings in [from, to). */
  takenStarts(professionalId: string, from: Date, to: Date): Promise<Date[]>;
  /** Throws SlotTakenError when a new start time collides with another active booking. */
  updateBooking(id: string, update: BookingUpdate): Promise<BookingRecord>;
  /** CONFIRMED bookings starting in (now, until] whose reminder hasn't gone out. */
  dueReminders(now: Date, until: Date): Promise<BookingRecord[]>;
}
