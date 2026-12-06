"""Phase 17: context-aware medicine answers — reference evidence combined with the elder's own
authorised records (fetched from Node per question), label-documented interactions between the
elder's medicines, provenance on citations, output validation, and quota-tolerant sync.

All medicine names, label texts and figures below are INVENTED fixtures, not clinical data."""
import asyncio

import pytest
from fastapi.testclient import TestClient
from langchain_core.language_models.fake_chat_models import FakeListChatModel

from app.agents.medicine_agent import MedicineAgent
from app.agents.medicine_information import find_label_interactions
from app.api import deps
from app.api.deps import get_medicine_knowledge_retriever
from app.llm.provider import MockLlmProvider
from app.main import app
from app.rag.chain import validate_generated_answer
from app.rag.ingest import build_name_lookup, ingest_knowledge_base
from app.rag.knowledge import MedicineCatalog
from app.rag.retriever import MedicineKnowledgeRetriever, RagUnavailableError
from app.schemas.agents import MedicineDescriptor
from app.tools.node_client import ToolError
from tests.fakes import KeywordFakeEmbeddings, make_store

LABEL = {
    "source_id": "openfda-drug-labels",
    "source_name": "U.S. FDA drug label (openFDA)",
    "edition": "US prescription label, effective 01 Nov 2026, Fixture Labs",
    "verification_status": "unverified",
    "license_status": "open_license",
    "reference_url": "https://dailymed.nlm.nih.gov/dailymed/lookup.cfm?setid=fixture",
    "jurisdiction": "United States",
    "publication_date": "2026-11-01",
    "version": "SPL set fixture v3",
    "notice": "US FDA labelling. It is not an Indian (CDSCO) prescribing approval.",
}

ENTRIES = [
    {
        "name": "Bleedastat",
        "generic_name": "Bleedastat",
        "synonyms": ["bleedastat bisulfate"],
        "active_ingredients": ["Bleedastat"],
        "uses": "Bleedastat is used to reduce the risk of heart attack and stroke.",
        "side_effects": "Bleeding, bruising and dizziness have been reported.",
        "interactions": "Avoid concomitant use of acidstopazole, which reduces the effect of bleedastat.",
        "source": LABEL,
    },
    {
        "name": "Acidstopazole",
        "generic_name": "Acidstopazole",
        "active_ingredients": ["Acidstopazole"],
        "uses": "Acidstopazole is used for heartburn and stomach ulcers.",
        "side_effects": "Headache, nausea and diarrhea.",
        "source": LABEL,
    },
    {
        "name": "Sugarlo",
        "generic_name": "Sugarlo",
        "active_ingredients": ["Sugarlo"],
        "uses": "Sugarlo helps control blood sugar in type 2 diabetes.",
        "side_effects": "Nausea, diarrhea and stomach upset are common.",
        "precautions": "Use in older adults: kidney function should be checked before starting.",
        "source": LABEL,
    },
]


def _context(**overrides) -> dict:
    """What Node's /internal/elders/{id}/medication-safety-context returns (shape only; invented data)."""
    ctx = {
        "generatedAt": "2026-12-06T12:00:00.000Z",
        "profile": {"ageYears": 78, "kidneyFunction": "UNKNOWN", "liverFunction": "NORMAL", "noKnownAllergies": False},
        "allergies": [],
        "medicines": [
            {
                "id": "m-bleed",
                "name": "Bleedo 75",  # the elder's own (Indian brand-style) name
                "genericName": "Bleedastat",
                "brandName": "Bleedo",
                "dosage": "75 mg",
                "doseUnit": "tablet",
                "ingredients": [{"name": "Bleedastat", "strengthAmount": 75, "strengthUnit": "mg"}],
                "prescription": {"unitsPerDose": 1, "timesPerDay": 1, "maxUnitsPerDay": None},
                "doseHistory": {"windowDays": 7, "taken": 6, "skipped": 0, "missed": 1, "lastTakenAt": "2026-12-06T09:00:00.000Z", "recent": []},
            },
            {
                "id": "m-acid",
                "name": "Acidoff",
                "genericName": None,
                "brandName": "Acidoff",
                "dosage": "20 mg",
                "ingredients": [{"name": "Acidstopazole", "strengthAmount": 20, "strengthUnit": "mg"}],
                "prescription": None,
                "doseHistory": {"windowDays": 7, "taken": 7, "skipped": 0, "missed": 0, "lastTakenAt": None, "recent": []},
            },
        ],
        "sideEffectReports": [],
        "safety": {
            "status": "INCOMPLETE",
            "statusLabel": "Check incomplete — some information is missing",
            "caveat": "Sathi cannot confirm that a medicine is safe.",
            "openConcerns": [{"id": "c1", "type": "REPEATED_MISSED_DOSES", "severity": "WARNING", "title": "Bleedo 75: missed doses", "medicineId": "m-bleed"}],
            "notPerformed": [],
        },
        "wearables": None,
        "missingInformation": ["kidney function", "prescription details for Acidoff"],
        "notRecordedBySathi": ["medical conditions / diagnoses", "caregiver observations"],
    }
    ctx.update(overrides)
    return ctx


