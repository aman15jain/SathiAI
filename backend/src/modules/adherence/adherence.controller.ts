import type { RequestHandler } from 'express';
import { resolveElderScope } from '../../common/access/elderScope';
import type { FamilyService } from '../family/family.service';
import type { AdherenceService } from './adherence.service';
import { addDays, endOfDay, parseDayKey } from '../../common/utils/dateRange';

const DEFAULT_RANGE_DAYS = 30;
const DEFAULT_TREND_DAYS = 14;

export class AdherenceController {
  constructor(
    private readonly service: AdherenceService,
    private readonly family: FamilyService,
  ) {}

  markTaken: RequestHandler = async (req, res, next) => {
    try {
      const { dose, safety } = await this.service.markTaken(req.auth!.userId, req.params.doseId as string);
      res.json({ success: true, dose, safety });
    } catch (e) {
      next(e);
    }
  };

  markSkipped: RequestHandler = async (req, res, next) => {
    try {
      const { dose, safety } = await this.service.markSkipped(req.auth!.userId, req.params.doseId as string);
      res.json({ success: true, dose, safety });
    } catch (e) {
      next(e);
    }
  };

  summary: RequestHandler = async (req, res, next) => {
    try {
      const elderId = await resolveElderScope(req.auth!, req.query.elderId as string | undefined, this.family);
      const now = new Date();
      const to = req.query.to ? endOfDay(parseDayKey(req.query.to as string)) : endOfDay(now);
      const from = req.query.from
        ? parseDayKey(req.query.from as string)
        : addDays(now, -(DEFAULT_RANGE_DAYS - 1));
      const summary = await this.service.summary(elderId, from, to);
      res.json({ success: true, summary });
    } catch (e) {
      next(e);
    }
  };

  trend: RequestHandler = async (req, res, next) => {
    try {
      const elderId = await resolveElderScope(req.auth!, req.query.elderId as string | undefined, this.family);
      const now = new Date();
      const to = req.query.to ? endOfDay(parseDayKey(req.query.to as string)) : endOfDay(now);
      const from = req.query.from
        ? parseDayKey(req.query.from as string)
        : addDays(now, -(DEFAULT_TREND_DAYS - 1));
      const days = await this.service.trend(elderId, from, to);
      res.json({ success: true, days });
    } catch (e) {
      next(e);
    }
  };
}
