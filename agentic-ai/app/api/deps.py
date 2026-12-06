from fastapi import Depends, Header, HTTPException

from app.config import Settings, get_settings
from app.embeddings.provider import get_embeddings
from app.rag.chain import create_chat_model
import logging

from app.rag.ingest import build_name_lookup, ingest_knowledge_base, is_rate_limit, load_medicine_entries, load_reference_topics
from app.rag.retriever import MedicineKnowledgeRetriever
from app.rag.vector_store import KnowledgeVectorStore, create_pgvector_store, id_prefix_for
from app.tools.node_client import NodeApiClient

logger = logging.getLogger(__name__)

_node_client: NodeApiClient | None = None
#: True when the last sync stopped on an embedding quota/rate limit: stored vectors are served and
#: the remaining chunks are embedded by the next sync (restart or `python -m app.rag`).
_sync_incomplete = False
_medicine_knowledge_retriever: MedicineKnowledgeRetriever | None = None


def get_node_client(settings: Settings = Depends(get_settings)) -> NodeApiClient:
    """A single shared client for the process lifetime; httpx.AsyncClient is safe to reuse
    across requests and this avoids opening a new connection pool per call."""
    global _node_client
    if _node_client is None:
        _node_client = NodeApiClient(
            base_url=settings.node_api_base_url,
            internal_api_key=settings.internal_api_key,
            timeout_seconds=settings.node_api_timeout_seconds,
        )
    return _node_client


def get_medicine_knowledge_retriever(settings: Settings = Depends(get_settings)) -> MedicineKnowledgeRetriever:
    """One retriever per process. Constructing it is cheap and touches no network: the Supabase
    connection and the idempotent sync of `data/medicines/knowledge_base.json` happen in the startup
    warm-up (`app/main.py`) or, failing that, on the first general-medicine question. After a
    restart the vectors are already persisted, so that sync re-embeds nothing unless the knowledge
    base changed."""
    global _medicine_knowledge_retriever
    if _medicine_knowledge_retriever is None:
        entries = load_medicine_entries()
        topics = load_reference_topics()

        def store_factory() -> KnowledgeVectorStore:
            global _sync_incomplete
            store = KnowledgeVectorStore(create_pgvector_store(settings, get_embeddings(settings)), id_prefix_for(settings.effective_collection))
            try:
                report = ingest_knowledge_base(store, entries, settings.embedding_model_id, topics, settings.rag_sync_max_embedding_calls, settings.embedding_provider != "local", settings.rag_embed_pause_seconds)
                _sync_incomplete = report.pending > 0
            except Exception as exc:
                # A quota/rate limit while embedding NEW chunks must not take down retrieval over the
                # vectors already stored. Any other failure (connection, auth, schema) still fails.
                if not is_rate_limit(exc) or not store.stored_hashes():
                    raise
                _sync_incomplete = True
                logger.warning("Knowledge-base sync incomplete (embedding rate limit/quota); serving stored vectors")
            return store

        _medicine_knowledge_retriever = MedicineKnowledgeRetriever(
            name_lookup=build_name_lookup(entries),
            store_factory=store_factory,
            chat_model=create_chat_model(settings),
            entries=entries,
            topics=topics,
        )
    return _medicine_knowledge_retriever


def knowledge_base_status() -> str:
    """"ready" / "pending" / "failed", or "not_initialised" before the retriever exists."""
    if _medicine_knowledge_retriever is None:
        return "not_initialised"
    status = _medicine_knowledge_retriever.status
    return "ready_sync_incomplete" if status == "ready" and _sync_incomplete else status


def require_internal_api_key(
    x_internal_api_key: str | None = Header(default=None),
    settings: Settings = Depends(get_settings),
) -> None:
    # An empty key disables the check — local development only, documented in .env.example.
    if not settings.internal_api_key:
        return
    if x_internal_api_key != settings.internal_api_key:
        raise HTTPException(status_code=401, detail="Invalid internal API key")
