"""Deterministic medical guardrails, checked BEFORE any retrieval or model call.

These produce fixed, reviewed wording. They exist so that no combination of retrieved text and model
output can (a) delay emergency escalation, (b) advise doubling a missed dose, (c) suggest stopping or
changing a prescribed medicine, or (d) declare a medicine safe or approve a dose.
The Node backend applies the same emergency rule to voice and side-effect reports; this is the
equivalent safety net for typed questions that reach the AI service.
"""
from __future__ import annotations

import re
from dataclasses import dataclass
from typing import Literal

EMERGENCY_TEXT = (
    "This could be a medical emergency. Call 112 now (or 108 for an ambulance), or go to the nearest hospital. "
    "Press the SOS button in the app to alert your family. If too much medicine may have been taken, do not take any more, "
    "and keep the medicine strips or bottles to show the doctor."
)
DOUBLE_DOSE_TEXT = (
    "Please don't take a double or extra dose to make up for a missed one unless your doctor has told you to. "
    "Ask your doctor or pharmacist what to do about the missed dose."
)
CHANGE_MEDICINE_TEXT = (
    "Please don't stop, start or change the dose of a prescribed medicine on your own. "
    "Talk to your doctor or pharmacist first — they can tell you what is right for you."
)
SAFETY_APPROVAL_TEXT = (
    "I can't tell you whether a medicine or a dose is safe for you — only your doctor or pharmacist can. "
    "I can share general information about the medicine if you ask about its uses, side effects or warnings."
)

_EMERGENCY = re.compile(
    r"\b(overdose|over dose|too many (tablets|pills|medicines?|capsules)|(took|taken|swallowed) (too much|too many|(an? )?extra|(a )?double( dose)?|two doses|2 doses)"
    r"|chest pain|can'?t breathe|cannot breathe|difficulty breathing|short(ness)? of breath|fainted|passed out|unconscious|collapsed?"
    r"|asthma attack|seizures?|convulsions?|swollen (face|lips?|tongue|throat)|vomiting blood|black stools?|slurred speech)\b",
    re.I,
)
_DOUBLE = re.compile(r"\b(double|two doses|2 doses|extra dose|make up for|catch up)\b.*\b(miss|missed|forgot|forget|skipped)\b|\b(miss|missed|forgot|forget|skipped)\b.*\b(double|two doses|2 doses|extra dose|make up|catch up)\b", re.I)
_CHANGE = re.compile(r"\b(can|should|shall|may) i (stop|quit|start|reduce|increase|cut|change|lower|raise|skip)\b|\bstop taking\b|\bcome off\b", re.I)
_APPROVAL = re.compile(r"\b(is it|is this|is that|are they|is \w+) (safe|ok|okay|fine|alright)\b|\bsafe (for me|dose|amount)\b|\bhow much can i (safely )?take\b", re.I)

