import re

from app.agents.conditions import URGENT, Condition, documented_medicines, documents_use
from app.agents.general_question_agent import GeneralQuestionAgent
from app.agents.guardrails import check_guardrails
from app.agents.patient_context import ElderMedicine, allergy_lines, context_used, elder_medicines, join_names, lang_of
from app.rag.evidence import citation_for
from app.rag.knowledge import KnowledgeEntry, MedicineCatalog
from app.schemas.agents import AgentResponse, ChatTurn, Citation
from app.tools.medication_context_tool import MedicationSafetyContextTool
from app.tools.node_client import ToolError

_T = {
    "own": {
        "en": "From your medicine list, {names} is documented for this. Please keep taking it only as prescribed.",
        "hi": "आपकी दवाओं में से {names} इसी के लिए बताई जाती है। इसे डॉक्टर के पर्चे के अनुसार ही लें।",
        "hinglish": "Aapki dawaiyon mein se {names} isi ke liye bataayi jaati hai. Ise doctor ke prescription ke hisaab se hi lein.",
    },
    "common": {
        "en": "For this, doctors commonly use medicines such as {names}. Please don't start a new medicine without asking your doctor.",
        "hi": "डॉक्टर इसके लिए आम तौर पर {names} जैसी दवाएँ देते हैं। डॉक्टर से पूछे बिना कोई नई दवा शुरू न करें।",
        "hinglish": "Doctor iske liye aam taur par {names} jaisi dawaiyan dete hain. Doctor se poochhe bina koi nayi dawai shuru na karein.",
    },
    "none": {
        "en": "Your doctor should choose the medicine for this after seeing you.",
        "hi": "इसकी दवा डॉक्टर आपको देखकर ही बताएँगे।",
        "hinglish": "Iski dawai doctor aapko dekhkar hi bataayenge.",
    },
    "source": {"en": "Source: {names}.", "hi": "स्रोत: {names}।", "hinglish": "Source: {names}."},
    "fallback": {
        "en": "I'm sorry you are dealing with this. Please tell your doctor or family how long it has been going on and how bad it feels.",
        "hi": "मुझे अफ़सोस है कि आपको यह तकलीफ़ है। कृपया डॉक्टर या परिवार को बताइए कि यह कब से है और कितनी है।",
        "hinglish": "Mujhe afsos hai ki aapko yeh takleef hai. Please doctor ya family ko bataiye ki yeh kab se hai aur kitni hai.",
    },
}
#: A question about food, drink or exercise gets advice without a medicine list.
_LIFESTYLE = re.compile(r"\b(eat|food|diet|fruits?|vegetables?|drink|mango\w*|bananas?|rice|sweets|milk|curd|eggs?|ghee|exercises?|yoga|khaa?na|aam(?! taur)|kela|chawal|meetha|mithai|doodh|dahi|anda|roti|khaoon|khaun|khaye\w*|khaa?ne|phal|sabzi|parhez)\b|खाना|खाऊँ|खाऊं|खाएँ|खाएं|फल|आम(?! तौर)|केला|चावल|मीठा|दूध|दही|सब्ज़ी|सब्जी|परहेज|व्यायाम|योग", re.I)
#: "Gas after I eat": a complaint, not a question about food.
_AFTER_FOOD = re.compile(r"\b(after|when|while|whenever)\b.{0,12}\b(eat\w*|food|meals?|drink\w*)\b|\bkhaa?n[ae] (khaa?ne )?ke baad\b|खाने के बाद", re.I)
#: "What is diabetes?", "what is a normal BP?": an explanation, not a complaint.
_EXPLAIN = re.compile(r"^\W*(what is|what's|what are|what causes|why|is it|explain|normal|how (do i|to|can i) (check|measure))\b|\bnormal\b|\bkya (hai|hota hai|hoti hai)\W*$|क्या (है|होता है|होती है)\W*$", re.I)
_WANTS_MEDICINE = re.compile(
    r"\b(medicines?|medications?|tablets?|pills?|syrup|treatment|cure|dawaa?i?\w*|davai|goli|ilaa?j)\b|दवा|गोली|इलाज|टैबलेट|मेडिसिन", re.I
)


