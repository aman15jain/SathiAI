"""Medicine-specific hybrid retrieval: semantic (Gemini embeddings + pgvector cosine) and lexical
(BM25 over the same chunks), fused with Reciprocal Rank Fusion, always filtered to the medicine(s)
the question is about. Deterministic apart from the embedding call itself.

The lexical side only re-ranks chunks of the already-identified medicine; it is not a fallback. If
the vector search fails, retrieval fails visibly (RagUnavailableError) — exactly as before.
"""
from __future__ import annotations

import math
import re
from collections import Counter
from dataclasses import dataclass

from langchain_core.documents import Document

_TOKEN = re.compile(r"[a-z0-9]+")
_STOPWORDS = frozenset(
    "a an and are as at be by can do does for from has have how i if in is it its me my of on or should "
    "the this to was what when which who why will with you your about tell".split()
)
_RRF_K = 60
#: US label text that tells an elder nothing (reporting phone numbers, trial methods, missing tables).
_BOILERPLATE = re.compile(r"1-800-FDA|medwatch|listed in Table|\bTable \d|clinical trials are conducted", re.I)

#: Question wording -> knowledge-base sections it is asking about.
INTENT_PATTERNS: dict[str, re.Pattern[str]] = {
    "side_effects": re.compile(r"\b(side ?effects?|adverse|reactions?|make me feel|cause)\b", re.I),
    "uses": re.compile(r"\b(used for|use of|uses|what is it for|what is .* for|purpose|why do i take|treat|indication)\b", re.I),
    "dosage": re.compile(r"\b(dose|dosage|how much|how many|how often|mg|maximum|max)\b", re.I),
    "contraindications": re.compile(r"\b(contraindicat\w*|should not take|shouldn'?t take|who can'?t take|avoid if)\b", re.I),
    "warnings": re.compile(r"\b(warnings?|precautions?|careful|be aware|risks?|safe)\b", re.I),
    "precautions": re.compile(r"\b(precautions?|careful|kidney|liver|renal|hepatic|pregnan\w*|elderly|older|geriatric\w*|old age)\b", re.I),
    "hepatic_impairment": re.compile(r"\b(liver|hepatic)\b", re.I),
    "lactation": re.compile(r"\b(breast ?feed\w*|lactat\w*|nursing|breast milk)\b", re.I),
    "interactions": re.compile(r"\b(interact\w*|with other|together with|combine|mix)\b", re.I),
    "overdose": re.compile(r"\b(overdose|too much|too many|extra dose)\b", re.I),
    "composition": re.compile(r"\b(composition|strengths?|available as|comes in|contains?|ingredients?|forms?)\b", re.I),
}


def detect_intent_sections(question: str) -> list[str]:
    return [section for section, pattern in INTENT_PATTERNS.items() if pattern.search(question)]


def tokenize(text: str) -> list[str]:
    return [t for t in _TOKEN.findall(text.lower()) if t not in _STOPWORDS]


class LexicalIndex:
    """Okapi BM25 over the knowledge-base chunks (k1=1.5, b=0.75)."""

    def __init__(self, chunks: list[Document], k1: float = 1.5, b: float = 0.75):
        self._chunks = {c.id: c for c in chunks if c.id}
        self._tf = {cid: Counter(tokenize(c.page_content)) for cid, c in self._chunks.items()}
        self._len = {cid: sum(tf.values()) for cid, tf in self._tf.items()}
        self._avg = (sum(self._len.values()) / len(self._len)) if self._len else 0.0
        df: Counter[str] = Counter()
        for tf in self._tf.values():
            df.update(tf.keys())
        n = len(self._tf)
        self._idf = {t: math.log(1 + (n - d + 0.5) / (d + 0.5)) for t, d in df.items()}
        self._k1, self._b = k1, b

    def chunk(self, chunk_id: str) -> Document | None:
        return self._chunks.get(chunk_id)

    def ids_for(self, medicine_ids: list[str]) -> list[str]:
        return [cid for cid, c in self._chunks.items() if c.metadata.get("medicine_id") in medicine_ids]

    def score(self, query: str, chunk_ids: list[str]) -> dict[str, float]:
        terms = tokenize(query)
        scores: dict[str, float] = {}
        for cid in chunk_ids:
            tf, length = self._tf.get(cid), self._len.get(cid, 0)
            if tf is None:
                continue
            s = 0.0
            for t in terms:
                f = tf.get(t, 0)
                if f:
                    s += self._idf.get(t, 0.0) * f * (self._k1 + 1) / (f + self._k1 * (1 - self._b + self._b * length / (self._avg or 1)))
            scores[cid] = s
        return scores


def reciprocal_rank_fusion(rankings: list[list[str]], k: int = _RRF_K) -> dict[str, float]:
    fused: dict[str, float] = {}
    for ranking in rankings:
        for rank, cid in enumerate(ranking):
            fused[cid] = fused.get(cid, 0.0) + 1.0 / (k + rank + 1)
    return fused


@dataclass(frozen=True)
class ScoredChunk:
    document: Document
    vector_score: float | None
    lexical_score: float
    fused_score: float
    intent_match: bool

    @property
    def id(self) -> str:
        return self.document.id or self.document.metadata.get("chunk_id", "")

    @property
    def section(self) -> str:
        return self.document.metadata.get("section", "")


def fuse(
    vector_hits: list[tuple[Document, float]],
    lexical_scores: dict[str, float],
    index: LexicalIndex,
    intent_sections: list[str],
    k: int,
) -> list[ScoredChunk]:
    """RRF over the vector ranking and the BM25 ranking, then a deterministic boost for chunks in
    the section the question asks about. Every chunk of that section is a candidate, even when neither
    ranking found it: short entries ("rheumatoid arthritis, osteoarthritis") share no words with "what
    is it used for". Boilerplate comes after the section's other chunks. Ties break on chunk id, so ordering is reproducible."""
    vector_rank = [d.id or d.metadata.get("chunk_id", "") for d, _ in vector_hits]
    vector_scores = {d.id or d.metadata.get("chunk_id", ""): s for d, s in vector_hits}
    lexical_rank = [cid for cid, s in sorted(lexical_scores.items(), key=lambda kv: (-kv[1], kv[0])) if s > 0]
    fused = reciprocal_rank_fusion([vector_rank, lexical_rank])
    for cid in lexical_scores:
        chunk = index.chunk(cid)
        if chunk is not None and chunk.metadata.get("section") in intent_sections:
            fused.setdefault(cid, 0.0)

    docs = {d.id or d.metadata.get("chunk_id", ""): d for d, _ in vector_hits}
    out: list[ScoredChunk] = []
    for cid, score in fused.items():
        doc = docs.get(cid) or index.chunk(cid)
        if doc is None:
            continue
        intent = doc.metadata.get("section") in intent_sections
        boost = 0.0 if not intent else 0.5 if _BOILERPLATE.search(doc.page_content) else 1.0
        out.append(ScoredChunk(doc, vector_scores.get(cid), lexical_scores.get(cid, 0.0), score + boost, intent))
    out.sort(key=lambda c: (-c.fused_score, c.id))
    return out[:k]
