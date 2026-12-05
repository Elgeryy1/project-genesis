#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""genesis-navegador — Google Chrome aislado en una VM desechable (Project Genesis).

Prototipo de la Fase 1 (docs/DOMINIO_NAVEGADOR.md). Por cada sesión:

1. Disco temporal (qcow2 con la plantilla como backing file, de solo lectura).
2. Red por passt (lanzado por QEMU) con --no-map-gw: la VM sale a Internet pero no puede llegar
   al 127.0.0.1 del anfitrión (genesis-hwmgr, genesis-netd...).
3. Un sway anidado como «marco» del dominio: dibuja el borde de color del
   dominio alrededor de cada ventana y recibe la de Chrome por waypipe sobre
   vsock (puerto propio de la sesión). La VM no puede elegir el color: lo pone
   el anfitrión.
4. QEMU sin pantalla, sin carpetas compartidas, sin portapapeles de SPICE.
5. Al cerrar Chrome la VM se apaga; al cerrar el marco se le pide que se
   apague. En los dos casos se borran el disco temporal y los ficheros de la
   sesión.
6. Descargas: lo que Chrome termina de descargar se copia, por el agente de
   QEMU, a una cuarentena del anfitrión (0700, ficheros 0600 sin permiso de
   ejecución, nombres saneados, límites de tamaño y un manifiesto con SHA-256)
   y lo analiza ClamAV si está instalado. Nada va a Windows directamente:
   genesis-lanzador lo ofrece y solo pasa si el usuario lo acepta allí
   (Fase 4, docs/CANAL_SEGURO.md §3).

