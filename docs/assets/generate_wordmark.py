"""Logotipo horizontal de Project Genesis: símbolo de capas + «Genesis» en Plus Jakarta Sans
ExtraBold (OFL), convertido a trazos para que se vea igual en cualquier sitio."""
import re
import sys
from pathlib import Path

from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont

FUENTE, ASSETS = Path(sys.argv[1]), Path(sys.argv[2])
TEXTO, PESO, TRACKING = "Genesis", 800, -0.015

f = instantiateVariableFont(TTFont(FUENTE), {"wght": PESO})
upm = f["head"].unitsPerEm
cap = f["OS/2"].sCapHeight
cmap, gs, hmtx = f.getBestCmap(), f.getGlyphSet(), f["hmtx"]

# Kerning por pares del GPOS (formato 1 y 2), si lo hay
kern = {}
try:
    for lk in f["GPOS"].table.LookupList.Lookup:
        for st in lk.SubTable:
            st = getattr(st, "ExtSubTable", st)
            if getattr(st, "Format", None) == 1 and hasattr(st, "PairSet"):
                for g1, ps in zip(st.Coverage.glyphs, st.PairSet):
                    for pv in ps.PairValueRecord:
                        v = getattr(pv.Value1, "XAdvance", 0) or 0
                        if v:
                            kern[(g1, pv.SecondGlyph)] = v
            elif getattr(st, "Format", None) == 2 and hasattr(st, "Class1Record"):
                c1 = st.ClassDef1.classDefs
                c2 = st.ClassDef2.classDefs
                for g1 in st.Coverage.glyphs:
                    rec = st.Class1Record[c1.get(g1, 0)]
                    for g2 in set(cmap.values()):
                        v = getattr(rec.Class2Record[c2.get(g2, 0)].Value1, "XAdvance", 0) or 0
                        if v and (g1, g2) not in kern:
                            kern[(g1, g2)] = v
except KeyError:
    pass

# Símbolo: el <g> de logo.svg (caja 512) y su caja visible
logo = (ASSETS / "logo.svg").read_text()
grupo = re.search(r"(<g .*</g>)", logo).group(1)
MX0, MY0, MX1, MY1 = 62.0, 84.0, 450.0, 428.0
alto_marca = MY1 - MY0
s = 0.60 * alto_marca / cap                     # mayúsculas al 60 % de la altura del símbolo
base = (MY0 + MY1) / 2 + cap * s / 2            # mayúsculas centradas con el símbolo
x = MX1 + 0.20 * (MX1 - MX0)

trazos = []
nombres = [cmap[ord(ch)] for ch in TEXTO]
for i, g in enumerate(nombres):
    pen = SVGPathPen(gs)
    gs[g].draw(TransformPen(pen, (s, 0, 0, -s, x, base)))
    trazos.append(pen.getCommands())
    x += (hmtx[g][0] + TRACKING * upm + (kern.get((g, nombres[i + 1]), 0) if i + 1 < len(nombres) else 0)) * s
ancho = x - TRACKING * upm * s
pad = 24
vb = f"{MX0 - pad:.1f} {MY0 - pad:.1f} {ancho - MX0 + 2 * pad:.1f} {alto_marca + 2 * pad:.1f}"


def svg(c_texto, marca):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{vb}" role="img" aria-label="Project Genesis">'
            f"<title>Project Genesis</title>{marca}"
            f'<path fill="{c_texto}" d="{" ".join(trazos)}"/></svg>\n')


oscuro = grupo.replace("#141B2D", "#FFFFFF")
(ASSETS / "wordmark.svg").write_text(svg("#141B2D", grupo), newline="\n")
(ASSETS / "wordmark-dark.svg").write_text(svg("#FFFFFF", oscuro), newline="\n")
print("viewBox", vb, "pares de kerning", len(kern))
