#!/usr/bin/env python3
"""genesis-netd — Gestor de red de Project Genesis.

El Wi-Fi físico del G14 lo maneja el anfitrión Ubuntu (NetworkManager). Este
servicio deja que la app «Genesis Red» de la VM de Windows lo controle como si
fuera el Wi-Fi de Windows: escanear, conectar, desconectar, redes guardadas,
conexión automática, WPA2/WPA3 personal y WPA2-Enterprise (PEAP/MSCHAPv2).
La conexión es del anfitrión, así que la comparten Ubuntu y todas las VM (NAT).

Protocolo: TCP en 127.0.0.1:47801, una petición JSON por línea y una respuesta
JSON por línea. Desde la VM se llega por 10.0.2.2:47801 (la red de usuario de
QEMU lleva esa dirección al 127.0.0.1 del anfitrión), sin depender de Internet.

  petición:  {"v": "genesis.net/v1", "id": "...", "op": "...", "params": {...}}
  respuesta: {"v": "genesis.net/v1", "id": "...", "ok": true,  "result": {...}}
             {"v": "genesis.net/v1", "id": "...", "ok": false, "error": {"code": "...", "message": "..."}}

Operaciones: version, status, scan, saved, connect, disconnect, forget,
autoconnect, radio.

Seguridad:
- Solo escucha en bucle local; peticiones de hasta 64 KiB; tiempo máximo por
  conexión y por orden de nmcli, para que nada se quede colgado.
- Las contraseñas nunca van en la línea de órdenes (se escriben en el fichero
  de conexión de NetworkManager, root y 0600) ni en el registro.
- Lista cerrada de operaciones y validación de cada parámetro.

Uso:
  genesis-netd [--listen 127.0.0.1:47801] [--simulado]
  genesis-netd --cli status|scan|saved|disconnect|forget SSID   (para el anfitrión)
"""
from __future__ import annotations

import argparse
import hashlib
import json
import logging
import os
import socket
import socketserver
import subprocess
import sys
import tempfile
import threading
import time
from dataclasses import dataclass, field, asdict
from typing import Callable, Optional

API = "genesis.net/v1"
VERSION = "1.0.0"
MAX_REQUEST = 64 * 1024
CONN_DIR = "/etc/NetworkManager/system-connections"
PREFIX = "genesis-"

log = logging.getLogger("genesis-netd")


# ---------------------------------------------------------------------------
# Errores y modelo
# ---------------------------------------------------------------------------

class NetError(Exception):
    def __init__(self, code: str, message: str):
        super().__init__(message)
        self.code = code
        self.message = message


@dataclass
class Network:
    ssid: str
    signal: int            # 0-100
    security: str          # "abierta" | "wpa2" | "wpa3" | "wpa2-wpa3" | "empresa" | "wep"
    frequency_mhz: int = 0
    in_use: bool = False
    saved: bool = False


@dataclass
class Saved:
    ssid: str
    name: str
    autoconnect: bool
    security: str


@dataclass
class Status:
    radio: bool
    state: str             # "conectado" | "conectando" | "desconectado" | "sin-wifi"
    ssid: Optional[str] = None
    signal: Optional[int] = None
    ipv4: Optional[str] = None
    wired: bool = False
    internet: str = "desconocido"   # NetworkManager: full | limited | portal | none | unknown


def security_from_nm(sec: str) -> str:
    """Traduce la columna SECURITY de nmcli («WPA2 WPA3», «WPA2 802.1X», «--»…)."""
    s = sec.upper()
    if "802.1X" in s or "EAP" in s:
        return "empresa"
    has3 = "WPA3" in s or "SAE" in s
    has2 = "WPA2" in s or "WPA1" in s or "WPA " in s + " "
    if has3 and has2:
        return "wpa2-wpa3"
    if has3:
        return "wpa3"
    if has2:
        return "wpa2"
    if "WEP" in s:
        return "wep"
    return "abierta"


