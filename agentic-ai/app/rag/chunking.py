import hashlib

from langchain_core.documents import Document
from langchain_text_splitters import RecursiveCharacterTextSplitter

from app.rag.knowledge import SECTIONS, medicine_id, parse_entry

__all__ = ["SECTIONS", "SOURCE", "entries_to_documents", "medicine_id", "split_documents"]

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
                )
            documents.append(Document(page_content=text, metadata=metadata))
    return documents


def split_documents(documents: list[Document], embedding_model: str) -> list[Document]:
    """Split, then give every chunk a stable id and a content hash.

    The id is deterministic (`medicine:section:index`, prefixed with the source id for non-legacy
    sources so two sources about the same medicine never collide), so re-ingesting upserts instead
    of duplicating. The hash covers the text *and* the embedding model, so a changed chunk or a
    changed model is detected and re-embedded, while an unchanged one is skipped."""
    splitter = RecursiveCharacterTextSplitter(chunk_size=_CHUNK_SIZE, chunk_overlap=_CHUNK_OVERLAP)
    chunks: list[Document] = []
    for document in documents:
        parts = splitter.split_documents([document])
        for index, part in enumerate(parts):
            base = f"{part.metadata['medicine_id']}:{part.metadata['section']}:{index}"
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
