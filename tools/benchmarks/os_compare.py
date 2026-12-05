#!/usr/bin/env python3
"""Resumen y comparación de OS-1 (Ubuntu frente a Fedora) en Project Genesis.

Lee las carpetas que deja tools/benchmarks/linux/measure-idle.sh (contexto.json
y muestras.csv). Las agrupa por distribución (`distro_id` de contexto.json) y
aplica los criterios numéricos de OS-1 de docs/TEST_PLAN.md §2.1:

  reposo      OS-1a, OS-1b y OS-1d. Por pasada: potencia media tras descartar
              el calentamiento, CPU ocupada, interrupciones y cambios de
              contexto por segundo y mediana de la memoria usada.
              - Punto 2: la otra distribución gana en consumo si consume menos
                que la de referencia por el mayor de 0,5 W o el 5 % y los
                rangos de las pasadas no se solapan.
              - Memoria: solo decide si la diferencia es ≥ 500 MiB.
  suspension  OS-1e. Las carpetas de una distribución, ordenadas por hora de
              inicio, se emparejan de dos en dos (antes y después de
              suspender). Se calcula el drenaje en %/h y los fallos.
              - Punto 3: la otra gana si tiene menos fallos o drena al menos
                0,5 %/h menos.

Las pasadas marcadas como no válidas (cargador, RTX en el bus…) se listan pero
no cuentan. El script no decide el cambio de distribución: los eliminatorios y
los puntos 1, 4 y 5 se valoran a mano, y el cambio es una decisión del
propietario (D9).

Solo lee las carpetas indicadas; no escribe nada salvo en la salida estándar.

Uso:
  python os_compare.py reposo resultados/ubuntu-r1 resultados/fedora-r1 ...
  python os_compare.py suspension --formato json resultados/susp-*

Requiere Python 3.10 o posterior, sin dependencias externas.
"""

from __future__ import annotations

import argparse
import csv
import json
import statistics
import sys
from dataclasses import asdict, dataclass, field
from datetime import datetime
from pathlib import Path

DESCARTE_S = 300
MARGEN_POTENCIA_MW = 500
MARGEN_POTENCIA_REL = 0.05
MARGEN_MEMORIA_KIB = 500 * 1024
MARGEN_DRENAJE_PCT_H = 0.5


class ErrorDatos(Exception):
    """Una carpeta no tiene el formato de measure-idle.sh."""


@dataclass
class Pasada:
    carpeta: str
    distro: str
    etiqueta: str
    inicio: str
    valida: bool
    avisos: list[str]
    muestras: int
    potencia_mw: float | None = None
    cpu_ocupada_pct: float | None = None
    interrupciones_s: float | None = None
    ctxt_s: float | None = None
    mem_usada_kib: float | None = None
    epp: str | None = None
    platform_profile: str | None = None
    kernel: str | None = None


def _entero(v: str) -> int | None:
    v = (v or "").strip()
    return int(v) if v.isdigit() else None


def leer_carpeta(ruta: Path) -> tuple[dict, list[dict]]:
    ctx_f, csv_f = ruta / "contexto.json", ruta / "muestras.csv"
    if not ctx_f.is_file() or not csv_f.is_file():
        raise ErrorDatos(f"{ruta}: falta contexto.json o muestras.csv")
    try:
        ctx = json.loads(ctx_f.read_text(encoding="utf-8"))
    except json.JSONDecodeError as e:
        raise ErrorDatos(f"{ctx_f}: JSON no válido ({e})") from e
    with csv_f.open(encoding="utf-8", newline="") as f:
        filas = list(csv.DictReader(f))
    if not filas or "t_ms" not in filas[0]:
        raise ErrorDatos(f"{csv_f}: sin muestras o sin cabecera")
    return ctx, filas


