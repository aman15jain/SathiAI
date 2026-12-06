from typing import Literal

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from fastapi.concurrency import run_in_threadpool

from app.api.deps import require_internal_api_key
from app.config import Settings, get_settings
from app.sarvam.client import SarvamClient, SarvamError, Transcript, get_sarvam_client
from app.schemas.speech import SpeechStatus, SynthesizeRequest, TranscribeResponse

router = APIRouter(prefix="/speech", tags=["speech"], dependencies=[Depends(require_internal_api_key)])

MAX_AUDIO_BYTES = 2 * 1024 * 1024
#: The app's own languages. Anything else detected in a short clip is almost always misheard Hindi.
_OURS = {"hi-IN", "en-IN"}


def sarvam_client(settings: Settings = Depends(get_settings)) -> SarvamClient | None:
    return get_sarvam_client(settings)


def _require(client: SarvamClient | None) -> SarvamClient:
    if client is None:
        raise HTTPException(status_code=503, detail="Speech service is not configured")
    return client


@router.get("/status", response_model=SpeechStatus)
def status(client: SarvamClient | None = Depends(sarvam_client)) -> SpeechStatus:
    return SpeechStatus(speech_to_text=client is not None, text_to_speech=client is not None)


@router.post("/transcribe", response_model=TranscribeResponse)
async def transcribe(request: Request, language: Literal["en", "hi"] = "en", client: SarvamClient | None = Depends(sarvam_client)) -> TranscribeResponse:
    """Raw audio bytes in, text out. The audio is held in memory for this call only."""
    stt = _require(client)
    audio = bytearray()
    async for chunk in request.stream():
        audio += chunk
        if len(audio) > MAX_AUDIO_BYTES:
            raise HTTPException(status_code=413, detail="Audio is too long")
    if not audio:
        raise HTTPException(status_code=400, detail="No audio")
    content_type = request.headers.get("content-type", "audio/wav").split(";")[0].strip()

    def run() -> Transcript:
        # Hindi mode covers Hindi with English words; English mode detects, since people switch.
        result = stt.transcribe(bytes(audio), content_type, "hi-IN" if language == "hi" else "unknown")
        if language == "en" and result.text and result.language_code and result.language_code not in _OURS:
            result = stt.transcribe(bytes(audio), content_type, "hi-IN")
        return result

    try:
        result = await run_in_threadpool(run)
    except SarvamError:
        raise HTTPException(status_code=503, detail="Speech recognition failed") from None
    return TranscribeResponse(transcript=result.text, language="hi" if any("ऀ" <= c <= "ॿ" for c in result.text) else "en")


@router.post("/synthesize")
def synthesize(body: SynthesizeRequest, client: SarvamClient | None = Depends(sarvam_client)) -> Response:
    try:
        audio = _require(client).synthesize(body.text, "hi-IN" if body.language == "hi" else "en-IN")
    except SarvamError:
        raise HTTPException(status_code=503, detail="Speech synthesis failed") from None
    return Response(content=audio, media_type="audio/mpeg")
