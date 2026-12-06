import asyncio
import re

from langchain_core.language_models import BaseChatModel

from app.agents.guardrails import check_guardrails
from app.agents.indian_brands import find_brands
from app.agents.known_names import known_names_in
from app.agents.language_cues import with_english_cues
from app.agents.medicine_information import find_label_interactions
from app.agents.patient_context import (
    ElderMedicine,
    allergy_lines,
    concern_lines,
    context_used,
    elder_medicines,
    join_names,
    lang_of,
    medicine_for_catalog_id,
    medicines_named_in,
    missing_lines,
    personal_lines,
    t,
)
from app.llm.provider import LlmProvider, with_general_info_disclaimer
from app.rag.chain import generate_grounded_answer
from app.rag.evidence import WEAK_SIMILARITY, assess_confidence, citation_for, citation_from_metadata, detect_conflicts, entry_for_chunk
from app.rag.hybrid import detect_intent_sections
from app.rag.knowledge import Identification, KnowledgeEntry, MedicineMatch
from app.rag.retriever import MedicineKnowledgeRetriever, RagUnavailableError
from app.rag.topics import focus, route_topics
from app.schemas.agents import AgentResponse, Citation, InteractionMention, MedicineDescriptor, SafetySnapshot
from app.tools.medication_context_tool import MedicationSafetyContextTool
from app.tools.medicine_tool import MedicineContextTool
from app.tools.node_client import ToolError

_BRAND_CONTAINS = {
    "en": "{brand} usually contains {names}. Please check the name printed on your strip.",
    "hi": "{brand} में आम तौर पर {names} होता है। कृपया अपनी पत्ती पर लिखा नाम देख लें।",
    "hinglish": "{brand} mein aam taur par {names} hota hai. Please apni strip par likha naam dekh lein.",
}
_BRAND_COMBINED = {
    "en": "This {brand} may contain more than one medicine. Please read me the ingredient names printed on the strip, and I'll tell you about them.",
    "hi": "इस {brand} में एक से ज़्यादा दवाएँ हो सकती हैं। पत्ती पर लिखे दवा के नाम मुझे पढ़कर बताइए, फिर मैं उनके बारे में बताऊँगा।",
    "hinglish": "Is {brand} mein ek se zyada dawaiyan ho sakti hain. Strip par likhe dawai ke naam mujhe padhkar bataiye, phir main unke baare mein bataunga.",
}
_NO_INFORMATION = {
    "en": "I don't have general information about {names} yet. Please ask your doctor or pharmacist.",
    "hi": "मेरे पास अभी {names} के बारे में और जानकारी नहीं है। कृपया अपने डॉक्टर या फार्मासिस्ट से पूछें।",
    "hinglish": "Mere paas abhi {names} ke baare mein aur jaankari nahi hai. Please apne doctor ya pharmacist se poochhiye.",
}
_TELL_ME_THE_NAME = {
    "en": "Which medicine do you mean? Please tell me the name printed on the strip, and I'll tell you about it.",
    "hi": "आप किस दवा के बारे में पूछ रहे हैं? पत्ती पर लिखा नाम बताइए, फिर मैं उसके बारे में बताऊँगा।",
    "hinglish": "Aap kis dawai ke baare mein pooch rahe hain? Strip par likha naam bataiye, phir main uske baare mein bataunga.",
}
#: "What is Dolo?", "पैरासिटामोल क्या है": answered with what it is for.
_WHAT_IS = re.compile(r"\b(what is|what's|tell me about|kya (hai|hota|hoti))\b|क्या (है|होता|होती)", re.I)
#: "Have I taken it today?", unlike "can it be taken with food?".
_DOSE_HISTORY = re.compile(r"(did|have|has|how (many|often))", re.I)
_ADHERENCE_KEYWORDS = ("taken", "took", "adherence", "missed", "skip")
_GENERAL_INFO_KEYWORDS = (
    "what is", "what's", "side effect", "used for", "purpose of", "why do i take", "what does", "tell me about",
    "cause", "dose", "dosage", "interact", "warning", "precaution", "contraindicat", "overdose", "should not take",
    "together", "combine", "kidney", "liver", "elderly", "older adult", "renal", "hepatic", "pregnan", "breastfeed",
    "lactation", "storage", "store ", "dispos", "expired", "poison", "banned", "reference", "formulary", "allerg",
)
_ADHERENCE_WINDOW_DAYS = 30
_TOP_K = 2
#: "Do any of my medicines interact?" — asked about the elder's medicines as a group.
_ALL_MY_MEDICINES = re.compile(r"\b(my (medicines|medications|tablets|pills)|any of my|all my|meri dawai|meri dawaiyan|मेरी दवा)", re.I)


