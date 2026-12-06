"""National Formulary of India (6th edition, 2019-20) extraction: medicine monographs, appendix
tables and reference pages, every piece with its PHYSICAL PDF page number and chapter.

    python -m app.ingestion nfi <file.pdf> --manifest data/sources/nfi-6th-edition.manifest.json

Runs only after the licence gate (app/ingestion/license_gate.py) passes for the exact file. Output:
data/medicines/reference/nfi-6th-edition.json (gitignored) with

  * monographs  — knowledge entries (uses, forms and strengths, dose, contraindications, precautions,
                  adverse effects, interactions, storage, notes) + appendix rows for that medicine
                  (hepatic impairment 10a, lactation 10b, pregnancy 10c, drug-drug interactions 9c);
  * topics      — page-level reference text (appendices, general advice to prescribers, chapter
                  introductions) for questions that are not about one medicine;
  * report      — page accounting: every page is either used or listed as skipped with a reason.

Nothing is generated: a field the book does not have stays missing; "Similar to X" is resolved by
quoting X's text with X's own page. Everything is marked UNVERIFIED (no clinical review), so the app
never serves NFI dosage text (the deterministic rule: dosage only from a verified source).
"""
from __future__ import annotations

import json
import re
from dataclasses import dataclass, field
from datetime import datetime, timezone
from pathlib import Path

from pypdf import PdfReader

from app.ingestion.license_gate import SourceManifest, assert_storage_permitted, detect_restriction_notice, file_sha256

# --------------------------------------------------------------------------------------------------
# Book structure
# --------------------------------------------------------------------------------------------------

CHAPTERS: list[tuple[int, str, str]] = [
    (1, "Analgesics, Antipyretics, Non-Steroidal Anti-Inflammatory Drugs (NSAIDs)", "analgesicsantipyretic"),
    (2, "Antacids and Antiulcer Drugs", "antacidsandantiulcer"),
    (3, "Antiallergics and Drugs Used in Anaphylaxis", "antiallergics"),
    (4, "Anti-Alzheimer and Anti-Parkinsonism Drugs", "antialzheimer"),
    (5, "Anticonvulsants/Antiepileptics", "antiepileptic"),
    (6, "Antidiarrhoeals and Laxatives", "antidiarrhoeals"),
    (7, "Antidotes and Substances Used in Poisoning", "antidotes"),
    (8, "Antiemetics", "antiemetics"),
    (9, "Anti-Infectives", "antiinfectives"),
    (10, "Antimigraine Drugs", "antimigraine"),
    (11, "Antineoplastics and Immunosuppressants", "antineoplasticsandimmuno"),
    (12, "Antiseptics and Disinfectants", "antisepticsanddisinfectants"),
    (13, "Basics of Medical Emergencies", "basicsofmedicalemergenc"),
    (14, "Cardiovascular Drugs", "cardiovasculardrugs"),
    (15, "Dermatological Drugs", "dermatologicaldrugs"),
    (16, "Diagnostic Agents", "diagnosticagents"),
    (17, "Dialysis Fluids", "dialysisfluid"),
    (18, "Disease Modifying Anti-Rheumatic Drugs (DMARDs) and Drugs for Gout", "diseasemodifying"),
    (19, "Diuretics", "diuretics"),
    (20, "Drugs in Osteoporosis", "drugsinosteoporosis"),
    (21, "Drugs for Anaesthesia", "drugsforanaesthesia"),
    (22, "Drugs for Inflammatory Bowel Disease", "drugsforinflammatorybowel"),
    (23, "Drugs for Myasthenia Gravis", "drugsformyasthenia"),
    (24, "Drugs for Oral Health", "drugsfororalhealth"),
    (25, "Drugs for Respiratory Diseases", "drugsforrespiratory"),
    (26, "Hormones, Contraceptives and Related Drugs", "hormonescontraceptives"),
    (27, "Immunologicals", "immunologicals"),
    (28, "Muscle Relaxants", "musclerelaxants"),
    (29, "Ophthalmological Preparations", "ophthalmological"),
    (30, "Psychotherapeutic Drugs", "psychotherapeutic"),
    (31, "Solutions Correcting Water, Electrolyte and Acid Base Disturbances", "solutionscorrectingwater"),
    (32, "Vitamins, Minerals and Antianaemic Drugs", "vitaminsminerals"),
]

APPENDICES: dict[str, str] = {
    "1": "Antimicrobial Resistance",
    "2": "Advisories Related to Medicines",
    "3": "Calculation of Electrolytes",
    "4": "Common Drugs Causing Severe Allergic Reactions",
    "5": "Common Laboratory Parameters",
    "6": "Disposal of Unused/Expired Pharmaceutical Products",
    "7": "Good Distribution Practices",
    "8": "Poisons Information Centres in India",
    "9a": "Drug-Alcohol Interactions",
    "9b": "Drug-Contraceptive Interactions",
    "9c": "Drug-Drug Interactions",
    "9d": "Drug-Food Interactions",
    "10a": "Hepatic Impairment",
    "10b": "Lactation",
    "10c": "Pregnancy",
    "10d": "Renal Impairment",
    "11": "Drugs Banned in India",
    "12": "National Health Programmes",
    "13": "National Immunisation and IAP Immunisation Schedule",
    "14": "National List of Essential Medicines of India, 2015",
    "15": "Pharmacovigilance Programme of India (PvPI)",
    "16": "Pictograms",
    "17": "Principles of Dose Calculation in Special Conditions (Paediatrics, Geriatrics)",
    "18": "Storage of Medicines",
    "19": "Therapeutic Drug Monitoring",
    "20": "Tips for Healthy Life Style",
}

