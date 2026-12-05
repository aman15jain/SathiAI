"""Gated ingestion of authorised medical sources (PDF formularies and structured datasets) into the
medicine knowledge base.

    inspect  -> structure only (pages, monographs, field coverage). Stores nothing. Always allowed.
    extract  -> licence gate -> parsed entries written to data/processed/ (staging, gitignored),
                every entry marked "unverified_extraction".
    promote  -> licence gate + a clinician's review file -> data/medicines/verified/<source>.json,
                the only place the RAG loads verified data from.

Nothing is embedded or served to users until it has passed BOTH the licence gate and clinical review.
"""
