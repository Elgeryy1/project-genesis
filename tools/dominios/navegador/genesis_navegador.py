#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""genesis-navegador — Chromium aislado en una VM desechable (Project Genesis).

Prototipo de la Fase 1 (docs/DOMINIO_NAVEGADOR.md). Por cada sesión:

1. Disco temporal (qcow2 con la plantilla como backing file, de solo lectura).
2. Red por passt (lanzado por QEMU) con --no-map-gw: la VM sale a Internet pero no puede llegar
   al 127.0.0.1 del anfitrión (genesis-hwmgr, genesis-netd...).
3. Un sway anidado como «marco» del dominio: dibuja el borde de color del
   dominio alrededor de cada ventana y recibe la de Chromium por waypipe sobre
   vsock (puerto propio de la sesión). La VM no puede elegir el color: lo pone
   el anfitrión.
4. QEMU sin pantalla, sin carpetas compartidas, sin portapapeles de SPICE.
5. Al cerrar Chromium la VM se apaga; al cerrar el marco se le pide que se
   apague. En los dos casos se borran el disco temporal y los ficheros de la
   sesión.

Solo usa la biblioteca estándar. Pruebas: tests/test_genesis_navegador.py.
"""
from __future__ import annotations

import argparse
import dataclasses
import os
import re
import shutil
import signal
import socket
import subprocess
import sys
import time
from pathlib import Path

DIR_DEFECTO = Path("/var/lib/genesis/navegador")
COLOR_DEFECTO = "#e8590c"  # naranja: dominio desechable/navegador
_COLOR = re.compile(r"^#[0-9a-fA-F]{6}$")


class ErrorSesion(Exception):
    """Fallo con un mensaje para el usuario."""


@dataclasses.dataclass(frozen=True)
class Sesion:
    ident: str
    plantilla: Path
    disco: Path
    ejecucion: Path
    cid: int
    puerto: int
    color: str
    memoria_mib: int = 2048
    cpus: int = 2

    @property
    def orden_waypipe(self) -> list[str]:
        return ["waypipe", "--vsock", "-s", str(self.puerto), "client"]

    @property
    def sock_monitor(self) -> Path:
        return self.ejecucion / "monitor.sock"

    @property
    def sock_qga(self) -> Path:
        return self.ejecucion / "qga.sock"

    @property
    def conf_sway(self) -> Path:
        return self.ejecucion / "sway.conf"


def validar_color(color: str) -> str:
    """Solo #rrggbb: el color acaba en la configuración de sway."""
    if not _COLOR.match(color):
        raise ErrorSesion(f"color no válido: {color!r} (use #rrggbb)")
    return color.lower()


def nueva_sesion(directorio: Path, ejecucion_base: Path, color: str, pid: int | None = None) -> Sesion:
    pid = os.getpid() if pid is None else pid
    ident = f"{pid}-{int(time.time())}"
    # CID y puerto propios por sesión (el 0-2 están reservados en vsock).
    cid = 1000 + pid % 50000
    puerto = 50000 + pid % 10000
    return Sesion(
        ident=ident,
        plantilla=directorio / "plantilla.qcow2",
        disco=directorio / "sesiones" / f"{ident}.qcow2",
        ejecucion=ejecucion_base / f"genesis-navegador-{ident}",
        cid=cid,
        puerto=puerto,
        color=validar_color(color),
    )


def config_sway(s: Sesion) -> str:
    """Marco del dominio: borde de color en todas las ventanas, sin barra."""
    c = s.color
    return "\n".join([
        "# Generado por genesis-navegador: marco del dominio «navegador».",
        "default_border pixel 6",
        "default_floating_border pixel 6",
        "hide_edge_borders none",
        f"client.focused {c} {c} #ffffff {c} {c}",
        f"client.focused_inactive {c} {c} #ffffff {c} {c}",
        f"client.unfocused {c} {c} #ffffff {c} {c}",
        f"client.urgent {c} {c} #ffffff {c} {c}",
        "output * bg #101010 solid_color",
        "bar {\n    mode invisible\n}",
        # La ventana de Chromium llega por waypipe (vsock) a este marco.
        "exec " + " ".join(s.orden_waypipe),
        "",
    ])


RESOLV_ARRIBA = (Path("/run/systemd/resolve/resolv.conf"), Path("/etc/resolv.conf"))


