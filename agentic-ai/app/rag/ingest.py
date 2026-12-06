import json
import logging
import time
from dataclasses import dataclass
from pathlib import Path

from app.ingestion.license_gate import LicenseNotConfirmedError, SourceManifest, assert_storage_permitted
from app.rag.chunking import entries_to_documents, medicine_id, split_documents, topics_to_documents
from app.rag.vector_store import KnowledgeVectorStore

logger = logging.getLogger(__name__)

DATA_PATH = Path(__file__).resolve().parent.parent.parent / "data" / "medicines" / "knowledge_base.json"


@dataclass(frozen=True)
class IngestionReport:
    added: int
    updated: int
    unchanged: int
    removed: int
    #: Gemini embedding requests this run (one per chunk, or one per grouped medicine record).
    embedding_calls: int = 0
    #: Chunks still waiting for a vector (embedding budget reached); the next sync continues.
    pending: int = 0

    @property
    def embedded(self) -> int:
        """How many chunks were written with a new vector this run."""
        return self.added + self.updated


#: Phase 13: datasets promoted by the ingestion pipeline after licence confirmation AND clinical
#: review (`python -m app.ingestion promote`). Each file is a list of entries with a `source` block.
VERIFIED_DIR = DATA_PATH.parent / "verified"
#: Licence-gated, UNVERIFIED reference extractions (e.g. the NFI, `python -m app.ingestion nfi`).
REFERENCE_DIR = DATA_PATH.parent / "reference"
SOURCES_DIR = DATA_PATH.parent.parent / "sources"


def _reference_files(reference_dir: Path | None) -> list[dict]:
    """Reference extractions whose licence gate still passes. A file whose manifest is missing, no
    longer permits storage, or pins a different PDF is skipped (and logged) — fail closed."""
    if reference_dir is None or not reference_dir.is_dir():
        return []
    out = []
    for file in sorted(reference_dir.glob("*.json")):
        data = json.loads(file.read_text(encoding="utf-8"))
        source = data.get("source") or {}
        manifest_path = SOURCES_DIR / f"{source.get('source_id', '')}.manifest.json"
        try:
            manifest = SourceManifest.load(manifest_path) if manifest_path.exists() else None
            assert_storage_permitted(manifest, restriction_notice=[], sha256=source.get("file_sha256"))
        except (LicenseNotConfirmedError, ValueError) as exc:
            logger.warning("Not loading %s: %s", file.name, exc)
            continue
        out.append(data)
    return out


def _canonicalise(reference_entries: list[dict], existing: list[dict]) -> None:
    """One medicine, one identity across sources: a reference entry whose name or synonym is another
    source's name/synonym (e.g. NFI "Levothyroxine Sodium" vs openFDA synonym "levothyroxine sodium")
    takes that source's generic name."""
    known: dict[str, str] = {}
    for e in existing:
        generic = e.get("generic_name") or e["name"]
        for term in (e["name"], generic, *e.get("synonyms", ()), *e.get("aliases", ())):
            known.setdefault(term.strip().lower(), generic)
    for e in reference_entries:
        for term in (e["name"], e.get("generic_name") or "", *e.get("synonyms", ())):
            generic = known.get(term.strip().lower())
            if generic and generic != e.get("generic_name"):
                e["synonyms"] = list(dict.fromkeys([*e.get("synonyms", []), e["name"].lower()]))
                e["generic_name"] = generic
                break
        if len(e.get("active_ingredients") or []) > 1:
            # A combination product is found by its full name; its single ingredients identify the
            # single-ingredient medicines (otherwise "amoxicillin" would always be ambiguous).
            e["active_ingredients"] = []


def revoked_sources(sources_dir: Path = SOURCES_DIR) -> set[str]:
    """Source ids whose committed manifest does not (or no longer) permit storage: their chunks are
    deleted from the vector store wherever they are found."""
    out = set()
    for path in sorted(sources_dir.glob("*.manifest.json")) if sources_dir.is_dir() else []:
        try:
            manifest = SourceManifest.load(path)
            assert_storage_permitted(manifest, restriction_notice=[], sha256=manifest.file_sha256)
        except (LicenseNotConfirmedError, ValueError):
            out.add(path.name.removesuffix(".manifest.json"))
    return out


