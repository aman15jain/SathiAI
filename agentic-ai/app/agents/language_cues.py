"""Deterministic Hindi / Hinglish support for the medicine pipeline.

The knowledge base, its keyword rules and its embeddings are English. A Hindi or Hinglish question
gets the matching English cue words appended before retrieval, so it reaches the same sections as
the English question without re-embedding anything."""
from __future__ import annotations

import re

_CUES: list[tuple[re.Pattern[str], str]] = [
    (re.compile(pattern, re.I), english)
    for pattern, english in [
        (r"साइड ?इफ़?ेक्ट|दुष्प्रभाव|नुकसान|\b(dushprabhav|nuksaa?n)\b", "side effects"),
        (
            r"किस काम|किसलिए|किस लिए|क्यों (लेता|लेती|लेते|दी)|फायदा|फ़ायदा|\b(kis kaam|kis ?liye|kyu?o?n (leta|leti|lete)|fayda|faida)\b",
            "what is it used for",
        ),
        (r"के बारे में|जानकारी|\b(ke baa?re|jaa?nkari)\b", "tell me about"),
        (r"खुराक|कितनी (लेनी|गोली)|\b(khuraa?k|kitni (leni|goli))\b", "dose"),
        (r"सावधानी|चेतावनी|\b(saa?vdhaa?ni|chetaa?vni)\b", "warnings precautions"),
        (r"गुर्दे|गुर्दा|किडनी|\bgurd[ae]\b", "kidney"),
        (r"जिगर|लिवर|लीवर|\bjigar\b", "liver"),
        (r"के साथ|एक साथ|साथ में|\b(ke saath|ek saath|saath mein)\b", "together interact"),
        (r"एलर्जी", "allergy"),
        (r"गर्भ|\bgarbh\w*", "pregnancy"),
    ]
]

_MEDICINE_WORDS = re.compile(
    r"\b(medicines?|medications?|medicinal|tablets?|pills?|capsules?|syrups?|drugs?|doses?|dosages?|overdose|side ?effects?|prescri\w+"
    r"|antibiotics?|painkillers?|inhalers?|injections?|vaccines?|steroids?|antacids?|laxatives?|paracetamol|ibuprofen|insulin"
    r"|dawaa?i?|dawaiyan|dawaiyon|davai|goli|goliyan|khuraa?k)\b"
    r"|दवा|गोली|गोलियाँ|गोलियां|खुराक|डोज|डोज़|टैबलेट|मेडिसिन|इंजेक्शन|साइड ?इफ़?ेक्ट|दुष्प्रभाव|इंसुलिन|पैरासिटामोल",
    re.I,
)


def with_english_cues(question: str) -> str:
    cues = [english for pattern, english in _CUES if pattern.search(question)]
    return f"{question} ({'; '.join(cues)})" if cues else question


def mentions_medicine(question: str) -> bool:
    return bool(_MEDICINE_WORDS.search(question))
