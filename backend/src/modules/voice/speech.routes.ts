import express, { Router, type RequestHandler } from 'express';
import rateLimit from 'express-rate-limit';
import { z } from 'zod';
import { AppError } from '../../common/errors/AppError';
import { requireRole } from '../../common/middleware/authorize';
import { validate } from '../../common/middleware/validate';
import type { SpeechClient, SpeechLanguage } from './speech.client';

/** About 30 seconds of compressed speech is far below this; Sarvam accepts up to 30 s per clip. */
export const MAX_SPEECH_BYTES = 2 * 1024 * 1024;
const AUDIO_TYPES = ['audio/mp4', 'audio/x-m4a', 'audio/aac', 'audio/webm', 'audio/ogg', 'audio/wav', 'audio/x-wav', 'audio/mpeg'];
const MAX_TRANSCRIPT = 500;

const transcribeSchema = z.object({ query: z.object({ language: z.enum(['en', 'hi']).default('en') }) });
const speakSchema = z.object({
  body: z.object({ text: z.string().trim().min(1).max(2400), language: z.enum(['en', 'hi']).default('en') }).strict(),
});

function speechLimiter(): RequestHandler {
  return rateLimit({
    windowMs: 60_000,
    limit: 40,
    standardHeaders: true,
    legacyHeaders: false,
    keyGenerator: (req) => req.auth!.userId,
    handler: (_req, res) => {
      res.status(429).json({ success: false, error: { code: 'TOO_MANY_REQUESTS', message: 'Please wait a moment and try again.' } });
    },
  });
}

function audioBody(): RequestHandler {
  const parse = express.raw({ type: AUDIO_TYPES, limit: MAX_SPEECH_BYTES });
  return (req, res, next) =>
    parse(req, res, (err?: unknown) => {
      if (!err) return next();
      if ((err as { type?: string }).type === 'entity.too.large') return next(new AppError(413, 'PAYLOAD_TOO_LARGE', 'That recording is too long.'));
      return next(AppError.badRequest('The recording could not be read.'));
    });
}

const wrap =
  (fn: RequestHandler): RequestHandler =>
  async (req, res, next) => {
    try {
      await fn(req, res, next);
    } catch (e) {
      next(e);
    }
  };

/** Speech for the assistant, mounted under /api/voice behind authentication. Audio and text are
 * passed through and never stored; what was said is then handled by /api/voice/command like any
 * typed message, so speech adds no permissions of its own. */
export function speechRoutes(speech: SpeechClient | undefined): Router {
  const router = Router();
  const allowed = requireRole('ELDER', 'CAREGIVER');
  const limiter = speechLimiter();
  const client = () => {
    if (!speech) throw AppError.serviceUnavailable('The voice service is unavailable right now.');
    return speech;
  };

  // Tells the app whether to record for the server or use the phone's own speech engines.
  router.get(
    '/speech-status',
    allowed,
    wrap(async (_req, res) => {
      const status = speech ? await speech.status().catch(() => null) : null;
      res.json({ success: true, speechToText: status?.speechToText ?? false, textToSpeech: status?.textToSpeech ?? false });
    }),
  );
  router.post(
    '/transcribe',
    allowed,
    limiter,
    audioBody(),
    validate(transcribeSchema),
    wrap(async (req, res) => {
      if (!Buffer.isBuffer(req.body) || req.body.length === 0) throw AppError.badRequest('Send the recording as an audio file.');
      const contentType = (req.headers['content-type'] ?? 'audio/mp4').split(';')[0]!.trim();
      const heard = await client().transcribe(req.body, contentType, (req.query.language as SpeechLanguage | undefined) ?? 'en');
      res.json({ success: true, transcript: heard.transcript.trim().slice(0, MAX_TRANSCRIPT), language: heard.language });
    }),
  );
  router.post(
    '/speak',
    allowed,
    limiter,
    validate(speakSchema),
    wrap(async (req, res) => {
      const { text, language } = req.body as { text: string; language?: SpeechLanguage };
      const { audio, contentType } = await client().speak(text, language ?? 'en');
      res.set('Cache-Control', 'no-store').type(contentType).send(audio);
    }),
  );
  return router;
}
