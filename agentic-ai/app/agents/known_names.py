"""Medicine names this code itself refers to. The NFI text is licence-gated and not in the repository,
so a deployed catalog may lack some of them (salbutamol, aceclofenac...). They must still be recognised:
a model reply naming one is blocked, and a question about one gets an honest "no information"."""
from __future__ import annotations

import re

from app.agents.conditions import CONDITIONS
from app.agents.indian_brands import BRANDS
from app.agents.language_cues import HINDI_NAMES

KNOWN_NAMES: frozenset[str] = frozenset(
    [m.replace("-", " ") for c in CONDITIONS for m in c.medicines] + [g for generics in BRANDS.values() for g in generics] + [english for _, english in HINDI_NAMES] + ["albuterol"]
)
_PATTERN = re.compile(rf"\b({'|'.join(sorted(KNOWN_NAMES, key=len, reverse=True))})\b", re.I)


def known_names_in(text: str) -> list[str]:
    return list(dict.fromkeys(m.lower() for m in _PATTERN.findall(text)))
