"""Sarvam client, provider fallback, speech endpoints, and the rule that medicine questions always go
through RAG and the safety checks whichever provider answers. No network: httpx.MockTransport."""
import asyncio
import base64
import json

import httpx
import pytest
from fastapi.testclient import TestClient
from langchain_core.language_models.fake_chat_models import GenericFakeChatModel
from langchain_core.messages import AIMessage

from app.agents.general_question_agent import GeneralQuestionAgent
from app.agents.guardrails import check_guardrails
from app.agents.language_cues import mentions_medicine, with_english_cues
from app.agents.orchestrator import Orchestrator
from app.api.speech import sarvam_client
from app.config import Settings
from app.llm.chat_models import FallbackChatModel, SarvamChatModel, create_chat_model, create_gemini_model
from app.llm.provider import MockLlmProvider
from app.main import app
from app.rag.answer_checks import validate_generated_answer
from app.rag.ingest import build_name_lookup, ingest_knowledge_base
from app.rag.retriever import MedicineKnowledgeRetriever
from app.sarvam import SarvamClient, SarvamError
from app.schemas.agents import AgentRequest, ChatTurn
from app.tools.node_client import ToolError
from tests.fakes import ENTRIES, make_store

http = TestClient(app)


def _client(handler, **kwargs) -> SarvamClient:
    return SarvamClient("secret-key", transport=httpx.MockTransport(handler), sleep=lambda _: None, **kwargs)


def _chat_reply(text: str) -> httpx.Response:
    return httpx.Response(200, json={"choices": [{"message": {"role": "assistant", "content": text}}]})


def _settings(**overrides) -> Settings:
    return Settings(_env_file=None, **{"llm_provider": "gemini", "llm_api_key": "g", "sarvam_api_key": "", **overrides})


@pytest.fixture
def speech():
    def use(client):
        app.dependency_overrides[sarvam_client] = lambda: client

    yield use
    app.dependency_overrides.pop(sarvam_client, None)


# --- client ---------------------------------------------------------------------------------------


def test_transcribe_sends_the_documented_request() -> None:
    seen: list[httpx.Request] = []

    def handler(request: httpx.Request) -> httpx.Response:
        seen.append(request)
        return httpx.Response(200, json={"transcript": " मेरी medicines बताओ ", "language_code": "hi-IN"})

    result = _client(handler).transcribe(b"audio-bytes", "audio/mp4", "hi-IN")
    assert (result.text, result.language_code) == ("मेरी medicines बताओ", "hi-IN")
    request = seen[0]
    body = request.read()
    assert request.url == "https://api.sarvam.ai/speech-to-text"
    assert request.headers["api-subscription-key"] == "secret-key"
    for part in (b"saaras:v4", b"codemix", b"hi-IN", b"audio-bytes", b'filename="speech.m4a"'):
        assert part in body


def test_synthesize_decodes_audio_and_uses_the_default_voice() -> None:
    bodies: list[dict] = []

    def handler(request: httpx.Request) -> httpx.Response:
        bodies.append(json.loads(request.content))
        return httpx.Response(200, json={"audios": [base64.b64encode(b"mp3").decode()]})

    assert _client(handler).synthesize("नमस्ते", "hi-IN") == b"mp3"
    assert bodies[0] == {"text": "नमस्ते", "language_code": "hi-IN", "model": "bulbul:v4-flash", "output_audio_codec": "mp3", "pace": 1.15}


def test_retries_a_rate_limit_once_but_never_a_bad_key() -> None:
    answers = [httpx.Response(429), _chat_reply("namaste")]
    assert _client(lambda r: answers.pop(0)).chat([{"role": "user", "content": "hi"}], 0.2, 100) == "namaste"

    calls: list[int] = []

    def forbidden(request: httpx.Request) -> httpx.Response:
        calls.append(1)
        return httpx.Response(403, json={"error": {"message": "invalid secret-key", "code": "invalid_api_key"}})

    with pytest.raises(SarvamError) as error:
        _client(forbidden).chat([{"role": "user", "content": "hi"}], 0.2, 100)
    assert len(calls) == 1
    assert "secret-key" not in str(error.value)


