#!/usr/bin/env python3
"""Métricas de frametime a partir de CSV de PresentMon (Project Genesis).

Lee capturas de PresentMon 1.x (columna MsBetweenPresents) y 2.x
(MsBetweenPresents o FrameTime) y calcula, por fichero:

  - FPS medios = frames / tiempo total.
  - Percentiles de frametime p50, p95, p99 y p99,9 (método del rango más
    cercano: siempre un frametime observado).
  - 1 % low y 0,1 % low con las dos definiciones habituales:
      (a) «percentil»: FPS del percentil 99 o 99,9 del frametime
          (1000 / p99 y 1000 / p99,9);
      (b) «media»: FPS medios del 1 % o del 0,1 % de frames más lentos,
          calculados igual que los FPS medios (frames / tiempo de esos frames,
          es decir, 1000 / media de su frametime). Si el número de frames no da
          un entero, se redondea hacia arriba (al menos 1 frame).
  - Tirones: frames con frametime > 2 × la mediana (p50).

El prototipo research/inputs/B-g14-virtualizacion/lab/frames.cjs solo daba la
definición (b) del 1 % low y no daba el 0,1 %. Aquí salen las dos, porque las
herramientas de medida no se ponen de acuerdo y la diferencia puede ser grande.

Solo lee los CSV indicados; no escribe nada salvo en la salida estándar.
Alimenta BASE-2 y GPU-7 de docs/TEST_PLAN.md (puerta G2).

Uso:
  python frametime.py captura.csv
  python frametime.py --proceso juego.exe --recorte 5 --formato json c1.csv c2.csv

Requiere Python 3.10 o posterior, sin dependencias externas.
"""

from __future__ import annotations

import argparse
import csv
import json
import math
import sys
from dataclasses import dataclass, field
from decimal import Decimal
from pathlib import Path

VERSION = "0.1.0"

# Por orden de preferencia. MsBetweenPresents se prefiere porque existe en 1.x y
# en 2.x, y así BASE-2 (nativo) y GPU-7 (VM) se comparan con la misma métrica.
FRAMETIME_COLUMNS = ("MsBetweenPresents", "FrameTime", "msBetweenPresents")
PERCENTILES = ("50", "95", "99", "99.9")


class FrametimeError(Exception):
    """Error de datos o de uso que se comunica al usuario."""


@dataclass
class Captura:
    ruta: str
    columna: str
    frametimes_ms: list[float]
    descartados: int = 0
    procesos: dict[str, int] = field(default_factory=dict)
    filtro: str | None = None
    recortados: int = 0


def detectar_columna(cabecera: list[str], forzada: str | None = None) -> str:
    """Devuelve el nombre real de la columna de frametime de la cabecera."""
    por_minusculas = {c.strip().lower(): c for c in cabecera}
    if forzada:
        real = por_minusculas.get(forzada.strip().lower())
        if real is None:
            raise FrametimeError(f"la columna «{forzada}» no está en el CSV")
        return real
    for candidata in FRAMETIME_COLUMNS:
        real = por_minusculas.get(candidata.lower())
        if real is not None:
            return real
    raise FrametimeError(
        "no se encuentra ninguna columna de frametime ("
        + ", ".join(FRAMETIME_COLUMNS[:2])
        + "); ¿es un CSV de PresentMon?"
    )


def _columna_opcional(cabecera: list[str], nombre: str) -> str | None:
    for c in cabecera:
        if c.strip().lower() == nombre.lower():
            return c
    return None


def _clave_proceso(fila: dict[str, str], col_app: str | None, col_pid: str | None) -> str:
    app = (fila.get(col_app) or "").strip() if col_app else ""
    pid = (fila.get(col_pid) or "").strip() if col_pid else ""
    if app and pid:
        return f"{app} (PID {pid})"
    return app or (f"PID {pid}" if pid else "(desconocido)")


def _coincide(filtro: str, fila: dict[str, str], col_app: str | None, col_pid: str | None) -> bool:
    f = filtro.strip().lower()
    if col_pid and f.isdigit():
        return (fila.get(col_pid) or "").strip() == f
    if not col_app:
        return False
    app = (fila.get(col_app) or "").strip().lower()
    return app == f or app == f + ".exe" or app.removesuffix(".exe") == f


