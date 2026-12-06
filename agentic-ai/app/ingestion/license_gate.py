"""Licensing verification gate. Copyrighted medical texts (e.g. the National Formulary of India,
whose copyright page forbids storage "in retrieval system ... without the prior written permission
of the Indian Pharmacopoeia Commission") must not be extracted to storage, embedded or served until
permission is recorded. The gate fails closed: anything not explicitly permitted is refused.
"""
from __future__ import annotations

import hashlib
import json
import re
from datetime import date
from pathlib import Path
from typing import Literal

from pydantic import BaseModel, Field, model_validator

#: educational_use: a non-commercial academic project storing a document whose file carries no
#: retrieval restriction, on the project's own stated basis (NOT the publisher's permission). Requires a
#: pinned file hash and is never valid for a file that carries a restriction notice.
LicenseStatus = Literal["permission_pending", "permission_granted", "open_license", "educational_use", "prohibited"]


class LicenseNotConfirmedError(PermissionError):
    """Raised whenever a source may not be stored or embedded. The message says why."""


class SourceManifest(BaseModel):
    """Describes one source document/dataset and the legal basis for using it."""

    source_id: str = Field(pattern=r"^[a-z0-9][a-z0-9-]{1,63}$")
    source_name: str
    edition: str | None = None
    publisher: str | None = None
    #: SHA-256 of the exact file the permission covers; a different file is refused.
    file_sha256: str | None = Field(default=None, pattern=r"^[0-9a-f]{64}$")
    license_status: LicenseStatus = "permission_pending"
    #: e.g. the reference number of the publisher's written permission, or the licence name.
    permission_reference: str | None = None
    permission_confirmed_by: str | None = None
    permission_confirmed_on: date | None = None
    #: Must include "retrieval_storage" for anything to be stored/embedded.
    allowed_uses: list[str] = Field(default_factory=list)
    notes: str | None = None

    @model_validator(mode="after")
    def _granted_needs_evidence(self) -> "SourceManifest":
        if self.license_status == "permission_granted" and not (self.permission_reference and self.permission_confirmed_by and self.permission_confirmed_on):
            raise ValueError("permission_granted requires permission_reference, permission_confirmed_by and permission_confirmed_on")
        if self.license_status == "open_license" and not self.permission_reference:
            raise ValueError("open_license requires permission_reference (the licence name/URL)")
        if self.license_status == "educational_use" and not (self.permission_reference and self.permission_confirmed_on and self.file_sha256):
            raise ValueError("educational_use requires permission_reference (the stated basis), permission_confirmed_on and a pinned file_sha256")
        return self

    @classmethod
    def load(cls, path: Path) -> "SourceManifest":
        return cls.model_validate(json.loads(path.read_text(encoding="utf-8")))


#: Phrases that mark a copyright restriction on storage/reproduction.
_RESTRICTION_PATTERNS = [
    re.compile(r"stored\s+in\s+(a\s+)?retrieval\s*system", re.I),
    re.compile(r"no\s+part\s+of\s+this\s+publication\s+may\s+be\s+reproduced", re.I),
    re.compile(r"without\s+the\s+prior\s+written\s+permission", re.I),
    re.compile(r"all\s+rights\s+reserved", re.I),
]


def detect_restriction_notice(front_matter_pages: list[str]) -> list[str]:
    """Copyright-restriction phrases found in the first pages of a document."""
    text = "\n".join(front_matter_pages)
    found = []
    for pattern in _RESTRICTION_PATTERNS:
        m = pattern.search(text)
        if m:
            found.append(re.sub(r"\s+", " ", m.group(0)))
    return found


def file_sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as fh:
        for block in iter(lambda: fh.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def assert_storage_permitted(manifest: SourceManifest | None, *, restriction_notice: list[str], sha256: str | None) -> None:
    """Fail closed. Storing/embedding is allowed only when the manifest records permission (or an
    open licence) that covers retrieval storage — and, if it pins a file hash, for that exact file.
    A detected restriction notice can only be overridden by recorded written permission."""
    if manifest is None:
        raise LicenseNotConfirmedError("No source manifest was given, so the licence can't be confirmed. Nothing was stored.")
    if manifest.license_status in ("permission_pending", "prohibited"):
        reason = f"Licence status for '{manifest.source_name}' is {manifest.license_status}."
        if restriction_notice:
            reason += f" The document itself says: \"{restriction_notice[0]}\"."
        raise LicenseNotConfirmedError(f"{reason} Nothing was stored or embedded. Record written permission in the manifest first.")
    if restriction_notice and manifest.license_status != "permission_granted":
        raise LicenseNotConfirmedError(
            f"The document carries a copyright restriction (\"{restriction_notice[0]}\"); only recorded written permission "
            "(license_status=permission_granted) allows storing it."
        )
    if manifest.license_status == "educational_use" and (not sha256 or manifest.file_sha256 != sha256):
        raise LicenseNotConfirmedError("educational_use covers only the exact file it pins (SHA-256 missing or different). Nothing was stored.")
    if "retrieval_storage" not in manifest.allowed_uses:
        raise LicenseNotConfirmedError("The recorded permission does not include retrieval_storage. Nothing was stored.")
    if manifest.file_sha256 and sha256 and manifest.file_sha256 != sha256:
        raise LicenseNotConfirmedError("This file does not match the file the permission covers (SHA-256 differs). Nothing was stored.")
