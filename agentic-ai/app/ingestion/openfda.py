"""Imports official U.S. FDA drug labels from openFDA (public domain, CC0) into the medicine
knowledge base, as UNVERIFIED label text.

    python -m app.ingestion openfda                 # every medicine in data/sources/openfda-medicines.json
    python -m app.ingestion openfda --only Warfarin --dry-run

What it does, per medicine:
  * asks openFDA for the most recently updated single-ingredient label of that generic name
    (oral products only; prescription labels first, over-the-counter "Drug Facts" labels if there is none);
  * keeps only the sections the app shows (uses, forms and strengths, side effects, who should not
    take it, warnings incl. the boxed warning, precautions incl. use in older adults, interactions,
    overdose, storage), strips section numbers and cross-references, and caps each section;
  * writes the result into data/medicines/knowledge_base.json, replacing earlier openFDA entries and
    leaving every other entry untouched.

What it deliberately does NOT do:
  * import dosage text: the app only ever shows dosage from a clinician-verified source;
  * mark anything verified, or feed numbers into the safety engine (backend clinical-reference.json
    stays clinician-verified only);
  * send anything but generic medicine names to openFDA (no user or elder data).
"""
from __future__ import annotations

import json
import re
import time
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path

import httpx

from app.ingestion.license_gate import SourceManifest, assert_storage_permitted
from app.rag.knowledge import parse_entry

API_URL = "https://api.fda.gov/drug/label.json"
#: Long enough to keep the most useful part of a section (labels list the most important and most
#: common items first) while keeping chunks, embedding calls and on-screen text reasonable.
MAX_SECTION_CHARS = 2500
_SHORTENED = " [...] (Shortened. The full text is in the FDA label.)"

_PRODUCT_TYPES = ("HUMAN PRESCRIPTION DRUG", "HUMAN OTC DRUG")


@dataclass(frozen=True)
class MedicineSpec:
    name: str
    fda_generic_name: str
    synonyms: tuple[str, ...] = ()

    @classmethod
    def from_json(cls, raw: dict) -> "MedicineSpec":
        return cls(name=raw["name"], fda_generic_name=raw["fda_generic_name"], synonyms=tuple(raw.get("synonyms", ())))


def load_specs(path: Path) -> list[MedicineSpec]:
    return [MedicineSpec.from_json(r) for r in json.loads(path.read_text(encoding="utf-8"))]


# --- text cleaning ----------------------------------------------------------------------------

#: The heading openFDA leaves at the start of each field ("1 INDICATIONS & USAGE ...").
_HEADINGS: dict[str, str] = {
    "indications_and_usage": r"(?:indications\s*(?:&|and)\s*usage|uses)",
    "dosage_forms_and_strengths": r"dosage\s*forms\s*(?:&|and)\s*strengths?",
    "adverse_reactions": r"adverse\s*reactions",
    "contraindications": r"contraindications",
    "boxed_warning": r"boxed\s*warning",
    "warnings_and_cautions": r"warnings\s*(?:&|and)\s*(?:precautions|cautions)",
    "warnings": r"warnings",
    "precautions": r"(?:general\s+)?precautions",
    "geriatric_use": r"geriatric\s*use",
    "drug_interactions": r"drug\s*interactions",
    "overdosage": r"overdosage",
    "storage_and_handling": r"storage\s*(?:&|and)\s*handling",
    "do_not_use": r"do\s*not\s*use",
    "ask_doctor": r"ask\s*a\s*doctor\s*before\s*use(?:\s*if)?",
    "ask_doctor_or_pharmacist": r"ask\s*a\s*doctor\s*or\s*pharmacist\s*before\s*use(?:\s*if)?",
    "stop_use": r"stop\s*use\s*and\s*ask\s*a\s*doctor(?:\s*if)?",
}


