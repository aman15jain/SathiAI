import asyncio
from types import SimpleNamespace

import pytest
from langchain_core.documents import Document

from app.agents.conditions import CONDITIONS, documented_medicines, find_condition
from app.agents.general_question_agent import GeneralQuestionAgent
from app.agents.guardrails import check_guardrails
from app.agents.health_question_agent import HealthQuestionAgent
from app.agents.indian_brands import BRANDS, find_brands
from app.agents.language_cues import HINDI_NAMES, with_english_names
from app.agents.medicine_agent import _WHAT_IS, MedicineAgent
from app.rag.chain import _STRENGTH, generate_grounded_answer
from app.rag.hybrid import LexicalIndex, fuse
from app.rag.ingest import REFERENCE_DIR, load_medicine_entries
from app.rag.knowledge import MedicineCatalog
from app.tools.node_client import ToolError
from tests.test_sarvam import _fake

#: What a deployment has: the NFI text is licence-gated and not in the repository.
REPO_ENTRIES = load_medicine_entries(reference_dir=None)
REPO_CATALOG = MedicineCatalog(REPO_ENTRIES)
#: Stand-ins for the NFI-only medicines the asthma answer uses.
CATALOG = MedicineCatalog(
    [*REPO_ENTRIES, *({"name": n, "generic_name": n, "uses": "Asthma.", "source": {"source_id": "test", "source_name": "Test source"}} for n in ("Salbutamol", "Budesonide"))]
)
NEEDS_NFI = pytest.mark.skipif(not (REFERENCE_DIR / "nfi-6th-edition.json").exists(), reason="the licence-gated NFI extraction is not on this machine")
ADVICE = "Please sit upright and rest. How long have you had this?"


class _Context:
    def __init__(self, data: dict | None = None):
        self.data = data
        self.calls = 0

    async def run(self, elder_id: str) -> dict:
        self.calls += 1
        if self.data is None:
            raise ToolError("down")
        return self.data


def _ask(query: str, model_text: str = ADVICE, context: dict | None = None, language: str = "en", own: bool = True):
    agent = HealthQuestionAgent(GeneralQuestionAgent(_fake(model_text), CATALOG), CATALOG, _Context(context))  # type: ignore[arg-type]
    condition = find_condition(query)
    assert condition is not None, query
    return asyncio.run(agent.answer("e1", condition, query, language, [], own))


@pytest.mark.parametrize(
    "question,expected",
    [
        ("I am feeling asthma", "asthma"),
        ("मुझे दमा है", "asthma"),
        ("mujhe sugar ki bimari hai", "diabetes"),
        ("medicine for high blood pressure", "hypertension"),
        ("mera BP low rehta hai", "low_bp"),
        ("mere ghutno mein dard hai", "joint_pain"),
        ("मुझे नींद नहीं आती", "sleep"),
        ("I have acidity, which tablet can I take", "acidity"),
        ("mujhe kabz hai", "constipation"),
        ("bukhar ki dawai batao", "fever"),
        ("I keep forgetting things", "memory"),
    ],
)
def test_recognises_common_problems(question, expected) -> None:
    found = find_condition(question)
    assert found is not None and found.id == expected


@pytest.mark.parametrize("question", ["tell me a story", "I feel lonely", "what exercise can I do at home", "Diwali kab hai", "how do I make tea"])
def test_other_talk_is_not_a_health_problem(question) -> None:
    assert find_condition(question) is None


@NEEDS_NFI
def test_every_listed_medicine_is_documented_for_that_problem() -> None:
    catalog = MedicineCatalog(load_medicine_entries())
    for c in CONDITIONS:
        assert len(documented_medicines(c, catalog)) == len(c.medicines), c.id


def test_names_documented_medicines_with_citations_and_urgent_signs() -> None:
    r = _ask("which medicine is good for asthma")
    assert r.response.startswith(ADVICE)
    assert "Salbutamol" in r.response and "without asking your doctor" in r.response and "112" in r.response
    assert "Source:" in r.response and "Source:" not in (r.spoken_response or "")
    assert len(r.citations) == 3
    assert r.chat_text == ADVICE  # history never carries the medicine or personal part
    assert r.action is None


