#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""prueba-e2e.py — Prueba de extremo a extremo de la Fase 3 (Project Genesis).

Con genesis-shell ya en marcha (Windows dentro y genesis-lanzador escuchando):

  1. espera a que el agente de Windows se conecte y cree «Chrome (aislado)» en
     Inicio;
  2. espera la sesión de reserva (VM con Chrome ya arrancado, oculta);
  3. abre el acceso COMO UN USUARIO: tecla Windows, escribe «aislado», Intro
     (teclas de QEMU, sin tocar el ratón del usuario) y mide cuánto tarda;
  4. comprueba que es Google Chrome con el borde del dominio y que hay ventana
     testigo en Windows;
  5. maximiza y restaura con Win+Arriba/Abajo (la barra de título de Windows) y
     comprueba que Chrome sigue a la ventana;
  6. lo cierra desde Windows (Alt+F4) y comprueba que su VM desaparece.

Imprime una línea por comprobación y sale con 0 si todas pasan. No cambia nada
fuera de la sesión: lo que abre lo cierra.

Uso: prueba-e2e.py [--captura FICHERO.png]
"""
from __future__ import annotations

import argparse
import json
import os
import socket
import subprocess
import sys
import time
from pathlib import Path

RUN = Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"))
SHELL = RUN / "genesis-shell"
VM = RUN / "genesis"
QGA = "/usr/local/bin/genesis-qga"
resultados: list[tuple[str, bool, str]] = []


def comprobar(nombre: str, ok: bool, detalle: str = "") -> bool:
    resultados.append((nombre, ok, detalle))
    print(f"[{'OK ' if ok else 'FALLO'}] {nombre}{': ' + detalle if detalle else ''}", flush=True)
    return ok


def ps(orden: str, espera: float = 60) -> str:
    r = subprocess.run(["python3", QGA, str(VM / "qga.sock"), "ps", orden],
                       capture_output=True, text=True, timeout=espera)
    return r.stdout.strip()


def monitor(orden: str) -> None:
    s = socket.socket(socket.AF_UNIX)
    s.connect(str(VM / "monitor.sock"))
    s.settimeout(2)
    try:
        s.recv(4096)
    except OSError:
        pass
    s.sendall(orden.encode() + b"\n")
    time.sleep(0.15)
    s.close()


def teclas(texto: str) -> None:
    for c in texto:
        monitor(f"sendkey {c}")


def arbol() -> list[dict]:
    r = subprocess.run(["swaymsg", "-s", str(SHELL / "ipc.sock"), "-t", "get_tree", "-r"],
                       capture_output=True, text=True, timeout=10)
    nodos, pila = [], [json.loads(r.stdout)] if r.returncode == 0 else []
    while pila:
        n = pila.pop()
        if n.get("pid"):
            nodos.append(n)
        pila += n.get("nodes", []) + n.get("floating_nodes", [])
    return nodos


def marcos() -> list[dict]:
    return [n for n in arbol() if n.get("type") == "floating_con" and n.get("app_id") != "qemu"]


def dentro(marco_pid: int) -> list[dict]:
    """Vistas dentro de un marco (su sway anidado)."""
    sock = RUN / f"sway-ipc.{os.getuid()}.{marco_pid}.sock"
    r = subprocess.run(["swaymsg", "-s", str(sock), "-t", "get_tree", "-r"], capture_output=True, text=True, timeout=10)
    if r.returncode != 0:
        return []
    nodos, pila = [], [json.loads(r.stdout)]
    while pila:
        n = pila.pop()
        if n.get("pid"):
            nodos.append(n)
        pila += n.get("nodes", []) + n.get("floating_nodes", [])
    return nodos


def padre(pid: int) -> int:
    return int(Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()[1])


def captura(f: Path) -> None:
    wl = (SHELL / "wayland").read_text().strip()
    r = subprocess.run(["grim", str(f)], env={**os.environ, "WAYLAND_DISPLAY": wl}, capture_output=True)
    comprobar("captura", r.returncode == 0, str(f))


def esperar(f, segundos: float, paso: float = 2):
    fin = time.monotonic() + segundos
    while time.monotonic() < fin:
        v = f()
        if v:
            return v
        time.sleep(paso)
    return f()


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--captura", type=Path)
    a = ap.parse_args()

    if not comprobar("genesis-shell en marcha", (SHELL / "ipc.sock").exists()):
        return 1
    if not comprobar("Windows dentro del shell", any(n.get("app_id") == "qemu" for n in arbol())):
        return 1
    ok = esperar(lambda: subprocess.run(["python3", QGA, str(VM / "qga.sock"), "ping"],
                                        capture_output=True).returncode == 0, 300, 5)
    if not comprobar("agente de QEMU responde", ok):
        return 1

    lnk = r"C:\Users\genesis\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Chrome (aislado).lnk"
    acceso = esperar(lambda: ps(f"Test-Path '{lnk}'") == "True", 240, 5)
    comprobar("acceso «Chrome (aislado)» en Inicio", bool(acceso))
    # La consola de Windows no da UTF-8: se busca la parte ASCII del texto.
    log = ps(r"Get-Content C:\Users\genesis\AppData\Local\Genesis\agente.log -Tail 20 -Encoding UTF8")
    if not comprobar("agente conectado al anfitrión", "conectado con el anfitri" in log, log.splitlines()[-1] if log else "sin registro"):
        return 1

    # La reserva de genesis-lanzador: una VM ya arrancada con Chrome, oculta.
    reserva = esperar(lambda: [n for n in marcos() if not n.get("visible")], 150, 3)
    comprobar("sesión de reserva preparada (oculta)", bool(reserva))
    if reserva:
        chrome = esperar(lambda: any(v.get("app_id") == "google-chrome" for v in dentro(reserva[0]["pid"])), 120, 3)
        comprobar("Google Chrome listo dentro de la reserva", bool(chrome))

    # Como un usuario: Inicio, buscar, Intro.
    antes = {n["pid"] for n in marcos() if n.get("visible")}
    monitor("sendkey meta_l")
    time.sleep(1.5)
    teclas("aislado")
    time.sleep(2.5)
    t0 = time.monotonic()
    monitor("sendkey ret")
    nuevo = esperar(lambda: [n for n in marcos() if n.get("visible") and n["pid"] not in antes], 120, 0.2)
    t = time.monotonic() - t0
    if not comprobar("Chrome aparece encima de Windows", bool(nuevo), f"{t:.1f} s desde Intro"):
        return 1
    m = nuevo[0]
    vista = [v for v in dentro(m["pid"]) if v.get("app_id") == "google-chrome"]
    comprobar("es Google Chrome, con el borde del dominio de 6 px",
              bool(vista) and vista[0].get("border") == "pixel" and vista[0].get("current_border_width") == 6,
              f"app_id={vista[0].get('app_id') if vista else None}")
    testigo = esperar(lambda: "testigo" in ps(r"Get-Content C:\Users\genesis\AppData\Local\Genesis\agente.log -Tail 20 -Encoding UTF8"), 30)
    comprobar("ventana testigo en Windows", bool(testigo))
    time.sleep(3)
    if a.captura:
        captura(a.captura)

    # Barra de título de Windows: maximizar (Win+Arriba) y restaurar (Win+Abajo).
    q = next(n for n in arbol() if n.get("app_id") == "qemu")["rect"]
    ancho = lambda: next((n["rect"]["width"] for n in marcos() if n["pid"] == m["pid"]), 0)
    normal = ancho()
    monitor("sendkey meta_l-up")
    grande = esperar(lambda: ancho() > 0.9 * q["width"], 15, 0.3)
    comprobar("maximizar en Windows agranda Chrome", bool(grande), f"{normal} → {ancho()} px (pantalla {q['width']})")
    if a.captura:
        captura(a.captura.with_name(a.captura.stem + "-max.png"))
    monitor("sendkey meta_l-down")
    vuelta = esperar(lambda: ancho() < 0.9 * q["width"], 15, 0.3)
    comprobar("restaurar en Windows lo devuelve a su tamaño", bool(vuelta), f"{ancho()} px")

    # Cerrar desde Windows: Alt+F4 sobre el testigo (la ventana activa).
    navegador = padre(m["pid"])
    t0 = time.monotonic()
    monitor("sendkey alt-f4")
    cerrado = esperar(lambda: not [n for n in marcos() if n["pid"] == m["pid"]], 60, 0.5)
    comprobar("Alt+F4 en Windows cierra Chrome", bool(cerrado), f"{time.monotonic() - t0:.1f} s")
    vm = esperar(lambda: subprocess.run(["pgrep", "-f", f"process=genesis-navegador-{navegador}-"],
                                        capture_output=True).returncode != 0, 60)
    comprobar("su VM desechable se ha apagado y borrado", bool(vm))

    fallos = [r for r in resultados if not r[1]]
    print(f"\n{len(resultados) - len(fallos)}/{len(resultados)} comprobaciones superadas")
    return 1 if fallos else 0


if __name__ == "__main__":
    sys.exit(main())
