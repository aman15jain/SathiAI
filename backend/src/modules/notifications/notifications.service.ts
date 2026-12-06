import { AppError } from '../../common/errors/AppError';
import { pushToUser } from '../push/pushDispatcher';
import type { CreateNotificationInput, NotificationRecord, NotificationsRepository } from './notifications.types';

/**
 * Stores the in-app notification (the source of truth, polled via GET /api/notifications) and
 * then sends a best-effort FCM push to the recipient's phones (see modules/push).
 */
export class NotificationsService {
  constructor(private readonly repo: NotificationsRepository) {}

  async notify(input: CreateNotificationInput): Promise<NotificationRecord> {
    const record = await this.repo.create(input);
    const data: Record<string, string> = { type: input.type, notificationId: record.id };
    for (const [k, v] of Object.entries(input.data ?? {})) if (v != null) data[k] = String(v);
    // Fire and forget: pushToUser never throws and must not delay the API response.
    void pushToUser(input.recipientId, {
      title: input.title,
      body: input.body,
      data,
      urgent: input.type === 'EMERGENCY_SOS' || input.type === 'MISSED_DOSE',
    });
    return record;
  }

  list(userId: string, unreadOnly: boolean): Promise<NotificationRecord[]> {
    return this.repo.listForUser(userId, unreadOnly);
  }

  async markRead(userId: string, id: string): Promise<NotificationRecord> {
    const notification = await this.repo.findById(id);
    if (!notification) throw AppError.notFound('Notification not found');
    if (notification.recipientId !== userId) throw AppError.forbidden();
    if (notification.readAt) return notification;
    return this.repo.markRead(id);
  }
}
