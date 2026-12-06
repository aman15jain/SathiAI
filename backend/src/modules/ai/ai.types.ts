import type { KnowledgeInteractionMention, KnowledgeMedicineRef, KnowledgeSideEffectMatch } from '../medicationSafety/medicationSafety.types';

/** The AI response contract (spec section 26) — shared by voice (Phase 7, deterministic) and this
 *  module (Phase 8, agent-produced). `action` is always null here: Phase 8's agents are read-only
 *  and informational, never allowed to trigger a real-world action (docs/ai-architecture.md rule 3). */
export interface AiAnswer {
  type: 'information' | 'action';
  response: string;
  /** The same answer without the written source reference, for reading aloud. */
  spoken?: string | null;
  /** Only the model-written conversation part: the part that may be remembered as chat. */
  chatText?: string | null;
  language: string;
  sources: string[];
  action: null;
  /** Phase 13: structured citations for knowledge-base answers (empty for personal-data answers). */
  citations?: InformationCitation[];
  /** Phase 13: deterministic retrieval confidence; null when no retrieval happened. */
  confidence?: 'high' | 'medium' | 'low' | null;
  /** Phase 13: explicit disagreements between sources. */
  conflicts?: string[];
}

/** One earlier turn of free conversation. Never app data such as doses or readings. */
export interface ChatTurn {
  role: 'user' | 'assistant';
  text: string;
}

export interface AskOptions {
  history?: ChatTurn[];
  /** False for a caregiver: reference information only, no elder record is read. */
  usePatientContext?: boolean;
}

export interface MedicineAskOptions {
  /** False for a caregiver: reference information only, no elder record is read. */
  usePatientContext?: boolean;
  /** Set for "Ask Sathi AI about this medicine": a knowledge-base answer worded by Gemini only. */
  medicinePage?: { name?: string };
}

/** What Node tells the AI service about a medicine. Names only — no personal data. */
export interface MedicineDescriptor {
  name: string;
  genericName: string | null;
  brandName: string | null;
  ingredients: string[];
}

export interface InformationCitation {
  sourceId: string;
  sourceName: string;
  edition: string | null;
  page: string | null;
  section: string | null;
  verificationStatus: 'verified' | 'unverified';
  /** Provenance (e.g. "United States" for FDA labels, which are not Indian prescribing approval). */
  jurisdiction?: string | null;
  publicationDate?: string | null;
  version?: string | null;
  url?: string | null;
  notice?: string | null;
}

export interface InformationSection {
  key: string;
  title: string;
  available: boolean;
  text: string | null;
  citations: InformationCitation[];
  /** Why a section is unavailable or limited (e.g. "No verified dosage information"). */
  note: string | null;
}

/** Phase 13: evidence-backed medicine information. Every `text` is source text from the
 * knowledge base (never model-written), with citations; missing sections stay unavailable. */
export interface MedicineInformation {
  matched: boolean;
  ambiguous: boolean;
  candidates: string[];
  matchedEntries: { name: string; matchType: string }[];
  sections: InformationSection[];
  confidence: 'high' | 'medium' | 'low';
  conflicts: string[];
  disclaimer: string;
  message: string | null;
}

export interface AiOrchestratorClient {
  askMedicineQuestion(elderId: string, query: string, language: string, options?: MedicineAskOptions): Promise<AiAnswer>;
  getCaregiverInsight(elderId: string, language: string): Promise<AiAnswer>;
  /** Natural conversation (no personal data). A medicine question sent here is still answered by the
   * medicine RAG pipeline: the AI service enforces that. Used by the assistant's fallback. */
  askGeneralQuestion(elderId: string, query: string, language: string, options?: AskOptions): Promise<AiAnswer>;
  /** Phase 13: structured, cited knowledge-base information for one medicine. */
  getMedicineInformation(elderId: string, medicine: MedicineDescriptor, language: string): Promise<MedicineInformation>;
  /** Phase 13: where reported symptoms appear in knowledge-base side-effect text (no LLM). */
  findSideEffectMentions(
    elderId: string,
    medicines: (MedicineDescriptor & { id: string })[],
    symptoms: { id: string; label: string; synonyms: string[] }[],
  ): Promise<KnowledgeSideEffectMatch[]>;
  /** Phase 17: label-documented interaction mentions between the given medicines (no LLM). */
  findInteractionMentions(elderId: string, medicines: KnowledgeMedicineRef[]): Promise<KnowledgeInteractionMention[]>;
}
