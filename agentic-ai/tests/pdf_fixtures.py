"""Builds small, valid text PDFs for ingestion tests (no third-party writer needed). Every document
built here is synthetic: medicine names and figures are invented and are NOT clinical data."""


def _escape(text: str) -> str:
    return text.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")


def build_pdf(pages: list[list[str]]) -> bytes:
    objects: dict[int, bytes] = {
        1: b"<< /Type /Catalog /Pages 2 0 R >>",
        3: b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    }
    kids: list[int] = []
    next_id = 4
    for lines in pages:
        page_id, content_id = next_id, next_id + 1
        next_id += 2
        kids.append(page_id)
        body = "BT /F1 11 Tf 14 TL 50 800 Td " + " ".join(f"({_escape(line)}) Tj T*" for line in lines) + " ET"
        data = body.encode("latin-1")
        objects[content_id] = b"<< /Length %d >>\nstream\n" % len(data) + data + b"\nendstream"
        objects[page_id] = (
            f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 3 0 R >> >> /Contents {content_id} 0 R >>"
        ).encode()
    objects[2] = f"<< /Type /Pages /Kids [{' '.join(f'{k} 0 R' for k in kids)}] /Count {len(kids)} >>".encode()

    out = bytearray(b"%PDF-1.4\n")
    offsets: dict[int, int] = {}
    for oid in sorted(objects):
        offsets[oid] = len(out)
        out += f"{oid} 0 obj\n".encode() + objects[oid] + b"\nendobj\n"
    xref = len(out)
    size = max(objects) + 1
    out += f"xref\n0 {size}\n".encode() + b"0000000000 65535 f \n"
    for oid in range(1, size):
        out += f"{offsets[oid]:010d} 00000 n \n".encode()
    out += f"trailer\n<< /Size {size} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()
    return bytes(out)


COPYRIGHT_PAGE = [
    "(c) 2020, Example Formulary Commission",
    "All rights reserved",
    "No part of this publication may be reproduced, stored in retrieval system/ transmitted in any form",
    "without the prior written permission of the Example Formulary Commission.",
]

#: A synthetic formulary: front matter, then monographs laid out like the NFI. Page 3 ends mid-field
#: so the parser has to carry a field across a page break.
SYNTHETIC_FORMULARY = [
    ["Example National Formulary", "Test Edition"],
    COPYRIGHT_PAGE,
    [
        "Examplamide*",
        "Indications; Example condition one.",
        "Schedule H",
        "Dosage form; Tablets 10 mg, 20 mg.",
        "Dose; Oral: Adult -- 10 mg once daily (max. 40 mg daily).",
        "Contraindications; Example contraindication.",
        "Adverse effects; Nausea, dizziness, headache, and",
    ],
    [
        "occasional rash.",
        "Testoprazole + Fixturol",
        "Indications; Example condition two.",
        "Dose; Oral: 1 tablet twice daily.",
        "Precautions; Example precaution.",
    ],
]