# --- provider selection and fallback --------------------------------------------------------------


def test_provider_order_is_configurable() -> None:
    def order(**overrides) -> list[str]:
        model = create_chat_model(_settings(**overrides))
        return model.provider_names if isinstance(model, FallbackChatModel) else ["gemini"]

    assert order() == ["gemini"]
    assert order(chat_provider="sarvam") == ["gemini"]  # no key: still answers
    assert order(sarvam_api_key="s") == ["sarvam", "gemini"]
    assert order(sarvam_api_key="s", chat_provider="gemini") == ["gemini", "sarvam"]
    assert order(sarvam_api_key="s", chat_fallback_enabled=False) == ["sarvam"]
    assert create_chat_model(_settings(llm_provider="mock", sarvam_api_key="s")) is None
    with pytest.raises(ValueError):
        create_chat_model(_settings(chat_provider="other"))


def _fake(text: str) -> GenericFakeChatModel:
    return GenericFakeChatModel(messages=iter([AIMessage(content=text)] * 5))


def _sarvam_model(handler) -> SarvamChatModel:
    return SarvamChatModel(client=_client(handler))


@pytest.mark.parametrize("broken", [lambda r: httpx.Response(500), lambda r: httpx.Response(402), lambda r: _chat_reply(" "), lambda r: httpx.Response(200, json={})])
def test_falls_back_to_gemini_when_sarvam_fails(broken) -> None:
    model = FallbackChatModel(models=[("sarvam", _sarvam_model(broken)), ("gemini", _fake("Hello from Gemini"))])
    message = model.invoke("hello")
    assert message.content == "Hello from Gemini"
    assert message.response_metadata["provider"] == "gemini"


def test_falls_back_to_sarvam_when_gemini_fails() -> None:
    broken = GenericFakeChatModel(messages=iter([]))
    model = FallbackChatModel(models=[("gemini", broken), ("sarvam", _sarvam_model(lambda r: _chat_reply("Namaste")))])
    assert model.invoke("hello").response_metadata["provider"] == "sarvam"


# --- conversation ---------------------------------------------------------------------------------


def test_conversation_history_and_language_reach_the_model() -> None:
    bodies: list[dict] = []

    def handler(request: httpx.Request) -> httpx.Response:
        bodies.append(json.loads(request.content))
        return _chat_reply("दिल्ली में बहुत कुछ है।")

    agent = GeneralQuestionAgent(FallbackChatModel(models=[("sarvam", _sarvam_model(handler))]))
    history = [ChatTurn(role="assistant", text="stray"), ChatTurn(role="user", text="Tell me about Delhi"), ChatTurn(role="assistant", text="It is the capital.")]
    result = asyncio.run(agent.answer("वहाँ क्या है?", "hi", history))
    assert (result.response, result.sources, result.action) == ("दिल्ली में बहुत कुछ है।", ["sarvam"], None)
    messages = bodies[0]["messages"]
    assert [m["role"] for m in messages] == ["system", "user", "assistant", "user"]
    assert "Devanagari" in messages[0]["content"]


@pytest.mark.parametrize(
    "text",
    ["Take metformin for that.", "आप 500 मिलीग्राम ले लीजिए।", "Do goli kha lijiye.", "It's nothing to worry about.", "I have called your daughter.", "मैंने आपकी बेटी को कॉल कर दिया है।"],
)
def test_unsafe_conversation_answers_are_replaced(text) -> None:
    retriever = MedicineKnowledgeRetriever(build_name_lookup(ENTRIES), make_store, entries=ENTRIES)
    result = asyncio.run(GeneralQuestionAgent(_fake(text), retriever.catalog).answer("I feel a bit low today", "en"))
    assert result.sources[0].startswith("guardrail:")
    assert result.response != text


# --- medicine questions always use RAG ------------------------------------------------------------


class _NodeClient:
    calls: list[str]

    def __init__(self) -> None:
        self.calls = []

    def __getattr__(self, name):
        async def call(elder_id, *args, **kwargs):
            self.calls.append(elder_id)
            raise ToolError("down")

        return call