FIRST_CHAPTER_PAGE = 33
FIRST_APPENDIX_PAGE = 722
GENERAL_ADVICE_PAGES = (16, 32)  # "General Advice to Prescribers", "Salient Features", "How to Use NFI"
FRONT_MATTER_SKIP_REASON = "Front matter without clinical content (contents, preface, introduction, acknowledgements, monograph lists, abbreviations)"

#: Appendix tables parsed row by row and attached to the medicine they name. 10d (renal) is dose
#: adjustment data: kept as page-level reference text only (dosing is never served unverified).
#: (10c "Pregnancy" explains the risk categories in prose; it has no per-drug table.)
TABLE_APPENDICES = {"9c": "interactions", "10a": "hepatic_impairment", "10b": "lactation"}
APPENDIX_SECTION_PREFIX = {
    "interactions": "NFI Appendix 9c (Drug-Drug Interactions)",
    "hepatic_impairment": "NFI Appendix 10a (Hepatic Impairment)",
    "lactation": "NFI Appendix 10b (Lactation)",
    "pregnancy": "NFI Appendix 10c (Pregnancy)",
}


def _norm(text: str) -> str:
    return re.sub(r"[^a-z]", "", text.lower())


def _clean(text: str) -> str:
    text = text.replace("", "•").replace("’", "'").replace("–", "-").replace("—", "-")
    return re.sub(r"\s+", " ", text).strip()


@dataclass
class PageText:
    number: int
    text: str
    layout: str


def read_pages(path: Path) -> list[PageText]:
    """Both pypdf modes: reading order (monographs, prose) and layout (column-preserving, tables)."""
    reader = PdfReader(str(path))
    pages = []
    for i, page in enumerate(reader.pages):
        try:
            text = page.extract_text() or ""
        except Exception:  # noqa: BLE001 — one bad page must not lose the rest; it is reported
            text = ""
        layout = ""
        try:
            layout = page.extract_text(extraction_mode="layout") or ""
        except Exception:  # noqa: BLE001
            layout = ""
        pages.append(PageText(i + 1, text, layout))
    return pages


# --------------------------------------------------------------------------------------------------
# Monographs
# --------------------------------------------------------------------------------------------------

_LABELS: list[tuple[re.Pattern[str], str]] = [
    (re.compile(r"^(additional )?indications?\s*(\(s\))?$", re.I), "uses"),
    (re.compile(r"^dosage\s*forms?(\s*\(s\))?$", re.I), "composition"),
    (re.compile(r"^(dose|doses|dosage)$", re.I), "dosage"),
    (re.compile(r"^contra\s*-?\s*indications?$", re.I), "contraindications"),
    (re.compile(r"^precautions?$", re.I), "precautions"),
    (re.compile(r"^(adverse\s*(effects?|drug\s+reactions?|reactions?)|side\s*effects?)$", re.I), "side_effects"),
    (re.compile(r"^(drug\s+)?interactions?$", re.I), "interactions"),
    (re.compile(r"^(overdos(e|age)|management of overdose)$", re.I), "overdose"),
    (re.compile(r"^storage$", re.I), "storage"),
    (re.compile(r"^(note|warnings?)$", re.I), "warnings"),
]
#: "Indications2;" (footnote digit) is still the Indications label.
_FIELD_LINE = re.compile(r"^\s*([A-Za-z][A-Za-z ()]{1,40}?)\d?\s*(?:;|:|—|–|--)\s*(.*)$")
#: "(Refer Page No. ---) Clonidine (Refer Page No. ---)": a stub's reference line hiding the next title.
_REFER_THEN_TITLE = re.compile(r"^\(\s*refer page[^)]*\)\s*([A-Z][A-Za-z][A-Za-z0-9 \-+]{1,60}?)\s*\*?\s*(\(refer page.*)?$", re.I)
_SCHEDULE = re.compile(r"\bSchedule\s*[:;]?\s*((?:H1|H|X|G)(?:\s*,\s*(?:H1|H|X|G))*)\b", re.I)
_SUBCHAPTER = re.compile(r"^(\d{1,2})\.(\d{1,2})\s+([A-Z].{2,90})$")
_CHAPTER_LINE = re.compile(r"^(\d{1,2})\s*\.?\s+(.{4,120})$")
_REGULATORY = re.compile(r"^\(?\s*(controlled medicine|refer page)", re.I)
_BARE_SCHEDULE = re.compile(r"^Schedule\b.{0,20}$", re.I)
_TERMINAL_SECTIONS = {"side_effects", "interactions", "storage", "warnings", "overdose"}


def _section_for(label: str) -> str | None:
    label = re.sub(r"\s+", " ", label.strip())
    for pattern, section in _LABELS:
        if pattern.match(label):
            return section
    return None


def _field(line: str) -> tuple[str, str] | None:
    m = _FIELD_LINE.match(line)
    if not m:
        # "Indications Chronic asthma ..." (label printed without its separator)
        bare = re.match(r"^\s*Indications?\s+([A-Z].*)$", line)
        return ("uses", bare.group(1).strip()) if bare else None
    section = _section_for(m.group(1))
    return (section, m.group(2).strip()) if section else None


