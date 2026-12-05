"""Símbolo «capas» de Project Genesis: geometría isométrica exacta, separaciones y esquinas iguales.

Placa superior (espacio de trabajo visible), capa media partida en cuadrantes (entornos aislados)
y base naranja (el núcleo protegido). Salida: SVG claro, oscuro, monocromo, icono de app y favicon.
"""
import math
import sys
from pathlib import Path

OUT = Path(sys.argv[1])
A, B = 200.0, 100.0      # semiejes del rombo isométrico (2:1)
CX = 256.0
GAP = 16.0               # separación entre piezas
R = 11.0                 # radio de las esquinas
T = 64.0                 # grosor visible de la base


def inset(poly, d):
    """Desplaza hacia dentro cada lado de un polígono convexo (orden horario en pantalla)."""
    n = len(poly)
    lines = []
    for i in range(n):
        (x1, y1), (x2, y2) = poly[i], poly[(i + 1) % n]
        dx, dy = x2 - x1, y2 - y1
        L = math.hypot(dx, dy)
        nx, ny = -dy / L, dx / L           # normal hacia dentro en orden horario (y hacia abajo)
        lines.append(((x1 + nx * d, y1 + ny * d), (dx, dy)))
    pts = []
    for i in range(n):
        (p, r), (q, s) = lines[i - 1], lines[i]
        den = r[0] * s[1] - r[1] * s[0]
        t = ((q[0] - p[0]) * s[1] - (q[1] - p[1]) * s[0]) / den
        pts.append((p[0] + r[0] * t, p[1] + r[1] * t))
    return pts


def path(poly):
    p = inset(poly, GAP / 2 + R)
    return "M" + " L".join(f"{x:.2f} {y:.2f}" for x, y in p) + " Z"


def rombo(cy):
    return [(CX - A, cy), (CX, cy - B), (CX + A, cy), (CX, cy + B)]


Y0 = 152.0                      # centro de la placa superior
YM = Y0 + B                     # centro de la capa media: bajo la punta de la placa
top = rombo(Y0)
c = (CX, YM)
izq = [(CX - A, YM), (CX - A / 2, YM - B / 2), c, (CX - A / 2, YM + B / 2)]
der = [c, (CX + A / 2, YM - B / 2), (CX + A, YM), (CX + A / 2, YM + B / 2)]
tri_i = [(CX - A / 2, YM + B / 2), c, (CX, YM + B)]
tri_d = [c, (CX + A / 2, YM + B / 2), (CX, YM + B)]
# Base: banda en V; su borde superior coincide con el inferior de la capa media (el hueco lo da inset)
y1 = YM
base = [(CX - A, y1), (CX, y1 + B), (CX + A, y1), (CX + A, y1 + T), (CX, y1 + B + T), (CX - A, y1 + T)]
base_path = inset(base, GAP / 2 + R)

piezas_media = [izq, der, tri_i, tri_d]
alto = y1 + B + T
desp = (512 - (alto - (Y0 - B))) / 2 - (Y0 - B)   # centra en vertical


def svg(c_top, c_mid, c_base, fondo=None, escala=1.0, pad=0.0, rx=0):
    s = 512
    g = f'<g transform="translate({pad} {pad + desp * escala}) scale({escala})" stroke-linejoin="round" stroke-width="{2 * R}">'
    g += f'<path d="{path(top)}" fill="{c_top}" stroke="{c_top}"/>'
    for p in piezas_media:
        g += f'<path d="{path(p)}" fill="{c_mid}" stroke="{c_mid}"/>'
    g += f'<path d="M{" L".join(f"{x:.2f} {y:.2f}" for x, y in base_path)} Z" fill="{c_base}" stroke="{c_base}"/>'
    g += "</g>"
    bg = f'<rect width="{s}" height="{s}" rx="{rx}" fill="{fondo}"/>' if fondo else ""
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {s} {s}" role="img" aria-label="Project Genesis">'
            f"<title>Project Genesis</title>{bg}{g}</svg>\n")


INK, ACC, WHITE = "#141B2D", "#FF5A1F", "#FFFFFF"
OUT.mkdir(parents=True, exist_ok=True)
(OUT / "logo.svg").write_text(svg(INK, INK, ACC))
(OUT / "logo-dark.svg").write_text(svg(WHITE, WHITE, ACC))
(OUT / "logo-mono.svg").write_text(svg(INK, INK, INK))
(OUT / "app-icon.svg").write_text(svg(WHITE, WHITE, ACC, fondo=INK, escala=0.72, pad=512 * 0.14, rx=112))
print("ok", round(desp, 1))
