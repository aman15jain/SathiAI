import { logger } from '../../config/logger';
import type { CreateNotificationInput } from '../notifications/notifications.types';
import type { FindCaregiversRepository } from './findCaregivers.types';

/** How long before a visit the reminder goes out (the booking screen promises this). */
export const BOOKING_REMINDER_MINUTES = 30;

/**
 * "Your care visit starts in 30 minutes" for the elder, the family member who booked it and the
 * professional. Sent once per booking (reminderSentAt); a reschedule clears it so the new time
 * gets its own reminder. Run every minute alongside the dose reminders.
 */
export class BookingReminderService {
  constructor(
    private readonly repo: Pick<FindCaregiversRepository, 'dueReminders' | 'updateBooking'>,
    private readonly notifications: { notify(input: CreateNotificationInput): Promise<unknown> },
  ) {}

  async sweep(now = new Date()): Promise<number> {
    const due = await this.repo.dueReminders(now, new Date(now.getTime() + BOOKING_REMINDER_MINUTES * 60_000));
    for (const b of due) {
      // Marked first: a failed notification must not make the next sweep send it twice.
      await this.repo.updateBooking(b.id, { reminderSentAt: now });
      const minutes = Math.max(1, Math.round((b.startAt.getTime() - now.getTime()) / 60_000));
      const family = new Set([b.elderId, b.bookedById].filter((x): x is string => x != null));
      for (const recipientId of family) {
        await this.notifications.notify({
          recipientId,
          type: 'CARE_BOOKING',
          title: 'Care visit soon',
          body: `${b.professionalName} (${b.serviceTitle}) arrives in about ${minutes} minutes.`,
          data: { bookingId: b.id },
        });
      }
      await this.notifications.notify({
        recipientId: b.professionalId,
        type: 'CARE_BOOKING',
        title: 'Visit soon',
        body: `Your visit with ${b.elderName ?? 'a family'} starts in about ${minutes} minutes at ${b.address}.`,
        data: { bookingId: b.id },
      });
    }
    return due.length;
  }
}

export function startBookingReminderInterval(service: BookingReminderService, intervalSeconds: number): NodeJS.Timeout {
  const run = () => service.sweep().catch((err) => logger.error({ err }, 'care booking reminder sweep failed'));
  void run();
  const timer = setInterval(run, intervalSeconds * 1000);
  timer.unref();
  return timer;
}