@pytest.mark.parametrize("bad", ["Take salbutamol.", "Take two tablets now.", "There is no need to worry.", "I have called your doctor.", ""])
def test_an_unsafe_model_answer_is_dropped_but_the_rest_stays(bad) -> None:
    r = _ask("I have acidity", bad)
    assert not bad or bad not in r.response
    assert "Famotidine" in r.response and r.chat_text is None


def test_uses_the_elders_own_medicine_and_skips_allergies() -> None:
    own = {"medicines": [{"id": "m1", "name": "Glycomet", "genericName": "Metformin"}], "allergies": []}
    r = _ask("I have diabetes", context=own)
    assert "Glycomet" in r.response and "Glimepiride" not in r.response
    assert r.patient_context_used

    allergic = _ask("I have fever", context={"medicines": [], "allergies": [{"substance": "Paracetamol"}]})
    assert "Paracetamol" not in allergic.response


def test_food_and_explanations_come_without_a_medicine_list() -> None:
    for q in ("which fruits are good for diabetics", "what is diabetes", "sugar ki bimari mein kya khana chahiye"):
        assert "Metformin" not in _ask(q).response, q


def test_sleep_and_memory_never_name_a_medicine() -> None:
    r = _ask("give me a tablet, I can't sleep")
    assert not r.citations and "doctor should choose" in r.response


def test_guardrails_still_come_first() -> None:
    assert _ask("I am having an asthma attack").sources == ["guardrail:emergency"]
    assert _ask("should I stop my BP medicine").sources == ["guardrail:change_medicine"]


def test_food_questions_are_not_mistaken_for_medicine_approval() -> None:
    assert check_guardrails("diabetes mein aam kha sakta hoon", general_talk=True) is None
    assert check_guardrails("is mango ok for me", general_talk=True) is None
    for q in ("zerodol doodh ke saath kha sakta hoon", "dawai kha sakta hoon"):
        guard = check_guardrails(q, general_talk=True)
        assert guard is not None and guard.kind == "safety_approval", q


@NEEDS_NFI
def test_every_brand_and_hindi_name_is_in_the_full_catalog() -> None:
    catalog = MedicineCatalog(load_medicine_entries())
    for generic in [*(g for generics in BRANDS.values() for g in generics), *(english for _, english in HINDI_NAMES)]:
        assert catalog.identify(generic).found, generic


def test_every_brand_is_recognised() -> None:
    for name in BRANDS:
        assert [b.name for b in find_brands(f"what is {name} 40")] == [name]


@pytest.mark.parametrize(
    "text,expected",
    [
        ("dolo 650 kya hai", [("Dolo", False)]),
        ("डोलो 650 क्या है", [("Dolo", False)]),
        ("what is pan 40 used for", [("Pan", False)]),
        ("what is pan d", [("Pan", True)]),
        ("telma-h side effects", [("Telma", True)]),
        ("glycomet gp2 kis kaam ki hai", [("Glycomet", True)]),
        ("zerodol sp", [("Zerodol", True)]),
        ("wash the frying pan", []),
        ("my pan card is lost", []),
        ("dolomite rocks", []),
    ],
)
def test_finds_brands_but_not_combined_versions_or_everyday_words(text, expected) -> None:
    assert [(b.name, b.combined) for b in find_brands(text)] == expected


def test_a_model_reply_naming_a_brand_is_replaced() -> None:
    r = asyncio.run(GeneralQuestionAgent(_fake("You can take Dolo for this."), CATALOG).answer("I feel tired", "en"))
    assert "Dolo" not in r.response and r.sources == ["guardrail:medicine_advice"]


@pytest.mark.parametrize("question,expected", [("fracture after fall", "fracture"), ("mera sugar low ho raha hai", "low_sugar"), ("मेरी शुगर कम है", "low_sugar"), ("should I get flu vaccine", "vaccine")])
def test_first_aid_is_fixed_text_and_never_from_the_model(question, expected) -> None:
    r = _ask(question)
    assert r.sources == [f"condition:{expected}"]
    assert ADVICE not in r.response


