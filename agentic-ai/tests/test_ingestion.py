import json
from datetime import date
from pathlib import Path

import pytest
from pydantic import ValidationError

from app.ingestion.__main__ import main as cli_main
from app.ingestion.license_gate import LicenseNotConfirmedError, SourceManifest, assert_storage_permitted, detect_restriction_notice, file_sha256
from app.ingestion.monograph_parser import parse_monographs
from app.ingestion.pdf_extract import extract_pages
from app.ingestion.pipeline import ReviewDecision, extract_to_staging, inspect_pdf, promote
from app.rag.ingest import load_medicine_entries
from app.rag.knowledge import MedicineCatalog
from tests.pdf_fixtures import SYNTHETIC_FORMULARY, build_pdf

REPO_NFI_MANIFEST = Path(__file__).resolve().parent.parent / "data" / "sources" / "nfi-6th-edition.manifest.json"


def _pdf(tmp_path: Path, pages=SYNTHETIC_FORMULARY) -> Path:
    path = tmp_path / "formulary.pdf"
    path.write_bytes(build_pdf(pages))
    return path


def _manifest(**overrides) -> SourceManifest:
    data = {
        "source_id": "example-formulary",
        "source_name": "Example National Formulary",
        "edition": "Test Edition",
        "license_status": "permission_granted",
        "permission_reference": "TEST-PERMISSION-001",
        "permission_confirmed_by": "Test Legal Reviewer",
        "permission_confirmed_on": "2026-01-01",
        "allowed_uses": ["retrieval_storage"],
    }
    data.update(overrides)
    return SourceManifest.model_validate(data)


# --- licence gate ---------------------------------------------------------------------------


def test_the_repository_nfi_manifest_is_educational_use_pinned_to_one_file() -> None:
    """Phase 17: the project team recorded non-commercial educational use (no IPC permission). The
    gate accepts only the exact draft PDF it pins, and still refuses a file with a restriction notice."""
    manifest = SourceManifest.load(REPO_NFI_MANIFEST)
    assert manifest.license_status == "educational_use"
    assert "No written permission" in (manifest.permission_reference or "")
    assert manifest.allowed_uses == ["retrieval_storage"]
    assert_storage_permitted(manifest, restriction_notice=[], sha256=manifest.file_sha256)
    with pytest.raises(LicenseNotConfirmedError, match="SHA-256"):
        assert_storage_permitted(manifest, restriction_notice=[], sha256="0" * 64)
    with pytest.raises(LicenseNotConfirmedError, match="copyright restriction"):
        assert_storage_permitted(manifest, restriction_notice=["stored in retrieval system"], sha256=manifest.file_sha256)


def test_restriction_notice_is_detected_from_the_document_itself(tmp_path) -> None:
    pages = extract_pages(_pdf(tmp_path), 1, 3)
    found = detect_restriction_notice([p.text for p in pages])
    assert any("retrieval system" in f for f in found)
    assert "All rights reserved" in found


@pytest.mark.parametrize(
    "manifest, message",
    [
        (None, "No source manifest"),
        ("pending", "permission_pending"),
        ("prohibited", "prohibited"),
        ("open_with_notice", "only recorded written permission"),
        ("no_retrieval_use", "retrieval_storage"),
        ("wrong_file", "SHA-256 differs"),
    ],
)
def test_extraction_fails_closed_and_stores_nothing(tmp_path, manifest, message) -> None:
    pdf = _pdf(tmp_path)
    manifests = {
        None: None,
        "pending": _manifest(license_status="permission_pending", permission_reference=None, permission_confirmed_by=None, permission_confirmed_on=None),
        "prohibited": _manifest(license_status="prohibited"),
        "open_with_notice": _manifest(license_status="open_license", permission_reference="CC-BY-4.0"),
        "no_retrieval_use": _manifest(allowed_uses=["display_only"]),
        "wrong_file": _manifest(file_sha256="0" * 64),
    }
    out_dir = tmp_path / "staging"
    with pytest.raises(LicenseNotConfirmedError, match=message):
        if manifests[manifest] is None:
            assert_storage_permitted(None, restriction_notice=[], sha256=None)
        else:
            extract_to_staging(pdf, manifests[manifest], out_dir)
    assert not out_dir.exists() or not any(out_dir.iterdir())


def test_permission_granted_requires_recorded_evidence() -> None:
    with pytest.raises(ValidationError, match="permission_reference"):
        _manifest(permission_reference=None)
    with pytest.raises(ValidationError):
        _manifest(source_id="Not A Valid Id")


def test_inspect_reports_structure_without_writing_anything(tmp_path) -> None:
    pdf = _pdf(tmp_path)
    before = sorted(p.name for p in tmp_path.iterdir())
    report = inspect_pdf(pdf, None)
    assert sorted(p.name for p in tmp_path.iterdir()) == before
    assert report.pages == 4
    assert report.monograph_count == 2
    assert report.field_coverage["uses"] == 2
    assert report.storage_permitted is False
    assert report.sha256 == file_sha256(pdf)


def test_cli_refuses_extraction_with_a_pending_manifest(tmp_path, capsys) -> None:
    code = cli_main(["extract", str(_pdf(tmp_path)), "--manifest", str(REPO_NFI_MANIFEST)])
    assert code == 2
    assert "REFUSED" in capsys.readouterr().err