def load_reference_topics(reference_dir: Path | None = REFERENCE_DIR) -> list:
    """Page-level reference documents (appendices, general advice, chapter text) from gated files."""
    docs = []
    for data in _reference_files(reference_dir):
        docs += topics_to_documents(data.get("topics", []), data["source"])
    return docs


def load_medicine_entries(path: Path = DATA_PATH, verified_dir: Path | None = VERIFIED_DIR, reference_dir: Path | None = REFERENCE_DIR) -> list[dict]:
    """The curated knowledge base, verified datasets, and licence-gated reference extractions.
    Verified and reference files are only ever written by the gated pipeline (app/ingestion);
    reference entries stay UNVERIFIED (never used for dosage answers)."""
    entries: list[dict] = json.loads(path.read_text(encoding="utf-8")) if path.exists() else []
    if verified_dir is not None and verified_dir.is_dir():
        for file in sorted(verified_dir.glob("*.json")):
            data = json.loads(file.read_text(encoding="utf-8"))
            for entry in data:
                if (entry.get("source") or {}).get("verification_status") != "verified":
                    raise ValueError(f"{file.name}: every entry in data/medicines/verified must be verified")
            entries.extend(data)
    for data in _reference_files(reference_dir):
        reference = data.get("entries", [])
        _canonicalise(reference, entries)
        entries.extend(reference)
    return entries


def build_name_lookup(entries: list[dict]) -> dict[str, str]:
    """lowercased name/alias -> canonical display name, so "glucophage" resolves to "Metformin"."""
    lookup: dict[str, str] = {}
    for entry in entries:
        variants = (entry["name"], *entry.get("aliases", []), *entry.get("brand_names", []), *entry.get("synonyms", []))
        for alias in variants:
            lookup[alias.lower()] = entry["name"]
    return lookup


#: Texts embedded and saved per step. Small on purpose: the Gemini client splits a call into several
#: requests sent back to back, and one 429 part-way throws away the whole call. A small call costs
#: little to repeat, and every finished step is saved, so a rate limit can never undo earlier work.
UPSERT_BATCH_SIZE = 10
#: Waits (seconds) before retrying a batch the embedding API rejected for rate limiting.
#: The per-minute quota window resets after ~60s, so after one short wait the later waits are a full
#: window each; several retries let one sync ride out a few windows instead of giving up half-way.
RATE_LIMIT_BACKOFF: tuple[float, ...] = (20.0, 65.0, 65.0, 65.0, 65.0)


def is_rate_limit(exc: Exception) -> bool:
    text = f"{type(exc).__name__} {exc}".lower()
    return any(marker in text for marker in ("429", "resource_exhausted", "resourceexhausted", "rate limit", "quota"))


def _upsert_with_retry(store: KnowledgeVectorStore, batch: list) -> None:
    for wait in (*RATE_LIMIT_BACKOFF, None):
        try:
            store.upsert(batch)
            return
        except Exception as exc:
            if wait is None or not is_rate_limit(exc):
                raise
            logger.warning("Embedding API rate limit; retrying %d chunks in %.0fs", len(batch), wait)
            time.sleep(wait)


#: One embedding input per group is capped well under Gemini's input limit (2,048 tokens).
GROUP_TEXT_CHARS = 6000


def _group_text(chunks: list) -> str:
    """What a medicine record's single vector represents: its name and all its sections."""
    head = chunks[0].metadata.get("medicine_name", "")
    body = "\n".join(f"{c.metadata.get('section', '')}: {c.page_content}" for c in chunks)
    return f"{head}\n{body}"[:GROUP_TEXT_CHARS]


def _embed_with_retry(store: KnowledgeVectorStore, texts: list[str]) -> list[list[float]]:
    for wait in (*RATE_LIMIT_BACKOFF, None):
        try:
            return store.embed_texts(texts)
        except Exception as exc:
            if wait is None or not is_rate_limit(exc):
                raise
            logger.warning("Embedding API rate limit; retrying %d texts in %.0fs", len(texts), wait)
            time.sleep(wait)
    raise AssertionError("unreachable")


