from app.agents.caregiver_insight_agent import CaregiverInsightAgent
from app.agents.general_question_agent import GeneralQuestionAgent
from app.agents.language_cues import mentions_medicine
from app.agents.medicine_agent import MedicineAgent
from app.agents.medicine_information import DISCLAIMER, build_medicine_information, find_label_interactions, find_side_effect_mentions
from langchain_core.language_models import BaseChatModel

from app.llm.provider import LlmProvider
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
    ):
        self._retriever = retriever
        self._medicine_agent = MedicineAgent(MedicineContextTool(node_client), llm, retriever, MedicationSafetyContextTool(node_client))
        self._general_question_agent = GeneralQuestionAgent(chat_model, retriever.catalog)
        self._caregiver_insight_agent = CaregiverInsightAgent(CaregiverInsightContextTool(node_client), llm)

    async def handle(self, request: AgentRequest) -> AgentResponse:
        if request.mode == "medicine_query":
            query = request.query or ""
            if not request.use_patient_context:
                return await self._medicine_agent.answer_information(request.elder_id, query, request.language, use_patient_context=False)
            return await self._medicine_agent.answer(request.elder_id, query, request.language)
        if request.mode == "general_question":
            query = request.query or ""
            # Medicine questions always go through retrieval, validation and the elder's own context,
            # never to free conversation, whichever provider is answering.
            if mentions_medicine(query) or self._retriever.catalog.identify(query).found:
                return await self._medicine_agent.answer_information(request.elder_id, query, request.language, request.use_patient_context)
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