def split_terse(line: str) -> list[str]:
    """Divide una línea de `nmcli -t` por ':' respetando '\\:' y '\\\\'."""
    out, cur, esc = [], [], False
    for ch in line:
        if esc:
            cur.append(ch)
            esc = False
        elif ch == "\\":
            esc = True
        elif ch == ":":
            out.append("".join(cur))
            cur = []
        else:
            cur.append(ch)
    out.append("".join(cur))
    return out


def conn_name(ssid: str) -> str:
    return PREFIX + hashlib.sha256(ssid.encode("utf-8")).hexdigest()[:12]


def keyfile_escape(value: str) -> str:
    """Escapa un valor de cadena para un fichero de claves de GLib (NetworkManager)."""
    out = []
    for i, ch in enumerate(value):
        if ch == "\\":
            out.append("\\\\")
        elif ch == "\n":
            out.append("\\n")
        elif ch == "\r":
            out.append("\\r")
        elif ch == "\t":
            out.append("\\t")
        elif ch == " " and i == 0:
            out.append("\\s")
        else:
            out.append(ch)
    return "".join(out)


def validate_ssid(ssid) -> str:
    if not isinstance(ssid, str) or not ssid:
        raise NetError("invalid_params", "falta el nombre de la red (ssid)")
    if len(ssid.encode("utf-8")) > 32:
        raise NetError("invalid_params", "el nombre de la red tiene más de 32 bytes")
    if any(ord(c) < 32 for c in ssid):
        raise NetError("invalid_params", "el nombre de la red tiene caracteres de control")
    return ssid


def build_keyfile(ssid: str, security: str, password: Optional[str], identity: Optional[str],
                  autoconnect: bool, hidden: bool) -> str:
    """Fichero .nmconnection para una red Wi-Fi. Las claves quedan en el fichero, no en argv."""
    name = conn_name(ssid)
    ssid_bytes = ";".join(str(b) for b in ssid.encode("utf-8")) + ";"
    lines = [
        "[connection]",
        f"id={name}",
        "type=wifi",
        f"autoconnect={'true' if autoconnect else 'false'}",
        "permissions=",
        "",
        "[wifi]",
        "mode=infrastructure",
        f"ssid={ssid_bytes}",
        f"hidden={'true' if hidden else 'false'}",
        "",
    ]
    if security in ("wpa2", "wpa2-wpa3", "wpa3"):
        if password is None or not (8 <= len(password) <= 63 or
                                    (len(password) == 64 and all(c in "0123456789abcdefABCDEF" for c in password))):
            raise NetError("invalid_params", "la contraseña Wi-Fi debe tener de 8 a 63 caracteres")
        if security == "wpa3" and len(password) == 64:
            raise NetError("invalid_params", "WPA3 necesita la contraseña, no la clave hexadecimal")
        lines += [
            "[wifi-security]",
            f"key-mgmt={'sae' if security == 'wpa3' else 'wpa-psk'}",
            f"psk={keyfile_escape(password)}",
            "",
        ]
    elif security == "empresa":
        if not identity or not password:
            raise NetError("invalid_params", "la red pide usuario y contraseña")
        if any(ord(c) < 32 for c in identity):
            raise NetError("invalid_params", "el usuario tiene caracteres de control")
        lines += [
            "[wifi-security]",
            "key-mgmt=wpa-eap",
            "",
            "[802-1x]",
            "eap=peap;",
            f"identity={keyfile_escape(identity)}",
            f"password={keyfile_escape(password)}",
            "phase2-auth=mschapv2",
            "",
        ]
    elif security == "abierta":
        pass
    else:
        raise NetError("unsupported", f"seguridad no admitida: {security}")
    lines += ["[ipv4]", "method=auto", "", "[ipv6]", "method=auto", ""]
    return "\n".join(lines)


# ---------------------------------------------------------------------------
# Backends
# ---------------------------------------------------------------------------

Runner = Callable[[list[str], float], "subprocess.CompletedProcess[str]"]


