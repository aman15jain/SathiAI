"""The medicine knowledge catalog: every knowledge-base entry (from any authorised source), how to
recognise a medicine in text (generic name, brand name, synonym, active ingredient), and where each
piece of text came from (source, edition, page, verification status).

Nothing here is generated. An entry only contains sections its source actually provides; a missing
section stays missing and is reported as unavailable — never filled in.
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field
from typing import Literal

SECTION_TITLES: dict[str, str] = {
    "uses": "Uses",
    "composition": "Forms and strengths",
    "dosage": "Dosage",
    "side_effects": "Side effects",
    "contraindications": "Who should not take it",
    "precautions": "Precautions",
    "warnings": "Warnings",
    "interactions": "Interactions",
    "overdose": "Overdose",
    "storage": "Storage",
    # From formulary appendix tables (e.g. NFI Appendix 10a / 10b); shown only when a source has them.
    "hepatic_impairment": "Liver problems (hepatic impairment)",
    "lactation": "Breastfeeding",
}
SECTIONS: tuple[str, ...] = tuple(SECTION_TITLES)
#: Sections only some sources provide; the medicine details screen omits them when unavailable.
OPTIONAL_SECTIONS = frozenset({"hepatic_impairment", "lactation"})

#: The original eight plain-language entries (data/medicines/knowledge_base.json) were written for
#: this project and have not been clinically verified — they are always labelled as such.
DEFAULT_SOURCE: dict = {
    "source_id": "sathi-curated-v1",
    "source_name": "SathiAI curated plain-language summaries",
    "edition": None,
    "verification_status": "unverified",
    "license_status": "project_authored",
}

VerificationStatus = Literal["verified", "unverified"]
MatchType = Literal["generic", "ingredient", "brand", "synonym", "name"]


def medicine_id(name: str) -> str:
    """Knowledge-base identity of a medicine. NOT a reference to any user's personal medicine row."""
    return re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")


def _norm(text: str) -> str:
    return re.sub(r"\s+", " ", re.sub(r"[^a-z0-9ऀ-ॿ]+", " ", text.lower())).strip()


def contains_term(text: str, term: str) -> bool:
    """Whole-word containment ("aspirin" in "is aspirin safe", but "pen" not in "penicillin")."""
    t = _norm(term)
    return bool(t) and f" {t} " in f" {_norm(text)} "


@dataclass(frozen=True)
class SourceInfo:
    source_id: str
    source_name: str
    edition: str | None
    verification_status: VerificationStatus
    license_status: str
    #: Provenance shown with citations (optional; curated summaries have none).
    jurisdiction: str | None = None
    publication_date: str | None = None
    version: str | None = None
    url: str | None = None
    notice: str | None = None

    @property
    def verified(self) -> bool:
        return self.verification_status == "verified"


@dataclass(frozen=True)
class KnowledgeEntry:
    name: str
    medicine_id: str
    generic_name: str | None
    brand_names: tuple[str, ...]
    synonyms: tuple[str, ...]
    active_ingredients: tuple[str, ...]
    sections: dict[str, str]
    #: Physical PDF page (or page range) per section, when the source is a paginated document.
    pages: dict[str, str]
    source: SourceInfo
    #: True for entries written in the original format without a `source` block.
    legacy: bool = False
    #: Where the entry sits in its book (e.g. "Chapter 26: Hormones, Contraceptives and Related Drugs").
    chapter: str | None = None
    #: Distinguishes several records of one medicine in one source (e.g. a monograph in two chapters).
    record_id: str | None = None
    #: Per-section location when a section comes from elsewhere in the book (e.g. an appendix table).
    section_chapters: dict[str, str] = field(default_factory=dict)

    def chapter_for(self, section: str) -> str | None:
        return self.section_chapters.get(section) or self.chapter

    def page_for(self, section: str) -> str | None:
        return self.pages.get(section) or self.pages.get("*")


def parse_entry(raw: dict) -> KnowledgeEntry:
    if not raw.get("name"):
        raise ValueError("knowledge entry is missing a name")
    src = raw.get("source") or DEFAULT_SOURCE
    status = src.get("verification_status", "unverified")
    if status not in ("verified", "unverified"):
        raise ValueError(f"unknown verification_status '{status}' for {raw['name']}")
    generic = raw.get("generic_name")
    # Legacy `aliases` mixed brands and synonyms; they're kept as name variants of unknown kind.
    synonyms = tuple(raw.get("synonyms", ())) + tuple(raw.get("aliases", ()))
    return KnowledgeEntry(
        name=raw["name"],
        medicine_id=medicine_id(generic or raw["name"]),
        generic_name=generic,
        brand_names=tuple(raw.get("brand_names", ())),
        synonyms=synonyms,
        active_ingredients=tuple(raw.get("active_ingredients", ())) or ((generic,) if generic else ()),
        sections={s: raw[s] for s in SECTIONS if raw.get(s)},
        pages={str(k): str(v) for k, v in (raw.get("pages") or {}).items()},
        source=SourceInfo(
            source_id=src.get("source_id", DEFAULT_SOURCE["source_id"]),
            source_name=src.get("source_name", DEFAULT_SOURCE["source_name"]),
            edition=src.get("edition"),
            verification_status=status,
            license_status=src.get("license_status", "unknown"),
            jurisdiction=src.get("jurisdiction"),
            publication_date=src.get("publication_date"),
            version=src.get("version"),
            url=src.get("reference_url"),
            notice=src.get("notice"),
        ),
        legacy="source" not in raw,
        chapter=raw.get("chapter"),
        record_id=raw.get("record_id"),
        section_chapters={str(k): str(v) for k, v in (raw.get("section_chapters") or {}).items()},
    )


