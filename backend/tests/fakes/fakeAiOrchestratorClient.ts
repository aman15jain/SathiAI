import { AppError } from '../../src/common/errors/AppError';
import type { AiAnswer, AiOrchestratorClient, AskOptions, MedicineAskOptions, MedicineDescriptor, MedicineInformation } from '../../src/modules/ai/ai.types';
import type { KnowledgeInteractionMention, KnowledgeSideEffectMatch } from '../../src/modules/medicationSafety/medicationSafety.types';

/** Records what Node sent it and returns a settable canned answer — Python is never called in tests. */
export class FakeAiOrchestratorClient implements AiOrchestratorClient {
  lastElderId: string | null = null;
  lastQuery: string | null = null;
  lastLanguage: string | null = null;
  answerToReturn: AiAnswer = {
    type: 'information',
    response: 'This is a placeholder answer.',
    language: 'en',
    sources: [],
    action: null,
  };

  lastMedicineOptions: MedicineAskOptions | undefined;

  async askMedicineQuestion(elderId: string, query: string, language: string, options?: MedicineAskOptions): Promise<AiAnswer> {
    this.lastMedicineOptions = options;
    if (this.failGeneralQuestion) throw AppError.serviceUnavailable('AI service unavailable');
    this.lastElderId = elderId;
    this.lastQuery = query;
    this.lastLanguage = language;
    return this.answerToReturn;
  }

  lastGeneralQuery: string | null = null;
  lastGeneralOptions: AskOptions | undefined;
  /** Phase 16: simulate the AI service being down. */
  failGeneralQuestion = false;

  async askGeneralQuestion(elderId: string, query: string, language: string, options?: AskOptions): Promise<AiAnswer> {
    if (this.failGeneralQuestion) throw AppError.serviceUnavailable('AI service unavailable');
    this.lastElderId = elderId;
    this.lastGeneralQuery = query;
    this.lastGeneralOptions = options;
    this.lastLanguage = language;
    return this.answerToReturn;
  }

  async getCaregiverInsight(elderId: string, language: string): Promise<AiAnswer> {
    this.lastElderId = elderId;
    this.lastQuery = null;
    this.lastLanguage = language;
    return this.answerToReturn;
  }

  // --- Phase 13 ---
  lastMedicineDescriptor: MedicineDescriptor | null = null;
  informationToReturn: MedicineInformation = {
    matched: true,
    ambiguous: false,
    candidates: [],
    matchedEntries: [{ name: 'Placeholder', matchType: 'generic' }],
    sections: [],
    confidence: 'medium',
    conflicts: [],
    disclaimer: 'General information, not medical advice.',
    message: null,
  };
  /** When true, AI calls fail the way the real client does when Python is down. */
  unavailable = false;
  sideEffectMatchesToReturn: KnowledgeSideEffectMatch[] = [];
  sideEffectLookups = 0;

  async getMedicineInformation(elderId: string, medicine: MedicineDescriptor, _language: string): Promise<MedicineInformation> {
    this.lastElderId = elderId;
    this.lastMedicineDescriptor = medicine;
    if (this.unavailable) throw AppError.serviceUnavailable('The AI assistant is unavailable right now. Please try again shortly.');
    return this.informationToReturn;
  }

  async findSideEffectMentions(): Promise<KnowledgeSideEffectMatch[]> {
    this.sideEffectLookups += 1;
    if (this.unavailable) throw AppError.serviceUnavailable('unavailable');
    return this.sideEffectMatchesToReturn;
  }

  // --- Phase 17 ---
  interactionMentionsToReturn: KnowledgeInteractionMention[] = [];
  interactionLookups = 0;

  async findInteractionMentions(): Promise<KnowledgeInteractionMention[]> {
    this.interactionLookups += 1;
    if (this.unavailable) throw AppError.serviceUnavailable('unavailable');
    return this.interactionMentionsToReturn;
  }
}
