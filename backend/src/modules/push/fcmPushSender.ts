import { cert, getApps, initializeApp } from 'firebase-admin/app';
import { getMessaging } from 'firebase-admin/messaging';
import { logger } from '../../config/logger';
import type { PushPayload, PushSender } from './push.types';

const DEAD_TOKEN_CODES = new Set(['messaging/registration-token-not-registered', 'messaging/invalid-registration-token']);

/** Accepts the service-account JSON either raw or base64-encoded (easier to paste into Render). */
export function parseServiceAccount(raw: string): Record<string, unknown> {
  const text = raw.trim().startsWith('{') ? raw : Buffer.from(raw, 'base64').toString('utf8');
  return JSON.parse(text) as Record<string, unknown>;
}

export class FcmPushSender implements PushSender {
  constructor(serviceAccountJson: string) {
    if (getApps().length === 0) initializeApp({ credential: cert(parseServiceAccount(serviceAccountJson) as never) });
  }

  async send(tokens: string[], payload: PushPayload): Promise<string[]> {
    if (tokens.length === 0) return [];
    const channelId = payload.urgent ? 'urgent_alerts' : 'reminders';
    const result = await getMessaging().sendEachForMulticast({
      tokens,
      // Notification block lets Android show it when the app is closed; data lets the app route the tap.
      notification: { title: payload.title, body: payload.body },
      data: payload.data,
      android: { priority: 'high', notification: { channelId, sound: 'default' } },
    });
    const dead: string[] = [];
    result.responses.forEach((r, i) => {
      if (!r.success) {
        if (r.error && DEAD_TOKEN_CODES.has(r.error.code)) dead.push(tokens[i]!);
        else logger.warn({ code: r.error?.code }, 'push delivery failed');
      }
    });
    return dead;
  }
}