@dataclass(frozen=True)
class MedicineMatch:
    medicine_id: str
    name: str
    matched_term: str
    match_type: MatchType


@dataclass(frozen=True)
class Identification:
    matches: list[MedicineMatch] = field(default_factory=list)

    @property
    def medicine_ids(self) -> list[str]:
        return list(dict.fromkeys(m.medicine_id for m in self.matches))

    @property
    def names(self) -> list[str]:
        return list(dict.fromkeys(m.name for m in self.matches))

    @property
    def ambiguous(self) -> bool:
        """More than one different medicine could be meant — the agent must ask, not pick one."""
        return len(self.medicine_ids) > 1

    @property
    def found(self) -> bool:
        return bool(self.matches)


class MedicineCatalog:
    """All knowledge entries, grouped by medicine (one medicine may have entries from several
    sources, e.g. a curated summary and a verified formulary monograph)."""

    def __init__(self, entries: list[dict]):
        self.entries: list[KnowledgeEntry] = [parse_entry(e) for e in entries]
        self.by_medicine: dict[str, list[KnowledgeEntry]] = {}
        for entry in self.entries:
            self.by_medicine.setdefault(entry.medicine_id, []).append(entry)
        # term -> {(medicine_id, match_type)}; generic/ingredient terms rank above brand/synonym.
        self._terms: list[tuple[str, str, MatchType]] = []
        for entry in self.entries:
            terms: list[tuple[str, MatchType]] = [(entry.name, "name")]
            if entry.generic_name:
                terms.append((entry.generic_name, "generic"))
            terms += [(i, "ingredient") for i in entry.active_ingredients]
            terms += [(b, "brand") for b in entry.brand_names]
            terms += [(s, "synonym") for s in entry.synonyms]
            for term, kind in terms:
                self._terms.append((_norm(term), entry.medicine_id, kind))

    def display_name(self, mid: str) -> str:
        entries = self.by_medicine.get(mid, [])
        return entries[0].name if entries else mid

    def entries_for(self, mid: str) -> list[KnowledgeEntry]:
        """Verified sources first."""
        return sorted(self.by_medicine.get(mid, []), key=lambda e: (not e.source.verified, e.source.source_id))

    def identify(self, text: str) -> Identification:
        """Every medicine named in free text. Longer terms win over terms they contain (so
        "metformin hydrochloride" isn't also counted as a separate "metformin" mention)."""
        found: dict[str, MedicineMatch] = {}
        hits = [(term, mid, kind) for term, mid, kind in self._terms if term and contains_term(text, term)]
        hits.sort(key=lambda h: -len(h[0]))
        used_spans: list[str] = []
        for term, mid, kind in hits:
            if any(contains_term(longer, term) and longer != term for longer in used_spans):
                continue
            used_spans.append(term)
            if mid not in found or _rank(kind) < _rank(found[mid].match_type):
                found[mid] = MedicineMatch(mid, self.display_name(mid), term, kind)
        return Identification(list(found.values()))

    def identify_descriptor(self, name: str, generic_name: str | None, brand_name: str | None, ingredients: list[str]) -> Identification:
        """Matches an elder's recorded medicine. Structured fields (generic name, ingredients) are
        tried first; the free-text name only if they found nothing. A combination product matches
        every ingredient the catalog knows."""
        matches: dict[str, MedicineMatch] = {}

        def add(term: str, kinds: tuple[MatchType, ...], as_kind: MatchType) -> None:
            t = _norm(term)
            for cand, mid, kind in self._terms:
                if cand == t and kind in kinds and mid not in matches:
                    matches[mid] = MedicineMatch(mid, self.display_name(mid), cand, as_kind)

        if generic_name:
            add(generic_name, ("generic", "name", "ingredient", "synonym"), "generic")
        for ingredient in ingredients:
            add(ingredient, ("generic", "name", "ingredient", "synonym"), "ingredient")
        if not matches and brand_name:
            add(brand_name, ("brand", "synonym", "name"), "brand")
        if not matches:
            return self.identify(" ".join(filter(None, [name, brand_name])))
        return Identification(list(matches.values()))


def _rank(kind: MatchType) -> int:
    return {"generic": 0, "ingredient": 1, "name": 2, "brand": 3, "synonym": 4}[kind]