def _join(names: list[str]) -> str:
    return names[0] if len(names) == 1 else f"{', '.join(names[:-1])} or {names[-1]}"


def _descriptor(m: ElderMedicine) -> MedicineDescriptor:
    return MedicineDescriptor(id=m.id, name=m.name, generic_name=m.generic_name, brand_name=m.brand_name, ingredients=list(m.ingredients))


def _source_line(medicine: str, used: list[tuple[KnowledgeEntry, str]]) -> str:
    """Book/label name, edition, exact PDF page and chapter (paginated sources) or label section of
    each source used, stated in the answer itself."""
    parts: dict[str, list[str]] = {}
    heads: dict[str, str] = {}
    for e, section in used:
        key = e.source.source_id + (e.source.edition or "")
        head = f"{e.source.source_name}" + (f", {e.source.edition}" if e.source.edition else "")
        if e.source.jurisdiction == "United States":
            head += " (US labelling, not an Indian prescribing approval)"
        heads[key] = head
        page = e.page_for(section)
        where = f"PDF page {page}" if page else f"label section: {section.replace('_', ' ')}"
        if page and e.chapter_for(section):
            where += f", {e.chapter_for(section)}"
        if where not in parts.setdefault(key, []):
            parts[key].append(where)
    return f"Source for {medicine}: " + "; ".join(f"{heads[k]} — {', '.join(v)}" for k, v in parts.items()) + "." if parts else ""


