"""python -m app.ingestion {inspect,extract,promote} ...

  inspect <file.pdf> [--manifest m.json] [--first N --last M]
      Structure report only (page count, copyright notice, monograph count, field coverage).
      Never writes extracted text. Safe to run on any document.
  extract <file.pdf|dataset.json> --manifest m.json
      Licence gate, then writes unverified entries to data/processed/<source>.extracted.json.
  promote <staging.json> --manifest m.json --review review.json
      Licence gate + clinician review, then writes data/medicines/verified/<source>.json.
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from app.ingestion.license_gate import LicenseNotConfirmedError, SourceManifest
from app.ingestion.pipeline import ReviewDecision, extract_to_staging, inspect_pdf, promote

_ROOT = Path(__file__).resolve().parent.parent.parent
STAGING_DIR = _ROOT / "data" / "processed"
VERIFIED_DIR = _ROOT / "data" / "medicines" / "verified"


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

    args = parser.parse_args(argv)
    try:
        if args.command == "inspect":
            manifest = SourceManifest.load(args.manifest) if args.manifest else None
            print(json.dumps(inspect_pdf(args.file, manifest, args.first, args.last).as_dict(), indent=2))
        elif args.command == "extract":
            out = extract_to_staging(args.file, SourceManifest.load(args.manifest), STAGING_DIR)
            print(f"Staged unverified extraction: {out}")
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