def resumir_reposo(ruta: Path, descarte_s: int = DESCARTE_S) -> Pasada:
    ctx, filas = leer_carpeta(ruta)
    p = Pasada(
        carpeta=str(ruta),
        distro=str(ctx.get("distro_id") or "desconocida"),
        etiqueta=str(ctx.get("etiqueta") or ""),
        inicio=str(ctx.get("inicio_utc") or ""),
        valida=bool(ctx.get("valida")),
        avisos=list(ctx.get("avisos") or []),
        muestras=len(filas),
        epp=ctx.get("epp_cpu0"),
        platform_profile=ctx.get("platform_profile"),
        kernel=ctx.get("kernel"),
    )
    usadas = [f for f in filas if (_entero(f["t_ms"]) or 0) >= descarte_s * 1000]
    if len(usadas) < 2:
        p.valida = False
        p.avisos.append(f"Menos de 2 muestras tras descartar {descarte_s} s.")
        return p

    pot = [v for v in (_entero(f["potencia_mw"]) for f in usadas) if v is not None]
    if pot:
        p.potencia_mw = statistics.fmean(pot)
    mem = [v for v in (_entero(f["mem_usada_kib"]) for f in usadas) if v is not None]
    if mem:
        p.mem_usada_kib = statistics.median(mem)

    a, b = usadas[0], usadas[-1]
    dt = ((_entero(b["t_ms"]) or 0) - (_entero(a["t_ms"]) or 0)) / 1000
    ct = [_entero(x["cpu_total"]) for x in (a, b)]
    ci = [_entero(x["cpu_inactiva"]) for x in (a, b)]
    if None not in ct and None not in ci and ct[1] > ct[0]:
        p.cpu_ocupada_pct = 100 * (1 - (ci[1] - ci[0]) / (ct[1] - ct[0]))
    if dt > 0:
        it = [_entero(x["interrupciones"]) for x in (a, b)]
        cx = [_entero(x["ctxt"]) for x in (a, b)]
        if None not in it:
            p.interrupciones_s = (it[1] - it[0]) / dt
        if None not in cx:
            p.ctxt_s = (cx[1] - cx[0]) / dt
    return p


@dataclass
class Grupo:
    distro: str
    pasadas: int
    potencia_media_mw: float | None
    potencia_min_mw: float | None
    potencia_max_mw: float | None
    mem_usada_kib: float | None
    cpu_ocupada_pct: float | None
    interrupciones_s: float | None
    ctxt_s: float | None


def _media(vals: list[float | None]) -> float | None:
    v = [x for x in vals if x is not None]
    return statistics.fmean(v) if v else None


def agrupar(pasadas: list[Pasada]) -> dict[str, Grupo]:
    por: dict[str, list[Pasada]] = {}
    for p in pasadas:
        if p.valida:
            por.setdefault(p.distro, []).append(p)
    grupos = {}
    for d, ps in sorted(por.items()):
        pots = [p.potencia_mw for p in ps if p.potencia_mw is not None]
        grupos[d] = Grupo(
            distro=d,
            pasadas=len(ps),
            potencia_media_mw=statistics.fmean(pots) if pots else None,
            potencia_min_mw=min(pots) if pots else None,
            potencia_max_mw=max(pots) if pots else None,
            mem_usada_kib=_media([p.mem_usada_kib for p in ps]),
            cpu_ocupada_pct=_media([p.cpu_ocupada_pct for p in ps]),
            interrupciones_s=_media([p.interrupciones_s for p in ps]),
            ctxt_s=_media([p.ctxt_s for p in ps]),
        )
    return grupos


@dataclass
class Criterio:
    nombre: str
    a_favor_de_la_otra: bool
    detalle: str


