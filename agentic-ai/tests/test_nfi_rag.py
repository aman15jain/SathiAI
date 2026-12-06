"""NFI ingestion and retrieval: monograph parsing, appendix tables, grouped embeddings, the shared
database's deletion policy, collection namespacing and reference-topic answers.

All page texts, medicine names and figures here are INVENTED fixtures laid out like the NFI; no text
from the book is used in tests."""
import asyncio

from langchain_core.vectorstores import InMemoryVectorStore

from app.agents.medicine_agent import MedicineAgent
from app.ingestion.nfi import PageText, TableRow, Word, clean_title, parse_monographs, parse_table, valid_drug_name
from app.llm.provider import MockLlmProvider
from app.rag.chunking import entries_to_documents, split_documents, topics_to_documents
from app.rag.ingest import ingest_knowledge_base
from app.rag.retriever import MedicineKnowledgeRetriever
from app.rag.topics import focus, route_topics
from app.rag.vector_store import KnowledgeVectorStore, id_prefix_for
from tests.fakes import KeywordFakeEmbeddings

CHAPTER_PAGE = """
26. Hormones, Contraceptives and Related Drugs
26.3 Management of Diabetes Mellitus
Fixtformin*
Schedule H
Indications; Type 2 diabetes mellitus.
Dosage form; Tablets-500 mg.
Dose; Oral: Adult - 500 mg twice daily.
Contraindications; Severe renal impairment.
Precautions; Elderly; measure kidney function.
Adverse effects; Nausea, dizziness, metallic taste.
Galantafix  Schedule H
Indications; Mild dementia;
dementia syndrome
Dosage form; Tablets 4 mg.
Dose; Oral 4 mg twice daily.
Contraindications; Similar to Fixtformin
Adverse effects — Headache; nausea.
Exampcef
Schedule:
Indications2; Urinary tract infection.
Dosage form(s); Capsules 250 mg.
"""
CONTINUED = """
Precautions; Allergy to penicillins.
26.4 Thyroid Drugs
Adverse effects; Rash; diarrhoea.
26.5 Corticosteroids
The thyroid gland produces hormones. Treatment is life long.
"""


def _pages():
    return [PageText(529, CHAPTER_PAGE, ""), PageText(530, CONTINUED, "")]


def test_monographs_keep_fields_pages_chapter_schedule_and_never_merge_two_medicines() -> None:
    r = parse_monographs(_pages())
    by = {m.title: m for m in r.monographs}
    assert list(by) == ["Fixtformin", "Galantafix", "Exampcef"]
    f = by["Fixtformin"]
    assert f.chapter == "Chapter 26: Hormones, Contraceptives and Related Drugs" and f.subchapter == "26.3 Management of Diabetes Mellitus"
    assert f.schedule == "H" and f.fields["uses"] == "Type 2 diabetes mellitus."
    assert f.pages["side_effects"] == (529, 529)
    g = by["Galantafix"]
    assert g.schedule == "H"  # "Title  Schedule H" on one line
    assert g.fields["uses"] == "Mild dementia; dementia syndrome"  # a continuation line is not a new title
    assert g.fields["side_effects"] == "Headache; nausea."  # "—" separator
    e = by["Exampcef"]
    assert e.fields["uses"] == "Urinary tract infection."  # "Indications2;" footnote label
    # interrupted by a sub-chapter heading in reading order: continues on the next page
    assert e.fields["precautions"] == "Allergy to penicillins." and e.pages["side_effects"] == (530, 530)
    assert "The thyroid gland produces hormones." in " ".join(r.prose[530])
    assert r.chapter_starts == {26: 529}
    assert r.anomalies == []


def test_titles_are_cleaned_and_fragments_are_not_medicines() -> None:
    assert clean_title("Codeine* (Refer Page No. ---)") == ("Codeine", None)
    assert clean_title("Galantamine  Schedule H, X") == ("Galantamine", "H,X")
    assert valid_drug_name("Amoxicillin + Clavulanic acid")
    for bad in ("Ritonavir See", "Hydrochlorothiazide Use alternative drug; may inhibit", "Fluconazole 5-Fluorouracil", "Acid"):
        assert not valid_drug_name(bad), bad


def _w(text: str, x: float, top: float) -> list[Word]:
    out, cursor = [], x
    for part in text.split(" "):
        out.append(Word(part, cursor, cursor + 5 * len(part), top))
        cursor += 5 * len(part) + 3
    return out