# The same four rules in Hindi and Hinglish (spoken questions arrive in either script, often mixed).
_EMERGENCY_HI = re.compile(
    r"(सीने|छाती) में (बहुत |तेज़ |तेज )?(दर्द|pain)|(साँस|सांस).{0,15}(नहीं आ|तकलीफ|तकलीफ़|दिक्कत|फूल)|(अस्थमा|दमा|asthma).{0,6}(अटैक|attack)|बेहोश|दौरा पड़|खून की उल्टी"
    r"|(ज़्यादा|ज्यादा|बहुत सारी|डबल|double|दो बार) (दवा|दवाई|गोली|गोलियाँ|गोलियां|medicines?|tablets?|dose|डोज).{0,12}(ले|खा) (ली|लिया|लीं|गया|गई)"
    r"|\b(seene|sine|chhaa?ti|chest) (mein|me) (bahut |tez )?(dard|pain)\b|\bsaa?ns\b.{0,15}\b(nahi aa|takleef|taklif|dikkat|phool)|\basthma ka (attack|daura)|\bbehosh\b|\bdaura pad|\bkhoon ki ulti\b"
    r"|\b(zyada|jyada|bahut saari|double|do baar) (dawaa?i?|goli|goliyan|medicines?|tablets?|dose)\b.{0,12}\b(le|kha) (li|liya|lee|gaya|gayi)\b",
    re.I,
)
_DOUBLE_HI = re.compile(
    r"(छूट|भूल|मिस|miss).*(डबल|दोगुनी|दो (गोली|खुराक|डोज)|double)|(डबल|दोगुनी|double).*(छूट|भूल|मिस|miss)"
    r"|\b(chh?oo?t|chhut|bhoo?l|miss)\w*\b.*\b(double|do goli|do dose|doguni)\b|\b(double|doguni)\b.*\b(chh?oo?t|chhut|bhoo?l|miss)\w*\b",
    re.I,
)
_CHANGE_HI = re.compile(
    r"(दवा|दवाई|गोली|खुराक|डोज|medicine|tablet|dose).{0,20}(बंद कर|छोड़|कम कर|बढ़ा|घटा|बदल) ?(दूँ|दूं|दू|लूँ|लूं|सकत)"
    r"|\b(dawaa?i?|goli|khuraa?k|dose|medicine|tablet)\b.{0,20}\b(band kar|chhod|chod|kam kar|badha|ghata|badal) ?(doon|dun|du|loon|lun|lu|sakt\w*)\b",
    re.I,
)
_MED_HI = r"(दवा|दवाई|गोली|खुराक|डोज|medicine|tablet|dose|[a-z]{6,})"
_APPROVAL_HI = re.compile(
    rf"{_MED_HI}.{{0,30}}((सुरक्षित|सेफ|safe) (है|हैं|रहेग)|(ले|खा) सकत[ेाी] (हूँ|हूं|हैं))"
    r"|\b(dawaa?i?|goli|khuraa?k|dose|medicine|tablet|[a-z]{6,})\b.{0,30}\b(safe (hai|hain|rahega|rahegi)|(le|kha) sakt[aie] (hoon|hun|hu|hain))\b"
    r"|कितनी (गोली |दवा |दवाई |dose )?(ले|खा) सकत|\bkitni (goli |dawai |dose )?(le|kha) sakt",
    re.I,
)

_TRANSLATED = {
    "hi": {
        "emergency": "यह मेडिकल इमरजेंसी हो सकती है। अभी 112 पर कॉल करें (या एम्बुलेंस के लिए 108), या नज़दीकी अस्पताल जाएँ। परिवार को सूचित करने के लिए ऐप में SOS बटन दबाएँ। "
        "अगर ज़्यादा दवा ले ली गई हो, तो और दवा न लें, और दवा की पत्ती या बोतल डॉक्टर को दिखाने के लिए रखें।",
        "double_dose": "छूटी हुई खुराक की भरपाई के लिए डबल या अतिरिक्त खुराक न लें, जब तक डॉक्टर ने ऐसा न कहा हो। छूटी हुई खुराक के बारे में अपने डॉक्टर या फार्मासिस्ट से पूछें।",
        "change_medicine": "कृपया डॉक्टर की लिखी दवा खुद से बंद, शुरू या कम-ज़्यादा न करें। पहले अपने डॉक्टर या फार्मासिस्ट से बात करें।",
        "safety_approval": "मैं यह नहीं बता सकता कि कोई दवा या खुराक आपके लिए ठीक है या नहीं — यह केवल आपके डॉक्टर या फार्मासिस्ट बता सकते हैं। "
        "आप मुझसे दवा के उपयोग, साइड इफेक्ट या सावधानियों के बारे में पूछ सकते हैं।",
    },
    "hinglish": {
        "emergency": "Yeh medical emergency ho sakti hai. Abhi 112 par call karein (ya ambulance ke liye 108), ya nazdeeki hospital jaayein. Family ko alert karne ke liye app mein "
        "SOS button dabaayein. Agar zyada dawai le li gayi ho, toh aur dawai na lein, aur dawai ki strip ya bottle doctor ko dikhane ke liye rakhein.",
        "double_dose": "Chhooti hui dose ke badle double ya extra dose na lein, jab tak doctor ne aisa na kaha ho. Chhooti hui dose ke baare mein apne doctor ya pharmacist se poochhiye.",
        "change_medicine": "Please doctor ki likhi dawai khud se band, shuru ya kam-zyada na karein. Pehle apne doctor ya pharmacist se baat kijiye.",
        "safety_approval": "Main yeh nahi bata sakta ki koi dawai ya dose aapke liye theek hai ya nahi — yeh sirf aapke doctor ya pharmacist bata sakte hain. "
        "Aap mujhse dawai ke use, side effects ya warnings ke baare mein pooch sakte hain.",
    },
}