def clean_title(line: str) -> tuple[str, str | None]:
    """'Galantamine  Schedule H' -> ('Galantamine', 'H'); 'Codeine* (Refer Page No. ---)' -> ('Codeine', None)."""
    schedule = None
    m = _SCHEDULE.search(line)
    if m:
        schedule = re.sub(r"\s+", "", m.group(1)).upper()
        line = line[: m.start()]
    line = re.sub(r"\(.*?(\)|$)", "", line)
    line = re.sub(r"[*†#]+", "", line)
    return re.sub(r"\s+", " ", line).strip(" -,.;:"), schedule


def _title_like(line: str) -> bool:
    name, _ = clean_title(line)
    return _title_ok(line, name, max_words=7)


#: "1. Infliximab", "b) Benzocaine gel", "29.6 Ocular Decongestant Xylometazoline" list/heading numbering.
_NUMBERING = re.compile(r"^\s*(?:(\d{1,2}(?:\.\d{1,2}){0,3})\.?|[a-z]\))\s+")


def _title_ok(line: str, name: str, max_words: int) -> bool:
    raw = line.rstrip()
    return (
        2 <= len(name) <= 90
        and (name[0].isupper() or bool(re.match(r"\d+-[A-Z]", name)))
        and ";" not in name
        and not re.search(r"[A-Za-z]\s*:\s*\S", raw)  # "Dose: 3 mg" is text, "Topiramate:" / "30:70" are fine
        and not raw.endswith((".", ",", ";"))
        and not re.match(r"^(Schedule|Note|Table|Appendix|Chapter|Adult|Child|Fig|RECONSTITUTION|Indications?)\b", name)
        and len(name.split()) <= max_words
        and not re.search(r"\d\s*(mg|ml|mcg|µg|g|%|iu)\b", name, re.I)
    )


def title_candidate(line: str, max_words: int = 12) -> tuple[str, bool] | None:
    """A monograph title found on a line just before an Indications field (looser than
    `_title_like`): returns (title, from_heading) — from_heading when the name had to be taken from
    the end of a numbered heading line it was printed on."""
    numbered = _NUMBERING.match(line)
    depth = numbered.group(1).count(".") if numbered and numbered.group(1) else 0
    rest = line[numbered.end():] if numbered else line
    rest = rest.strip().strip("‘’'\"").rstrip(":-–— ").strip("‘’'\"")
    name, _ = clean_title(rest)
    name = name.strip("‘’'\"")
    if not name or not _title_ok(rest, name, max_words):
        return None
    if depth >= 1 and len(name.split()) > 1:  # "Ocular Decongestant Xylometazoline": heading + name
        return name.split()[-1], True
    return name, False


@dataclass
class Monograph:
    title: str
    start_page: int
    chapter: str | None
    subchapter: str | None
    schedule: str | None = None
    regulatory_note: str | None = None
    fields: dict[str, str] = field(default_factory=dict)
    pages: dict[str, tuple[int, int]] = field(default_factory=dict)
    end_page: int = 0

    def add(self, section: str, text: str, page: int) -> None:
        if section in self.fields:
            self.fields[section] += " " + text
            self.pages[section] = (self.pages[section][0], page)
        else:
            self.fields[section] = text
            self.pages[section] = (page, page)
        self.end_page = max(self.end_page, page)


@dataclass
class ParseResult:
    monographs: list[Monograph]
    chapter_starts: dict[int, int]  # chapter number -> page
    prose: dict[int, list[str]]  # page -> lines that are chapter text (not in a monograph)
    page_chapter: dict[int, str]
    anomalies: list[dict]


def _chapter_heading(line: str, current: int) -> tuple[int, str] | None:
    m = _CHAPTER_LINE.match(line.strip())
    if not m:
        return None
    key = _norm(m.group(2))
    for number, title, match in CHAPTERS:
        if key.startswith(match) and number >= current:
            return number, title
    return None


