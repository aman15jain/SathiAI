"""python -m app.ingestion {inspect,extract,promote,openfda} ...

  inspect <file.pdf> [--manifest m.json] [--first N --last M]
      Structure report only (page count, copyright notice, monograph count, field coverage).
      Never writes extracted text. Safe to run on any document.
  extract <file.pdf|dataset.json> --manifest m.json
      Licence gate, then writes unverified entries to data/processed/<source>.extracted.json.
  promote <staging.json> --manifest m.json --review review.json
      Licence gate + clinician review, then writes data/medicines/verified/<source>.json.
  nfi <NFI.pdf> --manifest data/sources/nfi-6th-edition.manifest.json
      Licence gate (exact file), then monographs + appendix tables + reference pages with PDF page
      numbers -> data/medicines/reference/nfi-6th-edition.json (unverified, gitignored).
  openfda [--only NAME ...] [--dry-run]
      Public-domain US FDA labels (openFDA) for data/sources/openfda-medicines.json, merged into
      data/medicines/knowledge_base.json as UNVERIFIED label text (no dosage). See app/ingestion/openfda.py.
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from app.ingestion.license_gate import LicenseNotConfirmedError, SourceManifest
from app.ingestion.openfda import import_labels, load_specs
from app.ingestion.nfi import extract_nfi
from app.ingestion.pipeline import ReviewDecision, extract_to_staging, inspect_pdf, promote

_ROOT = Path(__file__).resolve().parent.parent.parent
STAGING_DIR = _ROOT / "data" / "processed"
VERIFIED_DIR = _ROOT / "data" / "medicines" / "verified"
#: Licence-gated reference extractions (unverified; gitignored). Loaded by app/rag/ingest.py.
REFERENCE_DIR = _ROOT / "data" / "medicines" / "reference"
KNOWLEDGE_BASE = _ROOT / "data" / "medicines" / "knowledge_base.json"
OPENFDA_MANIFEST = _ROOT / "data" / "sources" / "openfda-drug-labels.manifest.json"
OPENFDA_MEDICINES = _ROOT / "data" / "sources" / "openfda-medicines.json"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="python -m app.ingestion")
    sub = parser.add_subparsers(dest="command", required=True)

    p_inspect = sub.add_parser("inspect")
    p_inspect.add_argument("file", type=Path)
    p_inspect.add_argument("--manifest", type=Path)
    p_inspect.add_argument("--first", type=int, default=1)
    p_inspect.add_argument("--last", type=int)

    p_extract = sub.add_parser("extract")
    p_extract.add_argument("file", type=Path)
    p_extract.add_argument("--manifest", type=Path, required=True)

    p_promote = sub.add_parser("promote")
    p_promote.add_argument("staging", type=Path)
    p_promote.add_argument("--manifest", type=Path, required=True)
    p_promote.add_argument("--review", type=Path, required=True)

    p_nfi = sub.add_parser("nfi", help="extract the National Formulary of India PDF (licence gate first)")
    p_nfi.add_argument("file", type=Path)
    p_nfi.add_argument("--manifest", type=Path, required=True)

    p_openfda = sub.add_parser("openfda")
    p_openfda.add_argument("--only", nargs="+", metavar="NAME", help="refresh just these medicines (names from the list)")
    p_openfda.add_argument("--medicines", type=Path, default=OPENFDA_MEDICINES)
    p_openfda.add_argument("--dry-run", action="store_true", help="fetch and convert, but write nothing")

    args = parser.parse_args(argv)
    try:
        if args.command == "inspect":
            manifest = SourceManifest.load(args.manifest) if args.manifest else None
            print(json.dumps(inspect_pdf(args.file, manifest, args.first, args.last).as_dict(), indent=2))
        elif args.command == "extract":
            out = extract_to_staging(args.file, SourceManifest.load(args.manifest), STAGING_DIR)
            print(f"Staged unverified extraction: {out}")
        elif args.command == "nfi":
            out, report = extract_nfi(args.file, SourceManifest.load(args.manifest), REFERENCE_DIR)
            summary = {k: v for k, v in report.items() if k not in ("pages_skipped", "anomalies", "cross_reference_stubs", "monograph_candidates_rejected")}
            summary["pages_skipped"] = len(report["pages_skipped"])
            summary["anomalies"] = len(report["anomalies"])
            print(json.dumps(summary, indent=2))
            print(f"Written to {out}. Run `python -m app.rag` to embed it into pgvector.")
        elif args.command == "openfda":
            specs = load_specs(args.medicines)
            if args.only:
                wanted = {n.lower() for n in args.only}
                unknown = wanted - {s.name.lower() for s in specs}
                if unknown:
                    print(f"Not in {args.medicines.name}: {sorted(unknown)}", file=sys.stderr)
                    return 2
                specs = [s for s in specs if s.name.lower() in wanted]
            result = import_labels(
                specs,
                SourceManifest.load(OPENFDA_MANIFEST),
                KNOWLEDGE_BASE,
                dry_run=args.dry_run,
                keep_existing_for=set(wanted) if args.only else None,
            )
            verb = "Would import" if args.dry_run else "openFDA entries in the knowledge base"
            print(f"{verb} ({len(result.imported)}): {', '.join(result.imported)}")
            if result.not_found:
                print(f"No suitable openFDA label: {', '.join(result.not_found)}")
            if result.written_to:
                print(f"Written to {result.written_to}. Restart agentic-ai (or run `python -m app.rag`) to embed the new text.")
        else:
            review = ReviewDecision.model_validate(json.loads(args.review.read_text(encoding="utf-8")))
            out = promote(args.staging, review, SourceManifest.load(args.manifest), VERIFIED_DIR)
            print(f"Promoted reviewed entries: {out}")
    except LicenseNotConfirmedError as exc:
        print(f"REFUSED: {exc}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