def default_runner(argv: list[str], timeout: float) -> "subprocess.CompletedProcess[str]":
    return subprocess.run(argv, capture_output=True, text=True, timeout=timeout,
                          env={**os.environ, "LC_ALL": "C"})


class NmcliBackend:
    """NetworkManager por nmcli. Las órdenes nunca llevan contraseñas."""

    def __init__(self, run: Runner = default_runner, conn_dir: str = CONN_DIR):
        self.run = run
        self.conn_dir = conn_dir
        self.lock = threading.Lock()

    def _nm(self, args: list[str], timeout: float = 15) -> str:
        try:
            r = self.run(["nmcli", *args], timeout)
        except subprocess.TimeoutExpired:
            raise NetError("timeout", "NetworkManager no ha respondido a tiempo")
        except FileNotFoundError:
            raise NetError("not_available", "NetworkManager (nmcli) no está instalado")
        if r.returncode != 0:
            msg = (r.stderr or r.stdout or "").strip().splitlines()
            raise NetError("backend_failure", msg[-1] if msg else f"nmcli terminó con {r.returncode}")
        return r.stdout

    def _wifi_device(self) -> Optional[str]:
        for line in self._nm(["-t", "-f", "DEVICE,TYPE", "device"]).splitlines():
            f = split_terse(line)
            if len(f) >= 2 and f[1] == "wifi":
                return f[0]
        return None

    def saved(self) -> list[Saved]:
        out = []
        for line in self._nm(["-t", "-f", "NAME,TYPE,AUTOCONNECT", "connection", "show"]).splitlines():
            f = split_terse(line)
            if len(f) < 3 or f[1] != "802-11-wireless":
                continue
            d = self._nm(["-t", "-f", "802-11-wireless.ssid,802-11-wireless-security.key-mgmt",
                          "connection", "show", f[0]])
            kv = dict(split_terse(x)[:2] for x in d.splitlines() if ":" in x)
            ssid = kv.get("802-11-wireless.ssid", f[0])
            km = kv.get("802-11-wireless-security.key-mgmt", "")
            sec = {"sae": "wpa3", "wpa-psk": "wpa2", "wpa-eap": "empresa"}.get(km, "abierta" if not km else km)
            out.append(Saved(ssid=ssid, name=f[0], autoconnect=f[2] == "yes", security=sec))
        return out

    def status(self) -> Status:
        radio = self._nm(["radio", "wifi"]).strip() == "enabled"
        st = Status(radio=radio, state="desconectado")
        dev = self._wifi_device()
        if dev is None:
            st.state = "sin-wifi"
        for line in self._nm(["-t", "-f", "DEVICE,TYPE,STATE,CONNECTION", "device"]).splitlines():
            f = split_terse(line)
            if len(f) < 4:
                continue
            if f[1] == "ethernet" and f[2] == "connected":
                st.wired = True
            if f[0] == dev:
                if f[2] == "connected":
                    st.state = "conectado"
                elif f[2].startswith("connecting"):
                    st.state = "conectando"
        if st.state == "conectado" and dev:
            for line in self._nm(["-t", "-f", "IN-USE,SSID,SIGNAL", "device", "wifi", "list",
                                  "--rescan", "no"]).splitlines():
                f = split_terse(line)
                if len(f) >= 3 and f[0] == "*":
                    st.ssid, st.signal = f[1], int(f[2] or 0)
            ip = self._nm(["-t", "-f", "IP4.ADDRESS", "device", "show", dev])
            for line in ip.splitlines():
                f = split_terse(line)
                if len(f) >= 2 and f[1]:
                    st.ipv4 = f[1]
                    break
        try:
            st.internet = {"full": "completa", "limited": "limitada", "portal": "portal",
                           "none": "sin-internet"}.get(self._nm(["networking", "connectivity"]).strip(),
                                                       "desconocido")
        except NetError:
            pass
        return st

    def scan(self, rescan: bool = True) -> list[Network]:
        saved = {s.ssid for s in self.saved()}
        raw = self._nm(["-t", "-f", "IN-USE,SSID,SIGNAL,SECURITY,FREQ", "device", "wifi", "list",
                        "--rescan", "yes" if rescan else "no"], timeout=25)
        best: dict[str, Network] = {}
        for line in raw.splitlines():
            f = split_terse(line)
            if len(f) < 5 or not f[1]:
                continue      # redes ocultas: sin nombre
            try:
                freq = int(f[4].split()[0])
            except (ValueError, IndexError):
                freq = 0
            n = Network(ssid=f[1], signal=int(f[2] or 0), security=security_from_nm(f[3]),
                        frequency_mhz=freq, in_use=f[0] == "*", saved=f[1] in saved)
            prev = best.get(n.ssid)
            if prev is None or n.signal > prev.signal or n.in_use:
                n.in_use = n.in_use or (prev.in_use if prev else False)
                best[n.ssid] = n
        return sorted(best.values(), key=lambda n: (not n.in_use, -n.signal, n.ssid.lower()))

    def connect(self, ssid: str, security: Optional[str], password: Optional[str],
                identity: Optional[str], autoconnect: bool, hidden: bool) -> Status:
        ssid = validate_ssid(ssid)
        name = conn_name(ssid)
        existing = {s.ssid: s for s in self.saved()}
        if password is None and identity is None and ssid in existing:
            # Red guardada: conectar sin pedir la clave otra vez.
            self._nm(["--wait", "45", "connection", "up", "id", existing[ssid].name], timeout=60)
            return self.status()
        if security is None:
            found = [n for n in self.scan(rescan=False) if n.ssid == ssid]
            security = found[0].security if found else ("wpa2" if password else "abierta")
        text = build_keyfile(ssid, security, password, identity, autoconnect, hidden)
        path = os.path.join(self.conn_dir, name + ".nmconnection")
        os.makedirs(self.conn_dir, exist_ok=True)
        fd, tmp = tempfile.mkstemp(dir=self.conn_dir, prefix=".genesis-")
        try:
            os.chmod(tmp, 0o600)   # mkstemp ya la crea 0600; por si acaso
            with os.fdopen(fd, "w", encoding="utf-8") as fh:
                fh.write(text)
            os.replace(tmp, path)
        except BaseException:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            raise
        self._nm(["connection", "load", path])
        try:
            self._nm(["--wait", "45", "connection", "up", "id", name], timeout=60)
        except NetError as e:
            if "Secrets were required" in e.message or "802-1x" in e.message or "psk" in e.message.lower():
                raise NetError("auth_failed", "contraseña o usuario incorrectos")
            raise
        return self.status()

    def disconnect(self) -> Status:
        dev = self._wifi_device()
        if dev:
            try:
                self._nm(["device", "disconnect", dev])
            except NetError as e:
                if "not active" not in e.message:
                    raise
        return self.status()

    def forget(self, ssid: str) -> None:
        ssid = validate_ssid(ssid)
        for s in self.saved():
            if s.ssid == ssid:
                self._nm(["connection", "delete", "id", s.name])
                return
        raise NetError("not_found", "esa red no está guardada")

    def set_autoconnect(self, ssid: str, on: bool) -> None:
        ssid = validate_ssid(ssid)
        for s in self.saved():
            if s.ssid == ssid:
                self._nm(["connection", "modify", "id", s.name, "connection.autoconnect",
                          "yes" if on else "no"])
                return
        raise NetError("not_found", "esa red no está guardada")

    def set_radio(self, on: bool) -> Status:
        self._nm(["radio", "wifi", "on" if on else "off"])
        return self.status()