def test_table_rows_assign_centred_names_by_cell_continuation() -> None:
    """Columns at x=190 (drug), 250 (status), 340 (comments). 'Methafix' is vertically centred: its
    first status/comment lines are printed ABOVE its name; they start capitalised and the name line
    continues them in lowercase, so they belong to Methafix, not to the row before."""
    s, c = 250, 400  # status / comments columns
    lines = [
        _w("Fixtformin", 190, 10) + _w("Avoid", s, 10) + _w("Withdraw if tissue", c, 10),
        _w("hypoxia likely", c, 20),
        _w("Avoid or reduce the", s, 30) + _w("May precipitate", c, 30),
        _w("Methafix", 190, 40) + _w("dose", s, 40) + _w("coma", c, 40),
        _w("Alufix", 190, 50) + _w("Use with caution", s, 50) + _w("Can cause constipation;", c, 50),
        _w("Antacids containing sodium", c, 60),
        _w("Amidofix", 190, 70) + _w("Use with caution", s, 70),
        _w("Zincofix", 190, 80) + _w("Reduce dose", s, 80) + _w("Monitor levels", c, 80),
    ]
    words = {855: [w for line in lines for w in line]}
    rows = {r.name: r.text for r in parse_table("10a", words)}
    assert rows["Fixtformin"] == "Avoid - Withdraw if tissue hypoxia likely"
    assert rows["Methafix"] == "Avoid or reduce the dose - May precipitate coma"
    assert rows["Alufix"] == "Use with caution - Can cause constipation; Antacids containing sodium"
    assert rows["Amidofix"] == "Use with caution"


def test_interaction_table_blocks_by_uppercase_heading() -> None:
    lines = [
        _w("FIXTFORMIN", 190, 10),
        _w("Atenofix", 190, 20) + _w("Masking of hypoglycaemia", 315, 20),
        _w("Steroidix", 190, 30) + _w("Antagonism of effect", 315, 30),
        _w("WARFIX", 190, 40),
        _w("Aspirix", 190, 50) + _w("Increased bleeding", 315, 50),
        _w("Heparix", 190, 60) + _w("Enhanced effect", 315, 60),
        _w("Rifafix", 190, 70) + _w("Reduced effect", 315, 70),
    ]
    rows = parse_table("9c", {765: [w for line in lines for w in line]})
    assert [(r.primary, r.name, r.text) for r in rows] == [
        ("FIXTFORMIN", "Atenofix", "Masking of hypoglycaemia"),
        ("FIXTFORMIN", "Steroidix", "Antagonism of effect"),
        ("WARFIX", "Aspirix", "Increased bleeding"),
        ("WARFIX", "Heparix", "Enhanced effect"),
        ("WARFIX", "Rifafix", "Reduced effect"),
    ]
    assert isinstance(rows[0], TableRow)


# --- RAG side ---------------------------------------------------------------------------------

NFI = {"source_id": "nfi-6th-edition", "source_name": "National Formulary of India", "edition": "6th Edition, 2019-20", "verification_status": "unverified", "license_status": "educational_use"}
ENTRIES = [
    {"name": "Fixtformin", "generic_name": "Fixtformin", "uses": "Type 2 diabetes mellitus.", "side_effects": "Nausea, dizziness, metallic taste.",
     "precautions": "Elderly; measure kidney function.", "pages": {"uses": "529", "side_effects": "529", "precautions": "529"},
     "chapter": "Chapter 26: Hormones", "record_id": "p529", "source": NFI},
    # the same medicine printed again in another chapter with one identical field (duplicate removal)
    {"name": "Fixtformin", "generic_name": "Fixtformin", "uses": "Type 2 diabetes mellitus.", "interactions": "With Atenofix: masking of hypoglycaemia (PDF page 816)",
     "pages": {"uses": "301", "interactions": "816"}, "section_chapters": {"interactions": "Appendix 9c: Drug-Drug Interactions"},
     "chapter": "Chapter 14: Cardiovascular", "record_id": "p301", "source": NFI},
]
TOPICS = [
    {"topic_id": "nfi-appendix-17", "title": "Appendix 17: Principles of Dose Calculation", "kind": "appendix", "page": 978,
     "text": "Elderly patients often have reduced renal function. Start with low doses in the elderly. Children need weight based doses."},
    {"topic_id": "nfi-appendix-10d", "title": "Appendix 10d: Renal Impairment", "kind": "appendix", "page": 870,
     "text": "In renal impairment the dose of many drugs must be reduced. A loading dose may be needed."},
]


