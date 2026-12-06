from functools import lru_cache

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    app_env: str = "development"
    log_level: str = "INFO"
    host: str = "0.0.0.0"
    port: int = 8000
    internal_api_key: str = ""

    llm_provider: str = "mock"
    llm_api_key: str = ""
    llm_model: str = "gemini-flash-lite-latest"

    #: Sarvam AI (docs.sarvam.ai): speech recognition, spoken replies and chat. Empty key = off; the
    #: app then uses the phone's own speech engines and Gemini alone.
    sarvam_api_key: str = ""
    sarvam_base_url: str = "https://api.sarvam.ai"
    sarvam_stt_model: str = "saaras:v4"
    sarvam_tts_model: str = "bulbul:v4-flash"
    sarvam_chat_model: str = "sarvam-105b-conversations"
    #: Empty = the model's default voice.
    sarvam_tts_speaker: str = ""
    #: Speaking speed; 1.0 is normal.
    sarvam_tts_pace: float = 1.15
    #: Who words answers first: auto (Sarvam when its key is set), sarvam or gemini.
    chat_provider: str = "auto"
    #: Try the other provider when the first one fails.
    chat_fallback_enabled: bool = True
    #: Time allowed for one Sarvam chat answer, including its retry.
    chat_timeout_seconds: float = 8.0

    embedding_provider: str = "mock"
    embedding_api_key: str = ""
    embedding_model: str = "gemini-embedding-001"
    #: Supabase Postgres (same project/database the Node backend uses) for the RAG vector tables.
    vector_db_url: str = ""
    #: v2 (Phase 17): its own collection, so an instance still running older code against the same
    #: database (whose startup sync deletes chunks it doesn't know) can't wipe these vectors.
    rag_collection_name: str = "medicine_knowledge_v2"
    #: EMBEDDING_PROVIDER=local: free on-device model, stored in "<collection>_local".
    local_embedding_model: str = "BAAI/bge-small-en-v1.5"

    @property
    def effective_collection(self) -> str:
        return f"{self.rag_collection_name}_local" if self.embedding_provider == "local" else self.rag_collection_name

    @property
    def embedding_model_id(self) -> str:
        return self.local_embedding_model if self.embedding_provider == "local" else self.embedding_model
    #: Connect to the vector database and sync the knowledge base in the background at startup,
    #: so the first medicine question does not pay for it. Never blocks or fails startup.
    warm_up_on_startup: bool = True
    warm_up_timeout_seconds: float = 90.0
    #: Cap on Gemini embedding requests per startup sync (None = no cap). On the free tier (1,000
    #: requests/day) a cap keeps quota for live questions; the rest is embedded by the next sync.
    rag_sync_max_embedding_calls: int | None = None
    #: Seconds to wait between embedding batches of 10 during a sync. 20s keeps a free-tier key under
    #: its ~30k tokens/minute limit; set 0 on a paid key to sync as fast as possible.
    rag_embed_pause_seconds: float = 20.0

    # Node is the only source of truth for application data; Python holds no DB credentials
    # and reaches it only through these scoped, internal-key-protected endpoints.
    node_api_base_url: str = "http://localhost:4000"
    node_api_timeout_seconds: float = 5.0


@lru_cache
def get_settings() -> Settings:
    return Settings()