@dataclass
class FakeBackend:
    """Backend simulado para pruebas y para la VM de laboratorio en WSL (--simulado)."""
    networks: list[Network] = field(default_factory=lambda: [
        Network("Casa", 82, "wpa2-wpa3", 5180),
        Network("Vecino 2G", 41, "wpa2", 2437),
        Network("Insti", 63, "empresa", 5500),
        Network("Cafeteria", 30, "abierta", 2412),
    ])
    passwords: dict = field(default_factory=lambda: {"Casa": "clave-de-prueba"})
    saved_: dict = field(default_factory=dict)
    connected: Optional[str] = None
    radio: bool = True
    delay: float = 0.0

    def status(self) -> Status:
        if not self.radio:
            return Status(radio=False, state="desconectado")
        if self.connected:
            n = next(n for n in self.networks if n.ssid == self.connected)
            return Status(radio=True, state="conectado", ssid=n.ssid, signal=n.signal,
                          ipv4="192.168.1.50/24", internet="completa")
        return Status(radio=True, state="desconectado")

    def saved(self) -> list[Saved]:
        return [Saved(ssid=k, name=conn_name(k), autoconnect=v["auto"], security=v["sec"])
                for k, v in sorted(self.saved_.items())]

    def scan(self, rescan: bool = True) -> list[Network]:
        time.sleep(self.delay)
        out = []
        for n in self.networks:
            out.append(Network(n.ssid, n.signal, n.security, n.frequency_mhz,
                               in_use=n.ssid == self.connected, saved=n.ssid in self.saved_))
        return sorted(out, key=lambda n: (not n.in_use, -n.signal))

    def connect(self, ssid, security, password, identity, autoconnect, hidden) -> Status:
        ssid = validate_ssid(ssid)
        time.sleep(self.delay)
        n = next((n for n in self.networks if n.ssid == ssid), None)
        if n is None:
            raise NetError("not_found", "no se ve esa red")
        sec = security or n.security
        if ssid in self.saved_ and password is None and identity is None:
            self.connected = ssid
            return self.status()
        build_keyfile(ssid, sec, password, identity, autoconnect, hidden)   # misma validación
        if sec != "abierta" and self.passwords.get(ssid) not in (None, password):
            raise NetError("auth_failed", "contraseña o usuario incorrectos")
        self.saved_[ssid] = {"auto": autoconnect, "sec": sec}
        self.connected = ssid
        return self.status()

    def disconnect(self) -> Status:
        self.connected = None
        return self.status()

    def forget(self, ssid) -> None:
        if self.saved_.pop(validate_ssid(ssid), None) is None:
            raise NetError("not_found", "esa red no está guardada")
        if self.connected == ssid:
            self.connected = None

    def set_autoconnect(self, ssid, on) -> None:
        if validate_ssid(ssid) not in self.saved_:
            raise NetError("not_found", "esa red no está guardada")
        self.saved_[ssid]["auto"] = bool(on)

    def set_radio(self, on) -> Status:
        self.radio = bool(on)
        if not on:
            self.connected = None
        return self.status()


