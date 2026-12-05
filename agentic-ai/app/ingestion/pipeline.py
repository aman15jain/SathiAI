"""inspect / extract / promote — see app/ingestion/__init__.py for the overall flow."""
from __future__ import annotations

import json
from dataclasses import dataclass
from datetime import date, datetime, timezone
from pathlib import Path

from pydantic import BaseModel, Field

from app.ingestion.license_gate import SourceManifest, assert_storage_permitted, detect_restriction_notice, file_sha256
from app.ingestion.monograph_parser import coverage, parse_monographs
from app.ingestion.pdf_extract import extract_pages, page_count
from app.rag.knowledge import SECTIONS, parse_entry

_FRONT_MATTER_PAGES = 6
_ALLOWED_FIELDS = {"name", "generic_name", "brand_names", "synonyms", "active_ingredients", "pages", "source", *SECTIONS}


@dataclass(frozen=True)
class InspectionReport:
    path: str
    pages: int
    sha256: str
    restriction_notice: list[str]
    monograph_count: int
    field_coverage: dict[str, int]
    sample_titles: list[tuple[str, int]]
    storage_permitted: bool
    gate_message: str

    def as_dict(self) -> dict:
        return self.__dict__ | {"sample_titles": [{"title": t, "page": p} for t, p in self.sample_titles]}


def inspect_pdf(path: Path, manifest: SourceManifest | None = None, first: int = 1, last: int | None = None) -> InspectionReport:
    """Structure only. Reads the PDF in memory and reports counts; never writes extracted text."""
    sha = file_sha256(path)
    front = extract_pages(path, 1, _FRONT_MATTER_PAGES)
    restriction = detect_restriction_notice([p.text for p in front])
    monographs = parse_monographs(extract_pages(path, first, last))
    try:
        assert_storage_permitted(manifest, restriction_notice=restriction, sha256=sha)
        permitted, message = True, "Storage permitted by the recorded licence."
    except PermissionError as exc:
        permitted, message = False, str(exc)
    return InspectionReport(
        path=path.name,
        pages=page_count(path),
        sha256=sha,
        restriction_notice=restriction,
        monograph_count=len(monographs),
        field_coverage=coverage(monographs),
        sample_titles=[(m.name, m.start_page) for m in monographs[:10]],
        storage_permitted=permitted,
        gate_message=message,
    )


def _source_block(manifest: SourceManifest, verification_status: str) -> dict:
    return {
        "source_id": manifest.source_id,
        "source_name": manifest.source_name,
        "edition": manifest.edition,
        "verification_status": verification_status,
        "license_status": manifest.license_status,
    }


def extract_to_staging(path: Path, manifest: SourceManifest, out_dir: Path) -> Path:
    """Licence gate first; only then are entries parsed and written to staging, all marked as
    unverified extractions (never loaded by the RAG)."""
    sha = file_sha256(path)
    if path.suffix.lower() == ".pdf":
        restriction = detect_restriction_notice([p.text for p in extract_pages(path, 1, _FRONT_MATTER_PAGES)])
        assert_storage_permitted(manifest, restriction_notice=restriction, sha256=sha)
        entries = [m.to_entry(_source_block(manifest, "unverified")) for m in parse_monographs(extract_pages(path))]
    elif path.suffix.lower() == ".json":
        assert_storage_permitted(manifest, restriction_notice=[], sha256=sha)
        entries = [validate_dataset_entry(raw, manifest) for raw in json.loads(path.read_text(encoding="utf-8"))]
    else:
        raise ValueError("Only .pdf documents and .json datasets are supported")

    out_dir.mkdir(parents=True, exist_ok=True)
    out = out_dir / f"{manifest.source_id}.extracted.json"
    out.write_text(
        json.dumps(
            {
                "source": _source_block(manifest, "unverified") | {"file_sha256": sha},
                "verification_status": "unverified_extraction",
                "generated_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
                "entries": entries,
            },
            indent=2,
            ensure_ascii=False,
        ),
        encoding="utf-8",
    )
    return out


def validate_dataset_entry(raw: dict, manifest: SourceManifest) -> dict:
    """A structured dataset row must name a medicine and only use known fields; its own claims of
    verification are ignored — verification comes from review, not from the input file."""
    unknown = set(raw) - _ALLOWED_FIELDS - {"extraction"}
    if unknown:
        raise ValueError(f"{raw.get('name', '?')}: unknown fields {sorted(unknown)}")
    entry = {k: v for k, v in raw.items() if k in _ALLOWED_FIELDS and k != "source"}
    entry["source"] = _source_block(manifest, "unverified")
    entry["extraction"] = {"status": "unverified_extraction"}
    parse_entry(entry)  # raises on a malformed entry
    return entry


class ReviewDecision(BaseModel):
    """A clinician's sign-off on a staged extraction. Only `approved` names are promoted."""

    source_id: str
    reviewed_by: str = Field(min_length=3)
    reviewed_on: date
    approved: list[str] = Field(min_length=1)
    notes: str | None = None


def promote(staging_file: Path, review: ReviewDecision, manifest: SourceManifest, verified_dir: Path) -> Path:
    """Writes only the reviewer-approved entries, marked verified, to the RAG's verified directory.
    The licence gate is checked again (permission may have been withdrawn since extraction)."""
    staged = json.loads(staging_file.read_text(encoding="utf-8"))
    if staged["source"]["source_id"] != manifest.source_id or review.source_id != manifest.source_id:
        raise ValueError("The staging file, review and manifest must all be for the same source")
    assert_storage_permitted(manifest, restriction_notice=[], sha256=staged["source"].get("file_sha256"))

    approved = {name.strip().lower() for name in review.approved}
    promoted = []
    for entry in staged["entries"]:
        if entry["name"].strip().lower() not in approved:
            continue
        verified = {k: v for k, v in entry.items() if k != "extraction"}
        verified["source"] = _source_block(manifest, "verified") | {"reviewed_by": review.reviewed_by, "reviewed_on": review.reviewed_on.isoformat()}
        promoted.append(verified)
    missing = approved - {e["name"].strip().lower() for e in promoted}
    if missing:
        raise ValueError(f"Approved names not found in the staging file: {sorted(missing)}")

    verified_dir.mkdir(parents=True, exist_ok=True)
    out = verified_dir / f"{manifest.source_id}.json"
    out.write_text(json.dumps(promoted, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    return out
