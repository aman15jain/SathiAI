"""Per-page text extraction. Page numbers are PHYSICAL page numbers in the PDF (1-based), which is
what citations use; a printed page label is recorded too when the PDF defines one."""
from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path

from pypdf import PdfReader


@dataclass(frozen=True)
class PageText:
    number: int
    label: str | None
    text: str


def extract_pages(path: Path, first: int = 1, last: int | None = None) -> list[PageText]:
    reader = PdfReader(str(path))
    labels: list[str] = []
    try:
        labels = list(reader.page_labels)
    except Exception:  # noqa: BLE001 — a broken label tree must not stop extraction
        labels = []
    total = len(reader.pages)
    stop = min(last or total, total)
    pages = []
    for number in range(max(first, 1), stop + 1):
        try:
            text = reader.pages[number - 1].extract_text() or ""
        except Exception:  # noqa: BLE001 — one bad page shouldn't lose the rest
            text = ""
        label = labels[number - 1] if number - 1 < len(labels) else None
        pages.append(PageText(number=number, label=label if label and label != str(number) else None, text=text))
    return pages


def page_count(path: Path) -> int:
    return len(PdfReader(str(path)).pages)
