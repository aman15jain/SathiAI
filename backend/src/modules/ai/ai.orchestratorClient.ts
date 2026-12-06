import { env } from '../../config/env';
import { AppError } from '../../common/errors/AppError';
import type { KnowledgeInteractionMention, KnowledgeMedicineRef, KnowledgeSideEffectMatch } from '../medicationSafety/medicationSafety.types';
import type { AiAnswer, AiOrchestratorClient, AskOptions, InformationCitation, MedicineAskOptions, MedicineDescriptor, MedicineInformation } from './ai.types';

interface HttpCitation {
  source_id: string;
  source_name: string;
  edition: string | null;
  page: string | null;
  section: string | null;
  verification_status: 'verified' | 'unverified';
  jurisdiction?: string | null;
  publication_date?: string | null;
  version?: string | null;
  url?: string | null;
  notice?: string | null;
}

interface AgentHttpResponse {
  success: boolean;
  type: 'information' | 'action';
  response: string;
  spoken_response?: string | null;
  chat_text?: string | null;
  language: string;
  sources: string[];
  action: null;
  citations?: HttpCitation[];
  confidence?: 'high' | 'medium' | 'low' | null;
  conflicts?: string[];
  information?: {
    matched: boolean;
    ambiguous: boolean;
    candidates: string[];
    matched_entries: { name: string; match_type: string }[];
    sections: { key: string; title: string; available: boolean; text: string | null; citations: HttpCitation[]; note: string | null }[];
    confidence: 'high' | 'medium' | 'low';
    conflicts: string[];
    disclaimer: string;
    message: string | null;
  } | null;
  side_effect_matches?: {
    medicine_id: string;
    symptom_id: string;
    excerpt: string;
    citation: HttpCitation;
  }[];
  interaction_mentions?: {
    medicine_id: string;
    other_medicine_id: string;
    matched_term: string;
    excerpt: string;
    citation: HttpCitation;
  }[];
}

const UNAVAILABLE = 'The AI assistant is unavailable right now. Please try again shortly.';

function toCitation(c: HttpCitation): InformationCitation {
  return {
    sourceId: c.source_id,
    sourceName: c.source_name,
    edition: c.edition,
    page: c.page,
    section: c.section,
    verificationStatus: c.verification_status === 'verified' ? 'verified' : 'unverified',
    jurisdiction: c.jurisdiction ?? null,
    publicationDate: c.publication_date ?? null,
    version: c.version ?? null,
    url: c.url ?? null,
    notice: c.notice ?? null,
  };
}

function descriptorBody(m: MedicineDescriptor) {
  return { name: m.name, generic_name: m.genericName, brand_name: m.brandName, ingredients: m.ingredients };
}

/** Node -> Python only; never called from Flutter. Mirrors `HttpAiClient` (services/aiClient.ts). */
export class HttpAiOrchestratorClient implements AiOrchestratorClient {
  constructor(
    private readonly baseUrl = env.AI_SERVICE_URL,
    private readonly timeoutMs = env.AI_SERVICE_TIMEOUT_MS,
    private readonly apiKey = env.AI_SERVICE_API_KEY,
  ) {}

  private async call(body: Record<string, unknown>): Promise<AgentHttpResponse> {
    let res: Response;
    try {
      res = await fetch(new URL('/agents/respond', this.baseUrl), {
        method: 'POST',
        headers: { 'content-type': 'application/json', ...(this.apiKey ? { 'x-internal-api-key': this.apiKey } : {}) },
        body: JSON.stringify(body),
        signal: AbortSignal.timeout(this.timeoutMs),
      });
    } catch {
      throw AppError.serviceUnavailable(UNAVAILABLE);
    }
    if (!res.ok) throw AppError.serviceUnavailable(UNAVAILABLE);
    return (await res.json()) as AgentHttpResponse;
  }

  private async respond(body: Record<string, unknown>): Promise<AiAnswer> {
    const data = await this.call(body);
    // `action` is forced to null whatever the service returned: agents can never trigger actions.
    return {
      type: 'information',
      response: data.response,
      spoken: data.spoken_response ?? null,
      chatText: data.chat_text ?? null,
      language: data.language,
      sources: data.sources,
      action: null,
      citations: (data.citations ?? []).map(toCitation),
      confidence: data.confidence ?? null,
      conflicts: data.conflicts ?? [],
    };
  }

