"""The answer-writing chat models: Sarvam and Gemini behind one LangChain interface, with automatic
fallback. Agents, retrieval, guardrails and answer validation sit outside this layer, so they are
identical whichever provider words the answer."""
from __future__ import annotations

import logging
from typing import Any

from langchain_core.callbacks import CallbackManagerForLLMRun
from langchain_core.language_models import BaseChatModel
from langchain_core.messages import AIMessage, BaseMessage, SystemMessage
from langchain_core.outputs import ChatGeneration, ChatResult
from langchain_google_genai import ChatGoogleGenerativeAI

from app.config import Settings
from app.sarvam.client import SarvamClient, get_sarvam_client

logger = logging.getLogger(__name__)


def message_text(content: Any) -> str:
    """Gemini can return plain text or a list of content blocks; only the text parts are the answer."""
    if isinstance(content, str):
        return content
    return "".join(block.get("text", "") for block in content if isinstance(block, dict) and block.get("type") == "text")


class SarvamChatModel(BaseChatModel):
    client: Any
    temperature: float = 0.2
    max_tokens: int = 512
    timeout: float = 8.0

    @property
    def _llm_type(self) -> str:
        return "sarvam"

    def _generate(self, messages: list[BaseMessage], stop: list[str] | None = None, run_manager: CallbackManagerForLLMRun | None = None, **kwargs: Any) -> ChatResult:
        payload = [
            {"role": "system" if isinstance(m, SystemMessage) else "assistant" if isinstance(m, AIMessage) else "user", "content": message_text(m.content)}
            for m in messages
        ]
        text = self.client.chat(payload, self.temperature, self.max_tokens, self.timeout)
        return ChatResult(generations=[ChatGeneration(message=AIMessage(content=text))])


class FallbackChatModel(BaseChatModel):
    """Tries each (name, model) in order; an error or an empty answer moves on to the next one. The
    name of the provider that answered is in `response_metadata["provider"]`."""

    models: list[Any]

    @property
    def _llm_type(self) -> str:
        return "fallback"

    @property
    def provider_names(self) -> list[str]:
        return [name for name, _ in self.models]

    def _generate(self, messages: list[BaseMessage], stop: list[str] | None = None, run_manager: CallbackManagerForLLMRun | None = None, **kwargs: Any) -> ChatResult:
        last: Exception = RuntimeError("no chat provider configured")
        for name, model in self.models:
            try:
                text = message_text(model.invoke(messages).content).strip()
            except Exception as exc:
                # Exception type only: messages can carry request details.
                logger.warning("Chat provider %s failed (%s)", name, type(exc).__name__)
                last = exc
                continue
            if text:
                return ChatResult(generations=[ChatGeneration(message=AIMessage(content=text, response_metadata={"provider": name}))])
            logger.warning("Chat provider %s returned an empty answer", name)
            last = RuntimeError(f"{name} returned an empty answer")
        raise last


def create_gemini_model(settings: Settings) -> BaseChatModel | None:
    """Gemini alone, with no Sarvam before or after it ("Ask Sathi AI about this medicine")."""
    return create_chat_model(settings.model_copy(update={"chat_provider": "gemini", "chat_fallback_enabled": False}))


def create_chat_model(settings: Settings, sarvam: SarvamClient | None = None) -> BaseChatModel | None:
    """The chat model for the answer step, or None when LLM_PROVIDER=mock (then a medicine answer is
    the retrieved text itself, i.e. the deterministic extractive path).

    CHAT_PROVIDER picks who answers first (auto: Sarvam when SARVAM_API_KEY is set, else Gemini);
    with CHAT_FALLBACK_ENABLED the other configured provider is tried when it fails."""
    if settings.llm_provider == "mock":
        return None
    if settings.llm_provider != "gemini":
        raise NotImplementedError(f"LLM provider '{settings.llm_provider}' is not implemented yet")
    if not settings.llm_api_key:
        raise ValueError("LLM_PROVIDER=gemini requires LLM_API_KEY to be set")
    if settings.chat_provider not in ("auto", "sarvam", "gemini"):
        raise ValueError("CHAT_PROVIDER must be auto, sarvam or gemini")

    sarvam = sarvam or get_sarvam_client(settings)
    if sarvam is None:
        if settings.chat_provider == "sarvam":
            logger.warning("CHAT_PROVIDER=sarvam but SARVAM_API_KEY is empty; using Gemini")
        order = ["gemini"]
    else:
        order = ["gemini", "sarvam"] if settings.chat_provider == "gemini" else ["sarvam", "gemini"]
        if not settings.chat_fallback_enabled:
            order = order[:1]

    def build(name: str) -> BaseChatModel:
        if name == "sarvam":
            return SarvamChatModel(client=sarvam, timeout=settings.chat_timeout_seconds)
        return ChatGoogleGenerativeAI(
            model=settings.llm_model,
            google_api_key=settings.llm_api_key,
            temperature=0.2,
            max_output_tokens=512,
            # Two providers have to fit in Node's 20 s request timeout; one may use all of it.
            # (Gemini rejects a deadline under 10 s.)
            timeout=10 if len(order) > 1 else 20,
            max_retries=1,
        )

    if order == ["gemini"]:
        return build("gemini")  # exactly the Gemini-only setup from before Sarvam
    return FallbackChatModel(models=[(name, build(name)) for name in order])
