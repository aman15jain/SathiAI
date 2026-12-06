"""Structured, cited medicine information for the medicine details screen, and documented
side-effect lookups for symptom reports. Both are deterministic lookups over the knowledge catalog:
every text shown is source text (never model-written), each with its citation, and a section a
source doesn't provide is reported as unavailable — never filled in.
"""
from __future__ import annotations

import re

from app.rag.evidence import citation_for, detect_conflicts
from app.rag.knowledge import OPTIONAL_SECTIONS, SECTION_TITLES, SECTIONS, MedicineCatalog, contains_term
from app.schemas.agents import (
    Citation,
    InformationSection,
    InteractionMention,
    MedicineDescriptor,
    MedicineInformation,
    SideEffectMatch,
    SymptomTerm,
)

DISCLAIMER = (
    "General information from the sources listed, not medical advice. Always follow the prescription and the advice "
    "of your doctor or pharmacist, and don't stop or change a medicine on your own."
)
_NO_VERIFIED_DOSAGE = (
    "No verified dosage information is available. Follow the prescription, and ask the doctor or pharmacist about the dose."
)
_NOT_AVAILABLE = "Not available in the current sources."
#: Shown on any section that includes unverified text (curated summaries or imported label text).
UNVERIFIED_NOTE = "From a source that has not been clinically verified for this app."


def build_medicine_information(catalog: MedicineCatalog, medicine: MedicineDescriptor) -> MedicineInformation:
    identification = catalog.identify_descriptor(medicine.name, medicine.generic_name, medicine.brand_name, medicine.ingredients)
    if not identification.found:
        return MedicineInformation(
            matched=False,
            confidence="low",
            disclaimer=DISCLAIMER,
            message=f"I don't have information about {medicine.name} in the medicine knowledge base yet. Please ask your doctor or pharmacist.",
        )

    kinds = {m.match_type for m in identification.matches}
    # Several medicines matched through separate ingredients = a combination product (expected).
    # Several matched only through names/brands = genuinely ambiguous: show nothing, ask.
    ambiguous = len(identification.medicine_ids) > 1 and not kinds <= {"generic", "ingredient"}
    if ambiguous:
        return MedicineInformation(
            matched=False,
            ambiguous=True,
            candidates=identification.names,
            matched_entries=[{"name": m.name, "match_type": m.match_type} for m in identification.matches],
            confidence="low",
            disclaimer=DISCLAIMER,
            message=f"\"{medicine.name}\" could mean {' or '.join(identification.names)}. Add the generic name or ingredients from the strip so the right information can be shown.",
        )

    combination = len(identification.medicine_ids) > 1
    sections: list[InformationSection] = []
    texts_by_section: dict[str, list[tuple[str, str]]] = {}
    used_verified: list[bool] = []

    for section in SECTIONS:
        parts: list[str] = []
        citations: list[Citation] = []
        skipped_unverified_dosage = False
        for mid in identification.medicine_ids:
            for entry in catalog.entries_for(mid):
                text = entry.sections.get(section)
                if not text:
                    continue
                if section == "dosage" and not entry.source.verified:
                    skipped_unverified_dosage = True
                    continue
                parts.append(f"{entry.name}: {text}" if combination else text)
                citations.append(Citation(**citation_for(entry, section).as_dict()))
                texts_by_section.setdefault(section, []).append((entry.source.source_name, text))
                used_verified.append(entry.source.verified)
        if parts:
            unverified = any(c.verification_status != "verified" for c in citations)
            sections.append(
                InformationSection(
                    key=section,
                    title=SECTION_TITLES[section],
                    available=True,
                    text="\n\n".join(parts),
                    citations=citations,
                    note=UNVERIFIED_NOTE if unverified else None,
                )
            )
        elif section in OPTIONAL_SECTIONS:
            continue  # only some sources have it: don't add an "unavailable" row for every medicine
        else:
            sections.append(
                InformationSection(
                    key=section,
                    title=SECTION_TITLES[section],
                    available=False,
                    note=_NO_VERIFIED_DOSAGE if section == "dosage" or skipped_unverified_dosage else _NOT_AVAILABLE,
                )
            )

    all_verified = bool(used_verified) and all(used_verified)
    strong_match = kinds <= {"generic", "ingredient"}
    confidence = "high" if all_verified and strong_match else "medium"
    return MedicineInformation(
        matched=True,
        candidates=identification.names,
        matched_entries=[{"name": m.name, "match_type": m.match_type} for m in identification.matches],
        sections=sections,
        confidence=confidence,
        conflicts=detect_conflicts(texts_by_section),
        disclaimer=DISCLAIMER,
        message=None if all_verified else "Some of this information comes from sources that have not been clinically verified for this app.",
    )


_SENTENCE = re.compile(r"[^.!?]+[.!?]?")
_EXCERPT_WINDOW = 110