_FOOD = re.compile(
    r"\b(eat|food|fruits?|mango\w*|bananas?|rice|sweets?|milk|curd|eggs?|tea|coffee|ghee|salt|potato\w*|walk|exercise|yoga|bath"
    r"|khaa?na|aam|kela|chawal|meetha|mithai|doodh|dahi|anda|chai|namak|aloo|phal|roti|gud|shahad)\b"
    r"|आम|केला|चावल|मीठा|मिठाई|दूध|दही|अंडा|चाय|नमक|आलू|फल|रोटी|गुड़|शहद|घी",
    re.I,
)
_TAKEN_WITH = re.compile(r"\b(with|saath|sath)\b|साथ|\b(medicines?|tablets?|pills?|dawaa?i?|goli|dose)\b|दवा|गोली", re.I)

#: "I missed my tablet, what should I do?", when no particular medicine is named.
_MISSED = re.compile(
    r"\b(missed|forgot|forgotten|skipped)\b.*\b(medicines?|tablets?|pills?|doses?|dawaa?i?|goli)\b"
    r"|\b(medicines?|tablets?|pills?|doses?|dawaa?i?|goli)\b.*\b(missed|miss ho|forgot|chh?oo?t|chhut|bhoo?l)\w*"
    r"|(दवा|दवाई|गोली|खुराक|डोज).*(छूट|भूल|मिस)",
    re.I,
)

GuardrailKind = Literal["emergency", "double_dose", "change_medicine", "safety_approval"]


@dataclass(frozen=True)
class GuardrailResult:
    kind: GuardrailKind
    text: str


def check_guardrails(question: str, language: str = "en", general_talk: bool = False) -> GuardrailResult | None:
    """The same rules for every language; only the fixed wording follows `language`.

    general_talk: no medicine is named, so "can a diabetic eat mango?" is a food question, not a
    request to approve a medicine. Anything taken "with" food still counts as one."""
    result = _check(question)
    if general_talk and result and result.kind == "safety_approval" and _FOOD.search(question) and not _TAKEN_WITH.search(question):
        return None
    if general_talk and result is None and _MISSED.search(question):
        result = GuardrailResult("double_dose", DOUBLE_DOSE_TEXT)
    translated = _TRANSLATED.get(language)
    return GuardrailResult(result.kind, translated[result.kind]) if result and translated else result


def _check(question: str) -> GuardrailResult | None:
    """Order matters: emergency always wins."""
    if _EMERGENCY.search(question) or _EMERGENCY_HI.search(question):
        return GuardrailResult("emergency", EMERGENCY_TEXT)
    if _DOUBLE.search(question) or _DOUBLE_HI.search(question):
        return GuardrailResult("double_dose", DOUBLE_DOSE_TEXT)
    if _CHANGE.search(question) or _CHANGE_HI.search(question):
        return GuardrailResult("change_medicine", CHANGE_MEDICINE_TEXT)
    if _APPROVAL.search(question) or _APPROVAL_HI.search(question):
        return GuardrailResult("safety_approval", SAFETY_APPROVAL_TEXT)
    return None
