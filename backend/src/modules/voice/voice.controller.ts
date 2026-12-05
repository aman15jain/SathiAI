import type { RequestHandler } from 'express';
import { resolveElderScope } from '../../common/access/elderScope';
import { daysAgoRange, endOfDay, parseDayKey } from '../../common/utils/dateRange';
import type { FamilyService } from '../family/family.service';
import type { VoiceService } from './voice.service';
import type { VoiceAssistantService } from './assistant/voiceAssistant.service';

const DEFAULT_RANGE_DAYS = 30;

export class VoiceController {
  constructor(
    private readonly service: VoiceService,
    private readonly family: FamilyService,
    private readonly assistant?: VoiceAssistantService,
  ) {}

  command: RequestHandler = async (req, res, next) => {
    try {
      if (!this.assistant) {
        res.status(503).json({ success: false, error: { code: 'SERVICE_UNAVAILABLE', message: 'Voice assistant unavailable' } });
        return;
      }
      const { transcript, language, sessionId } = req.body as { transcript: string; language?: string; sessionId?: string };
      const result = await this.assistant.process(req.auth!, transcript, language, sessionId);
      res.json({ success: true, ...result });
    } catch (e) {
      next(e);
    }
  };

  process: RequestHandler = async (req, res, next) => {
    try {
      const elderId = req.auth!.userId;
      const { transcript, language } = req.body as { transcript: string; language?: string };
      const result = await this.service.process(elderId, transcript, language);
      res.json({ success: true, ...result });
    } catch (e) {
      next(e);
    }
  };

  listInteractions: RequestHandler = async (req, res, next) => {
    try {
      const elderId = await resolveElderScope(req.auth!, req.query.elderId as string | undefined, this.family);
      const { from: defaultFrom, to: defaultTo } = daysAgoRange(DEFAULT_RANGE_DAYS);
      const from = req.query.from ? parseDayKey(req.query.from as string) : defaultFrom;
      const to = req.query.to ? endOfDay(parseDayKey(req.query.to as string)) : defaultTo;
      const interactions = await this.service.listInteractions(elderId, from, to);
      res.json({ success: true, interactions });
    } catch (e) {
      next(e);
    }
  };
}