def parse_monographs(pages: list[PageText]) -> ParseResult:
    chapter_pages = [p for p in pages if FIRST_CHAPTER_PAGE <= p.number < FIRST_APPENDIX_PAGE]
    lines: list[tuple[int, str]] = [
        (p.number, ln.strip()) for p in chapter_pages for ln in p.text.splitlines() if ln.strip() and ln.strip() != "NFI-2020"
    ]
    monographs: list[Monograph] = []
    anomalies: list[dict] = []
    prose: dict[int, list[str]] = {}
    chapter_starts: dict[int, int] = {}
    page_chapter: dict[int, str] = {}
    chapter_no, chapter, subchapter = 0, None, None
    current: Monograph | None = None
    section: str | None = None
    previous_line = ""

    def next_field(i: int, lookahead: int = 4, allow_prose: bool = True) -> str | None:
        """The first field label within `lookahead` lines, skipping schedule/regulatory lines and
        (when allowed) a short description; another title-like line ends the search."""
        for _, ln in lines[i + 1 : i + 1 + lookahead]:
            f = _field(ln)
            if f:
                return f[0]
            if (_SCHEDULE.search(ln) and len(ln) < 40) or _BARE_SCHEDULE.match(ln) or _REGULATORY.match(ln):
                continue
            if allow_prose and not _title_like(ln) and not _SUBCHAPTER.match(ln):
                continue
            return None
        return None

    def start(title_line: str, page: int) -> Monograph:
        name, schedule = clean_title(title_line)
        mono = Monograph(title=name, start_page=page, chapter=chapter, subchapter=subchapter, schedule=schedule, end_page=page)
        monographs.append(mono)
        return mono

    for i, (page, line) in enumerate(lines):
        heading = _chapter_heading(line, chapter_no)
        if heading:
            chapter_no, title = heading
            chapter = f"Chapter {chapter_no}: {title}"
            chapter_starts.setdefault(chapter_no, page)
            subchapter, current, section = None, None, None
            prose.setdefault(page, []).append(line)
            page_chapter.setdefault(page, chapter)
            previous_line = line
            continue
        if chapter:
            page_chapter.setdefault(page, chapter)
        sub = _SUBCHAPTER.match(line)
        if sub and int(sub.group(1)) == chapter_no:
            # Applies to the NEXT monograph. The current one may continue after it (reading order),
            # unless its last field is a final one — then what follows is chapter text.
            subchapter = f"{sub.group(1)}.{sub.group(2)} {sub.group(3).strip()}"
            if current is not None and section in _TERMINAL_SECTIONS:
                current, section = None, None
            prose.setdefault(page, []).append(line)
            previous_line = line
            continue

        parsed = _field(line)
        if not parsed and _title_like(line) and next_field(i) == "uses":
            current, section = start(line, page), None
            previous_line = line
            continue
        if current is not None and section is None and not parsed:
            # Lines between a title and its first field: schedule / regulatory notes.
            sched = _SCHEDULE.search(line)
            if sched and len(line) < 40:
                current.schedule = re.sub(r"\s+", "", sched.group(1)).upper()
                continue
            if _BARE_SCHEDULE.match(line):
                continue
            hidden = _REFER_THEN_TITLE.match(line)
            if hidden and next_field(i) == "uses":
                current, section = start(hidden.group(1), page), None
                previous_line = line
                continue
            if _REGULATORY.match(line):
                current.regulatory_note = _clean(f"{current.regulatory_note or ''} {line}")
                continue
        if parsed:
            sec, rest = parsed
            if current is None and monographs and sec != "uses" and sec not in monographs[-1].fields and page - monographs[-1].end_page <= 2:
                current = monographs[-1]  # a heading/prose interrupted it in reading order; continue it
            new_monograph = sec == "uses" and (current is None or ("uses" in current.fields and not re.match(r"^additional", line, re.I)))
            if new_monograph:
                # Indications without an open monograph, or a second Indications inside one: a title
                # was missed. Never merge two medicines: look back for the title; if there is none,
                # keep the text as a clearly labelled unnamed monograph and report it.
                context = [ln[:90] for _, ln in lines[max(0, i - 3) : i]]
                found = None
                for _, back in reversed(lines[max(0, i - 4) : i]):
                    if (_SCHEDULE.search(back) and len(back) < 40) or _BARE_SCHEDULE.match(back) or _REGULATORY.match(back):
                        continue
                    found = title_candidate(back)
                    break
                if found:
                    title, from_heading = found
                    current = start(title, page)
                    if from_heading:
                        anomalies.append({"page": page, "issue": "title taken from the end of a heading line", "title": title, "context": context})
                else:
                    anomalies.append({"page": page, "issue": "monograph title not found", "line": line[:120], "context": context})
                    current = start(f"Unnamed monograph (page {page})", page)
            if current is None:
                anomalies.append({"page": page, "issue": "field outside any monograph (kept as chapter text)", "line": line[:120], "context": [ln[:90] for _, ln in lines[max(0, i - 3) : i]]})
                prose.setdefault(page, []).append(line)
                previous_line = line
                continue
            section = sec
            current.add(sec, rest, page)
            previous_line = line
            continue
        # A sub-heading after a finished monograph (its last field done) starts chapter prose.
        if (
            current is not None
            and section in _TERMINAL_SECTIONS
            and _title_like(line)
            and previous_line.rstrip().endswith((".", ";", ":"))
            and next_field(i, 2) is None
        ):
            current, section = None, None
        if current is not None and section is not None and ((_SCHEDULE.search(line) and len(line) < 40) or _BARE_SCHEDULE.match(line)):
            current.schedule = current.schedule or (re.sub(r"\s+", "", _SCHEDULE.search(line).group(1)).upper() if _SCHEDULE.search(line) else None)
            previous_line = line
            continue  # "Schedule H" printed after a field is metadata, not field text
        if current is not None and section is not None:
            current.add(section, line, page)
        else:
            prose.setdefault(page, []).append(line)
        previous_line = line

    for m in monographs:
        m.fields = {k: _clean(v) for k, v in m.fields.items() if _clean(v)}
        m.pages = {k: v for k, v in m.pages.items() if k in m.fields}
    return ParseResult(monographs, chapter_starts, prose, page_chapter, anomalies)


# --------------------------------------------------------------------------------------------------
# Appendices
# --------------------------------------------------------------------------------------------------

_APPENDIX_LINE = re.compile(r"^\s*Appendix\s*:?\s*0?(\d{1,2})\s*([a-d])?\b", re.I)


def appendix_map(pages: list[PageText]) -> dict[int, str]:
    """page -> appendix id ("9c", "17", ...), from the "Appendix N" headings at the top of pages.
    The banned-drug list (Appendix 11) starts with its own title before its heading page."""
    out: dict[int, str] = {}
    current = None
    for p in pages:
        if p.number < FIRST_APPENDIX_PAGE:
            continue
        head = [ln.strip() for ln in p.text.splitlines() if ln.strip() and ln.strip() != "NFI-2020"][:3]
        joined = " ".join(head)
        m = next((_APPENDIX_LINE.match(h) for h in head if _APPENDIX_LINE.match(h)), None)
        if m:
            letter = (m.group(2) or "").lower()
            if not letter:  # "Appendix 9   c" / "Appendix 10 d" split by the layout
                tail = re.match(r"^\s*Appendix\s*:?\s*0?\d{1,2}\s+([a-d])\b", joined, re.I)
                letter = tail.group(1).lower() if tail else ""
            candidate = f"{int(m.group(1))}{letter}"
            if candidate in APPENDICES:
                current = candidate
        elif re.search(r"DRUGS PROHIBITED FOR MANUFACTURE", joined, re.I):
            current = "11"
        if current:
            out[p.number] = current
    return out


