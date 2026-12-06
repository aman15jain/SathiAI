import type { Request, RequestHandler, Response } from 'express';
import { resolveElderScope } from '../../common/access/elderScope';
import type { FamilyService } from '../family/family.service';
import type { MedicationSafetyService } from '../medicationSafety/medicationSafety.service';
import { detectEmergency, EMERGENCY_INSTRUCTIONS, isSideEffectStatement } from '../medicationSafety/symptoms';
import type { AiService } from './ai.service';

const DEFAULT_LANGUAGE = 'en';

const CAREGIVER_SIDE_EFFECT =
  "This hasn't been recorded. If your loved one feels unwell, contact their doctor or pharmacist, and call 112 if it is serious. " +
  "They can record it with 'Report a side effect' in their own Sathi app. Please don't stop or change a medicine without asking the doctor.";

export class AiController {
  constructor(
    private readonly service: AiService,
    private readonly family: FamilyService,
    private readonly safety?: Pick<MedicationSafetyService, 'reportSideEffect'>,
  ) {}

  /** An elder asks about their own medicines. A linked caregiver gets the same knowledge base, but
   * reference information only: the elder's record isn't read into the answer. */
  askMedicineQuestion: RequestHandler = async (req, res, next) => {
    try {
      if (req.auth!.role === 'CAREGIVER') {
        await this.askAsCaregiver(req, res);
        return;
      }
      const elderId = req.auth!.userId;
      const { query, language, medicineName } = req.body as { query: string; language?: string; medicineName?: string };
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
      const answer = await this.service.askMedicineQuestion(elderId, query, language ?? DEFAULT_LANGUAGE, { medicinePage: { name: medicineName } });
      res.json({ success: true, ...answer });
    } catch (e) {
      next(e);
    }
  };

  private async askAsCaregiver(req: Request, res: Response): Promise<void> {
    const { query, language = DEFAULT_LANGUAGE, elderId: requested, medicineName } = req.body as { query: string; language?: string; elderId?: string; medicineName?: string };
    const elderId = await resolveElderScope(req.auth!, requested, this.family);
    // Fixed text, never the LLM. Nothing is recorded: only the elder reports their own symptoms.
    const emergency = detectEmergency(query).isEmergency;
    if (emergency || isSideEffectStatement(query)) {
      res.json({
        success: true,
        type: 'information',
        response: emergency ? EMERGENCY_INSTRUCTIONS : CAREGIVER_SIDE_EFFECT,
        language: 'en',
        sources: [emergency ? 'medication_safety:emergency' : 'medication_safety:caregiver_guidance'],
        action: null,
        citations: [],
        confidence: null,
        conflicts: [],
      });
      return;
    }
    const answer = await this.service.askMedicineQuestion(elderId, query, language, { usePatientContext: false, medicinePage: { name: medicineName } });
    res.json({ success: true, ...answer });
  }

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
