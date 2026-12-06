"""`python -m app.rag [--max-embeddings N]` — sync the knowledge base (curated summaries, openFDA
labels, verified datasets and licence-gated reference extractions such as the NFI) into Supabase
pgvector.

Idempotent: unchanged chunks are not re-embedded, so it is safe to run as often as you like. With
--max-embeddings the run stops after N Gemini embedding requests and reports what is still pending
(the next run continues), so a free-tier daily quota is never used up by ingestion alone."""
import argparse

from app.config import get_settings
from app.embeddings.provider import get_embeddings
from app.rag.ingest import ingest_knowledge_base, load_medicine_entries, load_reference_topics
from app.rag.vector_store import KnowledgeVectorStore, create_pgvector_store, id_prefix_for


def main(argv: list[str] | None = None) -> None:
    parser = argparse.ArgumentParser(prog="python -m app.rag")
    parser.add_argument("--max-embeddings", type=int, default=None, help="stop after this many embedding requests")
    args = parser.parse_args(argv)
    settings = get_settings()
    store = KnowledgeVectorStore(create_pgvector_store(settings, get_embeddings(settings)), id_prefix_for(settings.effective_collection))
    report = ingest_knowledge_base(store, load_medicine_entries(), settings.embedding_model_id, load_reference_topics(), args.max_embeddings, settings.embedding_provider != "local", settings.rag_embed_pause_seconds)
    print(
        f"added={report.added} updated={report.updated} unchanged={report.unchanged} removed={report.removed} "
        f"embedding_requests={report.embedding_calls} pending={report.pending}"
    )


if __name__ == "__main__":
    main()