def leer_csv(ruta: str | Path, proceso: str | None = None, columna: str | None = None) -> Captura:
    """Lee un CSV de PresentMon y devuelve los frametimes válidos (ms > 0)."""
    ruta = Path(ruta)
    try:
        fichero = ruta.open(encoding="utf-8-sig", newline="")
    except OSError as e:
        raise FrametimeError(f"no se puede abrir {ruta}: {e.strerror or e}") from e
    with fichero:
        lector = csv.DictReader(fichero)
        cabecera = lector.fieldnames or []
        if not cabecera:
            raise FrametimeError(f"{ruta}: el CSV está vacío")
        col = detectar_columna(cabecera, columna)
        col_app = _columna_opcional(cabecera, "Application")
        col_pid = _columna_opcional(cabecera, "ProcessID")
        filas = list(lector)

    procesos: dict[str, int] = {}
    for fila in filas:
        clave = _clave_proceso(fila, col_app, col_pid)
        procesos[clave] = procesos.get(clave, 0) + 1

    if proceso is None and len(procesos) > 1:
        lista = ", ".join(f"{k}: {v} filas" for k, v in sorted(procesos.items(), key=lambda kv: -kv[1]))
        raise FrametimeError(
            f"{ruta}: hay varios procesos en la captura ({lista}). "
            "Elige uno con --proceso NOMBRE o --proceso PID."
        )

    valores: list[float] = []
    descartados = 0
    for fila in filas:
        if proceso is not None and not _coincide(proceso, fila, col_app, col_pid):
            continue
        texto = (fila.get(col) or "").strip()
        try:
            v = float(texto)
        except ValueError:
            descartados += 1
            continue
        if not math.isfinite(v) or v <= 0:
            descartados += 1
            continue
        valores.append(v)

    if proceso is not None and not valores and descartados == 0:
        raise FrametimeError(f"{ruta}: ningún frame del proceso «{proceso}»")
    return Captura(str(ruta), col, valores, descartados, procesos, proceso)


def recortar(frametimes_ms: list[float], segundos: float) -> list[float]:
    """Quita los frames que terminan dentro de los primeros `segundos`.

    El tiempo se reconstruye sumando los frametimes desde el primer frame
    válido, así no depende de la columna de tiempo de cada versión de PresentMon.
    """
    if segundos <= 0:
        return list(frametimes_ms)
    limite = segundos * 1000.0
    t = 0.0
    for i, ft in enumerate(frametimes_ms):
        t += ft
        if t > limite:
            return list(frametimes_ms[i:])
    return []


def percentil(ordenados: list[float], p: str | float) -> float:
    """Percentil por rango más cercano: el valor en la posición ceil(p/100 · n)."""
    n = len(ordenados)
    if n == 0:
        raise FrametimeError("no hay frames")
    rango = math.ceil(Decimal(str(p)) * n / 100)
    return ordenados[min(max(rango, 1), n) - 1]


