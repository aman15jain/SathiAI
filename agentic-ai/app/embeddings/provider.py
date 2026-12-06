from langchain_core.embeddings import Embeddings
from langchain_google_genai import GoogleGenerativeAIEmbeddings

from app.config import Settings


class EmbeddingConfigError(ValueError):
    """The configured embedding provider can't be built (unknown provider or missing key)."""


class LocalEmbeddings(Embeddings):
    """Free, offline embeddings (fastembed / ONNX, no API quota). Vectors live in their own
    collection (Settings.effective_collection), never mixed with Gemini vectors."""

    def __init__(self, model: str):
        from fastembed import TextEmbedding

        self._model = TextEmbedding(model_name=model)

    def embed_documents(self, texts: list[str]) -> list[list[float]]:
        return [v.tolist() for v in self._model.embed(texts, batch_size=64)]

    def embed_query(self, text: str) -> list[float]:
        return next(iter(self._model.query_embed(text))).tolist()


def get_embeddings(settings: Settings) -> Embeddings:
    """The one embedding model for the whole RAG pipeline: LangChain's Gemini integration, used for
    both document vectors (`embed_documents`, at ingestion) and query vectors (`embed_query`, at
    retrieval) so they always live in the same vector space.

    There is deliberately no local/lexical fallback: lexical and semantic vectors (or vectors from
    two different models) must never share one index, so a misconfiguration fails loudly."""
    if settings.embedding_provider == "local":
        return LocalEmbeddings(settings.local_embedding_model)
    if settings.embedding_provider != "gemini":
        raise EmbeddingConfigError(
            f"EMBEDDING_PROVIDER must be 'gemini' (got '{settings.embedding_provider}'); no other embedding provider is supported"
        )
    if not settings.embedding_api_key:
        raise EmbeddingConfigError("EMBEDDING_PROVIDER=gemini requires EMBEDDING_API_KEY to be set")
    return GoogleGenerativeAIEmbeddings(model=settings.embedding_model, google_api_key=settings.embedding_api_key)