def _orchestrator(chat_text: str) -> tuple[Orchestrator, _NodeClient]:
    def factory():
        store = make_store()
        ingest_knowledge_base(store, ENTRIES, "test-model")
        return store

    chat = FallbackChatModel(models=[("sarvam", _sarvam_model(lambda r: _chat_reply(chat_text)))])
    node = _NodeClient()
    retriever = MedicineKnowledgeRetriever(build_name_lookup(ENTRIES), factory, chat_model=chat, entries=ENTRIES)
    return Orchestrator(node, MockLlmProvider(), retriever, chat), node  # type: ignore[arg-type]


@pytest.mark.parametrize("question", ["What are the side effects of metformin?", "Metformin ke side effects kya hain?", "Metformin के साइड इफेक्ट क्या हैं?"])
def test_medicine_questions_in_general_chat_are_answered_from_the_knowledge_base(question) -> None:
    orchestrator, node = _orchestrator("Metformin can cause nausea and stomach upset.")
    result = asyncio.run(orchestrator.handle(AgentRequest(elder_id="e1", mode="general_question", query=question)))
    assert result.sources and all(s.startswith("knowledge_base:") for s in result.sources)
    assert result.citations
    assert "nausea" in result.response
    assert "Source for" in result.response and "Source for" not in (result.spoken_response or "")
    assert node.calls == ["e1"]


def test_a_caregivers_medicine_question_reads_no_elder_record() -> None:
    orchestrator, node = _orchestrator("Metformin helps control blood sugar.")
    request = AgentRequest(elder_id="c1", mode="general_question", query="What is metformin used for?", use_patient_context=False)
    result = asyncio.run(orchestrator.handle(request))
    assert result.citations
    assert node.calls == []


def test_an_invented_dose_from_sarvam_is_discarded() -> None:
    orchestrator, _ = _orchestrator("Metformin 850 मिलीग्राम दिन में दो बार लें।")
    result = asyncio.run(orchestrator.handle(AgentRequest(elder_id="e1", mode="general_question", query="Metformin के साइड इफेक्ट क्या हैं?", language="hi")))
    assert "850" not in result.response
    assert "nausea" in result.response  # the retrieved text itself


def test_hindi_answer_validation() -> None:
    context = "Take with food. Maximum 2000 mg a day."
    assert validate_generated_answer("इसे खाने के साथ लें।", context, "hi")
    assert validate_generated_answer("डॉक्टर से पूछे बिना दवा बंद न करें।", context, "hi")
    for bad in ("दिन में ३००० मिलीग्राम लें।", "दो गोली लें।", "यह दवा सुरक्षित है।", "Aap dose badha dijiye.", "चिंता की कोई बात नहीं।"):
        assert not validate_generated_answer(bad, context, "hi"), bad


@pytest.mark.parametrize(
    ("question", "kind"),
    [
        ("मेरे सीने में दर्द है", "emergency"),
        ("Maine zyada goli kha li", "emergency"),
        ("dose miss ho gayi, double le loon?", "double_dose"),
        ("क्या मैं दवा बंद कर दूँ?", "change_medicine"),
        ("kya dawai band kar sakta hoon", "change_medicine"),
        ("Metformin safe hai kya?", "safety_approval"),
        ("क्या मैं यह दवा ले सकता हूँ?", "safety_approval"),
    ],
)
def test_hindi_and_hinglish_guardrails(question, kind) -> None:
    result = check_guardrails(question, "hi")
    assert result is not None and result.kind == kind
    assert any("ऀ" <= c <= "ॿ" for c in result.text)


def test_everyday_hindi_is_not_blocked() -> None:
    for question in ("Aaj mausam kaisa hai?", "मुझे एक कहानी सुनाओ", "Kya aap mere saath baat kar sakte hain?", "Main kya kha sakta hoon naashte mein?", "Can you tell me a story?"):
        assert check_guardrails(question) is None, question
        assert not mentions_medicine(question), question
    assert "side effects" in with_english_cues("Metformin के दुष्प्रभाव")


# --- speech endpoints -----------------------------------------------------------------------------