def clean_text(field: str, text: str) -> str:
    text = re.sub(r"\s+", " ", text.replace("\u200b", "")).strip()
    heading = _HEADINGS.get(field)
    if heading:
        text = re.sub(rf"^[\d.\s]*{heading}\b\s*[:.]?\s*", "", text, count=1, flags=re.I)
    text = re.sub(r"\[\s*see\b[^\]]*\]", "", text, flags=re.I)  # "[ see Warnings and Precautions (5.1) ]"
    text = re.sub(r"\(\s*see\b[^()]*(?:\([^()]*\)[^()]*)*\)", "", text, flags=re.I)  # "(see Warnings and Precautions (5.1))"
    text = re.sub(r"(?<![\d.])\b\d{1,2}\.\d{1,2}\s+(?=[A-Z][a-z])", "", text)  # sub-section numbers: "6.1 Clinical Trials"
    text = re.sub(r"\(\s*\d+(?:\.\d+)*(?:\s*,\s*\d+(?:\.\d+)*)*\s*\)", "", text)  # "( 5.1 )", "(5.2, 8.6)"
    text = re.sub(r"\s+([.,;:])", r"\1", re.sub(r"\s{2,}", " ", text)).strip()
    return text


def cap(text: str, limit: int = MAX_SECTION_CHARS) -> str:
    if len(text) <= limit:
        return text
    cut = text[:limit]
    end = max(cut.rfind(". "), cut.rfind("; "))
    return (cut[: end + 1] if end > limit // 2 else cut.rsplit(" ", 1)[0]).rstrip() + _SHORTENED


def _field(label: dict, name: str) -> str | None:
    values = label.get(name)
    if not values:
        return None
    text = clean_text(name, " ".join(v for v in values if isinstance(v, str)))
    return text or None


def _join(*parts: tuple[str | None, str | None]) -> str | None:
    """[(prefix, text), ...] -> one section; prefixes label the parts that came from other fields."""
    texts = [f"{prefix}{text}" if prefix else text for prefix, text in parts if text]
    return " ".join(texts) or None


# --- label -> knowledge entry --------------------------------------------------------------------


def label_sections(label: dict) -> dict[str, str]:
    """The app's sections from one label. A section the label doesn't have stays missing."""
    sections = {
        "uses": _field(label, "indications_and_usage"),
        "composition": _field(label, "dosage_forms_and_strengths"),
        "side_effects": _field(label, "adverse_reactions"),
        "contraindications": _join((None, _field(label, "contraindications")), (None, _field(label, "do_not_use"))),
        "warnings": _join(
            ("Boxed warning: ", _field(label, "boxed_warning")),
            (None, _field(label, "warnings_and_cautions") or _field(label, "warnings")),
        ),
        "precautions": _join(
            (None, _field(label, "precautions")),
            ("Use in older adults: ", _field(label, "geriatric_use")),
            ("Ask a doctor before use if: ", _field(label, "ask_doctor")),
            ("Ask a doctor or pharmacist before use if: ", _field(label, "ask_doctor_or_pharmacist")),
            ("Stop use and ask a doctor if: ", _field(label, "stop_use")),
        ),
        "interactions": _field(label, "drug_interactions"),
        "overdose": _field(label, "overdosage"),
        "storage": _field(label, "storage_and_handling"),
    }
    # Dosage is intentionally absent: label dosage text is never imported (see module docstring).
    return {k: cap(v) for k, v in sections.items() if v}


def label_edition(label: dict) -> str:
    openfda = label.get("openfda") or {}
    when = label.get("effective_time")
    try:
        when = datetime.strptime(when, "%Y%m%d").strftime("%d %b %Y") if when else None
    except ValueError:
        pass
    product = "prescription" if "HUMAN PRESCRIPTION DRUG" in (openfda.get("product_type") or []) else "over-the-counter"
    maker = (openfda.get("manufacturer_name") or [None])[0]
    return ", ".join(filter(None, [f"US {product} label", f"effective {when}" if when else None, maker]))


#: Shown with every openFDA citation: a US label is not Indian prescribing approval.
US_LABEL_NOTICE = (
    "US FDA labelling. It is not an Indian (CDSCO) prescribing approval; Indian products, strengths and "
    "approved uses can differ. Not clinically verified for this app."
)


def label_publication_date(label: dict) -> str | None:
    """openFDA `effective_time` (YYYYMMDD) as an ISO date."""
    when = label.get("effective_time")
    try:
        return datetime.strptime(when, "%Y%m%d").date().isoformat() if when else None
    except ValueError:
        return None


def to_entry(spec: MedicineSpec, label: dict, manifest: SourceManifest) -> dict:
    set_id = label.get("set_id")
    entry = {
        "name": spec.name,
        "generic_name": spec.name,
        "synonyms": list(spec.synonyms),
        "active_ingredients": [spec.name],
        **label_sections(label),
        "source": {
            "source_id": manifest.source_id,
            "source_name": manifest.source_name,
            "edition": label_edition(label),
            "verification_status": "unverified",
            "license_status": manifest.license_status,
            "reference_url": f"https://dailymed.nlm.nih.gov/dailymed/lookup.cfm?setid={set_id}" if set_id else None,
            "openfda_set_id": set_id,
            "openfda_label_version": label.get("version"),
            "jurisdiction": "United States",
            "publication_date": label_publication_date(label),
            "version": f"SPL set {set_id} v{label.get('version')}" if set_id and label.get("version") else None,
            "notice": US_LABEL_NOTICE,
        },
    }
    parse_entry(entry)  # raises on a malformed entry
    return entry


# --- fetching --------------------------------------------------------------------------------


def _is_single_ingredient(label: dict) -> bool:
    substances = (label.get("openfda") or {}).get("substance_name") or []
    return len(substances) == 1


def fetch_label(client: httpx.Client, spec: MedicineSpec, retries: int = 3) -> dict | None:
    """Most recently updated single-ingredient label with an indications section; prescription
    labels before OTC ones. None if openFDA has no such label."""
    for product_type in _PRODUCT_TYPES:
        # Oral products only: elders take tablets/capsules, not the injection the same generic may also come as.
        search = (
            f'openfda.generic_name.exact:"{spec.fda_generic_name}" AND openfda.product_type:"{product_type}" '
            'AND openfda.route:"ORAL"'
        )
        params = {"search": search, "sort": "effective_time:desc", "limit": 25}
        for attempt in range(retries):
            response = client.get(API_URL, params=params)
            if response.status_code == 429 and attempt < retries - 1:
                time.sleep(2 * (attempt + 1))
                continue
            break
        if response.status_code == 404:  # openFDA: no matches
            continue
        response.raise_for_status()
        for label in response.json().get("results", []):
            if _is_single_ingredient(label) and label.get("indications_and_usage"):
                return label
    return None


@dataclass(frozen=True)
class ImportResult:
    imported: list[str]
    not_found: list[str]
    written_to: Path | None


def merge_into_knowledge_base(kb_path: Path, entries: list[dict], source_id: str) -> None:
    """Replaces this source's entries; every other entry (curated, other sources) is kept as is."""
    existing = json.loads(kb_path.read_text(encoding="utf-8")) if kb_path.exists() else []
    kept = [e for e in existing if (e.get("source") or {}).get("source_id") != source_id]
    kb_path.write_text(json.dumps(kept + entries, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def import_labels(
    specs: list[MedicineSpec],
    manifest: SourceManifest,
    kb_path: Path,
    *,
    client: httpx.Client | None = None,
    dry_run: bool = False,
    keep_existing_for: set[str] | None = None,
) -> ImportResult:
    """Licence gate first, then fetch, convert and (unless dry_run) merge into the knowledge base.
    With `keep_existing_for` (used by --only), openFDA entries of other medicines are preserved."""
    assert_storage_permitted(manifest, restriction_notice=[], sha256=None)
    own_client = client is None
    client = client or httpx.Client(timeout=30.0, headers={"User-Agent": "SathiAI-knowledge-import"})
    try:
        entries, not_found = [], []
        for spec in specs:
            label = fetch_label(client, spec)
            if label is None:
                not_found.append(spec.name)
                continue
            entries.append(to_entry(spec, label, manifest))
    finally:
        if own_client:
            client.close()

    if dry_run:
        return ImportResult([e["name"] for e in entries], not_found, None)

    if keep_existing_for is not None and kb_path.exists():
        # Partial refresh: keep earlier openFDA entries for medicines not fetched this time.
        fetched = {e["name"].lower() for e in entries}
        previous = [
            e
            for e in json.loads(kb_path.read_text(encoding="utf-8"))
            if (e.get("source") or {}).get("source_id") == manifest.source_id and e["name"].lower() not in fetched
        ]
        entries = previous + entries
    merge_into_knowledge_base(kb_path, sorted(entries, key=lambda e: e["name"].lower()), manifest.source_id)
    return ImportResult([e["name"] for e in entries], not_found, kb_path)