class _ListTool:
    async def run(self, elder_id: str) -> dict:
        return {"medicines": [], "adherence": {"taken": 0, "totalDue": 0}}


class _ContextTool:
    def __init__(self, context: dict | None = None, fail: bool = False):
        self.context, self.fail, self.calls = context, fail, []

    async def run(self, elder_id: str) -> dict:
        self.calls.append(elder_id)
        if self.fail:
            raise ToolError("Node down")
        return self.context or _context()


def _retriever(chat_model=None, store_factory=None):
    if store_factory is None:
        store = make_store(KeywordFakeEmbeddings())
        ingest_knowledge_base(store, ENTRIES, "test-model")
        store_factory = lambda: store  # noqa: E731
    return MedicineKnowledgeRetriever(build_name_lookup(ENTRIES), store_factory, chat_model, entries=ENTRIES)


def _ask(query: str, *, context_tool=None, language="en", chat_model=None, retriever=None):
    agent = MedicineAgent(_ListTool(), MockLlmProvider(), retriever or _retriever(chat_model), context_tool)
    return asyncio.run(agent.answer("elder-1", query, language))


# --- reference evidence + this elder's records -------------------------------------------------


def test_question_about_own_medicine_by_brand_combines_reference_and_personal_records() -> None:
    tool = _ContextTool()
    res = _ask("What are the side effects of my Bleedo 75?", context_tool=tool)
    assert tool.calls == ["elder-1"]  # personal data fetched at question time, for this elder only
    # reference evidence, with the medicine, source, edition and jurisdiction in the answer itself
    assert "Bleeding, bruising and dizziness" in res.response
    assert "Source for Bleedastat: U.S. FDA drug label (openFDA), US prescription label, effective 01 Nov 2026" in res.response
    assert "not an Indian prescribing approval" in res.response
    assert "hasn't been clinically verified" in res.response
    # the elder's own records (deterministic, after any model step)
    assert "You take Bleedo 75 (75 mg)." in res.response
    assert "Your recorded prescription: 1 tablet, 1 time(s) a day." in res.response
    assert "In the last 7 days you confirmed 6 dose(s), skipped 0 and missed 1." in res.response
    assert "Your last confirmed dose was about 3 hour(s) ago." in res.response
    assert "Open safety alert in Sathi: Bleedo 75: missed doses." in res.response
    # citations carry provenance
    c = res.citations[0]
    assert (c.source_name, c.jurisdiction, c.publication_date, c.verification_status) == ("U.S. FDA drug label (openFDA)", "United States", "2026-11-01", "unverified")
    assert c.url and c.notice
    assert set(res.patient_context_used) >= {"medicines_and_prescriptions", "confirmed_dose_history", "safety_engine_results"}
    assert res.safety and res.safety.status == "INCOMPLETE" and res.safety.open_concerns[0]["id"] == "c1"
    assert res.action is None


def test_label_documented_interaction_between_own_medicines_is_shown_with_its_citation() -> None:
    res = _ask("What are the side effects of my Bleedo 75?", context_tool=_ContextTool())
    assert len(res.interaction_mentions) == 1
    m = res.interaction_mentions[0]
    assert (m.medicine_id, m.other_medicine_id, m.matched_term) == ("m-bleed", "m-acid", "Acidstopazole")
    assert m.citation.section == "interactions" and m.citation.verification_status == "unverified"
    assert "mentions Acidstopazole, and you also take Acidoff" in res.response
    assert "not a check of your case" in res.response


def test_do_any_of_my_medicines_interact_lists_label_mentions_never_a_safety_verdict() -> None:
    res = _ask("Do any of my medicines interact with each other?", context_tool=_ContextTool())
    assert [m.matched_term for m in res.interaction_mentions] == ["Acidstopazole"]
    import re

    assert not re.search(r"(is|are|it's) (completely |perfectly )?safe|safe to (take|combine)|no interaction", res.response, re.I)
    assert res.citations and res.confidence == "medium"


