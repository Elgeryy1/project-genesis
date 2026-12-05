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
     testigo en Windows; con --aislamiento, que Windows no tiene los píxeles de
     Chrome (en su pantalla solo está el testigo) ni recibe lo que se teclea en
     Chrome (GetLastInputInfo, con control positivo tecleando en Windows);
  5. abre una ventana de Windows delante de Chrome: el marco tiene que
     esconderse (no taparla) y volver cuando se cierra;
  6. maximiza y restaura con Win+Arriba/Abajo (la barra de título de Windows) y
     comprueba que Chrome sigue a la ventana;
  7. con --descarga, baja un fichero real en ese Chrome y comprueba que llega a
     la cuarentena del anfitrión (0600, SHA-256 en el manifiesto); deja además
     el fichero de prueba EICAR en las descargas de la VM;
  8. lo cierra desde Windows (Alt+F4) y comprueba que su VM desaparece;
  9. con --descarga: pulsa «Guardar en Descargas» en el aviso de Windows (UI
     Automation, desde la sesión del usuario) y comprueba que el fichero llega con el mismo SHA-256 y la marca
     de la Web, y que EICAR se queda bloqueado en la cuarentena.

Imprime una línea por comprobación y sale con 0 si todas pasan. No cambia nada
fuera de la sesión: lo que abre lo cierra.

Uso: prueba-e2e.py [--captura FICHERO.png] [--descarga] [--aislamiento]
"""
from __future__ import annotations

import argparse
import base64
import hashlib
import json
import os
import re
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


TMP_WIN = r"C:\Users\genesis\AppData\Local\Temp"


def ps_usuario(script: str, espera: float = 90, esperar_fin: bool = True) -> str:
    """PowerShell en la sesión del usuario de Windows (tarea programada
    interactiva, sin ventana: conhost --headless). El agente de QEMU corre como
    SYSTEM en la sesión 0 y no ve el escritorio."""
    cuerpo = ("& {\n" + script + "\n} *> '" + TMP_WIN + "\\genesis-prueba.txt'\n"
              "Set-Content '" + TMP_WIN + "\\genesis-hecho.txt' 'hecho'")
    b = base64.b64encode(cuerpo.encode()).decode()
    ps(rf"""Remove-Item -Force -ErrorAction SilentlyContinue '{TMP_WIN}\genesis-prueba.txt','{TMP_WIN}\genesis-listo.txt','{TMP_WIN}\genesis-hecho.txt'
[IO.File]::WriteAllText('{TMP_WIN}\genesis-prueba.ps1', [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('{b}')), (New-Object Text.UTF8Encoding $true))
$a = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument '--headless powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{TMP_WIN}\genesis-prueba.ps1"'
$p = New-ScheduledTaskPrincipal -UserId genesis -LogonType Interactive -RunLevel Limited
Register-ScheduledTask -TaskName GenesisPrueba -Action $a -Principal $p -Force | Out-Null
Start-ScheduledTask -TaskName GenesisPrueba""")
    return terminar_usuario(espera) if esperar_fin else ""


def terminar_usuario(espera: float = 90) -> str:
    # El estado de la tarea no basta: antes de pasar a Running está en Ready.
    esperar(lambda: ps(rf"Test-Path '{TMP_WIN}\genesis-hecho.txt'") == "True", espera, 1)
    return ps(rf"Get-Content -Raw -Encoding UTF8 '{TMP_WIN}\genesis-prueba.txt'; "
              "Unregister-ScheduledTask -TaskName GenesisPrueba -Confirm:$false")


def pulsar(ventana: str, boton: str) -> bool:
    """Pulsa un botón de una ventana de Windows con UI Automation."""
    r = ps_usuario(f"""Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$A = [Windows.Automation.AutomationElement]
