#!/usr/bin/env python3
"""Comprobación de ADR-0001: el estado de los requisitos solo vive en docs/PROJECT_STATUS.md.

Falla si una línea de un Markdown del repositorio (tabla o prosa, también entre
comillas «»), fuera de PROJECT_STATUS.md y de los ADR, contiene a la vez un identificador
de requisito (EXP-1, GH-12, SEC-R3…) y una etiqueta de clasificación del encargo en
singular (No investigado, Investigado, Diseñado, Prototipo, Probado, Validado, Bloqueado,
Descartado). Se revisan docs/, research/ (salvo research/inputs, que es el encargo
literal), clients/, tools/ y los ficheros de la raíz.
Uso: python tools/ci/check_status_tables.py [raíz]
"""
import pathlib
import re
import sys

REQ = re.compile(r"\b(?:EXP|PERF|DOM|OPS|GH)-\d+\b|\b(?:SEC|PWR|STAB)-R\d+\b")
STATUS = re.compile(
    r"(?<![\w-])(?:No investigado|Investigado|Diseñad[oa]|Prototipo|Probad[oa]|Validad[oa]|Bloquead[oa]|Descartad[oa])(?![\w-])"
)
ALLOWED = {"PROJECT_STATUS.md"}
SKIP_DIRS = {"adr", "inputs", "target", "bin", "obj", "node_modules", ".git"}


def main() -> int:
    root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".")
    bad = []
    for p in sorted(root.rglob("*.md")):
        rel = p.relative_to(root)
        if p.name in ALLOWED or SKIP_DIRS.intersection(rel.parts):
            continue
        for n, line in enumerate(p.read_text(encoding="utf-8").splitlines(), 1):
            if REQ.search(line) and STATUS.search(line):
                bad.append(f"{p.relative_to(root)}:{n}: {line.strip()[:120]}")
    if bad:
        print("Estados de requisito fuera de docs/PROJECT_STATUS.md (ADR-0001):")
        print("\n".join(bad))
        return 1
    print("ok: el estado de los requisitos solo está en PROJECT_STATUS.md")
    return 0


if __name__ == "__main__":
    sys.exit(main())
