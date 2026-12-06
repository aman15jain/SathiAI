from typing import Literal

from pydantic import BaseModel, Field


class SpeechStatus(BaseModel):
    speech_to_text: bool
    text_to_speech: bool


class TranscribeResponse(BaseModel):
    transcript: str
    language: Literal["en", "hi"]


class SynthesizeRequest(BaseModel):
    text: str = Field(min_length=1, max_length=2400)
    language: Literal["en", "hi"] = "en"
