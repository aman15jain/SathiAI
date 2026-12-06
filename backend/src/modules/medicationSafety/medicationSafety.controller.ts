import type { RequestHandler } from 'express';
import { resolveElderScope } from '../../common/access/elderScope';
import { AppError } from '../../common/errors/AppError';
import { addDays, endOfDay, parseDayKey } from '../../common/utils/dateRange';
import type { AiService } from '../ai/ai.service';
import type { FamilyService } from '../family/family.service';
import type { MedicationSafetyService } from './medicationSafety.service';

const DEFAULT_TIMELINE_DAYS = 7;
const MAX_TIMELINE_DAYS = 31;

/** Reads: elder (self) or a linked caregiver via resolveElderScope. Writes on the elder's own
 * health data are elder-only (requireRole in the routes). Concern actions by id check access in
 * the service and answer 404 for anything the caller can't see. */
export class MedicationSafetyController {
  constructor(
    private readonly service: MedicationSafetyService,
    private readonly ai: AiService,
    private readonly family: FamilyService,
  ) {}

  private scope(req: Parameters<RequestHandler>[0]) {
    return resolveElderScope(req.auth!, req.query.elderId as string | undefined, this.family);
  }

  summary: RequestHandler = async (req, res, next) => {
    try {
      res.json({ success: true, ...(await this.service.summary(await this.scope(req))) });
    } catch (e) {
      next(e);
    }
  };

  runCheck: RequestHandler = async (req, res, next) => {
    try {
      const result = await this.service.runCheck(await this.scope(req), 'MANUAL_REVIEW');
      res.json({ success: true, check: result });
    } catch (e) {
      next(e);
    }
  };

  concerns: RequestHandler = async (req, res, next) => {
    try {
      const concerns = await this.service.listConcerns(await this.scope(req), req.query.includeResolved === 'true');
      res.json({ success: true, concerns });
    } catch (e) {
      next(e);
    }
  };

  acknowledge: RequestHandler = async (req, res, next) => {
    try {
      res.json({ success: true, concern: await this.service.acknowledge(req.auth!, req.params.id as string) });
    } catch (e) {
      next(e);
    }
  };

  resolve: RequestHandler = async (req, res, next) => {
    try {
      const { note } = req.body as { note?: string };
      res.json({ success: true, concern: await this.service.resolve(req.auth!, req.params.id as string, note) });
    } catch (e) {
      next(e);
    }
  };

  timeline: RequestHandler = async (req, res, next) => {
    try {
      const elderId = await this.scope(req);
      const now = new Date();
      const to = req.query.to ? endOfDay(parseDayKey(req.query.to as string)) : endOfDay(now);
      const from = req.query.from ? parseDayKey(req.query.from as string) : addDays(now, -(DEFAULT_TIMELINE_DAYS - 1));
      if (from > to) throw AppError.badRequest('from must be on or before to');
      if (to.getTime() - from.getTime() > MAX_TIMELINE_DAYS * 24 * 60 * 60 * 1000) throw AppError.badRequest(`The timeline covers at most ${MAX_TIMELINE_DAYS} days`);
      res.json({ success: true, entries: await this.service.timeline(elderId, from, to) });
    } catch (e) {
      next(e);
    }
  };

  medicineOverview: RequestHandler = async (req, res, next) => {
    try {
      const elderId = await this.scope(req);
      res.json({ success: true, ...(await this.service.medicineOverview(elderId, req.params.id as string)) });
    } catch (e) {
      next(e);
    }
  };

  /** Evidence-backed medicine information from the RAG knowledge base (agentic-ai). The
   * deterministic overview above never depends on this call succeeding. */
  medicineInformation: RequestHandler = async (req, res, next) => {
    try {
      const elderId = await this.scope(req);
      const { medicine } = await this.service.medicineOverview(elderId, req.params.id as string);
      const information = await this.ai.getMedicineInformation(
        elderId,
        { name: medicine.name, genericName: medicine.genericName, brandName: medicine.brandName, ingredients: medicine.ingredients.map((i) => i.name) },
        (req.query.language as string | undefined) ?? 'en',
      );
      res.json({ success: true, information });
    } catch (e) {
      next(e);
    }
  };

  reportSideEffect: RequestHandler = async (req, res, next) => {
    try {
      const { description, channel, language } = req.body as { description: string; channel: 'VOICE' | 'TEXT'; language?: string };
      const result = await this.service.reportSideEffect(req.auth!.userId, description, channel, language);
      res.status(201).json({ success: true, ...result });
    } catch (e) {
      next(e);
    }
  };

  listSideEffects: RequestHandler = async (req, res, next) => {
    try {
      const elderId = await this.scope(req);
      const now = new Date();
      const reports = await this.service.listSideEffectReports(elderId, addDays(now, -(MAX_TIMELINE_DAYS - 1)), endOfDay(now));
      res.json({ success: true, reports });
    } catch (e) {
      next(e);
    }
  };

  getHealthProfile: RequestHandler = async (req, res, next) => {
    try {
      res.json({ success: true, ...(await this.service.getHealthProfile(await this.scope(req))) });
    } catch (e) {
      next(e);
    }
  };

  updateHealthProfile: RequestHandler = async (req, res, next) => {
    try {
      res.json({ success: true, ...(await this.service.updateHealthProfile(req.auth!.userId, req.body)) });
    } catch (e) {
      next(e);
    }
  };

  addAllergy: RequestHandler = async (req, res, next) => {
    try {
      const { substance, reaction } = req.body as { substance: string; reaction?: string };
      res.status(201).json({ success: true, ...(await this.service.addAllergy(req.auth!.userId, substance, reaction)) });
    } catch (e) {
      next(e);
    }
  };

  removeAllergy: RequestHandler = async (req, res, next) => {
    try {
      res.json({ success: true, ...(await this.service.removeAllergy(req.auth!.userId, req.params.id as string)) });
    } catch (e) {
      next(e);
    }
  };
}