# ---------------------------------------------------------------------------
# Servicio
# ---------------------------------------------------------------------------

OPS = {"version", "status", "scan", "saved", "connect", "disconnect", "forget", "autoconnect", "radio"}


class Service:
    def __init__(self, backend):
        self.backend = backend
        self.lock = threading.Lock()     # una orden de red a la vez

    def handle(self, req) -> dict:
        rid = req.get("id") if isinstance(req, dict) else None
        if not isinstance(rid, str) or not (1 <= len(rid) <= 64):
            rid = None
        try:
            if not isinstance(req, dict) or req.get("v") != API:
                raise NetError("bad_request", f"se esperaba {{\"v\": \"{API}\"}}")
            op = req.get("op")
            if op not in OPS:
                raise NetError("unknown_op", f"operación desconocida: {op!r}")
            p = req.get("params") or {}
            if not isinstance(p, dict):
                raise NetError("invalid_params", "params debe ser un objeto")
            result = self._dispatch(op, p)
            return {"v": API, "id": rid, "ok": True, "result": result}
        except NetError as e:
            return {"v": API, "id": rid, "ok": False, "error": {"code": e.code, "message": e.message}}
        except Exception as e:  # nunca se cae el servicio por una petición
            log.exception("error interno")
            return {"v": API, "id": rid, "ok": False, "error": {"code": "internal", "message": type(e).__name__}}

    def _dispatch(self, op: str, p: dict):
        if op == "version":
            return {"api": API, "version": VERSION}
        with self.lock:
            b = self.backend
            if op == "status":
                return asdict(b.status())
            if op == "scan":
                return {"networks": [asdict(n) for n in b.scan(bool(p.get("rescan", True)))]}
            if op == "saved":
                return {"saved": [asdict(s) for s in b.saved()]}
            if op == "connect":
                sec = p.get("security")
                if sec is not None and sec not in ("abierta", "wpa2", "wpa3", "wpa2-wpa3", "empresa"):
                    raise NetError("invalid_params", "seguridad no válida")
                for k in ("password", "identity"):
                    if p.get(k) is not None and not isinstance(p.get(k), str):
                        raise NetError("invalid_params", f"{k} debe ser texto")
                log.info("conectar a %r (seguridad %s, guardar=%s)", p.get("ssid"), sec, p.get("autoconnect", True))
                return asdict(b.connect(p.get("ssid"), sec, p.get("password"), p.get("identity"),
                                        bool(p.get("autoconnect", True)), bool(p.get("hidden", False))))
            if op == "disconnect":
                return asdict(b.disconnect())
            if op == "forget":
                b.forget(p.get("ssid"))
                return {"forgotten": p.get("ssid")}
            if op == "autoconnect":
                b.set_autoconnect(p.get("ssid"), bool(p.get("on", True)))
                return {"ssid": p.get("ssid"), "autoconnect": bool(p.get("on", True))}
            if op == "radio":
                return asdict(b.set_radio(bool(p.get("on", True))))
        raise NetError("unknown_op", op)