def _excerpt(text: str, term: str) -> str:
    """The sentence mentioning the symptom. Label text flattened from tables has no real sentences
    ("8 Dizziness 1." or a whole table run together), so then a window of words around it is shown."""
    sentence = next((s.strip() for s in _SENTENCE.findall(text) if contains_term(s, term)), None)
    if sentence and 40 <= len(sentence) <= 300:
        return sentence
    match = re.search(rf"(?<![a-z0-9]){re.escape(term)}(?![a-z0-9])", text, re.I)
    if not match:
        return sentence or text[: 2 * _EXCERPT_WINDOW]
    start, end = max(0, match.start() - _EXCERPT_WINDOW), min(len(text), match.end() + _EXCERPT_WINDOW)
    start = text.rfind(" ", 0, start) + 1 if start > 0 else 0
    end = text.find(" ", end) if end < len(text) and text.find(" ", end) != -1 else len(text)
    return f"{'...' if start > 0 else ''}{text[start:end].strip()}{'...' if end < len(text) else ''}"


def find_side_effect_mentions(catalog: MedicineCatalog, medicines: list[MedicineDescriptor], symptoms: list[SymptomTerm]) -> list[SideEffectMatch]:
    """Where a reported symptom is mentioned in a medicine's documented side effects. Plain term
    matching (no model). A match is a *possible* association to show a person, nothing more."""
    matches: list[SideEffectMatch] = []
    for medicine in medicines:
        if not medicine.id:
            continue
        identification = catalog.identify_descriptor(medicine.name, medicine.generic_name, medicine.brand_name, medicine.ingredients)
        if len(identification.medicine_ids) > 1 and not {m.match_type for m in identification.matches} <= {"generic", "ingredient"}:
            continue  # ambiguous: don't guess which medicine's side effects apply
        for mid in identification.medicine_ids:
            for entry in catalog.entries_for(mid):
                text = entry.sections.get("side_effects")
                if not text:
                    continue
                for symptom in symptoms:
                    terms = [symptom.label, *symptom.synonyms]
                    term = next((t for t in terms if contains_term(text, t)), None)
                    if term is None:
                        continue
                    matches.append(
                        SideEffectMatch(
                            medicine_id=medicine.id,
                            symptom_id=symptom.id,
                            excerpt=_excerpt(text, term),
                            citation=Citation(**citation_for(entry, "side_effects").as_dict()),
                        )
                    )
    return matches


#: Label sections where another medicine being named is relevant to taking them together.
_INTERACTION_SECTIONS = ("interactions", "contraindications", "warnings", "precautions")
_MIN_TERM = 4


def _resolve(catalog: MedicineCatalog, m: MedicineDescriptor) -> list[str]:
    ident = catalog.identify_descriptor(m.name, m.generic_name, m.brand_name, m.ingredients)
    if len(ident.medicine_ids) > 1 and not {x.match_type for x in ident.matches} <= {"generic", "ingredient"}:
        return []  # ambiguous: don't guess
    return ident.medicine_ids


def _terms(catalog: MedicineCatalog, m: MedicineDescriptor, ids: list[str]) -> set[str]:
    terms = {m.generic_name or "", *m.ingredients}
    for mid in ids:
        for e in catalog.by_medicine.get(mid, []):
            terms.update(x for x in (e.name, e.generic_name, *e.synonyms, *e.active_ingredients) if x)
    return {x for x in terms if len(x) >= _MIN_TERM}


def find_label_interactions(catalog: MedicineCatalog, medicines: list[MedicineDescriptor]) -> list[InteractionMention]:
    """Pairs of the elder's own medicines where one medicine's label text (interactions, who should
    not take it, warnings, precautions) names the other by generic name, synonym or ingredient.
    Deterministic term matching, no model. A mention is evidence to show a pharmacist or doctor; it
    is not a verdict that the combination is unsafe, and absence of a mention proves nothing (labels
    often name drug classes, e.g. "NSAIDs", which are not matched here)."""
    resolved = [(m, ids) for m in medicines if m.id for ids in [_resolve(catalog, m)] if ids]
    out: list[InteractionMention] = []
    seen: set[tuple[str, str, str]] = set()
    for a, a_ids in resolved:
        a_terms = _terms(catalog, a, a_ids)
        for b, b_ids in resolved:
            if a.id == b.id or set(a_ids) & set(b_ids):
                continue  # same medicine / shared ingredient: the duplicate-ingredient rule covers it
            b_terms = sorted(_terms(catalog, b, b_ids) - a_terms, key=len, reverse=True)
            for mid in a_ids:
                for entry in catalog.entries_for(mid):
                    key = (a.id, b.id, entry.source.source_id)
                    if key in seen:
                        continue
                    for section in _INTERACTION_SECTIONS:
                        text = entry.sections.get(section)
                        term = next((x for x in b_terms if text and contains_term(text, x)), None) if text else None
                        if term:
                            seen.add(key)
                            out.append(
                                InteractionMention(
                                    medicine_id=a.id,  # type: ignore[arg-type]
                                    other_medicine_id=b.id,  # type: ignore[arg-type]
                                    matched_term=term,
                                    excerpt=_excerpt(text, term),
                                    citation=Citation(**citation_for(entry, section).as_dict()),
                                )
                            )
                            break
    return out