def _mode(values: list[int]) -> int | None:
    if not values:
        return None
    counts: dict[int, int] = {}
    for v in values:
        counts[v] = counts.get(v, 0) + 1
    return max(counts, key=lambda k: (counts[k], -k))


@dataclass
class TableRow:
    appendix: str
    name: str
    text: str
    page: int
    primary: str | None = None  # 9c: the drug the block is about


_TABLE_HEADER = re.compile(r"^(Drugs?|S\.?\s*No\.?|Status|Comments?|Effects?|Interacting drugs?|Remarks?)$", re.I)


def _starts_cell(text: str) -> bool:
    """A table cell starts with a capital (or digit); its continuation lines start lowercase."""
    first = next((ch for ch in text if ch.isalnum()), "")
    return first.isupper() or first.isdigit()


@dataclass(frozen=True)
class Word:
    text: str
    x0: float
    x1: float
    top: float


def read_table_words(path: Path, page_numbers: list[int]) -> dict[int, list[Word]]:
    """Word coordinates (PDF points) for the appendix table pages. These tables have no ruling
    lines, so columns are reconstructed from where words start."""
    import pdfplumber  # only needed for extraction

    out: dict[int, list[Word]] = {}
    with pdfplumber.open(str(path)) as pdf:
        for n in page_numbers:
            words = pdf.pages[n - 1].extract_words(keep_blank_chars=False, use_text_flow=False)
            out[n] = [Word(w["text"], float(w["x0"]), float(w["x1"]), float(w["top"])) for w in words]
    return out


def _lines(words: list[Word]) -> list[list[Word]]:
    lines: list[list[Word]] = []
    for w in sorted(words, key=lambda w: (round(w.top), w.x0)):
        if lines and abs(lines[-1][0].top - w.top) <= 3:
            lines[-1].append(w)
        else:
            lines.append([w])
    merged: list[list[Word]] = []
    for line in lines:
        out: list[Word] = []
        for w in sorted(line, key=lambda w: w.x0):
            if out and w.x0 - out[-1].x1 < 1.5:  # "m onitor" -> "monitor" (letter-spaced text)
                prev = out.pop()
                w = Word(prev.text + w.text, prev.x0, w.x1, prev.top)
            out.append(w)
        merged.append(out)
    return merged


def _cell_starts(line: list[Word], gap: float = 7.0) -> list[Word]:
    starts, prev = [], None
    for w in line:
        if prev is None or w.x0 - prev.x1 > gap:
            starts.append(w)
        prev = w
    return starts