class MedicineAgent:
    """Answers an elder's medicine questions by combining two things, and never letting a model
    decide either:

    1. what an authorised medical reference says (knowledge-base retrieval: hybrid pgvector + BM25,
       cited with source, edition, jurisdiction and verification status), and
    2. what is actually recorded for THIS elder (fetched from Node at question time through a fixed,
       internal-key-protected tool: medicines, prescriptions, confirmed dose history, allergies, the
       deterministic safety engine's open alerts, missing information).

    Deterministic guardrails run first. The chat model (Sarvam or Gemini) may only reword the
    retrieved reference text, and its output is discarded if it adds a number, a safety claim or a causal claim. The personal facts and
    safety-engine results are appended afterwards as fixed text, so a model can never change them.
    Dosage is only ever answered from a verified source or the elder's own recorded prescription.
    The agent can never produce an action (`AgentResponse.action` is None)."""

    def __init__(
        self,
        tool: MedicineContextTool,
        llm: LlmProvider,
        retriever: MedicineKnowledgeRetriever,
        context_tool: MedicationSafetyContextTool | None = None,
        chat_model: BaseChatModel | None = None,
        medicine_page: bool = False,
    ):
        self._tool = tool
        self._llm = llm
        self._retriever = retriever
        self._context_tool = context_tool
        self._chat_model = chat_model
        self._medicine_page = medicine_page

    async def answer_about(self, elder_id: str, query: str, language: str, medicine: MedicineDescriptor | None, use_patient_context: bool) -> AgentResponse:
        """A question typed on one medicine's page: "can it be taken with food?" means that medicine."""
        if medicine is not None and not (_mentions_adherence(query) and _DOSE_HISTORY.search(query)):
            if not (self._retriever.catalog.identify(query).found or find_brands(query) or known_names_in(query)):
                query = f"{query.rstrip(' ?')} ({medicine.generic_name or medicine.name})?"
        result = await self.try_information(elder_id, query, language, use_patient_context)
        if result is not None:
            return result
        if use_patient_context:
            return await self.answer(elder_id, query, language)
        return AgentResponse(response=self._llm.compose("medicine_general_info_not_found"), language=language, sources=[], confidence="low")

    async def answer_information(self, elder_id: str, query: str, language: str, use_patient_context: bool = True) -> AgentResponse:
        """A medicine question asked in conversation: the same guardrails, retrieval, validation and
        patient context as `answer`, but never the elder's medicine list as the reply."""
        result = await self.try_information(elder_id, query, language, use_patient_context)
        return result or AgentResponse(response=self._llm.compose("medicine_general_info_not_found"), language=language, sources=[], confidence="low")

    async def try_information(self, elder_id: str, query: str, language: str, use_patient_context: bool = True, talk: bool = False) -> AgentResponse | None:
        """As `answer_information`. With talk=True, None when the question mentions medicines but asks
        nothing the knowledge base could answer ("my medicine is finished")."""
        guard = check_guardrails(query, lang_of(language))
        if guard is not None:
            return AgentResponse(response=guard.text, language=language, sources=[f"guardrail:{guard.kind}"])
        context = await self._load_context(elder_id) if use_patient_context else None
        return await asyncio.to_thread(self._try_general_info, with_english_cues(query), language, context, talk)

    async def answer(self, elder_id: str, query: str, language: str) -> AgentResponse:
        guard = check_guardrails(query, lang_of(language))
        if guard is not None:
            return AgentResponse(response=guard.text, language=language, sources=[f"guardrail:{guard.kind}"])

        query = with_english_cues(query)
        if _mentions_general_info(query):
            context = await self._load_context(elder_id)
            # In a thread: retrieval and the model call block, and other requests must keep running.
            general_info_answer = await asyncio.to_thread(self._try_general_info, query, language, context)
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

    async def _load_context(self, elder_id: str) -> dict | None:
        """The elder's structured medication context, or None (no tool configured, or Node down —
        then the answer is reference-only and says nothing about the elder)."""
        if self._context_tool is None:
            return None
        try:
            return await self._context_tool.run(elder_id)
        except ToolError:
            return None

    @staticmethod
    def _safety(context: dict | None, med: ElderMedicine | None) -> SafetySnapshot | None:
        safety = (context or {}).get("safety")
        if not safety:
            return None
        concerns = safety.get("openConcerns") or []
        if med is not None:
            concerns = [c for c in concerns if c.get("medicineId") == med.id or med.name.lower() in (c.get("title") or "").lower()]
        return SafetySnapshot(status=safety.get("status"), status_label=safety.get("statusLabel"), open_concerns=concerns, caveat=safety.get("caveat"))

    def _interactions(self, context: dict | None, meds: list[ElderMedicine], focus: ElderMedicine | None) -> list[InteractionMention]:
        if not context or len(meds) < 2:
            return []
        mentions = find_label_interactions(self._retriever.catalog, [_descriptor(m) for m in meds])
        if focus is not None:
            mentions = [m for m in mentions if focus.id in (m.medicine_id, m.other_medicine_id)]
        return mentions

    def _interaction_lines(self, mentions: list[InteractionMention], meds: list[ElderMedicine], lang: str) -> list[str]:
        names = {m.id: m.name for m in meds}
        return [
            t("interaction", lang, source=m.citation.source_name, a=names.get(m.medicine_id, ""), term=m.matched_term, b=names.get(m.other_medicine_id, ""), excerpt=m.excerpt)
            for m in mentions
        ]

    def _try_general_info(self, query: str, language: str, context: dict | None = None, talk: bool = False) -> AgentResponse | None:
        """Looks a well-known Indian brand ("Dolo 650") up by its generic name. A brand in the elder's own
        list is left alone: what their record says it contains counts for more."""
        brands = find_brands(query)
        catalog = self._retriever.catalog
        lang = lang_of(language)
        named = medicines_named_in(query, elder_medicines(catalog, context))
        if self._medicine_page:
            # Saved only as "Dolo": the record doesn't say what it contains, so the brand list does.
            named = [m for m in named if m.catalog_ids or m.generic_name or m.ingredients]
        own = bool(named)
        if not brands or own:
            names = [] if own or catalog.identify(query).found or _mentions_adherence(query) else known_names_in(query)
            if names:
                text = _NO_INFORMATION[lang].format(names=join_names(names, lang))
                return AgentResponse(response=text, language=language, sources=[], confidence="low")
            return self._general_info(query, language, context, talk)
        combined = next((b for b in brands if b.combined), None)
        if combined:
            return AgentResponse(response=_BRAND_COMBINED[lang].format(brand=combined.name), language=language, sources=["brand_names"], confidence="low")
        generics = list(dict.fromkeys(g for b in brands for g in b.generics))
        intro = " ".join(_BRAND_CONTAINS[lang].format(brand=b.name, names=join_names(list(b.generics), lang)) for b in brands)
        unknown = [g for g in generics if not catalog.identify(g).found]
        if unknown:
            text = f"{intro} {_NO_INFORMATION[lang].format(names=join_names(unknown, lang))}"
            return AgentResponse(response=text, language=language, sources=["brand_names"], confidence="low")
        answer = self._general_info(f"{query} ({' '.join(generics)})", language, context, talk)
        if answer is None:
            return None
        spoken = f"{intro} {answer.spoken_response}" if answer.spoken_response else None
        return answer.model_copy(update={"response": f"{intro} {answer.response}", "spoken_response": spoken, "sources": ["brand_names", *answer.sources]})

    def _general_info(self, query: str, language: str, context: dict | None = None, talk: bool = False) -> AgentResponse | None:
        """A knowledge-base answer, enriched with the elder's own recorded data when available.
        None falls through to the personal-data answers (medicine list / adherence)."""
        lang = lang_of(language)
        catalog = self._retriever.catalog
        meds = elder_medicines(catalog, context)
        identification = catalog.identify(query)
        named_own = medicines_named_in(query, meds)

        if not identification.found and _mentions_adherence(query) and not named_own:
            return None  # e.g. "did I take my dose?" is about the elder's own data, not a drug

        # The elder may call a medicine by its Indian brand or their own name ("my Glycomet"): resolve it
        # through the generic name / ingredients recorded for it.
        if not identification.found and named_own:
            own = named_own[0]
            if len(named_own) > 1:
                text = (
                    f"Your question could be about {_join([m.name for m in named_own])}. "
                    "Which one do you mean? Please ask about one medicine at a time."
                )
                return AgentResponse(response=text, language=language, sources=[], confidence="low")
            if not own.catalog_ids:
                lines = [t("no_reference", lang, name=own.name), *personal_lines(own, context or {}, lang), *concern_lines(own, context or {}, lang)]
                lines += missing_lines(query, own, context or {}, lang)
                return AgentResponse(
                    response=" ".join(lines),
                    language=language,
                    sources=["elder_context:medicines"],
                    confidence="low",
                    patient_context_used=context_used(context, medicines=True, doses=True, safety=True),
                    safety=self._safety(context, own),
                )
            cid = own.catalog_ids[0]
            identification = Identification([MedicineMatch(cid, catalog.display_name(cid), own.name, "generic" if (own.generic_name or own.ingredients) else "name")])

        intents = detect_intent_sections(query)

        if not identification.found and not named_own:
            topics = route_topics(query, self._retriever.topics)
            if topics and not (_ALL_MY_MEDICINES.search(query) and context):
                return self._topic_answer(query, language, topics)

        if not identification.found:
            if context and meds and "interactions" in intents and _ALL_MY_MEDICINES.search(query):
                return self._all_medicines_interactions(meds, context, language)
            if talk and not intents and not _mentions_general_info(query):
                return None
            if context and meds:
                text = t("which_medicine", lang, names=join_names([m.name for m in meds], lang))
                return AgentResponse(response=text, language=language, sources=["elder_context:medicines"], confidence="low",
                                     patient_context_used=context_used(context, medicines=True))
            text = _TELL_ME_THE_NAME[lang] if talk else self._llm.compose("medicine_general_info_not_found")
            return AgentResponse(response=text, language=language, sources=[], confidence="low")
        if identification.ambiguous:
            text = (
                f"Your question could be about {_join(identification.names)}. "
                "Which one do you mean? Please ask about one medicine at a time."
            )
            return AgentResponse(response=text, language=language, sources=[], confidence="low")

        match = identification.matches[0]
        if not intents and _WHAT_IS.search(query) and any("uses" in e.sections for e in catalog.entries_for(match.medicine_id)):
            intents = ["uses"]
        own = medicine_for_catalog_id(meds, match.medicine_id)

        if "dosage" in intents and not any(e.source.verified and "dosage" in e.sections for e in catalog.entries_for(match.medicine_id)):
            if own is not None:
                # The elder's own recorded prescription (system data), never a reference dose.
                lines = [*personal_lines(own, context or {}, lang), t("dosage_from_prescription", lang), *concern_lines(own, context or {}, lang)]
                return AgentResponse(
                    response=" ".join(lines),
                    language=language,
                    sources=["elder_context:prescription", "elder_context:dose_history"],
                    confidence="medium",
                    patient_context_used=context_used(context, medicines=True, doses=True, safety=True),
                    safety=self._safety(context, own),
                )
            text = (
                f"I don't have verified dosage information for {match.name}. Please follow your prescription, "
                "and ask your doctor or pharmacist about the dose."
            )
            return AgentResponse(response=text, language=language, sources=[], confidence="low")

        # Personal facts are computed before retrieval so they survive a retrieval outage.
        personal: list[str] = []
        mentions: list[InteractionMention] = []
        if own is not None and context:
            mentions = self._interactions(context, meds, own)
            personal = [
                *personal_lines(own, context, lang),
                *allergy_lines(own, catalog, context, lang),
                *self._interaction_lines(mentions, meds, lang),
                *concern_lines(own, context, lang),
            ]
        missing = missing_lines(query, own, context or {}, lang) if context else []
        used = context_used(context, medicines=own is not None, doses=own is not None, allergies=bool(own and (context or {}).get("allergies")),
                            safety=own is not None, profile=bool(missing))

        try:
            scored = self._retriever.hybrid_search(query, [match.medicine_id], intents, k=_TOP_K)
        except RagUnavailableError:
            if personal:
                text = " ".join(["I couldn't look up reference information right now.", *personal, *missing])
                return AgentResponse(response=text, language=language, sources=["elder_context"], confidence="low",
                                     patient_context_used=used, safety=self._safety(context, own))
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
            if personal:
                text = " ".join([text, *personal, *missing])
            return AgentResponse(response=text, language=language, sources=[], confidence="low",
                                 patient_context_used=used if personal else [], safety=self._safety(context, own) if personal else None)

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
            if personal:
                text = " ".join([text, *personal, *missing])
            return AgentResponse(response=text, language=language, sources=[], confidence="low",
                                 patient_context_used=used if personal else [], safety=self._safety(context, own) if personal else None)

        docs = [s.document for s, _ in entries]
        body, _model_used = generate_grounded_answer(query, docs, self._chat_model or self._retriever.chat_model, lang)

        by_section: dict[str, list[tuple[str, str]]] = {}
        for s, e in entries:
            by_section.setdefault(s.section, []).append((e.source.source_name, s.document.page_content))
        conflicts = detect_conflicts(by_section)
        if conflicts:
            body = f"{body} Note: {' '.join(conflicts)}"
        if any(not e.source.verified for _, e in entries):
            body = f"{body} (This comes from a source that hasn't been clinically verified for this app.)"
        spoken = with_general_info_disclaimer(body, lang)
        source_line = _source_line(match.name, [(e, s.section) for s, e in entries])
        if source_line:
            body = f"{body} {source_line}"

        citations = [Citation(**citation_for(e, s.section, s.id).as_dict()) for s, e in entries]
        citations += [m.citation for m in mentions]
        response = with_general_info_disclaimer(body, lang)
        if personal or missing:
            # Fixed, deterministic text about THIS elder — added after any model step.
            response = f"{response} {' '.join([*personal, *missing])}"
            spoken = f"{spoken} {' '.join([*personal, *missing])}"
        return AgentResponse(
            response=response,
            spoken_response=spoken,
            language=language,
            sources=[f"knowledge_base:{s.id}" for s, _ in entries] + (["elder_context"] if personal or missing else []),
            citations=citations,
            confidence=confidence,
            conflicts=conflicts,
            interaction_mentions=mentions,
            patient_context_used=used,
            safety=self._safety(context, own) if own is not None else None,
        )

    def _topic_answer(self, query: str, language: str, topic_ids: list[str]) -> AgentResponse:
        """A reference question without a medicine: retrieval filtered to the routed reference pages
        (pgvector + BM25), answered from the most relevant sentences of those pages, cited with the
        exact PDF page."""
        try:
            scored = self._retriever.hybrid_search(query, topic_ids, [], k=2)
        except RagUnavailableError:
            return AgentResponse(response="I couldn't look up medicine information right now. Please try again shortly.", language=language, sources=[])
        hits = [s for s in scored if s.lexical_score > 0 or (s.vector_score or 0) >= WEAK_SIMILARITY]
        if not hits:
            text = "I couldn't find that in the reference. Please ask your doctor or pharmacist."
            return AgentResponse(response=text, language=language, sources=[], confidence="low")
        docs = [focus(s.document, query) for s in hits]
        lang = lang_of(language)
        body, _model_used = generate_grounded_answer(query, docs, self._chat_model or self._retriever.chat_model, lang)
        citations = [Citation(**citation_from_metadata(d.metadata, d.id).as_dict()) for d in docs]
        first = docs[0].metadata
        pages = ", ".join(dict.fromkeys(f"PDF page {d.metadata.get('page')} ({d.metadata.get('chapter')})" for d in docs))
        source = f"Source: {first.get('source_name')}, {first.get('edition')} — {pages}."
        unverified = any(d.metadata.get("verification_status") != "verified" for d in docs)
        if unverified:
            body = f"{body} (This comes from a source that hasn't been clinically verified for this app.)"
        return AgentResponse(
            response=with_general_info_disclaimer(f"{body} {source}", lang),
            spoken_response=with_general_info_disclaimer(body, lang),
            language=language,
            sources=[f"knowledge_base:{s.id}" for s in hits],
            citations=citations,
            confidence="medium" if any(s.lexical_score > 0 for s in hits) else "low",
        )

    def _all_medicines_interactions(self, meds: list[ElderMedicine], context: dict, language: str) -> AgentResponse:
        """"Do any of my medicines interact?" — label-text mentions between the elder's own medicines,
        plus the safety engine's results. Never a verdict that a combination is safe."""
        lang = lang_of(language)
        mentions = self._interactions(context, meds, None)
        lines = self._interaction_lines(mentions, meds, lang)
        if not lines:
            lines = [t("no_interactions_found", lang, names=join_names([m.name for m in meds if m.catalog_ids], lang) or join_names([m.name for m in meds], lang))]
        lines += concern_lines(None, context, lang)
        unresolved = [m.name for m in meds if not m.catalog_ids]
        if unresolved:
            lines.append(t("missing", lang, items=join_names([f"reference information for {n}" for n in unresolved], lang)))
        return AgentResponse(
            response=" ".join(lines),
            language=language,
            sources=["elder_context:medicines", "knowledge_base:label_interactions"],
            citations=[m.citation for m in mentions],
            confidence="medium" if mentions else "low",
            interaction_mentions=mentions,
            patient_context_used=context_used(context, medicines=True, safety=True),
            safety=self._safety(context, None),
        )


def _mentions_adherence(query: str) -> bool:
    lowered = query.lower()
    return any(keyword in lowered for keyword in _ADHERENCE_KEYWORDS)


def _mentions_general_info(query: str) -> bool:
    lowered = query.lower()
    return any(keyword in lowered for keyword in _GENERAL_INFO_KEYWORDS)
