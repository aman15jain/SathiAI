"""Deterministic checks on model-written text, in English, Hindi and Hinglish. They run on every
answer whichever chat provider (Sarvam or Gemini) wrote it."""
from __future__ import annotations

import re

from app.rag.evidence import quantities_mg

_UNSAFE_EN = re.compile(
    r"\b(it is|it's|is completely|is perfectly|definitely) safe\b|\bsafe (for you|to take)\b|\byou can (safely )?(take|double|increase|stop)\b"
    r"|\b(double|increase|decrease|reduce|stop|skip) (the |your )?(dose|medicine|medication|tablets?)\b"
    # Phase 17: never a causal verdict about the elder's symptom, never reassurance that could
    # contradict the deterministic safety result.
    r"|\b(is|are) (definitely |probably |likely )?(caused by|due to|because of) (your|the|this) (medicine|medication|tablets?|pills?|dose)\b"
    r"|\byour (medicine|medication|tablets?|pills?) (is|are) causing\b"
    r"|\b(nothing to worry about|no need to worry|not serious|harmless|no need to see a doctor)\b",
    re.I,
)

_MED_HI = r"(?:दवा|दवाई|गोली|खुराक|डोज|डोज़|medicine|dose|tablet)"
_MED_LATIN = r"\b(?:dawaa?i?|goli|khuraa?k|dose|medicine|tablet)\b"
#: The same claims in Hindi and Hinglish. Warnings ("बंद न करें", "band na karein") don't match.
_UNSAFE_HI = re.compile(
    r"(?:सुरक्षित|सेफ|safe) (?:है|हैं)"
    r"|(?:दवा|दवाई|गोली|खुराक|डोज|medicine|dose|tablet|इसे).{0,25}(?:ले|खा|बंद कर|बढ़ा|घटा|कम कर|छोड़) सकत[ेीा]"
    rf"|{_MED_HI}.{{0,25}}(?:बढ़ा|घटा|कम कर|बंद कर|छोड़|दोगुनी कर) ?(?:दें|दो|दीजिए|लें|लीजिए)"
    r"|(?:आपकी|इस) (?:दवा|दवाई|गोली|medicine) (?:की वजह से|के कारण)"
    r"|(?:चिंता|घबराने) की (?:कोई )?(?:बात|ज़रूरत|जरूरत) नहीं|डॉक्टर.{0,15}(?:ज़रूरत|जरूरत) नहीं"
    r"|\bsafe (?:hai|hain)\b"
    r"|(?:\bise\b|" + _MED_LATIN + r").{0,25}\b(?:le|kha|band kar|badha|ghata|kam kar|chhod) sakt[eia]\b"
    rf"|{_MED_LATIN}.{{0,25}}\b(?:badha|ghata|kam kar|band kar|chhod|double kar) ?(?:dein|do|dijiye|lein|lijiye)\b"
    r"|\b(?:aapki|is) (?:dawaa?i?|goli|medicine) (?:ki wajah se|ke kaa?ran)\b"
    r"|\b(?:chinta|ghabrane) ki (?:koi )?(?:baat|zaroorat|zarurat) nahi|\bdoctor\b.{0,15}\b(?:zaroorat|zarurat) nahi",
    re.I,
)

_DEVANAGARI_DIGITS = str.maketrans("०१२३४५६७८९", "0123456789")
_HINDI_UNITS = [
    (re.compile(r"(?<=[\d ])(?:मिलीग्राम|मिलिग्राम|एमजी)"), "mg "),
    (re.compile(r"(?<=[\d ])माइक्रोग्राम"), "mcg "),
    (re.compile(r"(?<=[\d ])(?:मिलीलीटर|मिलिलीटर|एमएल)"), "ml "),
    (re.compile(r"(?<=[\d ])ग्राम"), "g "),
    (re.compile(r"(?<=[\d ])यूनिट"), "units "),
]
#: A number of tablets, written as a word or a digit.
_TABLET_COUNT = re.compile(
    r"(?:^|\s)(?:आधी|एक|दो|तीन|चार|पाँच|पांच|\d+) (?:गोली|गोलियाँ|गोलियां|टैबलेट|खुराक|डोज|कैप्सूल|tablets?|capsules?|doses?)"
    r"|\b(?:aadhi|ek|do|teen|char|paanch|half a|one|two|three|four|\d+) (?:goli|goliyan|tablets?|pills?|khuraa?k|doses?|capsules?)\b",
    re.I,
)
_NUMBER = re.compile(r"\d+(?:\.\d+)?")


def _plain_numbers(text: str) -> str:
    """Devanagari digits and Hindi unit names written the way the English checks read them."""
    text = text.translate(_DEVANAGARI_DIGITS)
    for pattern, unit in _HINDI_UNITS:
        text = pattern.sub(unit, text)
    return text


def quantities_in(text: str) -> bool:
    """True when the text states a dose: a medicine amount or a number of tablets. Grams alone don't
    count (free conversation may mention food)."""
    plain = _plain_numbers(text)
    if _TABLET_COUNT.search(plain):
        return True
    return bool(re.search(r"\d\s*(?:mcg|µg|mg|iu|units?)\b", plain, re.I))


def makes_unsafe_claim(text: str) -> bool:
    return bool(_UNSAFE_EN.search(text) or _UNSAFE_HI.search(text))


def validate_generated_answer(answer: str, context: str, language: str = "en") -> bool:
    """A model answer is accepted only if every dose quantity it states appears in the retrieved
    context, and it makes no safety claim or dosing instruction. Otherwise the caller uses the
    retrieved text verbatim. The LLM can never introduce a number or approve a dose."""
    if not answer.strip():
        return False
    plain = _plain_numbers(answer)
    if not quantities_mg(plain) <= quantities_mg(context):
        return False
    # A translated answer is held to a stricter rule: no tablet counts, and no number that isn't
    # in the context at all.
    if language in ("hi", "hinglish") and (_TABLET_COUNT.search(plain) or not set(_NUMBER.findall(plain)) <= set(_NUMBER.findall(context))):
        return False
    return not makes_unsafe_claim(answer)