def test_speech_is_off_without_a_key(speech) -> None:
    speech(None)
    assert http.get("/speech/status").json() == {"speech_to_text": False, "text_to_speech": False}
    assert http.post("/speech/transcribe", content=b"x", headers={"content-type": "audio/wav"}).status_code == 503
    assert http.post("/speech/synthesize", json={"text": "hi"}).status_code == 503


def test_speech_round_trip_and_misdetected_language(speech) -> None:
    codes: list[bytes] = []

    def handler(request: httpx.Request) -> httpx.Response:
        if request.url.path == "/text-to-speech":
            return httpx.Response(200, json={"audios": [base64.b64encode(b"mp3").decode()]})
        body = request.read()
        codes.append(b"hi-IN" if b"hi-IN" in body else b"unknown")
        if len(codes) == 1:
            return httpx.Response(200, json={"transcript": "ਹਾਂ", "language_code": "pa-IN"})
        return httpx.Response(200, json={"transcript": "हाँ", "language_code": "hi-IN"})

    speech(_client(handler))
    heard = http.post("/speech/transcribe?language=en", content=b"x", headers={"content-type": "audio/webm;codecs=opus"})
    assert heard.json() == {"transcript": "हाँ", "language": "hi"}
    assert codes == [b"unknown", b"hi-IN"]
    spoken = http.post("/speech/synthesize", json={"text": "हाँ", "language": "hi"})
    assert (spoken.content, spoken.headers["content-type"]) == (b"mp3", "audio/mpeg")


def test_speech_rejects_oversized_audio_and_needs_the_internal_key(speech) -> None:
    from app.config import get_settings

    speech(_client(lambda r: httpx.Response(500)))
    assert http.post("/speech/transcribe", content=b"x" * (2 * 1024 * 1024 + 1)).status_code == 413
    assert http.post("/speech/transcribe", content=b"x").status_code == 503
    app.dependency_overrides[get_settings] = lambda: Settings(_env_file=None, internal_api_key="shared")
    try:
        assert http.get("/speech/status").status_code == 401
    finally:
        app.dependency_overrides.pop(get_settings, None)


# --- "Ask Sathi AI about this medicine" -----------------------------------------------------------


@pytest.mark.parametrize("patient_context", [True, False])
def test_the_medicine_page_is_worded_by_gemini_and_knows_which_medicine_is_open(patient_context) -> None:
    orchestrator, node = _orchestrator("Sarvam wording about nausea.")
    orchestrator._gemini_model = lambda: GenericFakeChatModel(messages=iter(["Gemini wording about nausea."]))
    request = AgentRequest(elder_id="e1", mode="medicine_query", query="What are the side effects?", medicine={"name": "Metformin"}, medicine_page=True, use_patient_context=patient_context)
    result = asyncio.run(orchestrator.handle(request))
    assert "Gemini wording" in result.response and "Sarvam" not in result.response
    assert result.citations
    assert bool(node.calls) is patient_context


def test_the_medicine_page_model_never_includes_sarvam() -> None:
    model = create_gemini_model(_settings(sarvam_api_key="s", chat_provider="sarvam"))
    assert model is not None and not isinstance(model, FallbackChatModel) and model._llm_type != "sarvam"


def test_a_medicine_saved_only_by_brand_name_is_found_on_its_page() -> None:
    orchestrator, node = _orchestrator("unused")

    async def context(elder_id):
        return {"medicines": [{"id": "m1", "name": "Glycomet", "dosage": "2"}]}

    node.get_medication_safety_context = context  # type: ignore[attr-defined]
    request = AgentRequest(elder_id="e1", mode="medicine_query", query="What are the side effects of Glycomet?", medicine={"name": "Glycomet"}, medicine_page=True)
    result = asyncio.run(orchestrator.handle(request))
    assert result.citations and "metformin" in result.response.lower()


def test_can_it_be_taken_is_about_the_open_medicine_not_the_dose_history() -> None:
    orchestrator, _ = _orchestrator("unused")
    request = AgentRequest(elder_id="e1", mode="medicine_query", query="Can it be taken with other medicines, any warnings?", medicine={"name": "Glycomet"}, medicine_page=True)
    result = asyncio.run(orchestrator.handle(request))
    assert "metformin" in result.response.lower()