class Handler(socketserver.StreamRequestHandler):
    timeout = 120

    def handle(self):
        svc: Service = self.server.service  # type: ignore[attr-defined]
        while True:
            try:
                line = self.rfile.readline(MAX_REQUEST + 1)
            except (socket.timeout, OSError):
                return
            if not line:
                return
            if len(line) > MAX_REQUEST:
                self._send({"v": API, "id": None, "ok": False,
                            "error": {"code": "too_large", "message": "petición demasiado grande"}})
                return
            try:
                req = json.loads(line)
            except (ValueError, UnicodeDecodeError):
                req = None
            self._send(svc.handle(req) if req is not None else
                       {"v": API, "id": None, "ok": False, "error": {"code": "bad_request", "message": "JSON no válido"}})

    def _send(self, obj):
        self.wfile.write(json.dumps(obj, ensure_ascii=False).encode("utf-8") + b"\n")
        self.wfile.flush()


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True

    def __init__(self, addr, service: Service):
        if not addr[0].startswith("127.") and addr[0] not in ("::1", "localhost"):
            raise SystemExit("genesis-netd: solo escucha en bucle local")
        super().__init__(addr, Handler)
        self.service = service


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(prog="genesis-netd", description=__doc__.split("\n\n")[0])
    ap.add_argument("--listen", default="127.0.0.1:47801")
    ap.add_argument("--simulado", action="store_true", help="backend simulado (pruebas)")
    ap.add_argument("--cli", nargs="+", metavar="ORDEN", help="ejecutar una orden y salir")
    a = ap.parse_args(argv)
    logging.basicConfig(level=logging.INFO, format="genesis-netd: %(message)s", stream=sys.stderr)
    backend = FakeBackend() if a.simulado else NmcliBackend()
    svc = Service(backend)
    if a.cli:
        op, *rest = a.cli
        params = {"ssid": rest[0]} if rest else {}
        r = svc.handle({"v": API, "id": "cli", "op": op, "params": params})
        print(json.dumps(r, ensure_ascii=False, indent=2))
        return 0 if r["ok"] else 1
    host, port = a.listen.rsplit(":", 1)
    srv = Server((host, int(port)), svc)
    log.info("escuchando en %s (%s)", a.listen, "simulado" if a.simulado else "NetworkManager")
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