def criterios_reposo(ref: Grupo, otra: Grupo) -> list[Criterio]:
    out = []
    if None in (ref.potencia_media_mw, otra.potencia_media_mw):
        out.append(Criterio("consumo (punto 2)", False, "falta potencia en alguna de las dos"))
    else:
        dif = ref.potencia_media_mw - otra.potencia_media_mw
        umbral = max(MARGEN_POTENCIA_MW, MARGEN_POTENCIA_REL * ref.potencia_media_mw)
        sin_solape = otra.potencia_max_mw < ref.potencia_min_mw
        gana = dif >= umbral and sin_solape
        out.append(Criterio(
            "consumo (punto 2)", gana,
            f"{otra.distro} consume {dif:+.0f} mW menos que {ref.distro} "
            f"(umbral {umbral:.0f} mW; rangos {'sin' if sin_solape else 'con'} solape)",
        ))
    if None in (ref.mem_usada_kib, otra.mem_usada_kib):
        out.append(Criterio("memoria (OS-1b)", False, "falta memoria en alguna de las dos"))
    else:
        dif = ref.mem_usada_kib - otra.mem_usada_kib
        out.append(Criterio(
            "memoria (OS-1b)", dif >= MARGEN_MEMORIA_KIB,
            f"{otra.distro} usa {dif / 1024:+.0f} MiB menos (umbral {MARGEN_MEMORIA_KIB // 1024} MiB)",
        ))
    return out


@dataclass
class Suspension:
    distro: str
    ciclos: int
    fallos: int
    drenaje_pct_h: float | None
    ciclos_detalle: list[dict] = field(default_factory=list)


def _instante(ctx: dict) -> datetime:
    try:
        return datetime.strptime(str(ctx.get("inicio_utc")), "%Y-%m-%dT%H:%M:%SZ")
    except ValueError as e:
        raise ErrorDatos(f"inicio_utc no válido: {ctx.get('inicio_utc')!r}") from e


def resumir_suspension(carpetas: list[Path]) -> dict[str, Suspension]:
    por: dict[str, list[tuple[datetime, dict, dict]]] = {}
    for c in carpetas:
        ctx, filas = leer_carpeta(c)
        por.setdefault(str(ctx.get("distro_id") or "desconocida"), []).append((_instante(ctx), ctx, filas[0]))
    res = {}
    for d, lst in sorted(por.items()):
        lst.sort(key=lambda x: x[0])
        if len(lst) % 2:
            raise ErrorDatos(f"{d}: número impar de muestras de suspensión ({len(lst)})")
        ciclos, drenajes, fallos = [], [], 0
        for (t0, c0, f0), (t1, c1, f1) in zip(lst[0::2], lst[1::2]):
            horas = (t1 - t0).total_seconds() / 3600
            e0, e1 = _entero(f0["energia_uwh"]), _entero(f1["energia_uwh"])
            llena = c0.get("bateria_energia_llena_uwh")
            fa0, fa1 = c0.get("suspensiones_fallidas"), c1.get("suspensiones_fallidas")
            fallo = isinstance(fa0, int) and isinstance(fa1, int) and fa1 > fa0
            fallos += int(fallo)
            dren = None
            if horas > 0 and None not in (e0, e1) and isinstance(llena, int) and llena > 0:
                dren = 100 * (e0 - e1) / llena / horas
                drenajes.append(dren)
            ciclos.append({"inicio": c0.get("inicio_utc"), "horas": round(horas, 3),
                           "drenaje_pct_h": None if dren is None else round(dren, 3), "fallo": fallo})
        res[d] = Suspension(d, len(ciclos), fallos, statistics.fmean(drenajes) if drenajes else None, ciclos)
    return res


def criterio_suspension(ref: Suspension, otra: Suspension) -> Criterio:
    if otra.fallos < ref.fallos:
        return Criterio("suspensión (punto 3)", True, f"{otra.distro}: {otra.fallos} fallos frente a {ref.fallos}")
    if None in (ref.drenaje_pct_h, otra.drenaje_pct_h):
        return Criterio("suspensión (punto 3)", False, "falta drenaje en alguna de las dos")
    dif = ref.drenaje_pct_h - otra.drenaje_pct_h
    return Criterio(
        "suspensión (punto 3)", otra.fallos <= ref.fallos and dif >= MARGEN_DRENAJE_PCT_H,
        f"{otra.distro} drena {dif:+.2f} %/h menos (umbral {MARGEN_DRENAJE_PCT_H} %/h); "
        f"fallos {otra.fallos} frente a {ref.fallos}",
    )