def dns_de_la_red(ficheros=RESOLV_ARRIBA) -> str:
    """Primer servidor DNS IPv4 de la red (el que usa systemd-resolved aguas
    arriba), nunca uno de loopback: la VM le pregunta directamente y no toca
    ningún servicio del anfitrión, tampoco su resolvedor."""
    for f in ficheros:
        try:
            lineas = f.read_text().splitlines()
        except OSError:
            continue
        for linea in lineas:
            partes = linea.split()
            if len(partes) >= 2 and partes[0] == "nameserver":
                ip = partes[1]
                if re.fullmatch(r"\d{1,3}(\.\d{1,3}){3}", ip) and not ip.startswith("127."):
                    return ip
    raise ErrorSesion("no encuentro un servidor DNS de la red (resolvectl dns)")


def red_qemu(dns: str) -> str:
    """Red por passt, lanzado por el propio QEMU (-netdev passt, QEMU >= 10.1):
    sin socket en disco y passt muere con la VM. Con un passt aparte, el perfil
    de AppArmor de Ubuntu le impide crear el socket fuera de /tmp y, en /tmp,
    no acepta la conexión («Failed to add fd to epoll», medido 2026-12-05);
    además no se le pueden mandar señales para pararlo."""
    if not re.fullmatch(r"\d{1,3}(\.\d{1,3}){3}", dns):
        raise ErrorSesion(f"DNS no válido: {dns!r}")
    return ",".join([
        "passt", "id=red",
        # Sin esto, la puerta de enlace de la VM sería el 127.0.0.1 del anfitrión.
        "param=--no-map-gw",
        f"dns={dns}",
        "tcp-ports=none", "udp-ports=none",  # nada entra desde fuera
    ])


def orden_qemu(s: Sesion, dns: str = "192.0.2.53") -> list[str]:
    return [
        "qemu-system-x86_64", "-name", f"genesis-navegador,process=genesis-navegador-{s.ident}",
        "-machine", "q35,accel=kvm", "-cpu", "host",
        "-m", str(s.memoria_mib), "-smp", str(s.cpus),
        # Sin pantalla en el anfitrión. Con «-vga none» el núcleo de Debian se
        # reinicia nada más salir de GRUB (medido, 2026-12-05); bochs-display es
        # la tarjeta más pequeña de QEMU (sin VGA heredado) y nadie la muestra.
        "-nodefaults", "-display", "none", "-vga", "none", "-device", "bochs-display",
        "-drive", f"file={s.disco},if=virtio,format=qcow2,discard=unmap",
        "-netdev", red_qemu(dns),
        "-device", "virtio-net-pci,netdev=red",
        "-device", f"vhost-vsock-pci,guest-cid={s.cid}",
        "-fw_cfg", f"name=opt/genesis/puerto,string={s.puerto}",
        "-device", "virtio-serial-pci",
        "-chardev", f"socket,path={s.sock_qga},server=on,wait=off,id=qga",
        "-device", "virtserialport,chardev=qga,name=org.qemu.guest_agent.0",
        "-monitor", f"unix:{s.sock_monitor},server,nowait",
        "-serial", f"file:{s.ejecucion / 'serie.log'}",
    ]


def orden_disco(s: Sesion) -> list[str]:
    return ["qemu-img", "create", "-q", "-f", "qcow2", "-F", "qcow2", "-b", str(s.plantilla), str(s.disco)]


def monitor(s: Sesion, orden: str) -> None:
    try:
        with socket.socket(socket.AF_UNIX) as c:
            c.settimeout(2)
            c.connect(str(s.sock_monitor))
            try:
                c.recv(4096)
            except OSError:
                pass
            c.sendall(orden.encode() + b"\n")
            time.sleep(0.3)
    except OSError:
        pass


def _parar(p: subprocess.Popen | None, espera: float = 5) -> None:
    """Para un proceso sin dejar nunca de limpiar: si no se le pueden mandar
    señales (p. ej. un perfil de AppArmor), lo dice y sigue."""
    if p is None or p.poll() is not None:
        return
    try:
        p.terminate()
        try:
            p.wait(espera)
        except subprocess.TimeoutExpired:
            p.kill()
            p.wait(5)
    except (OSError, subprocess.TimeoutExpired) as e:
        print(f"genesis-navegador: no puedo parar el proceso {p.pid}: {e}", file=sys.stderr)


