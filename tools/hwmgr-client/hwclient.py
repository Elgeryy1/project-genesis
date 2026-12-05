#!/usr/bin/env python3
"""Cliente mínimo de genesis.hw/v1 para el servidor de laboratorio.

Uso:
  hwclient.py [--addr 127.0.0.1:47800] OP [JSON_PARAMS]
  hwclient.py GetCapabilities
  hwclient.py SetChargeLimit '{"percent": 80}'

Solo para laboratorio: habla TCP de bucle local con tramas u32 big-endian + JSON.
"""
import argparse
import json
import socket
import struct
import sys
import uuid

MAX_FRAME = 64 * 1024


def call(addr, op, params, req_id=None):
    host, port = addr.rsplit(":", 1)
    body = {"v": "genesis.hw/v1", "id": req_id or uuid.uuid4().hex[:16], "op": op}
    if params is not None:
        body["params"] = params
    data = json.dumps(body).encode()
    with socket.create_connection((host, int(port)), timeout=10) as s:
        s.sendall(struct.pack(">I", len(data)) + data)
        n = struct.unpack(">I", _recv(s, 4))[0]
        if n == 0 or n > MAX_FRAME:
            raise RuntimeError(f"trama de respuesta no válida ({n} bytes)")
        return json.loads(_recv(s, n))


def _recv(s, n):
    buf = b""
    while len(buf) < n:
        chunk = s.recv(n - len(buf))
        if not chunk:
            raise RuntimeError("conexión cerrada")
        buf += chunk
    return buf


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--addr", default="127.0.0.1:47800")
    ap.add_argument("--id")
    ap.add_argument("op")
    ap.add_argument("params", nargs="?")
    a = ap.parse_args()
    params = json.loads(a.params) if a.params else None
    resp = call(a.addr, a.op, params, a.id)
    sys.stdout.reconfigure(encoding="utf-8")
    print(json.dumps(resp, ensure_ascii=False, indent=2))
    return 0 if resp.get("status") in ("ok", "pending") else 1


if __name__ == "__main__":
    sys.exit(main())