# --- parsing ---------------------------------------------------------------------------------


def test_monographs_are_parsed_with_pages_and_nothing_is_invented(tmp_path) -> None:
    monographs = parse_monographs(extract_pages(_pdf(tmp_path)))
    assert [m.name for m in monographs] == ["Examplamide", "Testoprazole + Fixturol"]

    first = monographs[0]
    assert first.schedule == "H"
    assert first.fields["uses"] == "Example condition one."
    assert first.fields["composition"] == "Tablets 10 mg, 20 mg."
    assert "max. 40 mg daily" in first.fields["dosage"]
    # A field that runs over a page break keeps both pages.
    assert first.fields["side_effects"] == "Nausea, dizziness, headache, and occasional rash."
    assert first.page_label("side_effects") == "3-4"
    assert first.page_label("uses") == "3"
    # Fields the monograph doesn't have are absent — not filled in.
    assert "interactions" not in first.fields and "overdose" not in first.fields and "precautions" not in first.fields

    combo = monographs[1]
    assert combo.ingredients == ["Testoprazole", "Fixturol"]
    assert combo.page_label("uses") == "4"


# --- extract -> review -> promote -> RAG -----------------------------------------------------


def test_granted_source_is_staged_unverified_then_promoted_only_after_review(tmp_path) -> None:
    pdf = _pdf(tmp_path)
    manifest = _manifest(file_sha256=file_sha256(pdf))
    staging = extract_to_staging(pdf, manifest, tmp_path / "staging")
    staged = json.loads(staging.read_text(encoding="utf-8"))
    assert staged["verification_status"] == "unverified_extraction"
    assert all(e["source"]["verification_status"] == "unverified" for e in staged["entries"])
    assert staged["entries"][0]["pages"]["side_effects"] == "3-4"

    verified_dir = tmp_path / "verified"
    review = ReviewDecision(source_id="example-formulary", reviewed_by="Dr Test Reviewer", reviewed_on=date(2026, 1, 2), approved=["Examplamide"])
    out = promote(staging, review, manifest, verified_dir)
    promoted = json.loads(out.read_text(encoding="utf-8"))
    assert [e["name"] for e in promoted] == ["Examplamide"]
    assert promoted[0]["source"]["verification_status"] == "verified"
    assert promoted[0]["source"]["reviewed_by"] == "Dr Test Reviewer"
    assert "extraction" not in promoted[0]

    # The RAG loader picks up the verified dataset alongside the curated knowledge base.
    kb = tmp_path / "kb.json"
    kb.write_text("[]", encoding="utf-8")
    catalog = MedicineCatalog(load_medicine_entries(kb, verified_dir))
    entry = catalog.entries_for("examplamide")[0]
    assert entry.source.verified and entry.source.edition == "Test Edition"
    assert entry.page_for("dosage") == "3"


def test_promote_rechecks_the_licence_and_rejects_unknown_approvals(tmp_path) -> None:
    pdf = _pdf(tmp_path)
    manifest = _manifest()
    staging = extract_to_staging(pdf, manifest, tmp_path / "staging")
    review = ReviewDecision(source_id="example-formulary", reviewed_by="Dr Test", reviewed_on=date(2026, 1, 2), approved=["Not In File"])
    with pytest.raises(ValueError, match="not found"):
        promote(staging, review, manifest, tmp_path / "verified")

    withdrawn = _manifest(license_status="permission_pending", permission_reference=None, permission_confirmed_by=None, permission_confirmed_on=None)
    ok_review = ReviewDecision(source_id="example-formulary", reviewed_by="Dr Test", reviewed_on=date(2026, 1, 2), approved=["Examplamide"])
    with pytest.raises(LicenseNotConfirmedError):
        promote(staging, ok_review, withdrawn, tmp_path / "verified")


def test_unverified_files_in_the_verified_directory_are_refused(tmp_path) -> None:
    verified_dir = tmp_path / "verified"
    verified_dir.mkdir()
    (verified_dir / "bad.json").write_text(json.dumps([{"name": "X", "uses": "y", "source": {"verification_status": "unverified"}}]), encoding="utf-8")
    kb = tmp_path / "kb.json"
    kb.write_text("[]", encoding="utf-8")
    with pytest.raises(ValueError, match="must be verified"):
        load_medicine_entries(kb, verified_dir)


def test_structured_datasets_go_through_the_same_gate_and_their_own_verification_claims_are_ignored(tmp_path) -> None:
    dataset = tmp_path / "dataset.json"
    dataset.write_text(
        json.dumps([{"name": "Datasetol", "uses": "Example use.", "source": {"verification_status": "verified"}}]),
        encoding="utf-8",
    )
    staging = extract_to_staging(dataset, _manifest(license_status="open_license", permission_reference="Example Open Data Licence"), tmp_path / "staging")
    entry = json.loads(staging.read_text(encoding="utf-8"))["entries"][0]
    assert entry["source"]["verification_status"] == "unverified"

    bad = tmp_path / "bad.json"
    bad.write_text(json.dumps([{"name": "Datasetol", "made_up_field": "x"}]), encoding="utf-8")
    with pytest.raises(ValueError, match="unknown fields"):
        extract_to_staging(bad, _manifest(license_status="open_license", permission_reference="x"), tmp_path / "staging")
