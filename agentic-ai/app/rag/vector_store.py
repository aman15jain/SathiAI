from urllib.parse import parse_qsl, urlencode, urlsplit, urlunsplit

from langchain_core.documents import Document
from langchain_core.embeddings import Embeddings
from langchain_core.retrievers import BaseRetriever
from langchain_core.vectorstores import InMemoryVectorStore, VectorStore
from langchain_postgres import PGVector
from sqlalchemy import select

from app.config import Settings


#: The collection the first releases used; its row ids are the plain chunk ids.
LEGACY_COLLECTION = "medicine_knowledge"


def id_prefix_for(collection: str) -> str:
    return "" if collection == LEGACY_COLLECTION else f"{collection}:"


class VectorStoreConfigError(ValueError):
    """The vector database connection isn't configured."""


def _to_psycopg_url(url: str) -> str:
    """SQLAlchemy needs the `postgresql+psycopg` driver prefix, and the `pgbouncer=true` flag is a
    Prisma-only URL option that psycopg would reject. Everything else (host, credentials) is the
    same Supabase connection the Node backend uses."""
    parts = urlsplit(url)
    scheme = "postgresql+psycopg" if parts.scheme in ("postgresql", "postgres") else parts.scheme
    query = urlencode([(k, v) for k, v in parse_qsl(parts.query) if k != "pgbouncer"])
    return urlunsplit((scheme, parts.netloc, parts.path, query, parts.fragment))


def create_pgvector_store(settings: Settings, embeddings: Embeddings) -> VectorStore:
    """Supabase PostgreSQL + pgvector via LangChain. Vectors live in LangChain's own
    `langchain_pg_collection` / `langchain_pg_embedding` tables, never in Prisma-managed
    application tables. Similarity (cosine distance) is computed by pgvector inside the database."""
    if not settings.vector_db_url:
        raise VectorStoreConfigError("VECTOR_DB_URL must point at the Supabase Postgres database")
    return PGVector(
        embeddings=embeddings,
        connection=_to_psycopg_url(settings.vector_db_url),
        collection_name=settings.effective_collection,
        use_jsonb=True,
    )


class KnowledgeVectorStore:
    """The narrow surface the ingestion and retrieval code uses, so no database or backend-specific
    detail leaks out of this module. Wraps any LangChain `VectorStore`: `PGVector` in production,
    LangChain's `InMemoryVectorStore` in unit tests."""

    def __init__(self, store: VectorStore, id_prefix: str = ""):
        self._store = store
        #: LangChain's pgvector table keys rows by id across ALL collections, so a collection other than
        #: the original one namespaces its row ids. Callers always see the plain chunk ids.
        self._prefix = id_prefix

    def _out(self, chunk_id: str) -> str:
        return chunk_id[len(self._prefix):] if self._prefix and chunk_id.startswith(self._prefix) else chunk_id

    def _strip(self, doc: Document) -> Document:
        if doc.id:
            doc.id = self._out(doc.id)
        return doc

    def stored_hashes(self) -> dict[str, str]:
        """chunk id -> content hash for everything currently persisted in this collection."""
        return {cid: h for cid, (h, _src) in self.stored_index().items()}

    def stored_index(self) -> dict[str, tuple[str, str]]:
        """chunk id -> (content hash, source id) for everything persisted in this collection."""
        ids = self._list_ids()
        if not ids:
            return {}
        out = {}
        for d in self._store.get_by_ids(ids):
            if d.id:
                meta = d.metadata or {}
                out[self._out(d.id)] = (meta.get("content_hash", ""), meta.get("source", ""))
        return out

    def upsert(self, chunks: list[Document]) -> None:
        """Embeds (via the store's embedding model) and writes; an existing id is overwritten."""
        if chunks:
            self._store.add_documents(chunks, ids=[self._prefix + c.id for c in chunks])

    def embed_texts(self, texts: list[str]) -> list[list[float]]:
        """Document embeddings with the store's own model (Gemini in production)."""
        embeddings = getattr(self._store, "embeddings", None) or getattr(self._store, "embedding", None)
        return embeddings.embed_documents(texts)  # type: ignore[union-attr]

    def upsert_with_vectors(self, chunks: list[Document], vectors: list[list[float]]) -> None:
        """Writes chunks with precomputed vectors (no embedding call); an existing id is overwritten."""
        if not chunks:
            return
        if isinstance(self._store, InMemoryVectorStore):
            for chunk, vector in zip(chunks, vectors):
                rid = self._prefix + chunk.id
                self._store.store[rid] = {"id": rid, "vector": vector, "text": chunk.page_content, "metadata": chunk.metadata}
            return
        self._store.add_embeddings(  # type: ignore[attr-defined]
            texts=[c.page_content for c in chunks],
            embeddings=vectors,
            metadatas=[c.metadata for c in chunks],
            ids=[self._prefix + c.id for c in chunks],
        )

    def delete(self, ids: list[str]) -> None:
        if ids:
            self._store.delete(ids=[self._prefix + i for i in ids])

    def as_retriever(self, medicine_id: str | None, k: int) -> BaseRetriever:
        search_kwargs: dict = {"k": k}
        if medicine_id is not None:
            if isinstance(self._store, InMemoryVectorStore):
                search_kwargs["filter"] = lambda doc: doc.metadata.get("medicine_id") == medicine_id
            else:
                search_kwargs["filter"] = {"medicine_id": {"$eq": medicine_id}}
        return self._store.as_retriever(search_type="similarity", search_kwargs=search_kwargs)

    def search_with_scores(self, query: str, medicine_ids: list[str], k: int) -> list[tuple[Document, float]]:
        """Top-k chunks of the given medicines with their cosine *similarity* (higher = closer).
        LangChain's in-memory store already returns similarity; PGVector returns cosine distance,
        converted here as 1 - distance so both backends mean the same thing."""
        if isinstance(self._store, InMemoryVectorStore):
            wanted = set(medicine_ids)
            hits = self._store.similarity_search_with_score(query, k=k, filter=lambda doc: doc.metadata.get("medicine_id") in wanted)
            return [(self._strip(doc), score) for doc, score in hits]
        hits = self._store.similarity_search_with_score(query, k=k, filter={"medicine_id": {"$in": list(medicine_ids)}})
        return [(self._strip(doc), 1.0 - distance) for doc, distance in hits]

    def _list_ids(self) -> list[str]:
        if isinstance(self._store, InMemoryVectorStore):
            return list(self._store.store)
        embedding_store = self._store.EmbeddingStore  # type: ignore[attr-defined]
        with self._store._make_sync_session() as session:  # type: ignore[attr-defined]
            collection = self._store.get_collection(session)  # type: ignore[attr-defined]
            stmt = select(embedding_store.id).where(embedding_store.collection_id == collection.uuid)
            return list(session.execute(stmt).scalars().all())
