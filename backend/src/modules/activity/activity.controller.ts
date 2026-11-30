import type { RequestHandler } from 'express';
import { resolveElderScope } from '../../common/access/elderScope';
import type { FamilyService } from '../family/family.service';
import type { ActivityService } from './activity.service';
import { addDays, endOfDay, parseDayKey } from '../../common/utils/dateRange';

const DEFAULT_RANGE_DAYS = 7;

export class ActivityController {
  constructor(
    private readonly service: ActivityService,
    private readonly family: FamilyService,
  ) {}

  recordAppOpened: RequestHandler = async (req, res, next) => {
    try {
      await this.service.recordAppOpened(req.auth!.userId);
      res.status(204).send();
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
      const days = await this.service.dailySummary(elderId, from, to);
      res.json({ success: true, days });
    } catch (e) {
      next(e);
    }
  };
}
