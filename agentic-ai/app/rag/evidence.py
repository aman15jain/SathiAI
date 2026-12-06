"""Deterministic evidence assessment for retrieved knowledge: citations, retrieval confidence and
source-conflict detection. No model is involved — the same chunks always give the same result."""
from __future__ import annotations

import re
from dataclasses import dataclass
from typing import Literal

from app.rag.knowledge import SECTION_TITLES, KnowledgeEntry, MedicineCatalog

Confidence = Literal["high", "medium", "low"]

#: Cosine similarity below which a semantic match is treated as weak.
WEAK_SIMILARITY = 0.55
_QUANTITY = re.compile(r"(\d+(?:\.\d+)?)\s*(mcg|µg|mg|g|ml|iu|units?)\b", re.I)
_MG = {"mcg": 0.001, "µg": 0.001, "mg": 1.0, "g": 1000.0}


@dataclass(frozen=True)
class Citation:
    source_id: str
    source_name: str
    edition: str | None
    page: str | None
    section: str | None
    verification_status: str
    chunk_id: str | None = None
    jurisdiction: str | None = None
    publication_date: str | None = None
    version: str | None = None
    url: str | None = None
    notice: str | None = None
    chapter: str | None = None

    def as_dict(self) -> dict:
        return {
            "source_id": self.source_id,
            "source_name": self.source_name,
            "edition": self.edition,
            "page": self.page,
            "section": self.section,
            "verification_status": self.verification_status,
            "jurisdiction": self.jurisdiction,
            "publication_date": self.publication_date,
            "version": self.version,
            "url": self.url,
            "notice": self.notice,
            "chapter": self.chapter,
        }


def citation_for(entry: KnowledgeEntry, section: str, chunk_id: str | None = None) -> Citation:
    return Citation(
        source_id=entry.source.source_id,
        source_name=entry.source.source_name,
        edition=entry.source.edition,
        page=entry.page_for(section),
        section=section,
        verification_status=entry.source.verification_status,
        chunk_id=chunk_id,
        jurisdiction=entry.source.jurisdiction,
        publication_date=entry.source.publication_date,
        version=entry.source.version,
        url=entry.source.url,
        notice=entry.source.notice,
        chapter=entry.chapter_for(section),
    )


def citation_from_metadata(meta: dict, chunk_id: str | None = None) -> Citation:
    """Citation for a reference-page chunk (appendix / chapter text), which has no catalog entry."""
    return Citation(
        source_id=meta.get("source", ""),
        source_name=meta.get("source_name", ""),
        edition=meta.get("edition"),
        page=meta.get("page"),
        section=meta.get("section"),
        verification_status=meta.get("verification_status", "unverified"),
        chunk_id=chunk_id,
        jurisdiction=meta.get("jurisdiction"),
        notice=meta.get("notice"),
        chapter=meta.get("chapter"),
    )


def entry_for_chunk(catalog: MedicineCatalog, metadata: dict) -> KnowledgeEntry | None:
    """The catalog entry a stored chunk came from (citations are resolved from the catalog, so
    vectors stored before source metadata existed still cite correctly). With several records of
    one medicine in one source, the chunk's record id picks the right one (and so the right page)."""
    source = metadata.get("source")
    record = metadata.get("record_id")
    candidates = [
        e for e in catalog.by_medicine.get(metadata.get("medicine_id", ""), [])
        if (e.legacy and source == "knowledge_base.json") or e.source.source_id == source
    ]
    exact = [e for e in candidates if e.record_id == record]
    return (exact or candidates or [None])[0]


def quantities_mg(text: str) -> set[tuple[float, str]]:
    """Dose quantities mentioned in text, mass units normalised to mg."""
    out: set[tuple[float, str]] = set()
    for amount, unit in _QUANTITY.findall(text):
        u = unit.lower().rstrip("s") if unit.lower() not in ("mcg", "µg") else unit.lower()
        value = float(amount)
        if u in _MG:
            out.add((round(value * _MG[u], 6), "mg"))
        else:
            out.add((value, u))
    return out


def detect_conflicts(texts_by_source: dict[str, list[tuple[str, str]]]) -> list[str]:
    """`texts_by_source`: section -> [(source_name, text)]. Two sources conflict on a section when
    both state dose quantities and the sets differ. Reported in plain words; never resolved by
    picking one."""
    conflicts: list[str] = []
    for section, items in texts_by_source.items():
        stated = [(name, quantities_mg(text)) for name, text in items]
        stated = [(n, q) for n, q in stated if q]
        for i in range(len(stated)):
            for j in range(i + 1, len(stated)):
                (a, qa), (b, qb) = stated[i], stated[j]
                if a != b and qa != qb:
                    first, second = sorted((a, b))
                    conflicts.append(
                        f"{first} and {second} give different figures for {SECTION_TITLES.get(section, section).lower()} — "
                        "please check with a doctor or pharmacist."
                    )
    return list(dict.fromkeys(conflicts))


def assess_confidence(
    *,
    intent_sections: list[str],
    retrieved_sections: list[str],
    top_similarity: float | None,
    lexical_hit: bool,
    verified: bool,
    identified_by: str,
) -> tuple[Confidence, list[str]]:
    """HIGH: the asked-about section was retrieved, from a verified source, with a strong match.
    MEDIUM: relevant text was found but the source is unverified, the match is only by brand/synonym,
    or the question had no specific section. LOW: the asked-about section wasn't found or the match
    is weak — the agent must then say it doesn't have that information."""
    reasons: list[str] = []
    asked = [s for s in intent_sections if s in retrieved_sections]
    if intent_sections and not asked:
        return "low", [f"No {', '.join(SECTION_TITLES.get(s, s).lower() for s in intent_sections)} information was found."]
    # The medicine is already identified, so its own section on the asked topic is a match by itself.
    strong = bool(asked) or (top_similarity is not None and top_similarity >= WEAK_SIMILARITY) or lexical_hit
    if not strong:
        return "low", ["The best match was weak."]
    if not verified:
        reasons.append("The source has not been clinically verified.")
    if identified_by in ("brand", "synonym"):
        reasons.append(f"The medicine was recognised by its {identified_by} name.")
    if not intent_sections:
        reasons.append("The question did not ask about a specific topic.")
    return ("medium" if reasons else "high"), reasons
