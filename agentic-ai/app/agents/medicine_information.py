"""Structured, cited medicine information for the medicine details screen, and documented
side-effect lookups for symptom reports. Both are deterministic lookups over the knowledge catalog:
every text shown is source text (never model-written), each with its citation, and a section a
source doesn't provide is reported as unavailable — never filled in.
"""
from __future__ import annotations

import re

from app.rag.evidence import citation_for, detect_conflicts
from app.rag.knowledge import SECTION_TITLES, SECTIONS, MedicineCatalog, contains_term
from app.schemas.agents import Citation, InformationSection, MedicineDescriptor, MedicineInformation, SideEffectMatch, SymptomTerm

DISCLAIMER = (
    "General information from the sources listed, not medical advice. Always follow the prescription and the advice "
    "of your doctor or pharmacist, and don't stop or change a medicine on your own."
)
_NO_VERIFIED_DOSAGE = (
    "No verified dosage information is available. Follow the prescription, and ask the doctor or pharmacist about the dose."
)
_NOT_AVAILABLE = "Not available in the current sources."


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
                    note="From a summary that has not been clinically verified." if unverified else None,
                )
            )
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
        message=None if all_verified else "Some of this information comes from summaries that have not been clinically verified.",
    )


_SENTENCE = re.compile(r"[^.!?]+[.!?]?")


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
                    sentence = next((s.strip() for s in _SENTENCE.findall(text) if contains_term(s, term)), text)
                    matches.append(
                        SideEffectMatch(
                            medicine_id=medicine.id,
                            symptom_id=symptom.id,
                            excerpt=sentence,
                            citation=Citation(**citation_for(entry, "side_effects").as_dict()),
                        )
                    )
    return matches
