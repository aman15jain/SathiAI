import type { Server as HttpServer } from 'node:http';
import jwt from 'jsonwebtoken';
import { Server, type Socket } from 'socket.io';
import { ZodError, type ZodTypeAny } from 'zod';
import { AppError } from '../../common/errors/AppError';
import { verifyAccessToken } from '../../common/utils/tokens';
import { logger } from '../../config/logger';
import type { CommunicationService, SignalKind } from './communication.service';
import type { CommunicationEvents } from './communication.types';
import { socketCallEnd, socketCallId, socketCallStart, socketMessageRead, socketMessageSend, socketSignal, socketTyping } from './communication.validators';

interface SocketUser {
  userId: string;
  role: string;
  /** Access-token expiry (epoch seconds). Events after it are refused until the app reconnects with a fresh token. */
  exp: number;
}

type Ack = (response: { ok: true; [k: string]: unknown } | { ok: false; status: number; error: string }) => void;

const room = (userId: string) => `user:${userId}`;

/** Per-socket event budget: generous for ICE candidates, small enough to stop floods. */
const RATE_WINDOW_MS = 10_000;
const RATE_LIMIT = 200;

/**
 * Socket.IO transport for family communication: call signalling, incoming-call alerts, live
 * messages and read receipts. Every connection is authenticated with the same access token as the
 * REST API; every event is validated and goes through CommunicationService, which re-checks the
 * ACCEPTED family link. Media never touches this server (peer-to-peer WebRTC).
 */
export function attachCommunicationGateway(
  httpServer: HttpServer,
  service: CommunicationService,
  accessSecret: string,
  corsOrigins: string[],
): Server {
  const io = new Server(httpServer, {
    cors: { origin: corsOrigins.length ? corsOrigins : false },
    maxHttpBufferSize: 100_000,
    pingInterval: 20_000,
    pingTimeout: 15_000,
  });

  const events: CommunicationEvents = {
    emitToUser(userId, event, payload) {
      const online = (io.sockets.adapter.rooms.get(room(userId))?.size ?? 0) > 0;
      if (online) io.to(room(userId)).emit(event, payload);
      return online;
    },
    isOnline(userId) {
      return (io.sockets.adapter.rooms.get(room(userId))?.size ?? 0) > 0;
    },
  };
  service.attachEvents(events);

  io.use((socket, next) => {
    try {
      const token = typeof socket.handshake.auth?.token === 'string' ? socket.handshake.auth.token : '';
      const payload = verifyAccessToken(token, accessSecret);
      if (payload.role !== 'ELDER' && payload.role !== 'CAREGIVER') return next(new Error('FORBIDDEN'));
      const exp = (jwt.decode(token) as { exp?: number } | null)?.exp ?? 0;
      (socket.data as { user: SocketUser }).user = { userId: payload.sub, role: payload.role, exp };
      next();
    } catch {
      next(new Error('UNAUTHORIZED'));
    }
  });

  io.on('connection', (socket) => {
    const user = (socket.data as { user: SocketUser }).user;
    void socket.join(room(user.userId));
    let windowStart = Date.now();
    let count = 0;

    void service
      .onUserConnected(user.userId)
      .then((openCalls) => {
        if (openCalls.length) socket.emit('call:resume', { calls: openCalls });
      })
      .catch((err) => logger.error({ err }, 'socket connect bookkeeping failed'));
    void broadcastPresence(user.userId, true);

    const on = <T>(event: string, schema: ZodTypeAny, handler: (input: T) => Promise<Record<string, unknown> | void>) => {
      socket.on(event, async (raw: unknown, ack?: Ack) => {
        const reply: Ack = typeof ack === 'function' ? ack : () => undefined;
        const now = Date.now();
        if (now - windowStart > RATE_WINDOW_MS) {
          windowStart = now;
          count = 0;
        }
        if (++count > RATE_LIMIT) return reply({ ok: false, status: 429, error: 'Too many requests' });
        if (user.exp && user.exp * 1000 < now) {
          reply({ ok: false, status: 401, error: 'SESSION_EXPIRED' });
          socket.disconnect(true);
          return;
        }
        try {
          const input = schema.parse(raw) as T;
          const result = await handler(input);
          reply({ ok: true, ...(result ?? {}) });
        } catch (err) {
          if (err instanceof AppError) return reply({ ok: false, status: err.statusCode, error: err.message });
          if (err instanceof ZodError) return reply({ ok: false, status: 400, error: 'Invalid request' });
          logger.error({ err, event }, 'socket event failed');
          reply({ ok: false, status: 500, error: 'Something went wrong' });
        }
      });
    };

    on<{ calleeId: string; media: 'AUDIO' | 'VIDEO' }>('call:start', socketCallStart, async ({ calleeId, media }) =>
      service.startCall(user.userId, calleeId, media),
    );
    on<{ callId: string }>('call:accept', socketCallId, async ({ callId }) => ({ call: await service.acceptCall(user.userId, callId) }));
    on<{ callId: string }>('call:reject', socketCallId, async ({ callId }) => ({ call: await service.rejectCall(user.userId, callId) }));
    on<{ callId: string; failed?: boolean; reason?: string }>('call:end', socketCallEnd, async ({ callId, failed, reason }) => ({
      call: await service.endCall(user.userId, callId, failed ?? false, reason),
    }));
    on<{ callId: string; kind: SignalKind; payload: unknown }>('call:signal', socketSignal, async ({ callId, kind, payload }) => {
      await service.relaySignal(user.userId, callId, kind, payload);
    });
    on<{ recipientId: string; body: string }>('message:send', socketMessageSend, async ({ recipientId, body }) => ({
      message: await service.sendMessage(user.userId, recipientId, body),
    }));
    on<{ userId: string }>('message:read', socketMessageRead, async ({ userId }) => ({ updated: await service.markRead(user.userId, userId) }));
    on<{ userId: string; typing: boolean }>('typing', socketTyping, async ({ userId, typing }) => {
      await service.typing(user.userId, userId, typing);
    });

    socket.on('disconnect', () => {
      if (!events.isOnline(user.userId)) {
        service.onUserDisconnected(user.userId);
        void broadcastPresence(user.userId, false);
      }
    });
  });

  async function broadcastPresence(userId: string, online: boolean) {
    try {
      for (const contact of await service.contacts(userId)) {
        events.emitToUser(contact.userId, 'presence', { userId, online });
      }
    } catch (err) {
      logger.error({ err }, 'presence broadcast failed');
    }
  }

  return io;
}