def test_chunks_are_deduplicated_and_records_kept_apart() -> None:
    chunks = split_documents(entries_to_documents(ENTRIES), "m")
    ids = [c.id for c in chunks]
    assert "nfi-6th-edition:fixtformin:p529:uses:0" in ids
    assert not any(i.startswith("nfi-6th-edition:fixtformin:p301:uses") for i in ids)  # identical text indexed once
    inter = next(c for c in chunks if c.metadata["section"] == "interactions")
    assert inter.metadata["chapter"] == "Appendix 9c: Drug-Drug Interactions" and inter.metadata["page"] == "816"
    assert len({c.metadata["embed_group"] for c in chunks}) == 2


def test_grouped_embedding_one_call_per_record_with_budget_and_resume() -> None:
    emb = KeywordFakeEmbeddings()
    store = KnowledgeVectorStore(InMemoryVectorStore(emb))
    topics = topics_to_documents(TOPICS, NFI)
    first = ingest_knowledge_base(store, ENTRIES, "m", topics, max_embedding_calls=2)
    assert first.embedding_calls == 2 and first.pending > 0
    second = ingest_knowledge_base(store, ENTRIES, "m", topics)
    assert second.embedding_calls == 2 and second.pending == 0  # the remaining two groups
    assert len(emb.document_calls) == 4  # 2 records + 2 topics, not one call per chunk
    third = ingest_knowledge_base(store, ENTRIES, "m", topics)
    assert (third.embedding_calls, third.added, third.removed) == (0, 0, 0)


def test_pause_between_batches_only_when_more_remain(monkeypatch) -> None:
    import app.rag.ingest as ingest_module

    sleeps: list[float] = []
    monkeypatch.setattr(ingest_module.time, "sleep", lambda s: sleeps.append(s))
    monkeypatch.setattr(ingest_module, "UPSERT_BATCH_SIZE", 1)
    store = KnowledgeVectorStore(InMemoryVectorStore(KeywordFakeEmbeddings()))
    topics = topics_to_documents(TOPICS, NFI)
    report = ingest_knowledge_base(store, ENTRIES, "m", topics, pause_seconds=15.0)
    assert report.pending == 0
    # 4 records in batches of 1 -> a pause before every batch except the first; none when unchanged.
    assert sleeps == [15.0] * (report.embedding_calls - 1)
    sleeps.clear()
    ingest_knowledge_base(store, ENTRIES, "m", topics, pause_seconds=15.0)
    assert sleeps == []


def test_rate_limit_is_retried_across_several_waits(monkeypatch) -> None:
    import app.rag.ingest as ingest_module

    waits: list[float] = []
    monkeypatch.setattr(ingest_module.time, "sleep", lambda s: waits.append(s))
    inner = KnowledgeVectorStore(InMemoryVectorStore(KeywordFakeEmbeddings()))
    real_embed = inner.embed_texts
    failures = {"left": 3}

    def flaky(texts):
        if failures["left"] > 0:
            failures["left"] -= 1
            raise RuntimeError("429 Too Many Requests")
        return real_embed(texts)

    inner.embed_texts = flaky  # type: ignore[method-assign]
    report = ingest_knowledge_base(inner, ENTRIES, "m", topics_to_documents(TOPICS, NFI))
    assert report.pending == 0
    assert waits == [20.0, 65.0, 65.0]  # three 429s survived, then it carried on


def test_a_rate_limit_part_way_keeps_earlier_batches(monkeypatch) -> None:
    """The old failure mode: one 429 mid-sync discarded the whole call, so nothing was ever saved.
    Now each small batch is saved as soon as it is embedded."""
    import app.rag.ingest as ingest_module

    monkeypatch.setattr(ingest_module.time, "sleep", lambda s: None)
    monkeypatch.setattr(ingest_module, "UPSERT_BATCH_SIZE", 1)
    monkeypatch.setattr(ingest_module, "RATE_LIMIT_BACKOFF", ())  # no retries: the first 429 aborts
    store = KnowledgeVectorStore(InMemoryVectorStore(KeywordFakeEmbeddings()))
    real_embed = store.embed_texts
    state = {"calls": 0}

    def fails_on_third(texts):
        state["calls"] += 1
        if state["calls"] == 3:
            raise RuntimeError("429 RESOURCE_EXHAUSTED")
        return real_embed(texts)

    store.embed_texts = fails_on_third  # type: ignore[method-assign]
    topics = topics_to_documents(TOPICS, NFI)
    try:
        ingest_knowledge_base(store, ENTRIES, "m", topics)
    except RuntimeError:
        pass
    saved_after_failure = len(store.stored_hashes())
    assert saved_after_failure > 0  # the two finished batches were kept
    store.embed_texts = real_embed  # type: ignore[method-assign]
    report = ingest_knowledge_base(store, ENTRIES, "m", topics)
    assert report.pending == 0 and report.embedding_calls < 4  # resumed, did not start over