def _columns(lines: list[list[Word]]) -> list[float]:
    """Column start positions: clusters of cell-start x positions that recur on many lines."""
    xs = sorted(w.x0 for line in lines for w in _cell_starts(line))
    if not xs:
        return []
    clusters: list[list[float]] = [[xs[0]]]
    for x in xs[1:]:
        if x - clusters[-1][-1] <= 6:
            clusters[-1].append(x)
        else:
            clusters.append([x])
    keep = [min(c) for c in clusters if len(c) >= max(4, len(lines) // 8)]
    columns: list[float] = []
    for x in keep:  # justified text inside a cell creates near-duplicate starts; real columns are far apart
        if not columns or x - columns[-1] >= 35:
            columns.append(x)
    return columns


@dataclass
class _OpenRow:
    name: str
    page: int
    primary: str | None
    cells: dict[int, list[str]] = field(default_factory=dict)

    def add(self, col: int, text: str, new_cell: bool) -> None:
        parts = self.cells.setdefault(col, [])
        if new_cell or not parts:
            parts.append(text)
        else:
            parts[-1] = f"{parts[-1]} {text}"


def parse_table(appendix: str, page_words: dict[int, list[Word]]) -> list[TableRow]:
    """Rows of an appendix table from word coordinates. Column 0 is the drug name.

    These tables have no ruling lines and a drug name is sometimes vertically centred in its row,
    so a value line printed between two drug names is ambiguous. Rule: a cell's continuation lines
    start lowercase, a new cell starts with a capital. A capitalised line between two names is
    pending; it belongs to the NEXT drug only if that drug's own line continues a cell (lowercase)
    in the same column, otherwise it stays with the previous drug."""
    rows: list[TableRow] = []
    primary: str | None = None
    current: _OpenRow | None = None
    pending: dict[int, list[list[str]]] = {}

    def flush_pending_to(row: _OpenRow | None) -> None:
        for col, cells in pending.items():
            for cell in cells:
                if row is not None:
                    row.add(col, " ".join(cell), True)
        pending.clear()

    def close() -> None:
        if current is not None:
            text = " — ".join(" ".join(current.cells[c]) for c in sorted(current.cells))
            rows.append(TableRow(appendix, current.name, text, current.page, current.primary))

    for page in sorted(page_words):
        lines = _lines(page_words[page])
        columns = _columns(lines)
        if len(columns) < 2:
            continue

        def col_of(x: float) -> int:
            return max([k for k, c in enumerate(columns) if c <= x + 2] or [0])

        last_col = 1
        for line in lines:
            by_col: dict[int, str] = {}
            for w in line:
                # A continuation printed far left of the name column continues the last value column.
                c = last_col if w.x0 < columns[0] - 10 else col_of(w.x0)
                by_col[c] = f"{by_col[c]} {w.text}" if c in by_col else w.text
            name = by_col.pop(0, None)
            values = sorted(by_col.items())
            if values:
                last_col = values[-1][0]
            if name is not None and all(_TABLE_HEADER.match(t) for t in [name, *[v for _, v in values]]):
                continue
            if current is None and primary is None and name is None:
                continue  # introduction prose before the table
            if (
                appendix == "9c" and name and not values
                and re.fullmatch(r"[A-Z0-9 ,+\-()/*.]{3,}", name) and sum(ch.isalpha() for ch in name) >= 3
            ):
                flush_pending_to(current)
                close()
                current, primary = None, name.strip(" *")
                continue
            joins_name = current is not None and re.search(r"(\+|,|\band|\bwith|-)\s*$", current.name)
            if name and _starts_cell(name) and not joins_name and (appendix != "9c" or primary):
                own = dict(values)
                to_next: dict[int, list[str]] = {}
                for col, cells in pending.items():
                    if col in own and not _starts_cell(own[col]) and cells:
                        to_next[col] = cells.pop()  # the last pending cell starts the next drug's cell
                flush_pending_to(current)
                close()
                current = _OpenRow(name, page, primary)
                for col, frags in to_next.items():
                    current.add(col, " ".join(frags), True)
                for col, t in values:
                    current.add(col, t, new_cell=_starts_cell(t) and col not in to_next)
                continue
            if current is None:
                continue
            if name:
                # "Metoclopramid" + "e": a split word is rejoined without a space
                current.name = f"{current.name}{name}" if len(name) <= 2 and name.islower() else f"{current.name} {name}"
            for col, t in values:
                if _starts_cell(t):
                    pending.setdefault(col, []).append([t])
                elif pending.get(col):
                    pending[col][-1].append(t)
                else:
                    current.add(col, t, new_cell=False)
    flush_pending_to(current)
    close()
    out = []
    for r in rows:
        r.name = _clean(r.name).strip(" :;-*")
        r.text = _clean(r.text)
        if r.text and 2 <= len(r.name) <= 60 and len(r.name.split()) <= 6:
            out.append(r)
    return out


#: A drug name a table row can create a medicine record for (rejects fragments like "Ritonavir See").
_VALID_NAME = re.compile(r"^[A-Z0-9][A-Za-z0-9 ,+\-()/'.]{1,58}$")
_NAME_STOP = {"acid", "hydroxide", "alcohol", "drug", "drugs", "potassium", "see", "use"}


def valid_drug_name(name: str) -> bool:
    words = name.split()
    return (
        bool(_VALID_NAME.match(name))
        and len(words) <= 5
        and name.lower() not in _NAME_STOP
        and not any(w.lower() in {"see", "use", "may", "avoid", "alternative", "drug;"} for w in words[1:])
        and not re.search(r"[a-z]\s+\d", name)  # "Fluconazole 5-Fluorouracil": two names merged
    )


# --------------------------------------------------------------------------------------------------
# Build records
# --------------------------------------------------------------------------------------------------

#: NFI's names (INN / Indian usage) -> the name other sources in the knowledge base use, so one
#: medicine has one identity across sources. The NFI name is always kept as a synonym.
NAME_ALIASES = {
    "acetylsalicylic acid": "Aspirin",
    "frusemide": "Furosemide",
    "thyroxine": "Levothyroxine",
    "thyroxine sodium": "Levothyroxine",
    "levothyroxine sodium": "Levothyroxine",
    "glibenclamide": "Glibenclamide",
    "salbutamol": "Salbutamol",
}


def _page_label(first: int, last: int) -> str:
    return str(first) if first == last else f"{first}-{last}"


def _source_block(manifest: SourceManifest) -> dict:
    return {
        "source_id": manifest.source_id,
        "source_name": manifest.source_name,
        "edition": manifest.edition,
        "verification_status": "unverified",
        "license_status": manifest.license_status,
        "jurisdiction": "India",
        "publication_date": "2019",
        "version": "6th edition 2019-20 (draft version PDF)",
        "notice": "Extracted automatically from the NFI PDF for a non-commercial college project; not clinically verified for this app. Page numbers are physical PDF pages.",
    }


_SIMILAR = re.compile(r"^similar to\s+([A-Za-z][A-Za-z \-]+?)(?=[;,.]|\s+(?:and|with|but|except|including)\b|$)", re.I)


def _resolve_similar(monos: list[Monograph]) -> int:
    """Appends the referenced monograph's own text (with its page) to "Similar to X" fields."""
    by_name = {_norm(m.title): m for m in monos}
    resolved = 0
    for m in monos:
        for sec, text in list(m.fields.items()):
            match = _SIMILAR.match(text)
            if not match:
                continue
            target = by_name.get(_norm(match.group(1)))
            if not target or target is m or sec not in target.fields:
                continue
            ref = target.fields[sec]
            if _SIMILAR.match(ref):  # one more hop at most
                hop = by_name.get(_norm(_SIMILAR.match(ref).group(1)))  # type: ignore[union-attr]
                if hop and sec in hop.fields and hop is not target:
                    ref = f"{ref} [{hop.title}: {hop.fields[sec]}]"
            first, last = target.pages[sec]
            m.fields[sec] = f"{text} [As given for {target.title} (PDF page {_page_label(first, last)}): {ref}]"
            m.pages[sec] = (m.pages[sec][0], m.pages[sec][1])
            m.__dict__.setdefault("similar_refs", {})[sec] = f"{target.title} p. {_page_label(first, last)}"
            resolved += 1
    return resolved


def build_records(pages: list[PageText], manifest: SourceManifest, sha256: str, table_words: dict[int, list[Word]]) -> dict:
    parsed = parse_monographs(pages)
    # A monograph needs its Indications. Title-only candidates are cross-reference stubs
    # ("Digoxin* (Refer Page No. ---)") when the same medicine has a full monograph elsewhere.
    monos = [m for m in parsed.monographs if "uses" in m.fields]
    full_titles = {_norm(m.title) for m in monos}
    rejected = [m for m in parsed.monographs if m not in monos]
    stubs = [m for m in rejected if _norm(m.title) in full_titles]
    rejected = [m for m in rejected if m not in stubs]
    similar = _resolve_similar(monos)
    source = _source_block(manifest)

    entries: list[dict] = []
    by_key: dict[str, dict] = {}
    for m in monos:
        canonical = NAME_ALIASES.get(m.title.lower(), m.title)
        ingredients = [x.strip() for x in re.split(r"\s*\+\s*", m.title) if x.strip()]
        pages_map = {sec: _page_label(*span) for sec, span in m.pages.items()}
        for sec, ref in (getattr(m, "similar_refs", {}) or {}).items():
            pages_map[sec] = f"{pages_map[sec]} (see {ref})"
        entry = {
            "name": m.title,
            "generic_name": canonical,
            "synonyms": [m.title.lower()] if canonical != m.title else [],
            "active_ingredients": ingredients,
            **{sec: text for sec, text in m.fields.items()},
            "pages": pages_map,
            "chapter": m.chapter,
            "subchapter": m.subchapter,
            "record_id": f"p{m.start_page}",
            "source": source,
            "extraction": {"status": "unverified_extraction", "start_page": m.start_page, "end_page": m.end_page, "schedule": m.schedule, "regulatory_note": m.regulatory_note},
        }
        key = _norm(canonical)
        if key in by_key:
            # Same medicine in two chapters (e.g. aspirin as analgesic and antiplatelet): keep both,
            # each with its own record id and pages; exact duplicate text is dropped below.
            entry["record_id"] = f"p{m.start_page}"
        by_key.setdefault(key, entry)
        entries.append(entry)

    # Appendix table rows -> sections of the medicine they name (or appendix-only entries).
    amap = appendix_map(pages)
    table_rows: list[TableRow] = []
    for appendix in TABLE_APPENDICES:
        table_rows += parse_table(appendix, {n: w for n, w in table_words.items() if amap.get(n) == appendix})
    attached, appendix_only = 0, 0
    unattached: list[dict] = []
    appendix_pages: dict[tuple[int, str], tuple[dict, set[int]]] = {}
    names = {_norm(e["name"]): e for e in entries} | {_norm(e["generic_name"]): e for e in entries}
    extra: dict[str, dict] = {}
    known = {_norm(e["name"]) for e in entries}
    for row in table_rows:
        section = TABLE_APPENDICES[row.appendix]
        if row.appendix == "9c":
            # The text layer sometimes lacks a block heading, putting rows under the wrong drug. If the
            # effect names another known medicine than both drugs in the row, don't attach it.
            mentioned = {_norm(w) for w in re.findall(r"[A-Za-z][A-Za-z\-]{4,}", row.text)} & known
            if mentioned - {_norm(row.primary or ""), _norm(row.name)} and not any(m in _norm(row.name) or m in _norm(row.primary or "") for m in mentioned):
                unattached.append({"appendix": "9c", "page": row.page, "name": f"{row.primary} / {row.name}", "reason": "effect text names a different medicine (block heading missing in the PDF text)"})
                continue
        if row.appendix == "9c":
            targets = [(row.primary or "", f"With {row.name}: {row.text}")]
            if _norm(row.name) in names:  # symmetric note on the other medicine's record
                targets.append((row.name, f"With {row.primary.title() if row.primary else '?'}: {row.text}"))
        else:
            targets = [(row.name, row.text)]
        for name, text in targets:
            key = _norm(NAME_ALIASES.get(name.lower(), name))
            entry = names.get(key) or names.get(_norm(name))
            if entry is None:
                entry = extra.get(key)
                if entry is None and not valid_drug_name(name.title() if name.isupper() else name):
                    unattached.append({"appendix": row.appendix, "page": row.page, "name": name[:60]})
                    continue
                if entry is None:
                    display = name.title() if name.isupper() else name
                    canonical = NAME_ALIASES.get(display.lower(), display)
                    entry = {
                        "name": display,
                        "generic_name": canonical,
                        "synonyms": [display.lower()] if canonical != display else [],
                        "active_ingredients": [x.strip() for x in re.split(r"\s*\+\s*", display) if x.strip()],
                        "pages": {},
                        "chapter": "Appendices",
                        "record_id": f"appendix-{row.appendix}",
                        "source": source,
                        "extraction": {"status": "unverified_extraction", "appendix_only": True},
                    }
                    extra[key] = entry
                    appendix_only += 1
            prefix = APPENDIX_SECTION_PREFIX[section]
            existing = entry.get(section)
            line = f"{text} ({prefix}, PDF page {row.page})" if row.appendix != "9c" else f"{text} (PDF page {row.page})"
            if section == "interactions":
                if existing and prefix not in existing:
                    entry[section] = f"{existing} {prefix}: {line}"
                elif existing:
                    entry[section] = f"{existing} {line}"
                else:
                    entry[section] = f"{prefix}: {line}"
            else:
                entry[section] = f"{existing} {line}" if existing else line
            appendix_pages.setdefault((id(entry), section), (entry, set()))[1].add(row.page)
            attached += 1
    for (_, section), (entry, pset) in appendix_pages.items():
        own = entry["pages"].get(section)
        appendix_label = ", ".join(str(n) for n in sorted(pset))
        # A monograph's own interactions field keeps its page; the appendix pages are added.
        entry["pages"][section] = f"{own}; appendix p. {appendix_label}" if own else appendix_label
        appendix_id = next(a for a, sec in TABLE_APPENDICES.items() if sec == section)
        label = f"Appendix {appendix_id}: {APPENDICES[appendix_id]}"
        entry.setdefault("section_chapters", {})[section] = f"{entry['chapter']}; {label}" if own and entry.get("chapter") else label
    entries += list(extra.values())

    # Topics: page-level reference text that is not a monograph.
    topics: list[dict] = []
    for p in pages:
        if GENERAL_ADVICE_PAGES[0] <= p.number <= GENERAL_ADVICE_PAGES[1] and p.text.strip():
            topics.append({"topic_id": "nfi-general-advice", "title": "General Advice to Prescribers", "kind": "front_matter", "page": p.number, "text": _clean(p.text)})
    for page, lines in sorted(parsed.prose.items()):
        text = _clean(" ".join(lines))
        if len(text) >= 30:
            chapter = parsed.page_chapter.get(page) or "Chapters"
            num = re.match(r"Chapter (\d+)", chapter)
            topics.append({"topic_id": f"nfi-chapter-{num.group(1) if num else 'x'}", "title": chapter, "kind": "chapter", "page": page, "text": text})
    for p in pages:
        appendix = amap.get(p.number)
        if appendix and p.text.strip():
            topics.append({"topic_id": f"nfi-appendix-{appendix}", "title": f"Appendix {appendix}: {APPENDICES[appendix]}", "kind": "appendix", "page": p.number, "text": _clean(p.text)})

    # Page accounting: nothing is skipped silently.
    used: dict[int, list[str]] = {}
    for e in entries:
        for label in e["pages"].values():
            for a, b in re.findall(r"(\d+)(?:-(\d+))?", label):
                for n in range(int(a), int(b or a) + 1):
                    used.setdefault(n, []).append("monograph")
    for m in monos:
        for n in range(m.start_page, m.end_page + 1):
            used.setdefault(n, []).append("monograph")
    for t in topics:
        used.setdefault(t["page"], []).append(t["kind"])
    skipped = []
    for p in pages:
        if p.number in used:
            continue
        if p.number < GENERAL_ADVICE_PAGES[0]:
            reason = FRONT_MATTER_SKIP_REASON
        elif len(p.text.strip()) < 40:
            reason = "No extractable text (blank page or image only)"
        else:
            reason = "Text present but not assigned to a monograph or topic"
        skipped.append({"page": p.number, "reason": reason, "chars": len(p.text.strip())})

    sections: dict[str, int] = {}
    for e in entries:
        for sec in ("uses", "composition", "dosage", "contraindications", "precautions", "side_effects", "interactions", "overdose", "storage", "warnings", "hepatic_impairment", "lactation", "pregnancy"):
            if e.get(sec):
                sections[sec] = sections.get(sec, 0) + 1
    report = {
        "pages_total": len(pages),
        "pages_used": len(used),
        "pages_skipped": skipped,
        "chapters_detected": {str(k): v for k, v in sorted(parsed.chapter_starts.items())},
        "chapters_missing": [n for n, _, _ in CHAPTERS if n not in parsed.chapter_starts],
        "appendix_pages": len(amap),
        "monographs": len(monos),
        "cross_reference_stubs": [{"title": m.title, "page": m.start_page} for m in stubs],
        "monograph_candidates_rejected": [{"title": m.title, "page": m.start_page, "fields": sorted(m.fields)} for m in rejected],
        "appendix_table_rows": len(table_rows),
        "appendix_rows_attached": attached,
        "appendix_only_entries": appendix_only,
        "appendix_rows_not_attached": unattached,
        "similar_to_resolved": similar,
        "section_coverage": sections,
        "topics": len(topics),
        "anomalies": parsed.anomalies,
    }
    return {
        "source": source | {"file_sha256": sha256},
        "generated_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "verification_status": "unverified_extraction",
        "entries": entries,
        "topics": topics,
        "report": report,
    }


def extract_nfi(pdf: Path, manifest: SourceManifest, out_dir: Path) -> tuple[Path, dict]:
    """Licence gate (exact file, restriction notice) first; then extract and write the records."""
    sha = file_sha256(pdf)
    pages = read_pages(pdf)
    restriction = detect_restriction_notice([p.text for p in pages[:6]])
    assert_storage_permitted(manifest, restriction_notice=restriction, sha256=sha)
    amap = appendix_map(pages)
    table_words = read_table_words(pdf, [n for n, a in amap.items() if a in TABLE_APPENDICES])
    records = build_records(pages, manifest, sha, table_words)
    out_dir.mkdir(parents=True, exist_ok=True)
    out = out_dir / f"{manifest.source_id}.json"
    out.write_text(json.dumps(records, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
    return out, records["report"]