def ingest_knowledge_base(
    store: KnowledgeVectorStore,
    entries: list[dict],
    embedding_model: str,
    topics: list | None = None,
    max_embedding_calls: int | None = None,
    group_embeddings: bool = True,
    pause_seconds: float = 0.0,
) -> IngestionReport:
    """Idempotent sync of the knowledge base into the vector store:
    new chunk -> embedded and inserted; changed chunk (text or embedding model) -> re-embedded and
    updated; unchanged chunk -> left alone with no embedding call; chunk no longer in the sources ->
    deleted. Safe to run on every process start: when nothing changed it makes zero Gemini calls.

    Chunks carrying an `embed_group` (one medicine record of a formulary or label, or one reference
    topic) share ONE vector computed from the whole record, so a 600-monograph book costs ~600
    embedding requests instead of ~4,000 (Gemini's free tier allows 1,000 a day). Retrieval is
    always filtered to the identified medicine first; within it, the section is ranked by BM25 and
    the question's intent (app/rag/hybrid.py). `max_embedding_calls` leaves quota for live
    questions; whatever is left over is reported as pending and embedded by the next sync.

    `pause_seconds` sleeps between batches so a large first sync stays under the embedding API's
    per-minute token limit (free tier: ~30k tokens/min) instead of hitting a 429 every few seconds. Nothing is slept when there is nothing more to embed."""
    chunks = split_documents(entries_to_documents(entries) + list(topics or []), embedding_model)
    desired = {c.id: c for c in chunks}
    index = store.stored_index()
    stored = {cid: h for cid, (h, _src) in index.items()}

    to_write = [c for c in chunks if stored.get(c.id) != c.metadata["content_hash"]]
    # Only chunks of sources THIS process loaded (or whose licence no longer permits storage) are
    # removed. A source this process doesn't have (e.g. a gitignored reference file present only on
    # another machine sharing the database) is left alone instead of being wiped.
    loaded = {c.metadata.get("source") for c in chunks} | {"knowledge_base.json"}
    revoked = revoked_sources()
    stale = [cid for cid, (_h, src) in index.items() if cid not in desired and (src in loaded or src in revoked or not src)]

    if not group_embeddings:
        for c in chunks:
            c.metadata.pop("embed_group", None)
    groups: dict[str, list] = {}
    for c in chunks:
        if c.metadata.get("embed_group"):
            groups.setdefault(c.metadata["embed_group"], []).append(c)
    grouped = [g for g in dict.fromkeys(c.metadata["embed_group"] for c in to_write if c.metadata.get("embed_group"))]
    singles = [c for c in to_write if not c.metadata.get("embed_group")]

    budget = max_embedding_calls
    calls = 0
    written: list = []
    # Grouped records first, in batches; each batch is persisted on its own, so a rate limit part-way
    # keeps what was written and the next sync continues from there.
    for start in range(0, len(grouped), UPSERT_BATCH_SIZE):
        batch = grouped[start : start + UPSERT_BATCH_SIZE]
        if budget is not None:
            batch = batch[: max(0, budget - calls)]
        if not batch:
            break
        if start > 0 and pause_seconds > 0:
            time.sleep(pause_seconds)
        vectors = _embed_with_retry(store, [_group_text(groups[g]) for g in batch])
        calls += len(batch)
        batch_chunks, batch_vectors = [], []
        for g, vector in zip(batch, vectors):
            for c in groups[g]:
                if stored.get(c.id) != c.metadata["content_hash"]:
                    batch_chunks.append(c)
                    batch_vectors.append(vector)
        store.upsert_with_vectors(batch_chunks, batch_vectors)
        written += batch_chunks
    for start in range(0, len(singles), UPSERT_BATCH_SIZE):
        batch = singles[start : start + UPSERT_BATCH_SIZE]
        if budget is not None:
            batch = batch[: max(0, budget - calls)]
        if not batch:
            break
        if start > 0 and pause_seconds > 0:
            time.sleep(pause_seconds)
        _upsert_with_retry(store, batch)
        calls += len(batch)
        written += batch
    store.delete(stale)

    written_ids = {c.id for c in written}
    report = IngestionReport(
        added=sum(1 for c in written if c.id not in stored),
        updated=sum(1 for c in written if c.id in stored),
        unchanged=len(chunks) - len(to_write),
        removed=len(stale),
        embedding_calls=calls,
        pending=sum(1 for c in to_write if c.id not in written_ids),
    )
    logger.info(
        "Knowledge base ingestion: %d added, %d updated, %d unchanged, %d removed, %d embedding calls, %d pending",
        report.added, report.updated, report.unchanged, report.removed, report.embedding_calls, report.pending,
    )
    return report


__all__ = ["DATA_PATH", "IngestionReport", "build_name_lookup", "ingest_knowledge_base", "load_medicine_entries", "load_reference_topics", "medicine_id"]
