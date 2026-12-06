"""Elder-specific facts for the context-aware medicine assistant.

Input is the structured context Node returns from `/internal/elders/{id}/medication-safety-context`
(already authorized for this elder, fetched per question, never stored or embedded). Everything here
is deterministic: the lines state recorded facts (prescription, confirmed doses, allergies, the safety
engine's open alerts, missing information) and never interpret them clinically. The LLM never sees or
rewrites these lines, so it cannot change them.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime

from app.rag.knowledge import MedicineCatalog, contains_term

Lang = str  # "en" | "hi" | "hinglish"


def lang_of(language: str) -> Lang:
    return "hi" if language == "hi" else "hinglish" if language == "hinglish" else "en"


@dataclass(frozen=True)
class ElderMedicine:
    id: str
    name: str
    generic_name: str | None
    brand_name: str | None
    ingredients: tuple[str, ...]
    #: Knowledge-catalog medicine ids this recorded medicine maps to (by generic name / ingredients first).
    catalog_ids: tuple[str, ...]
    raw: dict = field(compare=False, hash=False, default_factory=dict)

    @property
    def terms(self) -> list[str]:
        """What the elder may call it: their own name, brand, generic name, ingredients."""
        return [t for t in dict.fromkeys([self.name, self.brand_name, self.generic_name, *self.ingredients]) if t and len(t) >= 3]


def elder_medicines(catalog: MedicineCatalog, context: dict | None) -> list[ElderMedicine]:
    out: list[ElderMedicine] = []
    for m in (context or {}).get("medicines", []) or []:
        ingredients = tuple(i.get("name", "") for i in m.get("ingredients") or [] if i.get("name"))
        ident = catalog.identify_descriptor(m.get("name", ""), m.get("genericName"), m.get("brandName"), list(ingredients))
        kinds = {x.match_type for x in ident.matches}
        # Same rule as the medicine details screen: several matches only through names/brands is ambiguous.
        ids = tuple(ident.medicine_ids) if (len(ident.medicine_ids) <= 1 or kinds <= {"generic", "ingredient"}) else ()
        out.append(ElderMedicine(m.get("id", ""), m.get("name", ""), m.get("genericName"), m.get("brandName"), ingredients, ids, m))
    return out


def medicines_named_in(query: str, meds: list[ElderMedicine]) -> list[ElderMedicine]:
    """The elder's own medicines a question names (by their own name, brand, generic or ingredient)."""
    return [m for m in meds if any(contains_term(query, t) for t in m.terms)]


def medicine_for_catalog_id(meds: list[ElderMedicine], catalog_id: str) -> ElderMedicine | None:
    return next((m for m in meds if catalog_id in m.catalog_ids), None)


# --- wording ------------------------------------------------------------------------------------

