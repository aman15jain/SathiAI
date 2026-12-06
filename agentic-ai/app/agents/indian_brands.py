"""Well-known Indian brand names and what the plain version contains.

The knowledge base holds generic names and a few US brands, so "what is Dolo 650?" found nothing. This
only says which generic to look up: every fact still comes from the knowledge base. Combination versions
(Telma-H, Glycomet-GP...) contain other medicines too, so they are never treated as the plain brand.
Must be reviewed by a pharmacist before production use."""
from __future__ import annotations

import re
from dataclasses import dataclass

_BRANDS: dict[str, tuple[str, ...]] = {
    "Dolo": ("paracetamol",),
    "Crocin": ("paracetamol",),
    "Calpol": ("paracetamol",),
    "Combiflam": ("ibuprofen", "paracetamol"),
    "Brufen": ("ibuprofen",),
    "Zerodol": ("aceclofenac",),
    "Voveran": ("diclofenac",),
    "Ecosprin": ("aspirin",),
    "Clopilet": ("clopidogrel",),
    "Glycomet": ("metformin",),
    "Amaryl": ("glimepiride",),
    "Januvia": ("sitagliptin",),
    "Galvus": ("vildagliptin",),
    "Telma": ("telmisartan",),
    "Amlong": ("amlodipine",),
    "Amlokind": ("amlodipine",),
    "Stamlo": ("amlodipine",),
    "Losacar": ("losartan",),
    "Lasix": ("furosemide",),
    "Atorva": ("atorvastatin",),
    "Rosuvas": ("rosuvastatin",),
    "Thyronorm": ("levothyroxine",),
    "Eltroxin": ("levothyroxine",),
    "Pantocid": ("pantoprazole",),
    "Omez": ("omeprazole",),
    "Rantac": ("ranitidine",),
    "Famocid": ("famotidine",),
    "Domstal": ("domperidone",),
    "Emeset": ("ondansetron",),
    "Duphalac": ("lactulose",),
    "Asthalin": ("salbutamol",),
    "Budecort": ("budesonide",),
    "Montair": ("montelukast",),
    "Cetzine": ("cetirizine",),
    "Okacet": ("cetirizine",),
    "Allegra": ("fexofenadine",),
    "Zyloric": ("allopurinol",),
    "Azithral": ("azithromycin",),
    # An everyday word, so only with its strength or combination letter.
    "Pan": ("pantoprazole",),
}
_SPELLINGS = {
    "Dolo": "dolo|डोलो", "Crocin": "crocin|crosin|क्रोसिन", "Calpol": "calpol|कैलपोल", "Combiflam": "combiflam|combiflame|कॉम्बिफ्लेम|कॉम्बिफ्लैम",
    "Ecosprin": "ecosprin|ecospirin|इकोस्प्रिन", "Glycomet": "glycomet|ग्लाइकोमेट", "Telma": "telma|टेल्मा", "Thyronorm": "thyronorm|थायरोनॉर्म",
    "Asthalin": "asthalin|अस्थालिन", "Zerodol": "zerodol|ज़ेरोडोल|जेरोडोल",
    "Pan": r"(?:pan|पैन)(?=[ -]?(?:20|40|d|dsr|l)\b)",
}  # fmt: skip
#: Letters or words after the name that mean a different, combined product.
_VARIANT = r"(?:[ -]*\d+)?[ -]*(?:p|sp|th|mr|h|am|at|av|ct|ln|beta|gold|gp|m|met|lc|fx|bl|d|dsr|l|cv|f|asp|trio|plus|cold|flu|pain relief)[ -]?\d*(?!\w)"
_PATTERNS = {name: re.compile(rf"(?<!\w)(?:{_SPELLINGS.get(name, name.lower())})(?![^\W\d_])(?P<variant>{_VARIANT})?", re.I) for name in _BRANDS}


@dataclass(frozen=True)
class Brand:
    name: str
    generics: tuple[str, ...]
    #: A combined version: what it contains is not known here.
    combined: bool


def find_brands(text: str) -> list[Brand]:
    return [Brand(name, _BRANDS[name], bool(m["variant"])) for name, p in _PATTERNS.items() if (m := p.search(text))]