def test_no_label_mention_is_not_presented_as_no_interaction() -> None:
    ctx = _context(medicines=[_context()["medicines"][1], {**_context()["medicines"][0], "id": "m-sugar", "name": "Sugarlo", "genericName": "Sugarlo", "brandName": None, "ingredients": [{"name": "Sugarlo"}]}])
    res = _ask("Do any of my medicines interact?", context_tool=_ContextTool(ctx))
    assert res.interaction_mentions == []
    assert "not a guarantee that there is no interaction" in res.response


def test_dosage_question_about_own_medicine_uses_the_recorded_prescription_never_a_reference_dose() -> None:
    res = _ask("What dose of Bleedo 75 should I take?", context_tool=_ContextTool())
    assert "Your recorded prescription: 1 tablet, 1 time(s) a day." in res.response
    assert "I can't give dosing advice" in res.response
    assert res.citations == []  # no reference dosage used


def test_recorded_allergy_matching_the_medicine_is_stated() -> None:
    res = _ask("What is Bleedo 75 used for?", context_tool=_ContextTool(_context(allergies=[{"substance": "bleedastat"}])))
    assert "You have a recorded allergy to bleedastat, which matches Bleedo 75." in res.response
    assert "recorded_allergies" in res.patient_context_used


def test_missing_patient_information_is_reported_not_assumed() -> None:
    ctx = _context(medicines=[{**_context()["medicines"][0], "id": "m-sugar", "name": "Sugarlo", "genericName": "Sugarlo", "brandName": None, "ingredients": [{"name": "Sugarlo"}]}])
    res = _ask("What precautions does Sugarlo have for my kidney?", context_tool=_ContextTool(ctx))
    assert "Not recorded in Sathi: kidney function." in res.response
    assert "health_profile" in res.patient_context_used


def test_unknown_question_with_context_asks_which_of_the_elders_medicines() -> None:
    res = _ask("What are the side effects of this tablet?", context_tool=_ContextTool())
    assert res.response == "Which medicine do you mean? You take Bleedo 75 and Acidoff."
    assert res.confidence == "low"


def test_medicine_not_in_any_reference_says_so_but_still_gives_own_records() -> None:
    ctx = _context(medicines=[{"id": "m-x", "name": "Herbozen", "genericName": None, "brandName": None, "dosage": "1 tab", "ingredients": [], "prescription": None,
                               "doseHistory": {"windowDays": 7, "taken": 2, "skipped": 1, "missed": 0}}],
                   missingInformation=["composition (active ingredients) of Herbozen"])
    res = _ask("What are the side effects of Herbozen?", context_tool=_ContextTool(ctx))
    assert res.response.startswith("I don't have reference information about Herbozen")
    assert "In the last 7 days you confirmed 2 dose(s), skipped 1 and missed 0." in res.response
    assert "Not recorded in Sathi: composition (active ingredients) of Herbozen." in res.response
    assert res.citations == [] and res.confidence == "low"


def test_hindi_and_hinglish_personal_lines() -> None:
    hi = _ask("What are the side effects of Bleedo 75?", context_tool=_ContextTool(), language="hi")
    assert "आप Bleedo 75 (75 mg) लेते हैं।" in hi.response
    hinglish = _ask("What are the side effects of Bleedo 75?", context_tool=_ContextTool(), language="hinglish")
    assert "Aap Bleedo 75 (75 mg) lete hain." in hinglish.response


def test_node_down_gives_a_reference_only_answer_without_personal_claims() -> None:
    res = _ask("What are the side effects of Bleedastat?", context_tool=_ContextTool(fail=True))
    assert "Bleeding, bruising and dizziness" in res.response
    assert "You take" not in res.response and res.patient_context_used == [] and res.safety is None


def test_retrieval_outage_still_returns_the_elders_own_records() -> None:
    def broken():
        raise RuntimeError("pgvector down")

    res = _ask("What are the side effects of my Bleedo 75?", context_tool=_ContextTool(), retriever=_retriever(store_factory=broken))
    assert res.response.startswith("I couldn't look up reference information right now.")
    assert "You take Bleedo 75" in res.response and res.confidence == "low"


