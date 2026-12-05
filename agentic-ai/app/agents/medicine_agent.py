from app.agents.guardrails import check_guardrails
from app.llm.provider import LlmProvider, with_general_info_disclaimer
from app.rag.chain import generate_grounded_answer
from app.rag.evidence import assess_confidence, citation_for, detect_conflicts, entry_for_chunk
from app.rag.hybrid import detect_intent_sections
from app.rag.retriever import MedicineKnowledgeRetriever, RagUnavailableError
from app.schemas.agents import AgentResponse, Citation
from app.tools.medicine_tool import MedicineContextTool
from app.tools.node_client import ToolError

_ADHERENCE_KEYWORDS = ("taken", "took", "adherence", "missed", "skip")
_GENERAL_INFO_KEYWORDS = (
    "what is", "what's", "side effect", "used for", "purpose of", "why do i take", "what does", "tell me about",
    "cause", "dose", "dosage", "interact", "warning", "precaution", "contraindicat", "overdose", "should not take",
)
_ADHERENCE_WINDOW_DAYS = 30
_TOP_K = 2


def _join(names: list[str]) -> str:
    return names[0] if len(names) == 1 else f"{', '.join(names[:-1])} or {names[-1]}"


class MedicineAgent:
    """Answers an elder's own medicine/adherence questions (grounded in `MedicineContextTool`,
    which Node already authorized), and general medicine questions grounded in the knowledge base.

    Phase 13: deterministic guardrails run first; medicines are identified by generic name, brand,
    synonym or active ingredient (ambiguous questions are answered with a clarifying question);
    retrieval is medicine-specific hybrid search; every answer carries citations (source, edition,
    page, verification status), a deterministic confidence and any source conflicts. Low confidence
    means an honest "I don't have that information", never a guess. Dosage is only ever answered
    from a verified source. The agent can never produce an action (`AgentResponse.action` is None)."""

    def __init__(self, tool: MedicineContextTool, llm: LlmProvider, retriever: MedicineKnowledgeRetriever):
        self._tool = tool
        self._llm = llm
        self._retriever = retriever

    async def answer(self, elder_id: str, query: str, language: str) -> AgentResponse:
        guard = check_guardrails(query)
        if guard is not None:
            return AgentResponse(response=guard.text, language=language, sources=[f"guardrail:{guard.kind}"])

        general_info_answer = self._try_general_info(query, language)
        if general_info_answer is not None:
            return general_info_answer

        try:
            context = await self._tool.run(elder_id)
        except ToolError:
            return AgentResponse(
                response="I couldn't retrieve your medicine information right now. Please try again shortly.",
                language=language,
                sources=[],
            )

        medicines = context.get("medicines", [])
        adherence = context.get("adherence", {})

        if _mentions_adherence(query):
            total_due = adherence.get("totalDue", 0)
            if total_due == 0:
                text = self._llm.compose("medicine_adherence_none", days=_ADHERENCE_WINDOW_DAYS)
            else:
                text = self._llm.compose(
                    "medicine_adherence",
                    days=_ADHERENCE_WINDOW_DAYS,
                    taken=adherence.get("taken", 0),
                    total_due=total_due,
                    taken_rate=adherence.get("takenRate"),
                )
            return AgentResponse(response=text, language=language, sources=["adherence_summary"])

        if not medicines:
            text = self._llm.compose("medicine_none")
            return AgentResponse(response=text, language=language, sources=[])

        medicines_list = ", ".join(f"{m['name']} ({m['dosage']})" for m in medicines)
        text = self._llm.compose("medicine_list", count=len(medicines), medicines_list=medicines_list)
        return AgentResponse(response=text, language=language, sources=["medicines"])

    def _try_general_info(self, query: str, language: str) -> AgentResponse | None:
        """A knowledge-base answer if the query looks like a general-info question about a
        medicine the knowledge base covers; otherwise None (falls through to personal data)."""
        if not _mentions_general_info(query):
            return None

        catalog = self._retriever.catalog
        identification = catalog.identify(query)
        if not identification.found and _mentions_adherence(query):
            return None  # e.g. "did I take my dose?" is about the elder's own data, not a drug
        if not identification.found:
            text = self._llm.compose("medicine_general_info_not_found")
            return AgentResponse(response=text, language=language, sources=[], confidence="low")
        if identification.ambiguous:
            text = (
                f"Your question could be about {_join(identification.names)}. "
                "Which one do you mean? Please ask about one medicine at a time."
            )
            return AgentResponse(response=text, language=language, sources=[], confidence="low")

        match = identification.matches[0]
        intents = detect_intent_sections(query)

        if "dosage" in intents and not any(e.source.verified and "dosage" in e.sections for e in catalog.entries_for(match.medicine_id)):
            text = (
                f"I don't have verified dosage information for {match.name}. Please follow your prescription, "
                "and ask your doctor or pharmacist about the dose."
            )
            return AgentResponse(response=text, language=language, sources=[], confidence="low")

        try:
            scored = self._retriever.hybrid_search(query, [match.medicine_id], intents, k=_TOP_K)
        except RagUnavailableError:
            return AgentResponse(
                response="I couldn't look up medicine information right now. Please try again shortly.",
                language=language,
                sources=[],
            )

        # Dosage text is never used from an unverified source.
        entries = [(s, entry_for_chunk(catalog, s.document.metadata)) for s in scored]
        entries = [(s, e) for s, e in entries if e is not None and not (s.section == "dosage" and not e.source.verified)]
        if not entries:
            text = self._llm.compose("medicine_general_info_unknown", medicine_name=match.name)
            return AgentResponse(response=text, language=language, sources=[], confidence="low")

        vector_scores = [s.vector_score for s, _ in entries if s.vector_score is not None]
        confidence, _reasons = assess_confidence(
            intent_sections=intents,
            retrieved_sections=[s.section for s, _ in entries],
            top_similarity=max(vector_scores) if vector_scores else None,
            lexical_hit=any(s.lexical_score > 0 for s, _ in entries),
            verified=all(e.source.verified for _, e in entries),
            identified_by=match.match_type,
        )
        if confidence == "low":
            text = f"I don't have that specific information about {match.name}. Please ask your doctor or pharmacist."
            return AgentResponse(response=text, language=language, sources=[], confidence="low")

        docs = [s.document for s, _ in entries]
        body, _model_used = generate_grounded_answer(query, docs, self._retriever.chat_model)

        by_section: dict[str, list[tuple[str, str]]] = {}
        for s, e in entries:
            by_section.setdefault(s.section, []).append((e.source.source_name, s.document.page_content))
        conflicts = detect_conflicts(by_section)
        if conflicts:
            body = f"{body} Note: {' '.join(conflicts)}"
        if any(not e.source.verified for _, e in entries):
            body = f"{body} (This comes from a summary that hasn't been clinically verified.)"

        citations = []
        for s, e in entries:
            c = citation_for(e, s.section, s.id)
            citations.append(Citation(**c.as_dict()))
        return AgentResponse(
            response=with_general_info_disclaimer(body),
            language=language,
            sources=[f"knowledge_base:{s.id}" for s, _ in entries],
            citations=citations,
            confidence=confidence,
            conflicts=conflicts,
        )


def _mentions_adherence(query: str) -> bool:
    lowered = query.lower()
    return any(keyword in lowered for keyword in _ADHERENCE_KEYWORDS)


def _mentions_general_info(query: str) -> bool:
    lowered = query.lower()
    return any(keyword in lowered for keyword in _GENERAL_INFO_KEYWORDS)
