import hashlib

from langchain_core.documents import Document
from langchain_text_splitters import RecursiveCharacterTextSplitter

from app.rag.knowledge import SECTIONS, medicine_id, parse_entry

__all__ = ["SECTIONS", "SOURCE", "TOPIC_SECTION", "entries_to_documents", "medicine_id", "split_documents", "topics_to_documents"]

#: Section name of page-level reference text (appendices, general advice, chapter introductions).
TOPIC_SECTION = "reference"

#: Legacy `source` metadata value for entries written without a `source` block.
SOURCE = "knowledge_base.json"

#: The curated sections are a few hundred characters, so in practice the splitter leaves them whole;
#: it only splits if a future entry grows past this size, and every split keeps the section metadata.
_CHUNK_SIZE = 800
_CHUNK_OVERLAP = 100


def entries_to_documents(entries: list[dict]) -> list[Document]:
    """One Document per section rather than per medicine, so retrieval can distinguish "what is it
    for" from "what are the side effects" instead of always returning the whole entry.

    Entries with a `source` block (e.g. a verified formulary dataset) also carry source, edition,
    page and verification metadata; legacy entries keep their original metadata unchanged."""
    documents = []
    for raw in entries:
        entry = parse_entry(raw)
        for section in SECTIONS:
            text = entry.sections.get(section)
            if not text:
                continue
            metadata: dict = {
                "medicine_id": entry.medicine_id if not entry.legacy else medicine_id(entry.name),
                "medicine_name": entry.name,
                "section": section,
                "source": SOURCE if entry.legacy else entry.source.source_id,
            }
            if not entry.legacy:
                metadata.update(
                    source_name=entry.source.source_name,
                    edition=entry.source.edition,
                    page=entry.page_for(section),
                    verification_status=entry.source.verification_status,
                    # One embedding per medicine record (all its sections) — see ingest.py.
                    embed_group=f"{entry.source.source_id}:{entry.medicine_id}:{entry.record_id or ''}",
                )
                if entry.record_id:
                    metadata["record_id"] = entry.record_id
                if entry.chapter_for(section):
                    metadata["chapter"] = entry.chapter_for(section)
            documents.append(Document(page_content=text, metadata=metadata))
    return documents


def topics_to_documents(topics: list[dict], source: dict) -> list[Document]:
    """Page-level reference text that isn't about one medicine (e.g. NFI appendices, general advice
    to prescribers). `medicine_id` holds the topic id so retrieval filters work the same way."""
    documents = []
    for t in topics:
        documents.append(
            Document(
                page_content=t["text"],
                metadata={
                    "medicine_id": t["topic_id"],
                    "medicine_name": t["title"],
                    "section": TOPIC_SECTION,
                    "source": source["source_id"],
                    "source_name": source["source_name"],
                    "edition": source.get("edition"),
                    "page": str(t["page"]),
                    "verification_status": source.get("verification_status", "unverified"),
                    "chapter": t["title"],
                    "record_id": f"p{t['page']}",
                    "embed_group": f"{source['source_id']}:{t['topic_id']}",
                    "jurisdiction": source.get("jurisdiction"),
                    "notice": source.get("notice"),
                },
            )
        )
    return documents


def split_documents(documents: list[Document], embedding_model: str) -> list[Document]:
    """Split, then give every chunk a stable id and a content hash.

    The id is deterministic (`medicine:section:index`, prefixed with the source id for non-legacy
    sources so two sources about the same medicine never collide), so re-ingesting upserts instead
    of duplicating. The hash covers the text *and* the embedding model, so a changed chunk or a
    changed model is detected and re-embedded, while an unchanged one is skipped."""
    splitter = RecursiveCharacterTextSplitter(chunk_size=_CHUNK_SIZE, chunk_overlap=_CHUNK_OVERLAP)
    chunks: list[Document] = []
    seen_text: set[tuple[str, str, str]] = set()
    for document in documents:
        # Duplicate removal: the same text for the same medicine and section (e.g. a monograph
        # printed in two chapters) is indexed once.
        key = (document.metadata["medicine_id"], document.metadata["section"], document.page_content)
        if key in seen_text:
            continue
        seen_text.add(key)
        parts = splitter.split_documents([document])
        for index, part in enumerate(parts):
            record = part.metadata.get("record_id")
            base = f"{part.metadata['medicine_id']}:{part.metadata['section']}:{index}"
            if record:  # several records per medicine in one source: keep their chunks apart
                base = f"{part.metadata['medicine_id']}:{record}:{part.metadata['section']}:{index}"
            source = part.metadata.get("source", SOURCE)
            chunk_id = base if source == SOURCE else f"{source}:{base}"
            part.id = chunk_id
            part.metadata = {
                **part.metadata,
                "chunk_index": index,
                "chunk_id": chunk_id,
                "content_hash": hashlib.sha256(f"{embedding_model}\n{part.page_content}".encode()).hexdigest(),
            }
            chunks.append(part)
    return chunks
