from app.agents.caregiver_insight_agent import CaregiverInsightAgent
from app.agents.conditions import find_condition
from app.agents.general_question_agent import GeneralQuestionAgent
from app.agents.health_question_agent import HealthQuestionAgent
from app.agents.indian_brands import find_brands
from app.agents.known_names import known_names_in
from app.agents.language_cues import mentions_medicine, with_english_cues, with_english_names
from app.agents.medicine_agent import MedicineAgent
from app.agents.medicine_information import DISCLAIMER, build_medicine_information, find_label_interactions, find_side_effect_mentions
from collections.abc import Callable

from langchain_core.language_models import BaseChatModel

from app.llm.provider import LlmProvider
from app.rag.hybrid import detect_intent_sections
from app.rag.retriever import MedicineKnowledgeRetriever
from app.schemas.agents import AgentRequest, AgentResponse, MedicineInformation
from app.tools.caregiver_insight_tool import CaregiverInsightContextTool
from app.tools.medication_context_tool import MedicationSafetyContextTool
from app.tools.medicine_tool import MedicineContextTool
from app.tools.node_client import NodeApiClient


class Orchestrator:
    """The single entrypoint `/agents/respond` calls. Its only job is routing a request to the one
    agent that handles it — it holds no business logic of its own, and never picks a tool or
    action outside the fixed set each agent is built with."""

    def __init__(
        self,
        node_client: NodeApiClient,
        llm: LlmProvider,
        retriever: MedicineKnowledgeRetriever,
        chat_model: BaseChatModel | None = None,
        gemini_model: Callable[[], BaseChatModel | None] | None = None,
    ):
        self._node_client = node_client
        self._llm = llm
        self._gemini_model = gemini_model
        self._retriever = retriever
        self._medicine_agent = MedicineAgent(MedicineContextTool(node_client), llm, retriever, MedicationSafetyContextTool(node_client))
        self._general_question_agent = GeneralQuestionAgent(chat_model, retriever.catalog)
        self._health_question_agent = HealthQuestionAgent(self._general_question_agent, retriever.catalog, MedicationSafetyContextTool(node_client))
        self._caregiver_insight_agent = CaregiverInsightAgent(CaregiverInsightContextTool(node_client), llm)

    async def handle(self, request: AgentRequest) -> AgentResponse:
        if request.mode == "medicine_query":
            query = with_english_names(request.query or "")
            if request.medicine_page:
                agent = MedicineAgent(
                    MedicineContextTool(self._node_client),
                    self._llm,
                    self._retriever,
                    MedicationSafetyContextTool(self._node_client),
                    chat_model=self._gemini_model() if self._gemini_model else None,
                    medicine_page=True,
                )
                return await agent.answer_about(request.elder_id, query, request.language, request.medicine, request.use_patient_context)
            if not request.use_patient_context:
                return await self._medicine_agent.answer_information(request.elder_id, query, request.language, use_patient_context=False)
            return await self._medicine_agent.answer(request.elder_id, query, request.language)
        if request.mode == "general_question":
            query = with_english_names(request.query or "")
            # Medicine questions always go through retrieval, validation and the elder's own context,
            # never to free conversation, whichever provider is answering.
            named = self._retriever.catalog.identify(query).found or bool(find_brands(query) or known_names_in(query))
            condition = None if named else find_condition(query)
            # "Which medicine for asthma?", "I have acidity": about a health problem. A question about
            # side effects, warnings or interactions is still a medicine question.
            if condition and not (mentions_medicine(query) and detect_intent_sections(with_english_cues(query)) not in ([], ["uses"])):
                return await self._health_question_agent.answer(
                    request.elder_id, condition, query, request.language, request.history, request.use_patient_context
                )
            if named or mentions_medicine(query):
                answer = await self._medicine_agent.try_information(request.elder_id, query, request.language, request.use_patient_context, talk=True)
                if answer is not None:
                    return answer
            return await self._general_question_agent.answer(query, request.language, request.history)
        if request.mode == "medicine_information":
            # Deterministic catalog lookup — no vector search, no model call.
            if request.medicine is None:
                info = MedicineInformation(matched=False, confidence="low", disclaimer=DISCLAIMER, message="No medicine was given.")
            else:
                info = build_medicine_information(self._retriever.catalog, request.medicine)
            return AgentResponse(response=info.message or "", language=request.language, information=info, confidence=info.confidence)
        if request.mode == "side_effect_lookup":
            matches = find_side_effect_mentions(self._retriever.catalog, request.medicines, request.symptoms)
            return AgentResponse(response="", language=request.language, side_effect_matches=matches)
        if request.mode == "interaction_lookup":
            # Deterministic label-text lookup between the elder's own medicines; no vector search or model.
            mentions = find_label_interactions(self._retriever.catalog, request.medicines)
            return AgentResponse(response="", language=request.language, interaction_mentions=mentions)
        return await self._caregiver_insight_agent.summarize(request.elder_id, request.language)