$w = $A::RootElement.FindFirst([Windows.Automation.TreeScope]::Children, (New-Object Windows.Automation.PropertyCondition($A::NameProperty, '{ventana}')))
if (-not $w) {{ 'sin ventana'; return }}
$b = $w.FindFirst([Windows.Automation.TreeScope]::Descendants, (New-Object Windows.Automation.PropertyCondition($A::NameProperty, '{boton}')))
if (-not $b) {{ 'sin boton'; return }}
$b.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke(); 'pulsado'""")
    return "pulsado" in r


ENTRADA = r"""Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class Entrada {
  [StructLayout(LayoutKind.Sequential)] struct LII { public uint cb; public uint t; }
  [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LII p);
  public static uint Ultima() { var l = new LII(); l.cb = 8; GetLastInputInfo(ref l); return l.t; }
}
'@
Set-Content '%s\genesis-listo.txt' 'listo'
$a = [Entrada]::Ultima(); $n = 0; $fin = (Get-Date).AddSeconds(%d)
while ((Get-Date) -lt $fin) { $b = [Entrada]::Ultima(); if ($b -ne $a) { $n++; $a = $b }; Start-Sleep -Milliseconds 50 }
"cambios=$n"
"""


def entrada_en_windows(accion, segundos: int = 8) -> int | None:
    """Cuántas veces cambia la última entrada de Windows mientras se hace `accion`."""
    ps_usuario(ENTRADA % (TMP_WIN, segundos), esperar_fin=False)
    if not esperar(lambda: ps(rf"Test-Path '{TMP_WIN}\genesis-listo.txt'") == "True", 60, 0.5):
        terminar_usuario()
        return None
    time.sleep(1)
    accion()
    r = re.search(r"cambios=(\d+)", terminar_usuario(segundos + 30))
    return int(r[1]) if r else None


def teclear_en_shell(*args: str) -> None:
    wl = (SHELL / "wayland").read_text().strip()
    subprocess.run(["wtype", *args], env={**os.environ, "WAYLAND_DISPLAY": wl}, check=False, timeout=30)


def recorte(img, caja):
    x0, y0, x1, y1 = caja
    w, h = x1 - x0, y1 - y0
    return img.crop((int(x0 + w * 0.1), int(y0 + h * 0.1), int(x1 - w * 0.1), int(y1 - h * 0.1))).convert("RGB")


def pantalla_de_windows_sin_chrome(m: dict, qemu: dict, tmp: Path) -> tuple[bool, str]:
    """La pantalla de Windows (screendump de QEMU) bajo Chrome solo tiene el
    testigo (fondo 24,24,24), y no se parece a lo que se ve en el anfitrión."""
    from PIL import Image, ImageChops, ImageStat
    win, host = tmp / "windows.ppm", tmp / "anfitrion.png"
    monitor(f"screendump {win}")
    time.sleep(1)
    wl = (SHELL / "wayland").read_text().strip()
    subprocess.run(["grim", str(host)], env={**os.environ, "WAYLAND_DISPLAY": wl}, check=True)
    iw, ih = Image.open(win), Image.open(host)
    W, H = iw.size
    esc = min(qemu["width"] / W, qemu["height"] / H)
    ox = qemu["x"] + (qemu["width"] - W * esc) / 2
    oy = qemu["y"] + (qemu["height"] - H * esc) / 2
    r = m["rect"]
    caja_w = ((r["x"] - ox) / esc, (r["y"] - oy) / esc, (r["x"] + r["width"] - ox) / esc, (r["y"] + r["height"] - oy) / esc)
    cw = recorte(iw, caja_w)
    ch = recorte(ih, (r["x"], r["y"], r["x"] + r["width"], r["y"] + r["height"])).resize(cw.size)
    fondo = dict((c, n) for n, c in cw.getcolors(cw.width * cw.height)).get((24, 24, 24), 0) / (cw.width * cw.height)
    distinto = sum(ImageStat.Stat(ImageChops.difference(cw, ch)).mean) / 3
    win.unlink(missing_ok=True)
    host.unlink(missing_ok=True)
    return fondo > 0.8 and distinto > 20, f"testigo {fondo:.0%} del área; diferencia con Chrome {distinto:.0f}/255"


def registro_agente(n: int = 40, desde: str = "") -> str:
    """Últimas líneas del registro del agente; con `desde` (hora ISO de
    Windows), solo las de entonces en adelante (no las de pruebas anteriores)."""
    r = ps(rf"Get-Content C:\Users\genesis\AppData\Local\Genesis\agente.log -Tail {n} -Encoding UTF8")
    return "\n".join(l for l in r.splitlines() if l[:19] >= desde)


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
    ap.add_argument("--aislamiento", action="store_true", help="comprobar que Windows no recibe imagen ni teclas de Chrome")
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

    # Orden de apilado: el usuario abre el Bloc de notas desde Inicio (una
    # ventana que pasa al frente de verdad; las de procesos en segundo plano
    # Windows las deja detrás de la activa y no tapan a Chrome).
    a_la_vista = lambda: next((n.get("visible") for n in marcos() if n["pid"] == m["pid"]), None)
    monitor("sendkey meta_l")
    time.sleep(1.5)
    teclas("notepad")
    time.sleep(2.5)
    t0 = time.monotonic()
    monitor("sendkey ret")
    escondido = esperar(lambda: a_la_vista() is False, 20, 0.2)
    t_esc = time.monotonic() - t0
    time.sleep(3)
    sigue = a_la_vista() is False  # escondido mientras el Bloc de notas está delante
    if a.captura:
        monitor(f"screendump {a.captura.with_name(a.captura.stem + '-bloc.ppm')}")
    monitor("sendkey alt-f4")  # cierra el Bloc de notas (vacío, no pregunta)
    t0 = time.monotonic()
    vuelve = esperar(lambda: a_la_vista() is True, 20, 0.2)
    t_vuelve = time.monotonic() - t0
    comprobar("el Bloc de notas delante esconde a Chrome y, al cerrarlo, vuelve",
              bool(escondido) and sigue and bool(vuelve), f"se esconde en {t_esc:.1f} s; vuelve en {t_vuelve:.1f} s")
    time.sleep(1)

    if a.aislamiento:
        q = next(n for n in arbol() if n.get("app_id") == "qemu")["rect"]
        tmp = Path(os.environ.get("TMPDIR", "/tmp"))
        ok, det = pantalla_de_windows_sin_chrome(next(n for n in marcos() if n["pid"] == m["pid"]), q, tmp)
        comprobar("Windows no tiene la imagen de Chrome (en su pantalla solo está el testigo)", ok, det)
        ipc = str(SHELL / "ipc.sock")
        subprocess.run(["swaymsg", "-s", ipc, f"[pid={m['pid']}] focus"], capture_output=True)
        en_chrome = entrada_en_windows(lambda: teclear_en_shell("-d", "40", "genesis aislado 123"))
        subprocess.run(["swaymsg", "-s", ipc, "[app_id=qemu] focus"], capture_output=True)
        control = entrada_en_windows(lambda: teclear_en_shell("-k", "Shift_L"))
        subprocess.run(["swaymsg", "-s", ipc, f"[pid={m['pid']}] focus"], capture_output=True)
        comprobar("Windows no recibe lo que se teclea en Chrome (control: sí recibe lo suyo)",
                  en_chrome == 0 and bool(control), f"tecleando en Chrome: {en_chrome} cambios; en Windows: {control}")

    # Descarga real en Chrome (orden al Chrome ya abierto, como pasa al pulsar
    # un enlace) → cuarentena del anfitrión.
    nav = padre(m["pid"])
    descargas_win = r"C:\Users\genesis\Downloads"
    inicio = ps("Get-Date -Format s")
    if a.descarga:
        ps(rf"Remove-Item -Force -ErrorAction SilentlyContinue '{descargas_win}\hello-2.12.tar.gz','{descargas_win}\eicar.com'")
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
        sha_hello = e.get("sha256", "") if fichero else ""
        # El fichero de prueba estándar de los antivirus (EICAR), inofensivo.
        eicar = b"X5O!P%@AP[4\\PZX54(P^)7CC)7}$EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*"
        if qsock is not None:
            for _ in range(10):
                try:
                    vm = gn.AgenteVM(qsock, espera=5)
                except (gn.ErrorSesion, OSError):
                    time.sleep(1)
                    continue
                try:
                    vm.llamar("guest-exec", path="/usr/sbin/runuser", arg=["-u", "navegador", "--", "mkdir", "-p", gn.DESCARGAS_VM])
                    time.sleep(0.5)
                    h = vm.llamar("guest-file-open", path=f"{gn.DESCARGAS_VM}/eicar.com", mode="w")
                    vm.llamar("guest-file-write", handle=h, **{"buf-b64": base64.b64encode(eicar).decode()})
                    vm.llamar("guest-file-close", handle=h)
                    print(f"      EICAR en las descargas de la VM: {vm.listar()}", flush=True)
                    break
                except gn.ErrorSesion as ex:
                    print(f"      no se pudo dejar EICAR: {ex}", flush=True)
                    time.sleep(1)
                finally:
                    vm.cerrar()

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

    if a.descarga:
        # El aviso de Windows: «Guardar en Descargas» (sin robar el foco).
        oferta = esperar(lambda: "descarga ofrecida: hello-2.12.tar.gz" in registro_agente(desde=inicio), 90, 2)
        comprobar("aviso de descarga en Windows tras el antivirus", bool(oferta))
        if oferta:
            t0 = time.monotonic()
            pulsar("Chrome (aislado): descarga", "Guardar en Descargas")
            guardada = esperar(lambda: "descarga guardada: hello-2.12.tar.gz" in registro_agente(desde=inicio), 60, 1)
            t = time.monotonic() - t0
            ruta = rf"{descargas_win}\hello-2.12.tar.gz"
            sha_win = ps(f"(Get-FileHash '{ruta}' -Algorithm SHA256).Hash").lower()
            marca = ps(f"Get-Content -Path '{ruta}' -Stream Zone.Identifier")
            comprobar("«Guardar» la deja en Descargas de Windows con el mismo SHA-256 y la marca de la Web",
                      bool(guardada) and sha_win == sha_hello and "ZoneId=3" in marca, f"{t:.1f} s; {sha_win[:12]}…")
            ps(f"Remove-Item -Force '{ruta}'")
        bloqueo = esperar(lambda: "descarga bloqueada: eicar.com" in registro_agente(desde=inicio), 90, 2)
        nada = ps(rf"Test-Path '{descargas_win}\eicar.com'") == "False"
        infectado = next(iter(raiz.glob(f"{nav}-*/eicar.com.infectado")), None)
        comprobar("EICAR: el antivirus lo para, no se ofrece y no entra en Windows",
                  bool(bloqueo) and nada and infectado is not None and (infectado.stat().st_mode & 0o777) == 0,
                  str(infectado))
        if bloqueo:
            pulsar("Chrome (aislado): descarga bloqueada", "Aceptar")

    fallos = [r for r in resultados if not r[1]]
    print(f"\n{len(resultados) - len(fallos)}/{len(resultados)} comprobaciones superadas")
    return 1 if fallos else 0


if __name__ == "__main__":
    sys.exit(main())