_T = {
    "you_take": {"en": "You take {name}{dosage}.", "hi": "आप {name}{dosage} लेते हैं।", "hinglish": "Aap {name}{dosage} lete hain."},
    "prescription": {
        "en": "Your recorded prescription: {parts}.",
        "hi": "आपका दर्ज पर्चा: {parts}।",
        "hinglish": "Aapka recorded prescription: {parts}.",
    },
    "doses": {
        "en": "In the last {days} days you confirmed {taken} dose(s), skipped {skipped} and missed {missed}.",
        "hi": "पिछले {days} दिनों में आपने {taken} खुराक लेने की पुष्टि की, {skipped} छोड़ीं और {missed} छूट गईं।",
        "hinglish": "Pichhle {days} dinon mein aapne {taken} dose confirm kiye, {skipped} skip kiye aur {missed} miss hue.",
    },
    "last_taken": {
        "en": "Your last confirmed dose was about {hours} hour(s) ago.",
        "hi": "आपकी आख़िरी पुष्टि की गई खुराक लगभग {hours} घंटे पहले थी।",
        "hinglish": "Aapka last confirmed dose lagbhag {hours} ghante pehle tha.",
    },
    "allergy": {
        "en": "You have a recorded allergy to {allergy}, which matches {name}. Please speak to your doctor or pharmacist about this.",
        "hi": "आपकी {allergy} से एलर्जी दर्ज है, जो {name} से मेल खाती है। कृपया इस बारे में अपने डॉक्टर या फार्मासिस्ट से बात करें।",
        "hinglish": "Aapki {allergy} se allergy recorded hai, jo {name} se match karti hai. Please iske baare mein doctor ya pharmacist se baat karein.",
    },
    "concern": {
        "en": "Open safety alert in Sathi: {title}.",
        "hi": "साथी में खुली सुरक्षा चेतावनी: {title}।",
        "hinglish": "Sathi mein open safety alert: {title}.",
    },
    "interaction": {
        "en": "The {source} for {a} mentions {term}, and you also take {b}: \"{excerpt}\" This is label text, not a check of your case — please ask your pharmacist or doctor about taking them together.",
        "hi": "{a} के {source} में {term} का ज़िक्र है, और आप {b} भी लेते हैं: \"{excerpt}\" यह लेबल का लेख है, आपकी स्थिति की जाँच नहीं — दोनों को साथ लेने के बारे में अपने फार्मासिस्ट या डॉक्टर से पूछें।",
        "hinglish": "{a} ke {source} mein {term} ka zikr hai, aur aap {b} bhi lete hain: \"{excerpt}\" Yeh label ka text hai, aapke case ki jaanch nahi — dono ko saath lene ke baare mein pharmacist ya doctor se poochhein.",
    },
    "missing": {
        "en": "Not recorded in Sathi: {items}. Some checks can't be done without it.",
        "hi": "साथी में दर्ज नहीं: {items}। इसके बिना कुछ जाँचें नहीं हो सकतीं।",
        "hinglish": "Sathi mein record nahi: {items}. Iske bina kuch checks nahi ho sakte.",
    },
    "no_reference": {
        "en": "I don't have reference information about {name} in the medicine knowledge base. Please ask your doctor or pharmacist.",
        "hi": "दवा ज्ञानकोष में {name} के बारे में जानकारी नहीं है। कृपया अपने डॉक्टर या फार्मासिस्ट से पूछें।",
        "hinglish": "Medicine knowledge base mein {name} ke baare mein jaankari nahi hai. Please doctor ya pharmacist se poochhein.",
    },
    "which_medicine": {
        "en": "Which medicine do you mean? You take {names}.",
        "hi": "आप किस दवा के बारे में पूछ रहे हैं? आप {names} लेते हैं।",
        "hinglish": "Aap kis dawai ke baare mein pooch rahe hain? Aap {names} lete hain.",
    },
    "dosage_from_prescription": {
        "en": "I can't give dosing advice. Please follow your prescription, and ask your doctor or pharmacist about the dose.",
        "hi": "मैं खुराक की सलाह नहीं दे सकता। कृपया अपने पर्चे के अनुसार लें और खुराक के बारे में डॉक्टर या फार्मासिस्ट से पूछें।",
        "hinglish": "Main dose ki salah nahi de sakta. Please apne prescription ke hisaab se lein, aur dose ke baare mein doctor ya pharmacist se poochhein.",
    },
    "no_interactions_found": {
        "en": "I didn't find any of your other medicines named in the label text of {names}. That is not a guarantee that there is no interaction — your pharmacist can check all your medicines together.",
        "hi": "{names} के लेबल में आपकी दूसरी दवाओं का नाम नहीं मिला। इसका मतलब यह पक्का नहीं कि कोई असर नहीं है — आपका फार्मासिस्ट सभी दवाओं की साथ में जाँच कर सकता है।",
        "hinglish": "{names} ke label text mein aapki doosri dawaiyon ka naam nahi mila. Iska matlab yeh guarantee nahi ki koi interaction nahi hai — aapka pharmacist sab dawaiyan saath mein check kar sakta hai.",
    },
}


def t(key: str, lang: Lang, **values: object) -> str:
    return _T[key][lang].format(**values)


def _join(items: list[str], lang: Lang) -> str:
    if len(items) <= 1:
        return items[0] if items else ""
    word = {"en": "and", "hi": "और", "hinglish": "aur"}[lang]
    return f"{', '.join(items[:-1])} {word} {items[-1]}"


def join_names(items: list[str], lang: Lang) -> str:
    return _join(items, lang)


def _num(v: object) -> str:
    return f"{v:g}" if isinstance(v, (int, float)) else str(v)


