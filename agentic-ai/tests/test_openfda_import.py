"""openFDA label import (app/ingestion/openfda.py) and batched, rate-limit tolerant ingestion.
No network: openFDA is replaced by an httpx.MockTransport."""
import json
from pathlib import Path

import httpx
import pytest

from app.agents.medicine_information import build_medicine_information, find_side_effect_mentions
from app.ingestion.license_gate import LicenseNotConfirmedError, SourceManifest
from app.ingestion.openfda import MedicineSpec, cap, clean_text, fetch_label, import_labels, label_sections, load_specs
from app.rag import ingest as ingest_module
from app.rag.ingest import ingest_knowledge_base, load_medicine_entries
from app.rag.knowledge import MedicineCatalog
from app.schemas.agents import MedicineDescriptor, SymptomTerm

ROOT = Path(__file__).resolve().parent.parent
MANIFEST = SourceManifest.load(ROOT / "data" / "sources" / "openfda-drug-labels.manifest.json")
WARFARIN = MedicineSpec("Warfarin", "WARFARIN SODIUM", ("warfarin sodium",))

RX_LABEL = {
    "set_id": "set-1",
    "version": "4",
    "effective_time": "20261109",
    "openfda": {"substance_name": ["WARFARIN SODIUM"], "product_type": ["HUMAN PRESCRIPTION DRUG"], "manufacturer_name": ["Maker Inc."]},
    "indications_and_usage": ["1 INDICATIONS AND USAGE Warfarin sodium tablets are indicated for prophylaxis of venous thrombosis."],
    "dosage_and_administration": ["2 DOSAGE AND ADMINISTRATION Individualize dosing. Usual starting dose 2 to 5 mg once daily."],
    "dosage_forms_and_strengths": ["3 DOSAGE FORMS AND STRENGTHS Tablets: 1 mg, 2 mg, 5 mg."],
    "adverse_reactions": ["6 ADVERSE REACTIONS The following serious adverse reactions are discussed [ see Warnings and Precautions (5.1) ]: bleeding, nausea and rash ( 6.1 )."],
    "boxed_warning": ["BOXED WARNING WARNING: BLEEDING RISK Warfarin can cause major or fatal bleeding."],
    "warnings_and_cautions": ["5 WARNINGS AND PRECAUTIONS 5.1 Hemorrhage Monitor INR (see Drug Interactions (7))."],
    "geriatric_use": ["8.5 Geriatric Use Patients 60 years or older appear to have a greater INR response."],
    "drug_interactions": ["7 DRUG INTERACTIONS Drugs that increase bleeding risk, such as aspirin."],
    "overdosage": ["10 OVERDOSAGE Bleeding is the main sign."],
}
OTC_LABEL = {
    "set_id": "set-otc",
    "effective_time": "20261201",
    "openfda": {"substance_name": ["ACETAMINOPHEN"], "product_type": ["HUMAN OTC DRUG"]},
    "indications_and_usage": ["Uses temporarily relieves minor aches and pains"],
    "warnings": ["Warnings Liver warning: severe liver damage may occur."],
    "do_not_use": ["Do not use with any other drug containing acetaminophen"],
    "ask_doctor": ["Ask a doctor before use if you have liver disease"],
    "stop_use": ["Stop use and ask a doctor if pain gets worse"],
    "storage_and_handling": ["store at 20-25°C"],
}
COMBINATION = {**RX_LABEL, "set_id": "combo", "openfda": {**RX_LABEL["openfda"], "substance_name": ["WARFARIN SODIUM", "OTHER"]}}


def _transport(responses: dict[str, tuple[int, list[dict]]], seen: list[str]):
    """Product type -> (status, results)."""

    def handler(request: httpx.Request) -> httpx.Response:
        search = request.url.params["search"]
        seen.append(search)
        for product_type, (status, results) in responses.items():
            # Like openFDA: only labels whose ingredient is the searched generic name.
            matching = [r for r in results if any(s in search for s in r["openfda"]["substance_name"])]
            if product_type in search and status == 200 and matching:
                return httpx.Response(200, json={"results": matching})
        return httpx.Response(404, json={"error": {"code": "NOT_FOUND"}})

    return httpx.MockTransport(handler)


# --- text cleaning --------------------------------------------------------------------------


def test_clean_text_drops_section_numbers_headings_and_cross_references() -> None:
    assert clean_text("indications_and_usage", "1 INDICATIONS & USAGE Metformin is indicated for diabetes.") == "Metformin is indicated for diabetes."
    assert clean_text("adverse_reactions", "6 ADVERSE REACTIONS Lactic acidosis [ see Warnings (5.1) ]. Nausea ( 6.1 ).") == "Lactic acidosis. Nausea."
    assert clean_text("warnings_and_cautions", "5 WARNINGS AND PRECAUTIONS Monitor (see Drug Interactions (7)) INR.") == "Monitor INR."
    # Real text that merely starts with "Use" keeps it.
    assert clean_text("indications_and_usage", "Use of this tablet is indicated for pain.") == "Use of this tablet is indicated for pain."
    # Strengths like "7.5 mg" are not mistaken for sub-section numbers.
    assert "7.5 mg" in clean_text("dosage_forms_and_strengths", "3 DOSAGE FORMS AND STRENGTHS Tablets 7.5 mg yellow")


