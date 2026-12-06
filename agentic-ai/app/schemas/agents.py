from typing import Literal

from pydantic import BaseModel, Field


class MedicineDescriptor(BaseModel):
    """What Node tells us about one of the elder's medicines: names only, no personal data."""

    id: str | None = Field(default=None, max_length=64)
    name: str = Field(max_length=160)
    generic_name: str | None = Field(default=None, max_length=160)
    brand_name: str | None = Field(default=None, max_length=160)
    ingredients: list[str] = Field(default_factory=list, max_length=10)


class SymptomTerm(BaseModel):
    id: str = Field(max_length=40)
    label: str = Field(max_length=80)
    synonyms: list[str] = Field(default_factory=list, max_length=20)


class ChatTurn(BaseModel):
    role: Literal["user", "assistant"]
    text: str = Field(max_length=2000)


class AgentRequest(BaseModel):
    elder_id: str
    mode: Literal["medicine_query", "caregiver_insight", "general_question", "medicine_information", "side_effect_lookup", "interaction_lookup"]
    query: str | None = None
    language: str = "en"
    #: general_question mode: earlier general-chat turns, oldest first (never app data).
    history: list[ChatTurn] = Field(default_factory=list, max_length=12)
    #: False for a caregiver's question: reference information only, no elder record is read.
    use_patient_context: bool = True
    #: medicine_query mode: asked in "Ask Sathi AI about this medicine" (`medicine` = the open one).
    #: Always a knowledge-base answer, worded by Gemini only, whatever CHAT_PROVIDER says.
    medicine_page: bool = False
    #: medicine_information mode, and medicine_query with medicine_page.
    medicine: MedicineDescriptor | None = None
    #: side_effect_lookup mode.
    medicines: list[MedicineDescriptor] = Field(default_factory=list, max_length=30)
    symptoms: list[SymptomTerm] = Field(default_factory=list, max_length=20)


class Citation(BaseModel):
    source_id: str
    source_name: str
    edition: str | None = None
    page: str | None = None
    section: str | None = None
    verification_status: Literal["verified", "unverified"]
    jurisdiction: str | None = None
    publication_date: str | None = None
    version: str | None = None
    url: str | None = None
    notice: str | None = None
    chapter: str | None = None


class InformationSection(BaseModel):
    key: str
    title: str
    available: bool
    text: str | None = None
    citations: list[Citation] = Field(default_factory=list)
    note: str | None = None


class MedicineInformation(BaseModel):
    matched: bool
    ambiguous: bool = False
    candidates: list[str] = Field(default_factory=list)
    matched_entries: list[dict] = Field(default_factory=list)
    sections: list[InformationSection] = Field(default_factory=list)
    confidence: Literal["high", "medium", "low"]
    conflicts: list[str] = Field(default_factory=list)
    disclaimer: str
    message: str | None = None


class SideEffectMatch(BaseModel):
    medicine_id: str
    symptom_id: str
    excerpt: str
    citation: Citation


class InteractionMention(BaseModel):
    """One of the elder's medicines whose label text names another of their medicines. Evidence for
    a person to check (unverified unless the source is verified) — not an interaction verdict."""

    medicine_id: str
    other_medicine_id: str
    matched_term: str
    excerpt: str
    citation: Citation


class SafetySnapshot(BaseModel):
    """The deterministic safety engine's result as Node computed it — passed through, never re-judged."""

    status: str | None = None
    status_label: str | None = None
    open_concerns: list[dict] = Field(default_factory=list)
    caveat: str | None = None


class AgentResponse(BaseModel):
    success: bool = True
    type: Literal["information", "action"] = "information"
    response: str
    #: The same answer without the written source reference, for reading aloud.
    spoken_response: str | None = None
    #: Only the model-written conversation part, safe to send back as history (no personal data).
    chat_text: str | None = None
    language: str
    sources: list[str] = Field(default_factory=list)
    # Agents are read-only: they never produce an action for Flutter to execute. Typed `None`, not
    # Optional[Action], so no code path — and no prompt — can set it.
    action: None = None
    # Phase 13 (all optional / additive):
    citations: list[Citation] = Field(default_factory=list)
    confidence: Literal["high", "medium", "low"] | None = None
    conflicts: list[str] = Field(default_factory=list)
    information: MedicineInformation | None = None
    side_effect_matches: list[SideEffectMatch] = Field(default_factory=list)
    # Phase 17 (all optional / additive):
    interaction_mentions: list[InteractionMention] = Field(default_factory=list)
    #: Which categories of the elder's own data the answer used (transparency; no values).
    patient_context_used: list[str] = Field(default_factory=list)
    safety: SafetySnapshot | None = None
