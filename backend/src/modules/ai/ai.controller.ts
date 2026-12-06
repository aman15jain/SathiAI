import type { RequestHandler } from 'express';
import { resolveElderScope } from '../../common/access/elderScope';
import type { FamilyService } from '../family/family.service';
import type { MedicationSafetyService } from '../medicationSafety/medicationSafety.service';
import { detectEmergency, isSideEffectStatement } from '../medicationSafety/symptoms';
import type { AiService } from './ai.service';

const DEFAULT_LANGUAGE = 'en';

export class AiController {
  constructor(
    private readonly service: AiService,
    private readonly family: FamilyService,
    private readonly safety?: Pick<MedicationSafetyService, 'reportSideEffect'>,
  ) {}

  /** ELDER-only: the medicine assistant answers only for the asking elder's own data. */
  askMedicineQuestion: RequestHandler = async (req, res, next) => {
    try {
      const elderId = req.auth!.userId;
      const { query, language } = req.body as { query: string; language?: string };
      // Same rules as voice: a red flag, or a statement of feeling unwell, is handled by the
      // deterministic side-effect flow (recorded, triaged, caregivers alerted) — never by the LLM.
      if (this.safety && (detectEmergency(query).isEmergency || isSideEffectStatement(query))) {
        const result = await this.safety.reportSideEffect(elderId, query, 'TEXT', language);
        res.json({
          success: true,
          type: 'information',
          response: result.message,
          language: result.language,
          sources: ['medication_safety:side_effect_report'],
          action: null,
          citations: [],
          confidence: null,
          conflicts: [],
          escalation: result.escalation,
          sideEffectReportId: result.reportId,
        });
        return;
      }
      const answer = await this.service.askMedicineQuestion(elderId, query, language ?? DEFAULT_LANGUAGE);
      res.json({ success: true, ...answer });
    } catch (e) {
      next(e);
    }
  };

  /** Elder or a linked caregiver, same scoping as every other elder-data read. */
  getCaregiverInsight: RequestHandler = async (req, res, next) => {
    try {
      const elderId = await resolveElderScope(req.auth!, req.query.elderId as string | undefined, this.family);
      const language = (req.query.language as string | undefined) ?? DEFAULT_LANGUAGE;
      const answer = await this.service.getCaregiverInsight(elderId, language);
      res.json({ success: true, ...answer });
    } catch (e) {
      next(e);
    }
  };
}