def test_cap_cuts_at_a_sentence_and_says_it_was_shortened() -> None:
    text = "First sentence here. " * 200
    capped = cap(text, 500)
    assert len(capped) < 600
    assert capped.endswith("(Shortened. The full text is in the FDA label.)")
    assert cap("short.", 500) == "short."


def test_label_sections_never_include_dosage_and_map_otc_drug_facts() -> None:
    rx = label_sections(RX_LABEL)
    assert "dosage" not in rx and "Usual starting dose" not in json.dumps(rx)
    assert rx["uses"].startswith("Warfarin sodium tablets are indicated")
    assert rx["warnings"].startswith("Boxed warning: WARNING: BLEEDING RISK")
    assert "Use in older adults: Patients 60 years or older" in rx["precautions"]
    assert rx["composition"] == "Tablets: 1 mg, 2 mg, 5 mg."

    otc = label_sections(OTC_LABEL)
    assert otc["uses"] == "temporarily relieves minor aches and pains"
    assert otc["contraindications"] == "with any other drug containing acetaminophen"
    assert "Ask a doctor before use if: you have liver disease" in otc["precautions"]
    assert "Stop use and ask a doctor if: pain gets worse" in otc["precautions"]
    assert otc["storage"] == "store at 20-25°C"
    assert "side_effects" not in otc  # the label has none; nothing is filled in


# --- fetching ----------------------------------------------------------------------------------


def test_fetch_prefers_single_ingredient_oral_prescription_labels() -> None:
    seen: list[str] = []
    client = httpx.Client(transport=_transport({"HUMAN PRESCRIPTION DRUG": (200, [COMBINATION, RX_LABEL])}, seen))
    assert fetch_label(client, WARFARIN)["set_id"] == "set-1"  # the combination product is skipped
    assert 'openfda.generic_name.exact:"WARFARIN SODIUM"' in seen[0] and 'openfda.route:"ORAL"' in seen[0]


def test_fetch_falls_back_to_otc_and_reports_missing_medicines() -> None:
    seen: list[str] = []
    client = httpx.Client(transport=_transport({"HUMAN PRESCRIPTION DRUG": (404, []), "HUMAN OTC DRUG": (200, [OTC_LABEL])}, seen))
    assert fetch_label(client, MedicineSpec("Paracetamol", "ACETAMINOPHEN"))["set_id"] == "set-otc"
    nothing = httpx.Client(transport=_transport({}, []))
    assert fetch_label(nothing, MedicineSpec("Unknown", "NOPE")) is None


# --- import into the knowledge base -------------------------------------------------------------


def _kb(tmp_path: Path) -> Path:
    path = tmp_path / "knowledge_base.json"
    curated = {"name": "Warfarin", "generic_name": "Warfarin", "uses": "Curated summary: thins the blood.", "side_effects": "Bruising."}
    stale_openfda = {"name": "Warfarin", "generic_name": "Warfarin", "uses": "old label", "source": {"source_id": MANIFEST.source_id, "verification_status": "unverified"}}
    path.write_text(json.dumps([curated, stale_openfda]), encoding="utf-8")
    return path


def test_import_replaces_old_label_entries_and_keeps_curated_ones(tmp_path: Path) -> None:
    kb = _kb(tmp_path)
    client = httpx.Client(transport=_transport({"HUMAN PRESCRIPTION DRUG": (200, [RX_LABEL])}, []))
    result = import_labels([WARFARIN, MedicineSpec("Unknown", "NOPE")], MANIFEST, kb, client=client)
    assert result.imported == ["Warfarin"] and result.not_found == ["Unknown"]

    entries = json.loads(kb.read_text(encoding="utf-8"))
    assert entries[0]["uses"] == "Curated summary: thins the blood."  # untouched
    labels = [e for e in entries if (e.get("source") or {}).get("source_id") == MANIFEST.source_id]
    assert len(labels) == 1 and labels[0]["uses"] != "old label"
    src = labels[0]["source"]
    assert src["verification_status"] == "unverified" and src["license_status"] == "open_license"
    assert src["edition"] == "US prescription label, effective 09 Nov 2026, Maker Inc."
    assert src["reference_url"].endswith("setid=set-1")


def test_dry_run_writes_nothing(tmp_path: Path) -> None:
    kb = _kb(tmp_path)
    before = kb.read_text(encoding="utf-8")
    client = httpx.Client(transport=_transport({"HUMAN PRESCRIPTION DRUG": (200, [RX_LABEL])}, []))
    assert import_labels([WARFARIN], MANIFEST, kb, client=client, dry_run=True).imported == ["Warfarin"]
    assert kb.read_text(encoding="utf-8") == before


def test_licence_gate_refuses_a_source_without_an_open_licence(tmp_path: Path) -> None:
    pending = MANIFEST.model_copy(update={"license_status": "permission_pending"})
    with pytest.raises(LicenseNotConfirmedError):
        import_labels([WARFARIN], pending, _kb(tmp_path), client=httpx.Client(transport=_transport({}, [])))