def personal_lines(med: ElderMedicine, context: dict, lang: Lang) -> list[str]:
    """Recorded prescription and confirmed dose history for one of the elder's medicines."""
    m = med.raw
    lines = [t("you_take", lang, name=med.name, dosage=f" ({m['dosage']})" if m.get("dosage") else "")]
    p = m.get("prescription") or {}
    parts: list[str] = []
    if p.get("unitsPerDose") is not None:
        unit = m.get("doseUnit") or {"en": "unit(s)", "hi": "यूनिट", "hinglish": "unit"}[lang]
        parts.append(f"{_num(p['unitsPerDose'])} {unit}")
    if p.get("timesPerDay") is not None:
        parts.append({"en": f"{_num(p['timesPerDay'])} time(s) a day", "hi": f"दिन में {_num(p['timesPerDay'])} बार", "hinglish": f"din mein {_num(p['timesPerDay'])} baar"}[lang])
    if p.get("maxUnitsPerDay") is not None:
        parts.append({"en": f"no more than {_num(p['maxUnitsPerDay'])} a day", "hi": f"दिन में {_num(p['maxUnitsPerDay'])} से ज़्यादा नहीं", "hinglish": f"din mein {_num(p['maxUnitsPerDay'])} se zyada nahi"}[lang])
    if parts:
        lines.append(t("prescription", lang, parts=", ".join(parts)))
    h = m.get("doseHistory") or {}
    if h.get("windowDays") is not None:
        lines.append(t("doses", lang, days=h["windowDays"], taken=h.get("taken", 0), skipped=h.get("skipped", 0), missed=h.get("missed", 0)))
    last, now = h.get("lastTakenAt"), context.get("generatedAt")
    if last and now:
        try:
            hours = max(0, round((datetime.fromisoformat(now.replace("Z", "+00:00")) - datetime.fromisoformat(last.replace("Z", "+00:00"))).total_seconds() / 3600))
            lines.append(t("last_taken", lang, hours=hours))
        except ValueError:
            pass
    return lines


def allergy_lines(med: ElderMedicine, catalog: MedicineCatalog, context: dict, lang: Lang) -> list[str]:
    names = set(med.terms)
    for cid in med.catalog_ids:
        for e in catalog.by_medicine.get(cid, []):
            names.update(x for x in (e.name, e.generic_name, *e.synonyms, *e.active_ingredients) if x)
    out = []
    for a in context.get("allergies") or []:
        substance = a.get("substance") or ""
        if substance and any(contains_term(n, substance) or contains_term(substance, n) for n in names):
            out.append(t("allergy", lang, allergy=substance, name=med.name))
    return out


def concern_lines(med: ElderMedicine | None, context: dict, lang: Lang) -> list[str]:
    """The deterministic safety engine's open alerts (verbatim titles; never re-judged here)."""
    out = []
    for c in (context.get("safety") or {}).get("openConcerns") or []:
        if med is None or c.get("medicineId") == med.id or (med.name and med.name.lower() in (c.get("title") or "").lower()):
            out.append(t("concern", lang, title=c.get("title", "")))
    return out


_ORGAN_QUESTION = {
    "kidney function": ("kidney", "renal"),
    "liver function": ("liver", "hepatic"),
    "date of birth (age)": ("elderly", "older", "age", "old age"),
    "allergy status": ("allerg",),
}


def missing_lines(query: str, med: ElderMedicine | None, context: dict, lang: Lang) -> list[str]:
    """Missing information relevant to this question (never filled in or assumed normal)."""
    missing = context.get("missingInformation") or []
    q = query.lower()
    relevant = [item for item in missing if any(w in q for w in _ORGAN_QUESTION.get(item, ()))]
    if med is not None:
        relevant += [item for item in missing if med.name and med.name in item]
    relevant = list(dict.fromkeys(relevant))
    return [t("missing", lang, items=_join(relevant, lang))] if relevant else []


def context_used(context: dict | None, *, medicines: bool = False, doses: bool = False, allergies: bool = False, safety: bool = False, profile: bool = False) -> list[str]:
    """Names of the personal data categories an answer relied on (shown for transparency)."""
    if not context:
        return []
    used = []
    if medicines:
        used.append("medicines_and_prescriptions")
    if doses:
        used.append("confirmed_dose_history")
    if allergies:
        used.append("recorded_allergies")
    if safety:
        used.append("safety_engine_results")
    if profile:
        used.append("health_profile")
    return used