def _n_mas_lentos(n: int, por_mil: int) -> int:
    """Número de frames del «x por mil» más lento, redondeado hacia arriba (≥ 1)."""
    return max(1, -(-n * por_mil // 1000))


def resumir(frametimes_ms: list[float], factor_tiron: float = 2.0) -> dict:
    """Calcula todas las métricas de una serie de frametimes en ms."""
    n = len(frametimes_ms)
    if n == 0:
        raise FrametimeError("no quedan frames que analizar")
    ordenados = sorted(frametimes_ms)
    total_ms = math.fsum(ordenados)
    pct = {p: percentil(ordenados, p) for p in PERCENTILES}

    def media_lentos(por_mil: int) -> tuple[float, int]:
        k = _n_mas_lentos(n, por_mil)
        cola = ordenados[-k:]
        return k * 1000.0 / math.fsum(cola), k

    low1_media, k1 = media_lentos(10)
    low01_media, k01 = media_lentos(1)
    mediana = pct["50"]
    umbral = factor_tiron * mediana
    tirones = sum(1 for ft in frametimes_ms if ft > umbral)

    avisos = []
    if n < 100:
        avisos.append(f"solo {n} frames: el 1 % low no es representativo")
    if n < 1000:
        avisos.append(f"menos de 1000 frames: el 0,1 % low se basa en {k01} frame(s)")

    return {
        "frames": n,
        "duracion_s": total_ms / 1000.0,
        "fps_medios": n * 1000.0 / total_ms,
        "frametime_ms": {
            "media": total_ms / n,
            "p50": pct["50"],
            "p95": pct["95"],
            "p99": pct["99"],
            "p99_9": pct["99.9"],
            "min": ordenados[0],
            "max": ordenados[-1],
        },
        "low_1": {
            "percentil_fps": 1000.0 / pct["99"],
            "media_fps": low1_media,
            "frames_en_media": k1,
        },
        "low_0_1": {
            "percentil_fps": 1000.0 / pct["99.9"],
            "media_fps": low01_media,
            "frames_en_media": k01,
        },
        "tirones": {
            "factor": factor_tiron,
            "umbral_ms": umbral,
            "cantidad": tirones,
            "porcentaje": tirones * 100.0 / n,
        },
        "avisos": avisos,
    }


def analizar(ruta: str | Path, proceso: str | None = None, recorte_s: float = 0.0,
             columna: str | None = None, factor_tiron: float = 2.0) -> dict:
    cap = leer_csv(ruta, proceso, columna)
    serie = recortar(cap.frametimes_ms, recorte_s)
    resultado = {
        "fichero": cap.ruta,
        "columna": cap.columna,
        "proceso": cap.filtro,
        "procesos_en_captura": cap.procesos,
        "filas_descartadas": cap.descartados,
        "recorte_s": recorte_s,
        "frames_recortados": len(cap.frametimes_ms) - len(serie),
    }
    resultado.update(resumir(serie, factor_tiron))
    return resultado


def _num(x: float, decimales: int = 2) -> str:
    """Número con coma decimal (es-ES) para la tabla."""
    return f"{x:.{decimales}f}".replace(".", ",")


def tabla(r: dict) -> str:
    ft = r["frametime_ms"]
    filas = [
        ("Fichero", r["fichero"]),
        ("Columna", r["columna"]),
        ("Proceso", r["proceso"] or "(único en la captura)"),
        ("Frames analizados", str(r["frames"])),
        ("Frames recortados / filas descartadas", f"{r['frames_recortados']} / {r['filas_descartadas']}"),
        ("Duración (s)", _num(r["duracion_s"], 3)),
        ("FPS medios", _num(r["fps_medios"])),
        ("Frametime medio (ms)", _num(ft["media"], 3)),
        ("Frametime p50 (ms)", _num(ft["p50"], 3)),
        ("Frametime p95 (ms)", _num(ft["p95"], 3)),
        ("Frametime p99 (ms)", _num(ft["p99"], 3)),
        ("Frametime p99,9 (ms)", _num(ft["p99_9"], 3)),
        ("1 % low (a) percentil", _num(r["low_1"]["percentil_fps"]) + " FPS"),
        ("1 % low (b) media", _num(r["low_1"]["media_fps"]) + f" FPS ({r['low_1']['frames_en_media']} frames)"),
        ("0,1 % low (a) percentil", _num(r["low_0_1"]["percentil_fps"]) + " FPS"),
        ("0,1 % low (b) media", _num(r["low_0_1"]["media_fps"]) + f" FPS ({r['low_0_1']['frames_en_media']} frames)"),
        ("Tirones (> " + _num(r["tirones"]["factor"], 1) + " × mediana)",
         f"{r['tirones']['cantidad']} ({_num(r['tirones']['porcentaje'])} %), umbral {_num(r['tirones']['umbral_ms'], 3)} ms"),
    ]
    ancho = max(len(k) for k, _ in filas)
    lineas = [f"{k.ljust(ancho)}  {v}" for k, v in filas]
    for aviso in r["avisos"]:
        lineas.append(f"Aviso: {aviso}")
    return "\n".join(lineas)


class _Formato(argparse.HelpFormatter):
    """Ayuda con el encabezado de uso en español."""

    def add_usage(self, usage, actions, groups, prefix=None):
        return super().add_usage(usage, actions, groups, "uso: " if prefix is None else prefix)


def _parser() -> argparse.ArgumentParser:
    ap = argparse.ArgumentParser(
        prog="frametime.py",
        add_help=False,
        formatter_class=_Formato,
        description="Métricas de frametime (FPS medios, percentiles, 1 % y 0,1 % low, tirones) "
                    "a partir de CSV de PresentMon 1.x y 2.x. Solo lee los CSV.",
        epilog="1 % low (a) = 1000 / p99 del frametime; (b) = FPS medios del 1 % de frames más lentos. "
               "Igual para el 0,1 % con p99,9. Tirón: frametime > factor × mediana.",
    )
    ap._positionals.title = "argumentos"
    ap._optionals.title = "opciones"
    ap.add_argument("-h", "--help", action="help", help="muestra esta ayuda y sale")
    ap.add_argument("csv", nargs="+", help="uno o varios CSV de PresentMon")
    ap.add_argument("-p", "--proceso", help="nombre del proceso (con o sin .exe) o PID; obligatorio si la captura tiene varios")
    ap.add_argument("-r", "--recorte", type=float, default=0.0, metavar="SEGUNDOS",
                    help="descarta los frames de los primeros SEGUNDOS (por defecto 0)")
    ap.add_argument("-f", "--formato", choices=("tabla", "json"), default="tabla", help="formato de salida (por defecto tabla)")
    ap.add_argument("-c", "--columna", help="fuerza la columna de frametime (por defecto se detecta)")
    ap.add_argument("--factor-tiron", type=float, default=2.0, metavar="F",
                    help="un frame es un tirón si supera F × la mediana (por defecto 2)")
    ap.add_argument("--version", action="version", version=f"%(prog)s {VERSION}", help="muestra la versión y sale")
    return ap


def main(argv: list[str] | None = None) -> int:
    for flujo in (sys.stdout, sys.stderr):
        if hasattr(flujo, "reconfigure"):
            flujo.reconfigure(encoding="utf-8")
    args = _parser().parse_args(argv)
    if args.recorte < 0:
        print("Error: --recorte no puede ser negativo", file=sys.stderr)
        return 2
    if args.factor_tiron <= 0:
        print("Error: --factor-tiron debe ser positivo", file=sys.stderr)
        return 2
    resultados = []
    codigo = 0
    for ruta in args.csv:
        try:
            resultados.append(analizar(ruta, args.proceso, args.recorte, args.columna, args.factor_tiron))
        except FrametimeError as e:
            print(f"Error: {e}", file=sys.stderr)
            codigo = 2
    if args.formato == "json":
        salida = {"herramienta": "frametime.py", "version": VERSION, "resultados": resultados}
        print(json.dumps(salida, ensure_ascii=False, indent=2))
    else:
        print("\n\n".join(tabla(r) for r in resultados))
    return codigo


if __name__ == "__main__":
    sys.exit(main())