def test_imported_label_feeds_medicine_information_and_side_effect_lookup(tmp_path: Path) -> None:
    kb = _kb(tmp_path)
    import_labels([WARFARIN], MANIFEST, kb, client=httpx.Client(transport=_transport({"HUMAN PRESCRIPTION DRUG": (200, [RX_LABEL])}, [])))
    catalog = MedicineCatalog(load_medicine_entries(kb, verified_dir=None, reference_dir=None))

    info = build_medicine_information(catalog, MedicineDescriptor(name="Warf 5", generic_name="warfarin sodium"))
    sections = {s.key: s for s in info.sections}
    assert info.matched and "Curated summary" in sections["uses"].text and "prophylaxis" in sections["uses"].text
    assert {c.source_name for c in sections["uses"].citations} == {"SathiAI curated plain-language summaries", "U.S. FDA drug label (openFDA)"}
    assert sections["uses"].note == "From a source that has not been clinically verified for this app."
    assert sections["dosage"].available is False  # label dosage is never imported, and unverified dosage is never shown

    matches = find_side_effect_mentions(
        catalog,
        [MedicineDescriptor(id="med-1", name="Warf 5", generic_name="warfarin")],
        [SymptomTerm(id="nausea", label="nausea", synonyms=[])],
    )
    assert [m.citation.source_name for m in matches] == ["U.S. FDA drug label (openFDA)"]
    assert matches[0].citation.verification_status == "unverified"


def test_real_knowledge_base_label_entries_are_unverified_and_have_no_dosage() -> None:
    entries = load_medicine_entries()
    labels = [e for e in entries if (e.get("source") or {}).get("source_id") == MANIFEST.source_id]
    names = {s.name for s in load_specs(ROOT / "data" / "sources" / "openfda-medicines.json")}
    assert labels and {e["name"] for e in labels} <= names
    assert all(e["source"]["verification_status"] == "unverified" and "dosage" not in e for e in labels)
    assert any(e["name"] == "Metformin" and "source" not in e for e in entries)  # curated entries still there


# --- batched ingestion -------------------------------------------------------------------------


class _FlakyStore:
    """Fails the first upsert with a rate limit, then accepts everything."""

    def __init__(self, error: Exception):
        self.error, self.batches, self.saved = error, [], {}

    def stored_hashes(self):
        return dict(self.saved)

    def stored_index(self):
        return {cid: (h, "") for cid, h in self.saved.items()}

    def upsert(self, chunks):
        if self.error is not None:
            err, self.error = self.error, None
            raise err
        self.batches.append(len(chunks))
        self.saved.update({c.id: c.metadata["content_hash"] for c in chunks})

    def delete(self, ids):
        for i in ids:
            self.saved.pop(i, None)


def _many_entries(n: int) -> list[dict]:
    return [{"name": f"Med{i}", "generic_name": f"Med{i}", "uses": f"Use {i}.", "side_effects": f"Effect {i}."} for i in range(n)]


def test_ingestion_writes_in_batches_and_retries_rate_limits(monkeypatch) -> None:
    waits: list[float] = []
    monkeypatch.setattr(ingest_module.time, "sleep", waits.append)
    store = _FlakyStore(RuntimeError("429 RESOURCE_EXHAUSTED: quota exceeded"))
    report = ingest_knowledge_base(store, _many_entries(60), "m")  # 120 chunks
    assert report.added == 120
    size = ingest_module.UPSERT_BATCH_SIZE
    assert store.batches == [size] * (120 // size) + ([120 % size] if 120 % size else [])
    assert waits == [ingest_module.RATE_LIMIT_BACKOFF[0]]


def test_ingestion_does_not_retry_other_errors(monkeypatch) -> None:
    monkeypatch.setattr(ingest_module.time, "sleep", lambda s: pytest.fail("should not wait"))
    with pytest.raises(ValueError):
        ingest_knowledge_base(_FlakyStore(ValueError("bad vector")), _many_entries(3), "m")


def test_side_effect_excerpt_is_readable_even_from_flattened_tables() -> None:
    entry = {
        "name": "Amlodipine",
        "generic_name": "Amlodipine",
        "side_effects": "Table 1 Placebo 2.5 mg 5.0 mg 10.0 mg Edema 0.6 1.8 3.0 10.8 Dizziness 1.5 1.1 3.4 3.4 Flushing 0.0 0.7 1.4 2.6. "
        "Other events occurred in less than 1% of patients in clinical trials of amlodipine and are listed below.",
        "source": {"source_id": MANIFEST.source_id, "verification_status": "unverified"},
    }
    catalog = MedicineCatalog([entry])
    [match] = find_side_effect_mentions(catalog, [MedicineDescriptor(id="m1", name="Amlong", generic_name="amlodipine")], [SymptomTerm(id="dizziness", label="dizziness")])
    assert "Dizziness" in match.excerpt and "Edema" in match.excerpt and len(match.excerpt) < 300
