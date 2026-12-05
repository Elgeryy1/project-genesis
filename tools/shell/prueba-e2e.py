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
  6. con --descarga, baja un fichero real en ese Chrome y comprueba que llega a
     la cuarentena del anfitrión (0600, SHA-256 en el manifiesto);
  7. lo cierra desde Windows (Alt+F4) y comprueba que su VM desaparece.

Imprime una línea por comprobación y sale con 0 si todas pasan. No cambia nada
fuera de la sesión: lo que abre lo cierra.

Uso: prueba-e2e.py [--captura FICHERO.png]
"""
from __future__ import annotations

import argparse
import hashlib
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
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "dominios" / "navegador"))
import genesis_navegador as gn  # noqa: E402  (cliente del agente de QEMU de la VM)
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
    ap.add_argument("--descarga", action="store_true", help="descargar un fichero real (GNU hello, 1 MB) y comprobar la cuarentena")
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

    # Descarga real en Chrome (orden al Chrome ya abierto, como pasa al pulsar
    # un enlace) → cuarentena del anfitrión.
    nav = padre(m["pid"])
    if a.descarga:
        qsock = next(iter(RUN.glob(f"genesis-navegador-{nav}-*/qga.sock")), None)
        url = "https://ftp.gnu.org/gnu/hello/hello-2.12.tar.gz"
        if qsock is not None:
            # El agente atiende a un cliente a la vez (la cuarentena entra y sale cada 2 s).
            for _ in range(10):
                try:
                    vm = gn.AgenteVM(qsock, espera=5)
                except (gn.ErrorSesion, OSError) as e:
                    print(f"      agente ocupado: {e!r}", flush=True)
                    time.sleep(1)
                    continue
                r = vm.llamar("guest-exec", path="/usr/sbin/runuser", arg=["-u", "navegador", "--", "env",
                              "XDG_RUNTIME_DIR=/run/navegador", "google-chrome-stable", url],
                              **{"capture-output": True})
                st = {}
                for _ in range(40):  # «Opening in existing browser session» y sale
                    st = vm.llamar("guest-exec-status", pid=r["pid"])
                    if st.get("exited"):
                        break
                    time.sleep(0.5)
                vm.cerrar()
                print(f"      Chrome recibió la URL (código {st.get('exitcode')})", flush=True)
                break
        raiz = Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share") / "genesis/cuarentena"
        t0 = time.monotonic()
        fichero = esperar(lambda: next(iter(raiz.glob(f"{nav}-*/hello-2.12.tar.gz")), None), 180, 0.5)
        print(f"      en la cuarentena a los {time.monotonic() - t0:.1f} s", flush=True)
        ok = False
        if fichero:
            man = [json.loads(l) for l in (fichero.parent / "manifiesto.jsonl").read_text().splitlines()]
            e = next((x for x in man if x.get("fichero") == fichero.name), {})
            ok = (oct(fichero.stat().st_mode & 0o777) == "0o600"
                  and e.get("sha256") == hashlib.sha256(fichero.read_bytes()).hexdigest())
        comprobar("descarga de Chrome en la cuarentena (0600, SHA-256 en el manifiesto)", ok, str(fichero or "no llegó"))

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
    navegador = nav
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
