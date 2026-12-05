#!/usr/bin/env python3
"""qga.py — Cliente mínimo del agente de QEMU (qemu-ga) para Project Genesis.

Uso:
  qga.py SOCKET ping
  qga.py SOCKET ps 'COMANDO DE POWERSHELL'     ejecuta y muestra la salida
  qga.py SOCKET leer 'C:\\ruta\\fichero'        muestra un fichero del invitado

Sale con el código del comando (ps), 0 si va bien y 1 si el agente no responde.
"""
import base64, json, random, socket, sys, time


class Agente:
    def __init__(self, ruta, espera=5.0):
        self.s = socket.socket(socket.AF_UNIX)
        self.s.settimeout(espera)
        self.s.connect(ruta)
        self.buf = b""
        n = random.randint(1, 2**31)
        self.enviar({"execute": "guest-sync-delimited", "arguments": {"id": n}})
        while True:  # descarta lo anterior hasta la respuesta del sync
            r = self.recibir()
            if r.get("return") == n:
                break

    def enviar(self, o):
        self.s.sendall(json.dumps(o).encode() + b"\n")

    def recibir(self):
        while b"\n" not in self.buf:
            c = self.s.recv(65536)
            if not c:
                raise ConnectionError("el agente cerró la conexión")
            self.buf += c
        linea, self.buf = self.buf.split(b"\n", 1)
        linea = linea.lstrip(b"\xff")
        return json.loads(linea) if linea.strip() else self.recibir()

    def llamar(self, cmd, **args):
        self.enviar({"execute": cmd, "arguments": args} if args else {"execute": cmd})
        r = self.recibir()
        if "error" in r:
            raise RuntimeError(r["error"].get("desc", r["error"]))
        return r.get("return")

    def ps(self, codigo, tiempo=120):
        pid = self.llamar("guest-exec", path="powershell.exe",
                          arg=["-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", codigo],
                          **{"capture-output": True})["pid"]
        fin = time.time() + tiempo
        while time.time() < fin:
            st = self.llamar("guest-exec-status", pid=pid)
            if st.get("exited"):
                out = base64.b64decode(st.get("out-data", "")).decode("utf-8", "replace")
                err = base64.b64decode(st.get("err-data", "")).decode("utf-8", "replace")
                return st.get("exitcode", 0), out, err
            time.sleep(0.5)
        return 124, "", "tiempo agotado"


def main():
    if len(sys.argv) < 3:
        print(__doc__); return 2
    try:
        a = Agente(sys.argv[1])
    except Exception as e:
        print(f"qga: sin agente ({e})"); return 1
    orden = sys.argv[2]
    if orden == "ping":
        a.llamar("guest-ping"); print("qga: el agente responde"); return 0
    if orden == "ps":
        rc, out, err = a.ps(sys.argv[3])
        sys.stdout.write(out); sys.stderr.write(err); return rc
    if orden == "leer":
        rc, out, err = a.ps(f"Get-Content -Raw -LiteralPath '{sys.argv[3]}'")
        sys.stdout.write(out); sys.stderr.write(err); return rc
    print(__doc__); return 2


if __name__ == "__main__":
    sys.exit(main())
