"""Sarvam AI over HTTPS (https://docs.sarvam.ai): speech-to-text, text-to-speech, chat completion.

The key is read from SARVAM_API_KEY, sent only in a header, and never logged. Audio and text are
passed through and not stored here."""
from __future__ import annotations

import base64
import binascii
import logging
import re
import time
from collections.abc import Callable
from dataclasses import dataclass

import httpx

from app.config import Settings

logger = logging.getLogger(__name__)

_RETRYABLE = {429, 500, 502, 503}
_MAX_BACKOFF = 2.0
#: bulbul accepts up to 2,500 characters per request.
MAX_TTS_CHARS = 2400


class SarvamError(Exception):
    """A Sarvam call failed. Carries a status/type only, never the key or the user's content."""


@dataclass(frozen=True)
class Transcript:
    text: str
    language_code: str | None


class SarvamClient:
    def __init__(
        self,
        api_key: str,
        base_url: str = "https://api.sarvam.ai",
        stt_model: str = "saaras:v4",
        tts_model: str = "bulbul:v4-flash",
        chat_model: str = "sarvam-105b-conversations",
        tts_speaker: str = "",
        tts_pace: float = 1.15,
        max_retries: int = 1,
        transport: httpx.BaseTransport | None = None,
        sleep: Callable[[float], None] = time.sleep,
    ):
        self._http = httpx.Client(base_url=base_url, headers={"api-subscription-key": api_key}, transport=transport)
        self._stt_model = stt_model
        self._tts_model = tts_model
        self._chat_model = chat_model
        self._tts_speaker = tts_speaker
        self._tts_pace = tts_pace
        self._max_retries = max_retries
        self._sleep = sleep

    def _post(self, path: str, timeout: float, **kwargs) -> dict:
        """POST with a bounded retry on 429/5xx. Timeouts are not retried (the caller falls back
        instead), and neither are other 4xx answers such as a bad key or no credits. A retry only
        gets what is left of `timeout`."""
        deadline = time.monotonic() + timeout
        attempt = 0
        while True:
            try:
                response = self._http.post(path, timeout=max(0.5, deadline - time.monotonic()), **kwargs)
            except httpx.HTTPError as exc:
                logger.warning("Sarvam %s failed (%s)", path, type(exc).__name__)
                raise SarvamError(type(exc).__name__) from None
            if response.status_code < 400:
                try:
                    data = response.json()
                except ValueError:
                    raise SarvamError("invalid response") from None
                if not isinstance(data, dict):
                    raise SarvamError("invalid response")
                return data
            wait = _retry_wait(response, attempt)
            if response.status_code not in _RETRYABLE or attempt >= self._max_retries or time.monotonic() + wait >= deadline:
                logger.warning("Sarvam %s returned HTTP %d", path, response.status_code)
                raise SarvamError(f"HTTP {response.status_code}")
            attempt += 1
            self._sleep(wait)

    def transcribe(self, audio: bytes, content_type: str, language_code: str = "unknown", timeout: float = 9.0) -> Transcript:
        """`codemix` writes Hindi in Devanagari and keeps English words (and medicine names) in
        Latin script, which is what the command router matches on."""
        subtype = re.sub(r"[^a-z0-9]", "", content_type.split("/")[-1].lower()) or "wav"
        extension = {"mp4": "m4a", "xm4a": "m4a", "mpeg": "mp3", "xwav": "wav"}.get(subtype, subtype)
        data = self._post(
            "/speech-to-text",
            timeout,
            files={"file": (f"speech.{extension}", audio, content_type)},
            data={"model": self._stt_model, "mode": "codemix", "language_code": language_code},
        )
        return Transcript(str(data.get("transcript") or "").strip(), data.get("language_code"))

    def synthesize(self, text: str, language_code: str, timeout: float = 12.0) -> bytes:
        body: dict[str, object] = {
            "text": text[:MAX_TTS_CHARS],
            "language_code": language_code,
            "model": self._tts_model,
            "output_audio_codec": "mp3",
            "pace": self._tts_pace,
        }
        # Without a speaker the API uses the model's own default voice.
        if self._tts_speaker:
            body["speaker"] = self._tts_speaker
        data = self._post("/text-to-speech", timeout, json=body)
        try:
            audio = base64.b64decode(data["audios"][0], validate=True)
        except (KeyError, IndexError, TypeError, binascii.Error):
            raise SarvamError("invalid audio") from None
        if not audio:
            raise SarvamError("empty audio")
        return audio

    def chat(self, messages: list[dict[str, str]], temperature: float, max_tokens: int, timeout: float = 8.0) -> str:
        body = {"model": self._chat_model, "messages": messages, "temperature": temperature, "max_tokens": max_tokens}
        data = self._post("/v1/chat/completions", timeout, json=body)
        try:
            return str(data["choices"][0]["message"]["content"] or "").strip()
        except (KeyError, IndexError, TypeError):
            raise SarvamError("invalid response") from None


def _retry_wait(response: httpx.Response, attempt: int) -> float:
    try:
        return max(0.0, float(response.headers["retry-after"]))
    except (KeyError, ValueError):
        return min(_MAX_BACKOFF, 0.5 * 2**attempt)


_client: tuple[tuple, SarvamClient] | None = None


def get_sarvam_client(settings: Settings) -> SarvamClient | None:
    """One shared client (connection pool) per configuration; None when no key is configured."""
    global _client
    if not settings.sarvam_api_key:
        return None
    key = (
        settings.sarvam_api_key,
        settings.sarvam_base_url,
        settings.sarvam_stt_model,
        settings.sarvam_tts_model,
        settings.sarvam_chat_model,
        settings.sarvam_tts_speaker,
        settings.sarvam_tts_pace,
    )
    if _client is None or _client[0] != key:
        _client = (key, SarvamClient(*key))
    return _client[1]
