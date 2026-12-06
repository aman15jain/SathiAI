import { logger } from '../../config/logger';
import type { DeviceTokenRepository, PushPayload, PushSender } from './push.types';

let sender: PushSender | null = null;
let tokens: DeviceTokenRepository | null = null;

/** Wired once in server.ts. Never configured in tests, so pushes are a silent no-op there. */
export function configurePush(s: PushSender | null, repo: DeviceTokenRepository | null): void {
  sender = s;
  tokens = repo;
}

/**
 * Best-effort push to every device a user has registered. Never throws and never blocks the
 * caller: a push failing must not break an SOS, a call or a reminder — the in-app row and the
 * socket event are the source of truth.
 */
export async function pushToUser(userId: string, payload: PushPayload): Promise<void> {
  if (!sender || !tokens) return;
  try {
    const list = await tokens.listTokens(userId);
    if (list.length === 0) return;
    const dead = await sender.send(list, payload);
    if (dead.length > 0) await tokens.removeTokens(dead);
  } catch (err) {
    logger.error({ err }, 'push dispatch failed');
  }
}