def parar_waypipe(s: Sesion, proc: Path = Path("/proc")) -> int:
    """Para el cliente de waypipe de la sesión: sway lo lanza con «exec» y, al
    cerrarse sway, se queda huérfano (medido, 2026-12-05). Solo procesos
    propios cuya orden sea exactamente la de esta sesión."""
    buscada = ("\0".join(s.orden_waypipe) + "\0").encode()
    parados = 0
    for d in proc.glob("[0-9]*"):
        try:
            if d.stat().st_uid != os.getuid() or (d / "cmdline").read_bytes() != buscada:
                continue
            os.kill(int(d.name), signal.SIGTERM)
            parados += 1
        except (OSError, ValueError):
            continue
    return parados


def limpiar(s: Sesion) -> None:
    """Borra el disco temporal y las carpetas de la sesión (y nada más)."""
    if s.disco.parent.name == "sesiones" and s.disco.suffix == ".qcow2":
        s.disco.unlink(missing_ok=True)
    if s.ejecucion.name.startswith("genesis-navegador-"):
        shutil.rmtree(s.ejecucion, ignore_errors=True)


def ejecutar(s: Sesion, entorno: dict[str, str], registro=sys.stderr) -> int:
    if not s.plantilla.is_file():
        raise ErrorSesion(f"no hay plantilla en {s.plantilla} (tools/dominios/navegador/plantilla.sh)")
    if "WAYLAND_DISPLAY" not in entorno:
        raise ErrorSesion("hace falta una sesión Wayland (WAYLAND_DISPLAY)")
    for o in ("qemu-system-x86_64", "qemu-img", "passt", "sway", "waypipe"):
        if shutil.which(o) is None:
            raise ErrorSesion(f"falta {o}")
    s.disco.parent.mkdir(parents=True, exist_ok=True)
    s.ejecucion.mkdir(mode=0o700, parents=True)
    procesos: list[subprocess.Popen] = []
    t0 = time.monotonic()
    try:
        subprocess.run(orden_disco(s), check=True)
        s.conf_sway.write_text(config_sway(s), encoding="utf-8")
        marco = subprocess.Popen(["sway", "--unsupported-gpu", "-c", str(s.conf_sway)], env=entorno,
                                 stdout=open(s.ejecucion / "sway.log", "wb"), stderr=subprocess.STDOUT)
        procesos.append(marco)
        qemu = subprocess.Popen(orden_qemu(s, dns_de_la_red()), stdout=subprocess.DEVNULL, stderr=open(s.ejecucion / "qemu.log", "wb"))
        procesos.append(qemu)
        print(f"genesis-navegador: sesión {s.ident} (CID {s.cid}, puerto {s.puerto})", file=registro)
        while True:
            if qemu.poll() is not None:
                print(f"genesis-navegador: la VM se ha apagado (código {qemu.returncode}) "
                      f"tras {time.monotonic() - t0:.0f} s", file=registro)
                break
            if marco.poll() is not None:
                print("genesis-navegador: marco cerrado; apagando la VM", file=registro)
                monitor(s, "system_powerdown")
                try:
                    qemu.wait(20)
                except subprocess.TimeoutExpired:
                    monitor(s, "quit")
                break
            time.sleep(0.2)
        return 0
    finally:
        for p in reversed(procesos):
            _parar(p)
        parar_waypipe(s)
        limpiar(s)
        print(f"genesis-navegador: sesión {s.ident} destruida (disco temporal borrado)", file=registro)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="genesis-navegador", description=__doc__.splitlines()[0])
    ap.add_argument("--dry-run", action="store_true", help="enseña lo que haría sin crear nada")
    ap.add_argument("--color", default=COLOR_DEFECTO, help="color del borde (#rrggbb)")
    ap.add_argument("--dir", type=Path, default=Path(os.environ.get("GENESIS_NAVEGADOR_DIR", DIR_DEFECTO)))
    a = ap.parse_args(argv)
    base = Path(os.environ.get("XDG_RUNTIME_DIR", "/tmp"))
    try:
        s = nueva_sesion(a.dir, base, a.color)
        if a.dry_run:
            print("# disco temporal:\n" + " ".join(orden_disco(s)))
            print("# marco (sway):\n" + config_sway(s))
            try:
                dns = dns_de_la_red()
            except ErrorSesion:
                dns = "192.0.2.53"  # dirección de ejemplo (RFC 5737)
            print("# VM:\n" + " ".join(orden_qemu(s, dns)))
            return 0
        signal.signal(signal.SIGTERM, lambda *_: (_ for _ in ()).throw(KeyboardInterrupt()))
        return ejecutar(s, dict(os.environ))
    except ErrorSesion as e:
        print(f"genesis-navegador: {e}", file=sys.stderr)
        return 2
    except KeyboardInterrupt:
        return 130


if __name__ == "__main__":
    sys.exit(main())