def test_model_cannot_change_personal_facts_or_add_causal_or_reassuring_claims() -> None:
    bad = FakeListChatModel(responses=["Your dizziness is caused by your medicine, nothing to worry about."])
    res = _ask("What are the side effects of my Bleedo 75?", context_tool=_ContextTool(), chat_model=bad)
    assert "caused by your medicine" not in res.response and "nothing to worry" not in res.response
    assert "Bleeding, bruising and dizziness" in res.response  # fell back to the retrieved text
    good = FakeListChatModel(responses=["Bleeding, bruising and dizziness are listed side effects."])
    res2 = _ask("What are the side effects of my Bleedo 75?", context_tool=_ContextTool(), chat_model=good)
    assert res2.response.startswith("Bleeding, bruising and dizziness are listed side effects.")
    assert "You take Bleedo 75 (75 mg)." in res2.response  # appended after the model, unchanged


def test_validator_rejects_causation_and_reassurance() -> None:
    ctx = "Common side effects include nausea and dizziness."
    assert validate_generated_answer("Dizziness is a listed side effect.", ctx)
    for text in ("Your dizziness is caused by your medicine.", "Your tablets are causing this.", "This is nothing to worry about.", "It's not serious."):
        assert not validate_generated_answer(text, ctx), text


# --- deterministic interaction lookup (Node's side-effect flow) -------------------------------


def test_find_label_interactions_resolves_by_ingredient_and_skips_ambiguous_or_same_medicine() -> None:
    catalog = MedicineCatalog(ENTRIES)
    meds = [
        MedicineDescriptor(id="a", name="Bleedo", ingredients=["Bleedastat"]),
        MedicineDescriptor(id="b", name="Acidoff", ingredients=["Acidstopazole"]),
        MedicineDescriptor(id="c", name="Bleedo again", generic_name="Bleedastat"),  # same medicine: not an interaction
        MedicineDescriptor(id="d", name="Unknown tonic"),
    ]
    found = find_label_interactions(catalog, meds)
    assert {(m.medicine_id, m.other_medicine_id) for m in found} == {("a", "b"), ("c", "b")}
    assert all(m.citation.jurisdiction == "United States" for m in found)


def test_interaction_lookup_mode_over_the_api() -> None:
    retriever = _retriever()
    app.dependency_overrides[get_medicine_knowledge_retriever] = lambda: retriever
    try:
        res = TestClient(app).post(
            "/agents/respond",
            json={
                "elder_id": "e1",
                "mode": "interaction_lookup",
                "medicines": [{"id": "a", "name": "Bleedo", "ingredients": ["Bleedastat"]}, {"id": "b", "name": "Acidoff", "ingredients": ["Acidstopazole"]}],
            },
        )
    finally:
        app.dependency_overrides.pop(get_medicine_knowledge_retriever, None)
    body = res.json()
    assert res.status_code == 200 and body["action"] is None
    assert body["interaction_mentions"][0]["matched_term"] == "Acidstopazole"
    assert body["interaction_mentions"][0]["citation"]["notice"].startswith("US FDA labelling")


# --- quota-tolerant startup sync -----------------------------------------------------------------


def test_embedding_quota_during_sync_keeps_stored_vectors_in_service(monkeypatch) -> None:
    """A daily embedding quota hit while embedding NEW chunks must not take down retrieval over the
    chunks already stored; status says the sync is incomplete. Other failures still fail."""
    from app.rag import ingest as ingest_module

    store = make_store(KeywordFakeEmbeddings())
    ingest_knowledge_base(store, ENTRIES[:1], "test-model")  # some vectors already stored

    def quota(*args, **kwargs):
        raise RuntimeError("429 RESOURCE_EXHAUSTED: embed content requests per day limit exceeded")

    monkeypatch.setattr(deps, "create_pgvector_store", lambda settings, embeddings: object())
    monkeypatch.setattr(deps, "KnowledgeVectorStore", lambda _raw, *_args: store)
    monkeypatch.setattr(deps, "get_embeddings", lambda settings: None)
    monkeypatch.setattr(deps, "ingest_knowledge_base", quota)
    monkeypatch.setattr(deps, "_medicine_knowledge_retriever", None)
    monkeypatch.setattr(ingest_module, "RATE_LIMIT_BACKOFF", ())
    retriever = deps.get_medicine_knowledge_retriever(deps.get_settings())
    retriever.warm_up()
    assert deps.knowledge_base_status() == "ready_sync_incomplete"

    def broken(*args, **kwargs):
        raise RuntimeError("connection refused")

    monkeypatch.setattr(deps, "ingest_knowledge_base", broken)
    monkeypatch.setattr(deps, "_medicine_knowledge_retriever", None)
    with pytest.raises(RagUnavailableError):
        deps.get_medicine_knowledge_retriever(deps.get_settings()).warm_up()
    monkeypatch.setattr(deps, "_medicine_knowledge_retriever", None)