class HealthQuestionAgent:
    """"I have asthma", "which medicine for acidity?": a question about a health problem rather than
    a named medicine. Guardrails run first. The chat model only writes the explanation and everyday
    care advice, held to the same checks as all conversation (no medicine names, no doses). Which
    medicines are mentioned comes from the knowledge base and the elder's own list, as fixed text."""

    def __init__(self, chat: GeneralQuestionAgent, catalog: MedicineCatalog, context_tool: MedicationSafetyContextTool):
        self._chat = chat
        self._catalog = catalog
        self._context_tool = context_tool

    async def answer(self, elder_id: str, condition: Condition, query: str, language: str, history: list[ChatTurn], use_patient_context: bool) -> AgentResponse:
        lang = lang_of(language)
        guard = check_guardrails(query, lang, general_talk=True)
        if guard is not None:
            return AgentResponse(response=guard.text, language=language, sources=[f"guardrail:{guard.kind}"])
        if condition.fixed and condition.urgent:
            return AgentResponse(response=URGENT[condition.urgent][lang], language=language, sources=[f"condition:{condition.id}"])
        advice, provider = await self._chat.health_advice(query, lang, history, condition.name)
        lines = [advice or _T["fallback"][lang]]

        context = await self._load(elder_id) if use_patient_context else None
        own = [(m, e) for m in elder_medicines(self._catalog, context) for e in [self._documented(condition, m.catalog_ids)] if e is not None]
        wants_medicine = bool(_WANTS_MEDICINE.search(query))
        entries = []
        if wants_medicine or not ((_LIFESTYLE.search(query) and not _AFTER_FOOD.search(query)) or _EXPLAIN.search(query)):
            if own:
                entries = [e for _, e in own]
                lines.append(_T["own"][lang].format(names=join_names([m.name for m, _ in own], lang)))
                for m, _ in own:
                    lines += allergy_lines(m, self._catalog, context or {}, lang)
            else:
                entries = [e for e in documented_medicines(condition, self._catalog) if not self._allergic(e, context)]
                if entries:
                    lines.append(_T["common"][lang].format(names=join_names([e.name for e in entries], lang)))
                elif wants_medicine:
                    lines.append(_T["none"][lang])
        if condition.urgent:
            lines.append(URGENT[condition.urgent][lang])

        spoken = " ".join(lines)
        books = list(dict.fromkeys(e.source.source_name for e in entries))
        return AgentResponse(
            response=f"{spoken} {_T['source'][lang].format(names=', '.join(books))}" if books else spoken,
            spoken_response=spoken if books else None,
            chat_text=advice,
            language=language,
            sources=[f"condition:{condition.id}", *([provider] if provider else []), *(f"knowledge_base:{e.medicine_id}:uses" for e in entries)],
            citations=[Citation(**citation_for(e, "uses", f"{e.medicine_id}:uses").as_dict()) for e in entries],
            patient_context_used=context_used(context, medicines=True) if own else [],
        )

    def _allergic(self, entry: KnowledgeEntry, context: dict | None) -> bool:
        """Never mention a medicine that matches an allergy recorded for this elder."""
        candidate = ElderMedicine("", entry.name, entry.generic_name, None, (), (entry.medicine_id,))
        return bool(allergy_lines(candidate, self._catalog, context or {}, "en"))

    def _documented(self, condition: Condition, catalog_ids):
        return documents_use(condition, [e for cid in catalog_ids for e in self._catalog.entries_for(cid)])

    async def _load(self, elder_id: str) -> dict | None:
        try:
            return await self._context_tool.run(elder_id)
        except ToolError:
            return None
