"""Draws docs/assets/roadmap.svg from the milestone data below.

Keep the data in sync with ROADMAP.md (which follows docs/PROJECT_STATUS.md).
Run: python -I docs/assets/generate_roadmap.py
"""
from html import escape
from pathlib import Path

SYNC = "2026-12-05"
INK, MUTED, LINE = "#141B2D", "#64748B", "#CBD5E1"
STATUS = {  # key: (label colour, fill, outline dashed?)
    "done": ("#15803D", "#15803D", False),
    "progress": ("#C2410C", "#FF5A1F", False),
    "prototype": ("#4338CA", "#4F46E5", False),
    "designed": ("#64748B", "#94A3B8", True),
}

# (number, title, tracks, status key, status text, done, total, gate/exit line)
ROWS = [
    ("A · Prove it on the G14", [
        (0, "Consolidation", "S", "progress", "In progress", 10, 13, "Baselines + gate thresholds next"),
        (1, "G14 audit", "H", "done", "Done", 3, 3, "GPU-0 passed (current BIOS)"),
        (2, "Hardware management", "HS", "progress", "Second round pending", 2, 4, "Gates HW-2…HW-6, PWR-1/2"),
        (3, "Graphics virtualization", "H", "progress", "In progress", 1, 3, "GPU-2 decides the fallback"),
        (5, "GPU and power", "H", "prototype", "Prepared, not tested", 0, 3, "Gates G2 · G3 · G4"),
    ]),
    ("B · Build the platform (in parallel)", [
        (4, "Visible Windows", "H", "progress", "First version on the G14", 1, 5, "Gates EXP-1, STAB-5"),
        (6, "Orchestrator", "S", "prototype", "Logic prototype", 0, 1, "libvirt integration"),
        (7, "Compartmentalization", "SH", "designed", "Designed", 0, 2, "Gate G1 isolation"),
        (8, "Windows integration", "SH", "designed", "Designed", 0, 2, "Gates EXP-3…5, EXP-9"),
        (9, "Integrated G-Helper", "SH", "prototype", "Software prototype", 0, 3, "Gate G5 G-Helper"),
    ]),
    ("C · Harden and ship", [
        (10, "Hardening", "SH", "designed", "Designed", 0, 2, "SEC-3, SEC-4 + review"),
        (11, "Real use", "H", "designed", "Not started", 0, 1, "One-week endurance (STAB-6)"),
        (12, "Installable distro", "S", "designed", "Not started, on purpose", 0, 1, "Only once the architecture holds"),
        ("R", "Own lean host OS", "S", "designed", "Research, not started", 0, 1, "Would replace Ubuntu Server"),
    ]),
]
BLOCKERS = [
    ("RTX alone in its IOMMU group", "Passed (current BIOS)", "#15803D"),
    ("RTX reset and reuse (GPU-2)", "Not measured", MUTED),
    ("Battery with no physical GPU", "Not measured", MUTED),
    ("Sleep with the RTX in a VM", "Not measured", MUTED),
    ("Power limits via sysfs (HW-2)", "First look unfavourable", "#B45309"),
    ("Looking Glass at 120 Hz", "Not measured", MUTED),
]

W, X0, CW, CH, GAP = 1200, 44, 196, 150, 33
ROW_Y = [150, 370, 590]
out = []
t = lambda x, y, s, size=12, w=400, fill=INK, anchor="start", extra="": out.append(
    f'<text x="{x}" y="{y}" font-size="{size}" font-weight="{w}" fill="{fill}" text-anchor="{anchor}"{extra}>{escape(s)}</text>')

# Header and legend
t(X0, 52, "Project Genesis · roadmap", 24, 700)
t(X0, 76, f"Synchronized with docs/PROJECT_STATUS.md on {SYNC} · nothing is validated yet", 12.5, fill=MUTED)
LEYENDA = [("done", "Done"), ("progress", "In progress"), ("prototype", "Prototype / prepared"), ("designed", "Designed / not started")]
lx = W - X0 - sum(18 + len(lb) * 7.0 + 18 for _, lb in LEYENDA) + 18
for key, label in LEYENDA:
    col, fill, dashed = STATUS[key]
    dash = ' stroke-dasharray="3 2"' if dashed else ""
    out.append(f'<circle cx="{lx + 6:.1f}" cy="{47}" r="6" fill="{"#fff" if dashed else fill}" stroke="{fill}" stroke-width="2"{dash}/>')
    t(round(lx + 18, 1), 51, label, 12, 500)
    lx += 18 + len(label) * 7.0 + 18
t(W - X0, 76, "S = portable software track · H = needs the G14 hardware", 12, fill=MUTED, anchor="end")

