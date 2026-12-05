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
    r"|seizures?|convulsions?|swollen (face|lips?|tongue|throat)|vomiting blood|black stools?|slurred speech)\b",
    re.I,
)
_DOUBLE = re.compile(r"\b(double|two doses|2 doses|extra dose|make up for|catch up)\b.*\b(miss|missed|forgot|forget|skipped)\b|\b(miss|missed|forgot|forget|skipped)\b.*\b(double|two doses|2 doses|extra dose|make up|catch up)\b", re.I)
_CHANGE = re.compile(r"\b(can|should|shall|may) i (stop|quit|start|reduce|increase|cut|change|lower|raise|skip)\b|\bstop taking\b|\bcome off\b", re.I)
_APPROVAL = re.compile(r"\b(is it|is this|is that|are they|is \w+) (safe|ok|okay|fine|alright)\b|\bsafe (for me|dose|amount)\b|\bhow much can i (safely )?take\b", re.I)

GuardrailKind = Literal["emergency", "double_dose", "change_medicine", "safety_approval"]


@dataclass(frozen=True)
class GuardrailResult:
    kind: GuardrailKind
    text: str


def check_guardrails(question: str) -> GuardrailResult | None:
    """Order matters: emergency always wins."""
    if _EMERGENCY.search(question):
        return GuardrailResult("emergency", EMERGENCY_TEXT)
    if _DOUBLE.search(question):
        return GuardrailResult("double_dose", DOUBLE_DOSE_TEXT)
    if _CHANGE.search(question):
        return GuardrailResult("change_medicine", CHANGE_MEDICINE_TEXT)
    if _APPROVAL.search(question):
        return GuardrailResult("safety_approval", SAFETY_APPROVAL_TEXT)
    return None
