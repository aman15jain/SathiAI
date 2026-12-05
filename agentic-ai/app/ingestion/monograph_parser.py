"""Parser for formulary monographs laid out like the National Formulary of India:

    Metformin*
    Indications; Diabetes mellitus.
    Schedule H
    Dosage form; Tablets-250, 500, 850 mg ...
    Dose; Oral: Adult-- ...
    Contraindications; ...
    Precautions; ...
    Adverse effects; ...

Each field keeps the physical PDF page(s) it was found on. A field the monograph doesn't have stays
absent — the parser never fills anything in. Output is always "unverified_extraction": PDF text
extraction can split words, merge columns or drop table cells, so a person must review it before
it can be promoted (see app/ingestion/__main__.py promote).
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field

from app.ingestion.pdf_extract import PageText

#: Monograph label -> knowledge-base section.
_LABELS: list[tuple[re.Pattern[str], str]] = [
    (re.compile(r"^indications?$", re.I), "uses"),
    (re.compile(r"^dosage\s*forms?$", re.I), "composition"),
    (re.compile(r"^dose$", re.I), "dosage"),
    (re.compile(r"^contra\s*indications?$", re.I), "contraindications"),
    (re.compile(r"^precautions?$", re.I), "precautions"),
    (re.compile(r"^(adverse\s*(effects?|drug\s+reactions?)|side\s*effects?)$", re.I), "side_effects"),
    (re.compile(r"^(drug\s+)?interactions?$", re.I), "interactions"),
    (re.compile(r"^(overdos(e|age)|management of overdose)$", re.I), "overdose"),
    (re.compile(r"^storage$", re.I), "storage"),
    (re.compile(r"^warnings?$", re.I), "warnings"),
]
_FIELD_LINE = re.compile(r"^\s*([A-Za-z][A-Za-z ]{2,35}?)\s*[;:]\s*(.*)$")
_SCHEDULE_LINE = re.compile(r"^\s*Schedule\s*[:;]?\s*(H1|H|X|G)\b", re.I)
_STARTS_MONOGRAPH = {"uses", "composition"}


def _section_for(label: str) -> str | None:
    label = re.sub(r"\s+", " ", label.strip())
    for pattern, section in _LABELS:
        if pattern.match(label):
            return section
    return None


def _field(line: str) -> tuple[str, str] | None:
    m = _FIELD_LINE.match(line)
    if not m:
        return None
    section = _section_for(m.group(1))
    return (section, m.group(2).strip()) if section else None


def _looks_like_title(line: str) -> bool:
    s = line.strip()
    return (
        2 <= len(s) <= 80
        and s[0].isupper()
        and ";" not in s
        and not s.endswith((".", ",", ":"))
        and not re.match(r"^(Schedule|Note|Table|Appendix|Chapter|\d)", s)
        and len(s.split()) <= 8
    )


@dataclass
class ExtractedMonograph:
    title: str
    start_page: int
    fields: dict[str, str] = field(default_factory=dict)
    pages: dict[str, tuple[int, int]] = field(default_factory=dict)
    schedule: str | None = None

    @property
    def name(self) -> str:
        return self.title.rstrip("*† ").strip()

    @property
    def ingredients(self) -> list[str]:
        return [p.strip() for p in re.split(r"\s*\+\s*|\s+and\s+", self.name) if p.strip()]

    def page_label(self, section: str) -> str:
        first, last = self.pages[section]
        return str(first) if first == last else f"{first}-{last}"

    def to_entry(self, source: dict) -> dict:
        entry: dict = {
            "name": self.name,
            "generic_name": self.name,
            "active_ingredients": self.ingredients,
            "source": source,
            "pages": {s: self.page_label(s) for s in self.fields},
            "extraction": {"status": "unverified_extraction", "start_page": self.start_page, "schedule": self.schedule},
        }
        for section, text in self.fields.items():
            entry[section] = text
        return entry


def _clean(text: str) -> str:
    text = re.sub(r"(\w)-\s+(\w)", r"\1\2", text)  # re-join words hyphenated across lines
    return re.sub(r"\s+", " ", text).strip()


def parse_monographs(pages: list[PageText]) -> list[ExtractedMonograph]:
    lines: list[tuple[int, str]] = [(p.number, ln) for p in pages for ln in p.text.splitlines() if ln.strip()]
    monographs: list[ExtractedMonograph] = []
    current: ExtractedMonograph | None = None
    current_section: str | None = None

    def next_field_section(i: int) -> str | None:
        for _, ln in lines[i + 1 : i + 3]:
            f = _field(ln)
            if f:
                return f[0]
            if _SCHEDULE_LINE.match(ln):
                continue
            return None
        return None

    for i, (page, raw) in enumerate(lines):
        line = raw.strip()
        if _looks_like_title(line) and not _field(line) and next_field_section(i) in _STARTS_MONOGRAPH:
            current = ExtractedMonograph(title=line, start_page=page)
            monographs.append(current)
            current_section = None
            continue
        if current is None:
            continue
        schedule = _SCHEDULE_LINE.match(line)
        if schedule:
            current.schedule = schedule.group(1).upper()
            continue
        parsed = _field(line)
        if parsed:
            current_section, rest = parsed
            if current_section in current.fields:  # repeated label: keep appending to the same field
                current.fields[current_section] += " " + rest
                current.pages[current_section] = (current.pages[current_section][0], page)
            else:
                current.fields[current_section] = rest
                current.pages[current_section] = (page, page)
            continue
        if current_section is not None:
            current.fields[current_section] += " " + line
            current.pages[current_section] = (current.pages[current_section][0], page)

    for m in monographs:
        m.fields = {k: _clean(v) for k, v in m.fields.items() if _clean(v)}
        m.pages = {k: v for k, v in m.pages.items() if k in m.fields}
    return monographs


def coverage(monographs: list[ExtractedMonograph]) -> dict[str, int]:
    """How many monographs have each field — a structural summary that contains no content."""
    counts: dict[str, int] = {}
    for m in monographs:
        for section in m.fields:
            counts[section] = counts.get(section, 0) + 1
    return dict(sorted(counts.items(), key=lambda kv: -kv[1]))
