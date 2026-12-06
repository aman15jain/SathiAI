import { Router } from 'express';
import { authenticate } from '../../common/middleware/authenticate';
import { requireRole } from '../../common/middleware/authorize';
import { validate } from '../../common/middleware/validate';
import type { SpeechClient } from './speech.client';
import { speechRoutes } from './speech.routes';
import type { VoiceController } from './voice.controller';
import { listInteractionsQuerySchema, processCommandSchema, voiceCommandSchema } from './voice.validators';

export function voiceRoutes(controller: VoiceController, accessSecret: string, speech?: SpeechClient): Router {
  const router = Router();
  router.use(authenticate(accessSecret));

  // Original one-shot endpoint, kept unchanged for older app builds.
  router.post('/process', requireRole('ELDER'), validate(processCommandSchema), controller.process);
  // Phase 16: multi-turn assistant for elders and caregivers (deterministic router + confirmations).
  router.post('/command', requireRole('ELDER', 'CAREGIVER'), validate(voiceCommandSchema), controller.command);
  router.get('/interactions', validate(listInteractionsQuerySchema), controller.listInteractions);

  router.use(speechRoutes(speech));

  return router;
}
