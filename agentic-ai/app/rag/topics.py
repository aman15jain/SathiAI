"""Routing for reference questions that are not about one medicine ("What precautions are documented
for elderly patients?", "What does the reference say about renal impairment?"). Deterministic keyword
rules map the question to the formulary's appendices / general advice; retrieval then runs filtered to
those reference pages exactly as it does for a medicine. No model chooses the topic."""
from __future__ import annotations

import re

from langchain_core.documents import Document

#: question pattern -> topic ids (most specific first). Ids are those written by app/ingestion/nfi.py.
TOPIC_RULES: list[tuple[re.Pattern[str], list[str]]] = [
    (re.compile(r"\b(elderly|older (adults?|people|patients)|geriatric\w*|old age|senior citizens?)\b", re.I), ["nfi-appendix-17", "nfi-general-advice"]),
    (re.compile(r"\b(renal|kidney)\b", re.I), ["nfi-appendix-10d", "nfi-appendix-17"]),
    (re.compile(r"\b(hepatic|liver)\b", re.I), ["nfi-appendix-10a"]),
    (re.compile(r"\b(pregnan\w*)\b", re.I), ["nfi-appendix-10c"]),
    (re.compile(r"\b(breast ?feed\w*|lactat\w*|nursing mothers?|breast milk)\b", re.I), ["nfi-appendix-10b"]),
    (re.compile(r"\balcohol\b", re.I), ["nfi-appendix-9a"]),
    (re.compile(r"\b(contraceptive|birth control)\b", re.I), ["nfi-appendix-9b"]),
    (re.compile(r"\b(food|meal|milk|grapefruit|diet)\b.*\binteract|\binteract\w*\b.*\b(food|meal|milk|grapefruit)\b", re.I), ["nfi-appendix-9d"]),
    (re.compile(r"\binteract\w*\b", re.I), ["nfi-appendix-9c", "nfi-appendix-9a", "nfi-appendix-9d"]),
    (re.compile(r"\b(allerg\w*|anaphyla\w*)\b", re.I), ["nfi-appendix-4"]),
    (re.compile(r"\b(dispos\w*|expired|throw away)\b", re.I), ["nfi-appendix-6"]),
    (re.compile(r"\b(stor(e|ed|age|ing)|refrigerat\w*|fridge)\b", re.I), ["nfi-appendix-18"]),
    (re.compile(r"\b(poison\w*)\b", re.I), ["nfi-appendix-8", "nfi-chapter-7"]),
    (re.compile(r"\bbanned\b|\bprohibited\b", re.I), ["nfi-appendix-11"]),
    (re.compile(r"\b(pharmacovigilance|pvpi|report(ing)? (a |an )?(side effect|adverse))\b", re.I), ["nfi-appendix-15"]),
    (re.compile(r"\b(antibiotic resistance|antimicrobial resistance)\b", re.I), ["nfi-appendix-1"]),
    (re.compile(r"\b(lab(oratory)? (values?|tests?|parameters?)|normal range)\b", re.I), ["nfi-appendix-5"]),
    (re.compile(r"\b(therapeutic drug monitoring|tdm)\b", re.I), ["nfi-appendix-19"]),
    (re.compile(r"\b(vaccin\w*|immuni[sz]ation)\b", re.I), ["nfi-appendix-13"]),
    (re.compile(r"\b(essential medicines?|nlem)\b", re.I), ["nfi-appendix-14"]),
    (re.compile(r"\b(healthy life ?style|lifestyle)\b", re.I), ["nfi-appendix-20"]),
    (re.compile(r"\b(prescrib\w*|rational use)\b", re.I), ["nfi-general-advice"]),
]


def route_topics(question: str, available: dict[str, str]) -> list[str]:
    """Topic ids for a question, limited to topics actually loaded (so nothing is routed to data that
    isn't there)."""
    out: list[str] = []
    for pattern, ids in TOPIC_RULES:
        if pattern.search(question):
            out += [i for i in ids if i in available and i not in out]
    return out


_SENTENCE = re.compile(r"[^.!?]+[.!?]?")
_WORD = re.compile(r"[a-z]{3,}")
_STOP = frozenset("what which does the reference say about documented for with from that this have are patients patient".split())


def focus(document: Document, question: str, max_chars: int = 600) -> Document:
    """The sentences of a reference page that share the most words with the question, in page order
    (a page is long; the answer and the model only need the relevant part). Text is kept verbatim."""
    terms = {w for w in _WORD.findall(question.lower()) if w not in _STOP}
    sentences = [s.strip() for s in _SENTENCE.findall(document.page_content) if s.strip()]
    if not terms or not sentences:
        return document
    scored = sorted(range(len(sentences)), key=lambda i: -len(terms & set(_WORD.findall(sentences[i].lower()))))
    keep: list[int] = []
    total = 0
    for i in scored:
        if total + len(sentences[i]) > max_chars and keep:
            break
        if not terms & set(_WORD.findall(sentences[i].lower())):
            break
        keep.append(i)
        total += len(sentences[i])
    text = " ".join(sentences[i] for i in sorted(keep)) if keep else document.page_content[:max_chars]
    return Document(page_content=text, metadata=document.metadata, id=document.id)