  askMedicineQuestion(elderId: string, query: string, language: string, options: MedicineAskOptions = {}): Promise<AiAnswer> {
    const page = options.medicinePage;
    return this.respond({
      elder_id: elderId,
      mode: 'medicine_query',
      query,
      language,
      use_patient_context: options.usePatientContext ?? true,
      ...(page ? { medicine_page: true, medicine: page.name ? { name: page.name } : null } : {}),
    });
  }

  askGeneralQuestion(elderId: string, query: string, language: string, options: AskOptions = {}): Promise<AiAnswer> {
    return this.respond({
      elder_id: elderId,
      mode: 'general_question',
      query,
      language,
      history: options.history ?? [],
      use_patient_context: options.usePatientContext ?? true,
    });
  }

  getCaregiverInsight(elderId: string, language: string): Promise<AiAnswer> {
    return this.respond({ elder_id: elderId, mode: 'caregiver_insight', language });
  }

  async getMedicineInformation(elderId: string, medicine: MedicineDescriptor, language: string): Promise<MedicineInformation> {
    const data = await this.call({ elder_id: elderId, mode: 'medicine_information', medicine: descriptorBody(medicine), language });
    const info = data.information;
    if (!info) throw AppError.serviceUnavailable(UNAVAILABLE);
    return {
      matched: info.matched,
      ambiguous: info.ambiguous,
      candidates: info.candidates,
      matchedEntries: info.matched_entries.map((e) => ({ name: e.name, matchType: e.match_type })),
      sections: info.sections.map((s) => ({ ...s, citations: s.citations.map(toCitation) })),
      confidence: info.confidence,
      conflicts: info.conflicts,
      disclaimer: info.disclaimer,
      message: info.message,
    };
  }

  async findSideEffectMentions(
    elderId: string,
    medicines: (MedicineDescriptor & { id: string })[],
    symptoms: { id: string; label: string; synonyms: string[] }[],
  ): Promise<KnowledgeSideEffectMatch[]> {
    const data = await this.call({
      elder_id: elderId,
      mode: 'side_effect_lookup',
      medicines: medicines.map((m) => ({ id: m.id, ...descriptorBody(m) })),
      symptoms,
      language: 'en',
    });
    return (data.side_effect_matches ?? []).map((m) => ({
      medicineId: m.medicine_id,
      symptomId: m.symptom_id,
      excerpt: m.excerpt,
      sourceName: m.citation.source_name,
      edition: m.citation.edition,
      page: m.citation.page,
      section: m.citation.section,
      verificationStatus: m.citation.verification_status === 'verified' ? 'verified' : 'unverified',
    }));
  }

  async findInteractionMentions(elderId: string, medicines: KnowledgeMedicineRef[]): Promise<KnowledgeInteractionMention[]> {
    const data = await this.call({
      elder_id: elderId,
      mode: 'interaction_lookup',
      medicines: medicines.map((m) => ({ id: m.id, ...descriptorBody(m) })),
      language: 'en',
    });
    return (data.interaction_mentions ?? []).map((m) => ({
      medicineId: m.medicine_id,
      otherMedicineId: m.other_medicine_id,
      matchedTerm: m.matched_term,
      excerpt: m.excerpt,
      sourceName: m.citation.source_name,
      edition: m.citation.edition,
      section: m.citation.section,
      jurisdiction: m.citation.jurisdiction ?? null,
      url: m.citation.url ?? null,
      verificationStatus: m.citation.verification_status === 'verified' ? 'verified' : 'unverified',
    }));
  }
}

/** Adapts the orchestrator client to the safety module's optional knowledge lookup. */
export function sideEffectKnowledgeFrom(client: AiOrchestratorClient) {
  return {
    findLabelInteractions: (elderId: string, medicines: KnowledgeMedicineRef[]) => client.findInteractionMentions(elderId, medicines),
    findDocumentedSideEffects: (
      elderId: string,
      medicines: { id: string; name: string; genericName: string | null; brandName: string | null; ingredients: string[] }[],
      symptoms: { id: string; label: string; synonyms: string[] }[],
    ) => client.findSideEffectMentions(elderId, medicines, symptoms),
  };
}