def _elige(nombres: list[str], ref: str) -> tuple[str, str] | None:
    if ref in nombres and len(nombres) == 2:
        return ref, next(n for n in nombres if n != ref)
    return None


def _f(v: float | None, fmt: str) -> str:
    return "—" if v is None else format(v, fmt)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Resumen y criterios numéricos de OS-1.")
    ap.add_argument("modo", choices=["reposo", "suspension"])
    ap.add_argument("carpetas", nargs="+", type=Path)
    ap.add_argument("--referencia", default="ubuntu", help="distribución de referencia (por defecto ubuntu)")
    ap.add_argument("--descarte", type=int, default=DESCARTE_S, help="segundos de calentamiento que se descartan")
    ap.add_argument("--formato", choices=["texto", "json"], default="texto")
    a = ap.parse_args(argv)

    try:
        if a.modo == "reposo":
            pasadas = [resumir_reposo(c, a.descarte) for c in a.carpetas]
            grupos = agrupar(pasadas)
            par = _elige(list(grupos), a.referencia)
            crit = criterios_reposo(grupos[par[0]], grupos[par[1]]) if par else []
            datos = {"pasadas": [asdict(p) for p in pasadas],
                     "grupos": {k: asdict(v) for k, v in grupos.items()},
                     "criterios": [asdict(c) for c in crit]}
        else:
            susp = resumir_suspension(a.carpetas)
            par = _elige(list(susp), a.referencia)
            crit = [criterio_suspension(susp[par[0]], susp[par[1]])] if par else []
            datos = {"grupos": {k: asdict(v) for k, v in susp.items()},
                     "criterios": [asdict(c) for c in crit]}
    except ErrorDatos as e:
        print(f"error: {e}", file=sys.stderr)
        return 2

    if a.formato == "json":
        print(json.dumps(datos, ensure_ascii=False, indent=2))
        return 0

    if a.modo == "reposo":
        for p in pasadas:
            estado = "válida" if p.valida else "NO VÁLIDA: " + "; ".join(p.avisos)
            print(f"{p.carpeta}  {p.distro}  {p.etiqueta}  {_f(p.potencia_mw, '.0f')} mW  "
                  f"CPU {_f(p.cpu_ocupada_pct, '.2f')} %  {_f(p.interrupciones_s, '.0f')} int/s  "
                  f"EPP {p.epp}  perfil {p.platform_profile}  ({estado})")
        print()
        for g in grupos.values():
            print(f"{g.distro}: {g.pasadas} pasada(s), {_f(g.potencia_media_mw, '.0f')} mW "
                  f"[{_f(g.potencia_min_mw, '.0f')}–{_f(g.potencia_max_mw, '.0f')}], "
                  f"memoria {_f(None if g.mem_usada_kib is None else g.mem_usada_kib / 1024, '.0f')} MiB, "
                  f"CPU {_f(g.cpu_ocupada_pct, '.2f')} %, {_f(g.interrupciones_s, '.0f')} int/s, "
                  f"{_f(g.ctxt_s, '.0f')} ctxt/s")
    else:
        for s in susp.values():
            print(f"{s.distro}: {s.ciclos} ciclo(s), {s.fallos} fallo(s), drenaje {_f(s.drenaje_pct_h, '.2f')} %/h")
    print()
    if not crit:
        print(f"Sin comparación: hacen falta exactamente dos distribuciones con pasadas válidas, una de ellas «{a.referencia}».")
    for c in crit:
        print(f"{'A FAVOR DE LA OTRA' if c.a_favor_de_la_otra else 'sin diferencia decisiva'}  {c.nombre}: {c.detalle}")
    print("Los eliminatorios y los puntos 1, 4 y 5 de OS-1 se valoran a mano; el cambio de base lo decide el propietario (D9).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