centros = []
for (titulo, cards), y in zip(ROWS, ROW_Y):
    t(X0, y - 14, titulo.upper(), 11.5, 700, MUTED, extra=' letter-spacing="1.2"')
    xs = [X0 + i * (CW + GAP) for i in range(len(cards))]
    if len(cards) > 1:
        out.append(f'<line x1="{xs[0] + CW / 2}" y1="{y + 75}" x2="{xs[-1] + CW / 2}" y2="{y + 75}" stroke="{LINE}" stroke-width="2"/>')
    fila = []
    for x, (n, name, tracks, key, stxt, done, total, gate) in zip(xs, cards):
        col, fill, dashed = STATUS[key]
        dash = ' stroke-dasharray="5 4"' if dashed else ""
        out.append(f'<rect x="{x}" y="{y}" width="{CW}" height="{CH}" rx="14" fill="#fff" stroke="{fill if not dashed else LINE}" stroke-width="{2 if not dashed else 1.5}"{dash}/>')
        out.append(f'<circle cx="{x + 28}" cy="{y + 30}" r="17" fill="{"#fff" if dashed else fill}" stroke="{fill}" stroke-width="2"{"" if not dashed else " stroke-dasharray=\"3 2\""}/>')
        t(x + 28, y + 35, str(n), 14, 700, "#fff" if not dashed else MUTED, "middle")
        tx = x + CW - 14
        for tr in reversed(tracks):
            out.append(f'<rect x="{tx - 20}" y="{y + 20}" width="20" height="20" rx="6" fill="#F1F5F9" stroke="#E2E8F0"/>')
            t(tx - 10, y + 34, tr, 11, 700, "#334155", "middle")
            tx -= 25
        t(x + 16, y + 70, name, 14.5, 700)
        t(x + 16, y + 89, stxt, 12, 600, col)
        out.append(f'<rect x="{x + 16}" y="{y + 101}" width="{CW - 32}" height="6" rx="3" fill="#EEF2F7"/>')
        if done:
            out.append(f'<rect x="{x + 16}" y="{y + 101}" width="{(CW - 32) * done / total:.1f}" height="6" rx="3" fill="{fill}"/>')
        t(x + 16, y + 123, f"{done} / {total} items", 11, 500, MUTED)
        t(x + 16, y + 140, gate, 11, 500, "#334155")
        fila.append((x + CW / 2, y))
    centros.append(fila)

# Row-to-row connectors; the first one carries the architecture decision
for i in range(len(centros) - 1):
    (xa, ya), (xb, yb) = centros[i][-1], centros[i + 1][0]
    ym = yb - 44  # the arrow skirts the left margin so it never crosses the row label
    out.append(f'<path d="M{xa} {ya + CH} V{ym} H{X0 - 22} V{yb + CH / 2} H{X0 - 4}" fill="none" stroke="{LINE}" stroke-width="2" marker-end="url(#flecha)"/>')
    if i == 0:
        out.append(f'<rect x="{xa - 9}" y="{ym - 9}" width="18" height="18" transform="rotate(45 {xa} {ym})" fill="#FF5A1F"/>')
        t(xa - 20, ym - 8, "Architecture decision: G2 performance · G3 lid and sleep · G4 battery", 12, 700, "#C2410C", "end")

# Fallback note under row C
fx, fy = X0, ROW_Y[2] + CH + 22
out.append(f'<rect x="{fx}" y="{fy}" width="{W - 2 * X0}" height="62" rx="14" fill="#FFF7ED" stroke="#FDBA74" stroke-dasharray="5 4"/>')
t(fx + 20, fy + 26, "If a blocking gate fails: Architecture F", 14, 700, "#9A3412")
t(fx + 20, fy + 47, "Native Windows with Hyper-V stays the desktop; Work, AI agents and the vault move to another machine behind the same broker (ARCHITECTURE.md §5).", 12.5, 400, "#7C2D12")

# Blockers
by = fy + 62 + 52
t(X0, by - 14, "BLOCKERS THAT COULD INVALIDATE THE PROJECT", 11.5, 700, MUTED, extra=' letter-spacing="1.2"')
bw = (W - 2 * X0 - 5 * 12) / 6
for k, (name, st, col) in enumerate(BLOCKERS):
    x = X0 + k * (bw + 12)
    out.append(f'<rect x="{x:.1f}" y="{by}" width="{bw:.1f}" height="58" rx="10" fill="#F8FAFC" stroke="#E2E8F0"/>')
    t(x + 12, by + 24, name, 11.5, 700)
    out.append(f'<circle cx="{x + 16:.1f}" cy="{by + 41}" r="4" fill="{col}"/>')
    t(x + 26, by + 45, st, 11.5, 600, col)

H = by + 58 + 30
svg = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}" width="{W}" height="{H}" role="img" '
       f'aria-labelledby="rt rd" font-family="Plus Jakarta Sans, Inter, Segoe UI, system-ui, sans-serif">'
       f'<title id="rt">Project Genesis roadmap</title>'
       f'<desc id="rd">Milestones 0 to 12 in three phases with their status on {SYNC}, the architecture decision gates and the blockers.</desc>'
       f'<defs><marker id="flecha" viewBox="0 0 10 10" refX="8" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">'
       f'<path d="M0 0 L10 5 L0 10 Z" fill="{LINE}"/></marker></defs>'
       f'<rect width="{W}" height="{H}" rx="18" fill="#FFFFFF"/>' + "".join(out) + "</svg>\n")
Path(__file__).with_name("roadmap.svg").write_text(svg, encoding="utf-8", newline="\n")
print("roadmap.svg", W, "x", H)