def test_food_questions_list_no_medicines_but_complaints_after_food_do() -> None:
    assert not _ask("diabetes mein aam kha sakta hoon?", language="hinglish").citations
    assert not _ask("how to check BP at home").citations
    assert _ask("I get acidity after I eat").citations


@pytest.mark.parametrize("question", ["I missed my tablet what to do", "meri goli chhoot gayi kya karu", "दवा लेना भूल गया क्या करूँ"])
def test_missed_dose_advice_is_fixed(question) -> None:
    guard = check_guardrails(question, general_talk=True)
    assert guard is not None and guard.kind == "double_dose"


def _chunk(cid: str, text: str, section: str) -> Document:
    return Document(id=cid, page_content=text, metadata={"medicine_id": "x", "section": section})


def test_the_asked_section_is_found_without_shared_words_and_before_boilerplate() -> None:
    index = LexicalIndex(
        [
            _chunk("a", "Zed used for storage below 30 degrees.", "storage"),
            _chunk("b", "Rheumatoid arthritis and osteoarthritis.", "uses"),
            _chunk("c", "Zed used for reports: call 1-800-FDA-1088.", "uses"),
        ]
    )
    query = "what is zed used for"
    hits = fuse([], index.score(query, ["a", "b", "c"]), index, ["uses"], k=2)
    assert [h.id for h in hits] == ["b", "c"]


@pytest.mark.parametrize("spoken,expected", [("पैंटोप्राजोल क्या है", "pantoprazole"), ("पैंटोप्राज़ोल क्या है", "pantoprazole"), ("पैरासिटामोल किस काम की है", "paracetamol"), ("एमोक्सिसिलिन के साइड इफेक्ट", "amoxicillin")])
def test_understands_medicine_names_in_hindi_script(spoken, expected) -> None:
    assert expected in [m.medicine_id for m in CATALOG.identify(with_english_names(spoken)).matches]


@pytest.mark.parametrize("text", ["Take salbutamol.", "Aceclofenac helps.", "Try lactulose."])
def test_a_medicine_missing_from_the_deployed_catalog_is_still_blocked_in_model_text(text) -> None:
    assert not REPO_CATALOG.identify(text).found
    r = asyncio.run(GeneralQuestionAgent(_fake(text), REPO_CATALOG).answer("I feel tired", "en"))
    assert r.sources == ["guardrail:medicine_advice"]


@pytest.mark.parametrize("question", ["what is zerodol used for", "what is salbutamol", "asthalin kya hai"])
def test_a_medicine_missing_from_the_deployed_catalog_gets_an_honest_answer(question) -> None:
    agent = MedicineAgent(None, None, SimpleNamespace(catalog=REPO_CATALOG), None)  # type: ignore[arg-type]
    r = asyncio.run(agent.try_information("e1", question, "en", use_patient_context=False, talk=True))
    assert r is not None and "don't have general information" in r.response


def test_us_reporting_text_is_dropped_but_side_effects_stay() -> None:
    label = "Most common: headache. To report SUSPECTED ADVERSE REACTIONS, contact Mylan at 1-877-446-3679 (1-877-4-INFO-RX) or FDA at 1-800-FDA-1088 or www.fda.gov/medwatch. Also dizziness."
    text, _ = generate_grounded_answer("side effects", [Document(page_content=label)], None)
    assert "FDA" not in text and "fda" not in text and "headache" in text and "dizziness" in text


def test_a_strength_in_the_question_does_not_reach_a_hindi_answer() -> None:
    assert _STRENGTH.sub("", "डोलो 650 किस काम की है") == "डोलो किस काम की है"
    assert _STRENGTH.sub("", "dolo-650mg kya hai") == "dolo kya hai"


@pytest.mark.parametrize("question", ["what is metformin", "tell me about metformin", "paracetamol kya hai", "पैरासिटामोल क्या है"])
def test_what_is_a_medicine_is_answered_with_its_uses(question) -> None:
    assert _WHAT_IS.search(question)