Solo usa la biblioteca estándar. Pruebas: tests/test_genesis_navegador.py.
"""
from __future__ import annotations

import argparse
import base64
import dataclasses
import hashlib
import json
import os
import queue
import re
import shutil
import signal
import socket
import subprocess
import sys
import threading
import time
import unicodedata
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
        # La ventana de Chrome llega por waypipe (vsock) a este marco.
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


# ---- Cuarentena de descargas ---------------------------------------------------------
# La VM es hostil: todo lo que llega por su agente de QEMU (listados, nombres,
# datos, longitudes) se trata como entrada no fiable y con límites.
DESCARGAS_VM = "/home/navegador/Downloads"
MAX_FICHERO = 2 * 1024 ** 3
MAX_SESION = 8 * 1024 ** 3
MAX_FICHEROS = 200
MAX_LINEA_QGA = 4 * 1024 * 1024
TROZO = 1024 * 1024
_NO_PERMITIDO = re.compile(r"[^\w .()+\-\[\]]", re.UNICODE)


def cuarentena_defecto() -> Path:
    datos = os.environ.get("XDG_DATA_HOME") or str(Path.home() / ".local" / "share")
    return Path(datos) / "genesis" / "cuarentena"


def nombre_seguro(nombre: str, usados: set[str]) -> str:
    """Nombre de fichero inofensivo en el anfitrión: sin rutas, sin caracteres
    de control ni de shell, sin punto inicial, 120 caracteres como mucho y sin
    pisar otro de la misma sesión."""
    n = unicodedata.normalize("NFC", nombre)
    n = _NO_PERMITIDO.sub("_", n).strip(" .")[:120] or "descarga"
    base, ext = os.path.splitext(n)
    candidato, i = n, 1
    while candidato.lower() in usados:
        candidato = f"{base} ({i}){ext}"
        i += 1
    usados.add(candidato.lower())
    return candidato


def parsear_listado(datos: bytes) -> list[tuple[str, int]]:
    """Salida de «find -printf '%s/%f\\0'» en la VM → [(nombre, tamaño)].
    Lo que no encaja se descarta."""
    r = []
    for trozo in datos.split(b"\0")[:MAX_FICHEROS * 2]:
        tam, sep, nombre = trozo.partition(b"/")
        if not sep or not tam.isdigit() or not nombre or len(nombre) > 1024:
            continue
        try:
            n = nombre.decode("utf-8")
        except UnicodeDecodeError:
            continue
        if n in (".", "..") or "/" in n or any(ord(c) < 32 for c in n):
            continue
        r.append((n, int(tam)))
    return r


class AgenteVM:
    """Cliente mínimo del agente de QEMU de la VM, que se considera hostil."""

    def __init__(self, sock: Path, espera: float = 15):
        self._s = socket.socket(socket.AF_UNIX)
        self._s.settimeout(espera)
        self._s.connect(str(sock))
        self._f = self._s.makefile("rb")
        n = int.from_bytes(os.urandom(4), "big") >> 1
        self._enviar("guest-sync", id=n)
        while self._respuesta() != n:
            pass

    def cerrar(self) -> None:
        # Hay que cerrar también el fichero de makefile(): mientras exista, el
        # descriptor sigue abierto y QEMU no atiende a ningún otro cliente.
        self._f.close()
        self._s.close()

    def _enviar(self, cmd: str, **args) -> None:
        self._s.sendall(json.dumps({"execute": cmd, "arguments": args} if args else {"execute": cmd}).encode() + b"\n")

    def _respuesta(self):
        while True:
            linea = self._f.readline(MAX_LINEA_QGA + 1)
            if not linea:
                raise ErrorSesion("el agente de la VM cerró la conexión")
            if len(linea) > MAX_LINEA_QGA:
                raise ErrorSesion("respuesta del agente de la VM demasiado larga")
            linea = linea.lstrip(b"\xff").strip()
            if not linea:
                continue
            try:
                r = json.loads(linea)
            except ValueError:
                raise ErrorSesion("respuesta del agente de la VM ilegible") from None
            if isinstance(r, dict) and "error" in r:
                raise ErrorSesion(f"el agente de la VM dice: {str(r['error'])[:200]}")
            if isinstance(r, dict) and "return" in r:
                return r["return"]

    def llamar(self, cmd: str, **args):
        self._enviar(cmd, **args)
        return self._respuesta()

    def listar(self, carpeta: str = DESCARGAS_VM) -> list[tuple[str, int]]:
        r = self.llamar("guest-exec", path="/usr/bin/find", arg=[
            carpeta, "-mindepth", "1", "-maxdepth", "1", "-type", "f",
            "!", "-name", "*.crdownload", "!", "-name", ".*", "-printf", "%s/%f\\0"],
            **{"capture-output": True})
        pid = r["pid"] if isinstance(r, dict) else None
        if not isinstance(pid, int):
            raise ErrorSesion("guest-exec sin pid")
        fin = time.monotonic() + 10
        while time.monotonic() < fin:
            st = self.llamar("guest-exec-status", pid=pid)
            if isinstance(st, dict) and st.get("exited"):
                datos = base64.b64decode(str(st.get("out-data", "")), validate=True)
                return parsear_listado(datos[:MAX_LINEA_QGA])
            time.sleep(0.2)
        raise ErrorSesion("la VM no contesta al listar las descargas")

    def leer(self, ruta: str, escribir, limite: int) -> int:
        h = self.llamar("guest-file-open", path=ruta, mode="r")
        if not isinstance(h, int):
            raise ErrorSesion("guest-file-open sin handle")
        total = 0
        try:
            while True:
                r = self.llamar("guest-file-read", handle=h, count=TROZO)
                if not isinstance(r, dict):
                    raise ErrorSesion("guest-file-read no válido")
                datos = base64.b64decode(str(r.get("buf-b64", "")), validate=True)
                if len(datos) > TROZO:
                    raise ErrorSesion("la VM manda más de lo pedido")
                total += len(datos)
                if total > limite:
                    raise ErrorSesion("el fichero supera el límite")
                escribir(datos)
                if r.get("eof") or not datos:
                    return total
        finally:
            try:
                self.llamar("guest-file-close", handle=h)
            except (ErrorSesion, OSError):
                pass


class Cuarentena:
    """Carpeta de cuarentena de una sesión: <raíz>/<sesión>/, 0700; ficheros
    0600 (nunca ejecutables) y manifiesto.jsonl con nombre, tamaño y SHA-256."""

    def __init__(self, raiz: Path, sesion: str, registro=sys.stderr):
        self.dir = raiz / sesion
        self.registro = registro
        self.vistos: dict[str, int] = {}
        self.usados: set[str] = set()
        self.total = 0
        self.copiados = 0

    def _preparar(self) -> None:
        self.dir.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        self.dir.mkdir(mode=0o700, exist_ok=True)
        os.chmod(self.dir, 0o700)

    def _anotar(self, entrada: dict) -> None:
        fd = os.open(self.dir / "manifiesto.jsonl", os.O_WRONLY | os.O_APPEND | os.O_CREAT | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, "a", encoding="utf-8") as f:
            f.write(json.dumps(entrada, ensure_ascii=False) + "\n")

    def revisar(self, vm, carpeta: str = DESCARGAS_VM) -> list[dict]:
        nuevos = []
        for nombre, tam in vm.listar(carpeta):
            if self.vistos.get(nombre) == tam:
                continue
            self.vistos[nombre] = tam
            if self.copiados >= MAX_FICHEROS:
                break
            self._preparar()
            base = {"original": nombre[:300], "bytes": tam, "hora": time.strftime("%Y-%m-%dT%H:%M:%S")}
            if tam > MAX_FICHERO or self.total + tam > MAX_SESION:
                self._anotar({**base, "rechazado": "supera el límite de tamaño"})
                print(f"genesis-navegador: descarga rechazada por tamaño ({tam} bytes)", file=self.registro)
                continue
            destino = nombre_seguro(nombre, self.usados)
            tmp = self.dir / f".{destino}.parcial"
            h = hashlib.sha256()
            try:
                fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
                with os.fdopen(fd, "wb") as f:
                    def escribir(b: bytes) -> None:
                        h.update(b)
                        f.write(b)
                    leidos = vm.leer(f"{carpeta}/{nombre}", escribir, min(MAX_FICHERO, MAX_SESION - self.total))
                os.chmod(tmp, 0o600)
                os.rename(tmp, self.dir / destino)
            except (ErrorSesion, OSError, ValueError) as e:
                tmp.unlink(missing_ok=True)
                self._anotar({**base, "rechazado": f"no se pudo copiar: {str(e)[:200]}"})
                print(f"genesis-navegador: descarga no copiada: {e}", file=self.registro)
                continue
            self.total += leidos
            self.copiados += 1
            entrada = {**base, "bytes": leidos, "fichero": destino, "sha256": h.hexdigest()}
            self._anotar(entrada)
            nuevos.append(entrada)
            print(f"genesis-navegador: descarga en cuarentena: {destino} ({leidos} bytes)", file=self.registro)
        return nuevos


class Analizador:
    """Antivirus de la cuarentena: ClamAV (`clamscan`) si está instalado.

    clamscan carga las firmas en cada llamada (unos 10 s y 1 GB medidos en el
    G14), así que se analiza por lotes en un hilo, con `nice`. Por cada fichero
    se avisa `descarga` con `analisis`:
      - limpio: ClamAV no ha encontrado nada;
      - infectado: se renombra a «.infectado», sin permisos, y no se ofrece;
      - sin-analizar: supera los límites de ClamAV o este ha fallado;
      - sin-antivirus: no hay ClamAV.
    Windows decide con ese dato (genesis-lanzador lo ofrece al usuario)."""

    LIMITE = "2000M"

    def __init__(self, cuarentena: Cuarentena, avisar, registro=sys.stderr, orden: str | None = "auto"):
        self.cuarentena = cuarentena
        self.avisar = avisar
        self.registro = registro
        self.orden = shutil.which("clamscan") if orden == "auto" else orden
        self.cola: queue.Queue = queue.Queue()
        self.hilo = threading.Thread(target=self._trabajar, daemon=True)
        self.hilo.start()

    def poner(self, entrada: dict) -> None:
        self.cola.put(entrada)

    def cerrar(self, espera: float = 180) -> None:
        """Termina lo pendiente (antes de avisar «fin» a genesis-lanzador)."""
        self.cola.put(None)
        self.hilo.join(espera)

    def analizar(self, rutas: list[Path]) -> dict[Path, tuple[str, str]]:
        if not self.orden:
            return {r: ("sin-antivirus", "") for r in rutas}
        try:
            r = subprocess.run(["nice", "-n", "10", self.orden, "--no-summary", "--stdout",
                                f"--max-filesize={self.LIMITE}", f"--max-scansize={self.LIMITE}",
                                "--alert-exceeds-max=yes", "--", *map(str, rutas)],
                               capture_output=True, text=True, timeout=900)
            salida = r.stdout.splitlines()
        except (OSError, subprocess.TimeoutExpired) as e:
            print(f"genesis-navegador: el antivirus ha fallado: {e}", file=self.registro)
            salida = []
        res = {}
        for ruta in rutas:
            pre = f"{ruta}: "
            linea = next((l[len(pre):] for l in salida if l.startswith(pre)), None)
            if linea == "OK":
                res[ruta] = ("limpio", "")
            elif linea is not None and linea.endswith(" FOUND"):
                firma = linea[:-len(" FOUND")][:120]
                limites = firma.startswith("Heuristics.Limits.Exceeded")
                res[ruta] = ("sin-analizar", firma) if limites else ("infectado", firma)
            else:
                res[ruta] = ("sin-analizar", "")
        return res

    def _trabajar(self) -> None:
        fin = False
        while not fin:
            lote = [self.cola.get()]
            while True:
                try:
                    lote.append(self.cola.get_nowait())
                except queue.Empty:
                    break
            fin = None in lote
            lote = [e for e in lote if e is not None]
            if not lote:
                continue
            q = self.cuarentena.dir
            res = self.analizar([q / e["fichero"] for e in lote])
            for e in lote:
                ruta = q / e["fichero"]
                estado, firma = res[ruta]
                if estado == "infectado":
                    try:
                        os.chmod(ruta, 0)
                        ruta = ruta.rename(ruta.with_name(ruta.name + ".infectado"))
                    except OSError:
                        pass
                    print(f"genesis-navegador: el antivirus ha parado {e['fichero']}: {firma}", file=self.registro)
                self.cuarentena._anotar({"fichero": e["fichero"], "analisis": estado, "amenaza": firma,
                                         "hora": time.strftime("%Y-%m-%dT%H:%M:%S")})
                self.avisar("descarga", sesion=self.cuarentena.dir.name, fichero=e["fichero"], ruta=str(ruta),
                            bytes=e["bytes"], sha256=e["sha256"], analisis=estado, amenaza=firma)


def vigilar_descargas(s: Sesion, cuarentena: Cuarentena, parar: threading.Event, entregar, cada: float = 2.0) -> None:
    """Hilo: revisa las descargas de la VM cada `cada` segundos hasta `parar`.
    El agente de QEMU solo atiende a un cliente a la vez: se conecta y se suelta
    en cada revisión para no dejarlo ocupado."""
    ultimo = ""
    while not parar.wait(cada):
        if not s.sock_qga.exists():
            continue
        vm = None
        try:
            vm = AgenteVM(s.sock_qga, espera=5)
            for e in cuarentena.revisar(vm):
                entregar(e)
            ultimo = ""
        except (ErrorSesion, OSError, ValueError) as e:
            # Agente aún no listo, VM apagándose o respuesta hostil: se reintenta.
            # Se anota cada error distinto (no uno por vuelta).
            if repr(e) != ultimo and cuarentena.copiados:
                print(f"genesis-navegador: revisión de descargas fallida: {str(e)[:200]}", file=cuarentena.registro)
            ultimo = repr(e)
        finally:
            if vm is not None:
                vm.cerrar()


def orden_regla_shell(pid: int, oculto: bool = False) -> str:
    """Reglas de genesis-shell para el marco del dominio, que se reconoce por
    el PID del sway anidado que lanza el anfitrión (la VM no lo elige).

    El borde no lo pone genesis-shell sino el marco: dentro, la ventana de la
    VM va en mosaico y sway le dibuja el borde aunque pida decoraciones propias.
    Si la ventana de la VM flotara directamente en genesis-shell, le bastaría
    pedir CSD (xdg-decoration) para quitarse el borde (medido, 2026-12-05).
    Una regla por orden: por IPC, sway parte la lista de órdenes por las comas.
    oculto: el marco nace en el scratchpad de genesis-shell (sesión de reserva de
    genesis-lanzador, ya arrancada y lista para mostrarse al instante)."""
    if not isinstance(pid, int) or isinstance(pid, bool) or pid <= 1:
        raise ErrorSesion(f"PID no válido: {pid!r}")
    ordenes = ["floating enable", "border none",
               "resize set width 1280 px height 800 px", "move position center"]
    if oculto:
        ordenes.append("move scratchpad")
    return "; ".join(f"for_window [pid={pid}] {o}" for o in ordenes)


def shell_en_marcha(run: Path) -> tuple[Path, str]:
    """(socket IPC, display Wayland) de genesis-shell, o ErrorSesion."""
    d = run / "genesis-shell"
    ipc, wl = d / "ipc.sock", d / "wayland"
    if not ipc.exists() or not wl.is_file():
        raise ErrorSesion("genesis-shell no está en marcha (tools/shell/genesis-shell)")
    nombre = wl.read_text().strip()
    if not re.fullmatch(r"wayland-[0-9]+", nombre):
        raise ErrorSesion(f"display de genesis-shell no válido: {nombre!r}")
    return ipc, nombre


def aviso(evento: str, **datos) -> str:
    """Línea de estado para quien lanza la sesión (genesis-lanzador): JSON de
    una línea, sin datos de la VM (solo lo que decide el anfitrión)."""
    return json.dumps({"evento": evento, **datos}, ensure_ascii=False, separators=(",", ":"))


def ejecutar(s: Sesion, entorno: dict[str, str], registro=sys.stderr, shell: tuple[Path, str] | None = None,
             estado=None, oculto: bool = False, cuarentena: Path | None = None) -> int:
    def avisar(evento: str, **datos) -> None:
        if estado is not None:
            try:
                print(aviso(evento, **datos), file=estado, flush=True)
            except OSError:
                pass  # quien escuchaba (genesis-lanzador) ya no está: la sesión sigue y se limpia igual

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
    parar = threading.Event()
    hilo = None
    analizador = None
    q = None
    qemu = None

    def barrido_final() -> None:
        """Última revisión de las descargas con la VM aún encendida. Vale para
        los dos finales: marco cerrado y SIGTERM (Alt+F4 en Windows → lanzador)."""
        nonlocal hilo
        if hilo is None or qemu is None or qemu.poll() is not None:
            return
        parar.set()
        hilo.join(10)
        hilo = None
        vm = None
        try:
            vm = AgenteVM(s.sock_qga, espera=5)
            for e in q.revisar(vm):
                analizador.poner(e)
        except (ErrorSesion, OSError, ValueError) as e:
            print(f"genesis-navegador: última revisión de descargas fallida: {str(e)[:200]}", file=registro)
        finally:
            if vm is not None:
                vm.cerrar()

    try:
        subprocess.run(orden_disco(s), check=True)
        # Marco del dominio: un sway anidado con el borde. Dentro de genesis-shell
        # flota sobre Windows; si no, es una ventana más del escritorio.
        s.conf_sway.write_text(config_sway(s), encoding="utf-8")
        entorno_marco = dict(entorno)
        if shell is not None:
            entorno_marco["WAYLAND_DISPLAY"] = shell[1]
            entorno_marco.pop("SWAYSOCK", None)
        # sh espera una línea y hace exec de sway: el PID ya es el del marco, y
        # la regla de genesis-shell queda puesta antes de que aparezca la ventana.
        marco = subprocess.Popen(["sh", "-c", 'read _ && exec "$@"', "sh", "sway", "--unsupported-gpu", "-c", str(s.conf_sway)],
                                 env=entorno_marco, stdin=subprocess.PIPE,
                                 stdout=open(s.ejecucion / "sway.log", "wb"), stderr=subprocess.STDOUT)
        procesos.append(marco)
        if shell is not None:
            r = subprocess.run(["swaymsg", "-s", str(shell[0]), orden_regla_shell(marco.pid, oculto)],
                               capture_output=True, text=True)
            if r.returncode != 0:
                raise ErrorSesion(f"genesis-shell no acepta la regla del marco: {r.stdout.strip()} {r.stderr.strip()}")
        marco.stdin.write(b"\n")
        marco.stdin.close()
        avisar("marco", pid=marco.pid, sesion=s.ident, color=s.color)
        qemu = subprocess.Popen(orden_qemu(s, dns_de_la_red()), stdout=subprocess.DEVNULL, stderr=open(s.ejecucion / "qemu.log", "wb"))
        procesos.append(qemu)
        print(f"genesis-navegador: sesión {s.ident} (CID {s.cid}, puerto {s.puerto})", file=registro)
        if cuarentena is not None:
            q = Cuarentena(cuarentena, s.ident, registro)
            analizador = Analizador(q, avisar, registro)
            hilo = threading.Thread(target=vigilar_descargas, daemon=True, args=(s, q, parar, analizador.poner))
            hilo.start()
        while True:
            if qemu.poll() is not None:
                print(f"genesis-navegador: la VM se ha apagado (código {qemu.returncode}) "
                      f"tras {time.monotonic() - t0:.0f} s", file=registro)
                break
            if marco.poll() is not None:
                print("genesis-navegador: marco cerrado; apagando la VM", file=registro)
                barrido_final()
                monitor(s, "system_powerdown")
                try:
                    qemu.wait(20)
                except subprocess.TimeoutExpired:
                    monitor(s, "quit")
                break
            time.sleep(0.2)
        return 0
    finally:
        barrido_final()
        parar.set()
        if hilo is not None:
            hilo.join(10)
        for p in reversed(procesos):
            _parar(p)
        parar_waypipe(s)
        limpiar(s)
        print(f"genesis-navegador: sesión {s.ident} destruida (disco temporal borrado)", file=registro)
        if analizador is not None:
            analizador.cerrar()
        avisar("fin", sesion=s.ident)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="genesis-navegador", description=__doc__.splitlines()[0])
    ap.add_argument("--dry-run", action="store_true", help="enseña lo que haría sin crear nada")
    ap.add_argument("--color", default=COLOR_DEFECTO, help="color del borde (#rrggbb)")
    ap.add_argument("--dir", type=Path, default=Path(os.environ.get("GENESIS_NAVEGADOR_DIR", DIR_DEFECTO)))
    ap.add_argument("--shell", action="store_true", help="abrir la ventana dentro de genesis-shell, sobre Windows")
    ap.add_argument("--estado", action="store_true", help="avisos JSON de una línea por la salida estándar")
    ap.add_argument("--oculto", action="store_true", help="con --shell: el marco nace oculto (reserva de genesis-lanzador)")
    ap.add_argument("--cuarentena", type=Path, default=None,
                    help="carpeta de cuarentena de las descargas (por defecto ~/.local/share/genesis/cuarentena)")
    ap.add_argument("--sin-descargas", action="store_true", help="no copiar las descargas de la VM")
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
        shell = shell_en_marcha(base) if a.shell else None
        return ejecutar(s, dict(os.environ), shell=shell, estado=sys.stdout if a.estado else None,
                        oculto=a.oculto and shell is not None,
                        cuarentena=None if a.sin_descargas else (a.cuarentena or cuarentena_defecto()))
    except ErrorSesion as e:
        print(f"genesis-navegador: {e}", file=sys.stderr)
        return 2
    except KeyboardInterrupt:
        return 130


if __name__ == "__main__":
    sys.exit(main())