def test_sync_never_deletes_another_environments_sources() -> None:
    """A process without a (gitignored) reference file must not wipe that source's vectors from a
    shared database; chunks of sources it loaded are still cleaned up."""
    emb = KeywordFakeEmbeddings()
    backend = InMemoryVectorStore(emb)
    store = KnowledgeVectorStore(backend)
    ingest_knowledge_base(store, ENTRIES, "m", topics_to_documents(TOPICS, NFI))
    nfi_ids = set(store.stored_hashes())
    curated = [{"name": "Plainol", "uses": "Plainol eases pain."}]
    report = ingest_knowledge_base(store, curated, "m")  # another machine: no NFI file
    assert report.removed == 0 and nfi_ids <= set(store.stored_hashes())
    report = ingest_knowledge_base(store, curated + ENTRIES[:1], "m")  # NFI loaded again, but smaller
    assert report.removed > 0  # its own stale chunks (record p301, topics) are removed


def test_non_legacy_collections_namespace_row_ids_but_callers_see_plain_ids() -> None:
    assert id_prefix_for("medicine_knowledge") == "" and id_prefix_for("medicine_knowledge_v2") == "medicine_knowledge_v2:"
    backend = InMemoryVectorStore(KeywordFakeEmbeddings())
    store = KnowledgeVectorStore(backend, "v2:")
    ingest_knowledge_base(store, ENTRIES[:1], "m")
    assert all(k.startswith("v2:") for k in backend.store)
    assert all(not k.startswith("v2:") for k in store.stored_hashes())
    hits = store.search_with_scores("nausea", ["fixtformin"], 3)
    assert hits and all(not d.id.startswith("v2:") for d, _ in hits)


def _agent():
    emb = KeywordFakeEmbeddings()
    topics = topics_to_documents(TOPICS, NFI)

    def factory():
        s = KnowledgeVectorStore(InMemoryVectorStore(emb))
        ingest_knowledge_base(s, ENTRIES, "m", topics)
        return s

    retriever = MedicineKnowledgeRetriever({}, factory, None, entries=ENTRIES, topics=topics)

    class _Tool:
        async def run(self, elder_id):
            return {"medicines": [], "adherence": {}}

    return MedicineAgent(_Tool(), MockLlmProvider(), retriever)


def test_reference_question_without_a_medicine_is_answered_from_the_routed_pages_with_page_citations() -> None:
    res = asyncio.run(_agent().answer("e1", "What precautions are documented for elderly patients?", "en"))
    assert "Start with low doses in the elderly." in res.response
    assert "Children need weight based doses" not in res.response  # only the relevant sentences
    assert "Source: National Formulary of India, 6th Edition, 2019-20 — PDF page 978 (Appendix 17: Principles of Dose Calculation)" in res.response
    assert res.citations[0].page == "978" and res.citations[0].chapter.startswith("Appendix 17")
    assert res.action is None


def test_medicine_answer_states_page_and_chapter_and_dosage_stays_withheld() -> None:
    agent = _agent()
    res = asyncio.run(agent.answer("e1", "What are the side effects of Fixtformin?", "en"))
    assert "Nausea, dizziness, metallic taste." in res.response
    assert "Source for Fixtformin: National Formulary of India, 6th Edition, 2019-20 — PDF page 529, Chapter 26: Hormones" in res.response
    dose = asyncio.run(agent.answer("e1", "What is the dose of Fixtformin?", "en"))
    assert "I don't have verified dosage information for Fixtformin" in dose.response


def test_topic_routing_and_focus() -> None:
    available = {"nfi-appendix-17": "a", "nfi-appendix-10d": "b", "nfi-appendix-18": "c"}
    assert route_topics("What does the reference say about renal impairment?", available) == ["nfi-appendix-10d", "nfi-appendix-17"]
    assert route_topics("How should medicines be stored?", available) == ["nfi-appendix-18"]
    assert route_topics("What is metformin?", available) == []
    doc = topics_to_documents(TOPICS[:1], NFI)[0]
    assert focus(doc, "dose for elderly").page_content.startswith("Elderly patients")
