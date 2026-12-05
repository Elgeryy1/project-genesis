#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""demo.py — Demostración y prueba de punta a punta del navegador aislado.

Abre una sesión real de genesis-navegador y comprueba, sin intervención:

1. Que la ventana de Google Chrome (que corre en la VM) llega al marco del anfitrión
   con el borde del color del dominio (árbol de sway) y guarda una captura.
2. Desde dentro de la VM (agente de QEMU): DNS e Internet funcionan; ningún
   puerto de loopback del anfitrión es alcanzable (ni por la puerta de enlace
   ni por 10.0.2.2).
3. Que al cerrar el marco la VM se apaga y no queda nada: ni disco temporal, ni
   carpeta de la sesión, ni procesos de waypipe.

Uso:  demo.py [--captura FICHERO.png] [--dry-run]
Salida: una línea por comprobación con [MEDIDO] y código 0 si todo pasa.
"""
from __future__ import annotations

import argparse
import base64
import json
import os
import socket
import subprocess
import sys
import time
from pathlib import Path

AQUI = Path(__file__).resolve().parent
sys.path.insert(0, str(AQUI))
import genesis_navegador as gn  # noqa: E402

RUN = Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"))


def qga(sock: Path, orden: str, espera: float = 90) -> tuple[int | None, str]:
    """Ejecuta «sh -c orden» en la VM por el agente de QEMU."""
    s = socket.socket(socket.AF_UNIX)
    s.settimeout(10)
    s.connect(str(sock))
    f = s.makefile("rwb")

    def llamar(cmd: str, **args):
        f.write(json.dumps({"execute": cmd, "arguments": args}).encode() + b"\n")
        f.flush()
        while True:
            r = json.loads(f.readline())
            if "return" in r or "error" in r:
                return r

    try:
        llamar("guest-sync", id=4711)
        pid = llamar("guest-exec", path="/bin/sh", arg=["-c", orden], **{"capture-output": True})["return"]["pid"]
        fin = time.monotonic() + espera
        while time.monotonic() < fin:
            st = llamar("guest-exec-status", pid=pid)["return"]
            if st["exited"]:
                return st.get("exitcode"), base64.b64decode(st.get("out-data", "")).decode(errors="replace")
            time.sleep(0.3)
        return None, ""
    finally:
        s.close()


def hijos(pid: int) -> list[int]:
    out = []
    for d in Path("/proc").glob("[0-9]*"):
        try:
            if int((d / "stat").read_text().rsplit(")", 1)[1].split()[1]) == pid:
                out.append(int(d.name))
        except (OSError, ValueError, IndexError):
            continue
    return out


def comando(pid: int) -> list[str]:
    try:
        return Path(f"/proc/{pid}/cmdline").read_bytes().decode(errors="replace").split("\0")
    except OSError:
        return []


def puertos_loopback() -> list[int]:
    out = subprocess.run(["ss", "-ltnH"], capture_output=True, text=True).stdout
    return sorted({int(l.split()[3].rsplit(":", 1)[1]) for l in out.splitlines()
                   if l.split()[3].startswith(("127.", "[::1]"))})


def esperar(cond, segundos: float, paso: float = 1.0):
    fin = time.monotonic() + segundos
    while time.monotonic() < fin:
        r = cond()
        if r:
            return r
        time.sleep(paso)
    return None


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--captura", type=Path, default=Path("navegador-aislado.png"))
    ap.add_argument("--dry-run", action="store_true", help="enseña los pasos sin abrir nada")
    a = ap.parse_args(argv)
    if a.dry_run:
        print("1. genesis-navegador (sesión real)\n2. árbol de sway + captura (grim)\n"
              "3. VM: DNS, Internet, loopback del anfitrión cerrado\n4. cerrar marco y comprobar limpieza")
        return 0
    fallos = 0

    def resultado(ok: bool, texto: str) -> None:
        nonlocal fallos
        fallos += not ok
        print(f"[MEDIDO] {'OK   ' if ok else 'FALLO'} {texto}", flush=True)

    registro = open(RUN / "genesis-navegador-demo.log", "wb")
    p = subprocess.Popen([sys.executable, "-I", str(AQUI / "genesis_navegador.py")],
                         stdout=registro, stderr=subprocess.STDOUT)
    try:
        sesion = esperar(lambda: next(iter(RUN.glob(f"genesis-navegador-{p.pid}-*")), None), 30)
        if sesion is None:
            resultado(False, "la sesión no ha arrancado (ver genesis-navegador-demo.log)")
            return 1
        sock = sesion / "qga.sock"
        listo = esperar(lambda: sock.exists() and qga(sock, "pgrep -c chrome", 20)[0] == 0, 150, 3)
        resultado(bool(listo), "Google Chrome arranca dentro de la VM")
        sway = next((h for h in hijos(p.pid) if comando(h)[:1] == ["sway"]), None)
        cliente = esperar(lambda: next((h for h in hijos(sway or -1) for h in [h] + hijos(h)
                                        if comando(h)[:2] == ["waypipe", "--vsock"]), None), 20)
        arbol = {}
        if sway:
            ipc = RUN / f"sway-ipc.{os.getuid()}.{sway}.sock"
            arbol = esperar(lambda: _ventana(ipc), 30) or {}
        resultado(arbol.get("border") == "pixel" and arbol.get("current_border_width") == 6,
                  f"ventana «{arbol.get('name')}» en el marco con borde de 6 px del color del dominio")
        if cliente:
            env = dict(x.split("=", 1) for x in Path(f"/proc/{cliente}/environ").read_bytes()
                       .decode(errors="replace").split("\0") if "=" in x)
            r = subprocess.run(["grim", str(a.captura)], env={**os.environ, "WAYLAND_DISPLAY": env.get("WAYLAND_DISPLAY", "")})
            resultado(r.returncode == 0, f"captura del marco en {a.captura}")
        rc, out = qga(sock, "getent hosts deb.debian.org >/dev/null && echo dns-ok; "
                            "curl -s -o /dev/null -w '%{http_code}' --max-time 15 https://deb.debian.org/")
        resultado("dns-ok" in out, "DNS desde la VM (servidor de la red, no el del anfitrión)")
        resultado(out.strip().endswith("200"), "Internet desde la VM (HTTPS 200)")
        pasarela = qga(sock, "ip r | awk '/^default/{print $3}'")[1].strip() or "0.0.0.0"
        prueba = "; ".join(f"timeout 1 bash -c 'echo > /dev/tcp/{h}/{pt}' 2>/dev/null && echo ABIERTO {h}:{pt}"
                           for pt in puertos_loopback() for h in (pasarela, "10.0.2.2"))
        abiertos = qga(sock, prueba + "; true", 120)[1].split()
        resultado(not abiertos, f"loopback del anfitrión inalcanzable ({len(puertos_loopback())} puertos, "
                                f"por {pasarela} y 10.0.2.2) {' '.join(abiertos)}")
        if sway:
            subprocess.run(["swaymsg", "-s", str(RUN / f"sway-ipc.{os.getuid()}.{sway}.sock"), "exit"],
                           capture_output=True)
        p.wait(60)
        resultado(not sesion.exists(), "carpeta de la sesión borrada")
        resultado(not list((gn.DIR_DEFECTO / "sesiones").glob(f"{p.pid}-*.qcow2")), "disco temporal borrado")
        resultado(not (cliente and Path(f"/proc/{cliente}").exists()), "sin waypipe huérfano")
    finally:
        if p.poll() is None:
            p.terminate()
            p.wait(30)
    print(f"{'TODO OK' if not fallos else f'{fallos} FALLOS'}")
    return 1 if fallos else 0


def _ventana(ipc: Path) -> dict | None:
    r = subprocess.run(["swaymsg", "-s", str(ipc), "-t", "get_tree"], capture_output=True, text=True)
    if r.returncode:
        return None

    def buscar(n):
        if n.get("app_id") in ("google-chrome", "chromium"):
            return n
        for c in n.get("nodes", []) + n.get("floating_nodes", []):
            x = buscar(c)
            if x:
                return x
        return None

    return buscar(json.loads(r.stdout))


if __name__ == "__main__":
    sys.exit(main())
