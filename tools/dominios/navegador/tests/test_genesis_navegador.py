# SPDX-License-Identifier: GPL-3.0-only
"""Pruebas de genesis_navegador (sin VM: órdenes, configuración y limpieza)."""
import hashlib
import io
import json
import os
import shutil
import stat
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from unittest import mock
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import genesis_navegador as gn  # noqa: E402


def sesion(tmp: Path, color: str = "#E8590C") -> gn.Sesion:
    return gn.nueva_sesion(tmp / "nav", tmp / "run", color, pid=4242)


class Color(unittest.TestCase):
    def test_acepta_rrggbb_y_lo_normaliza(self):
        self.assertEqual(gn.validar_color("#E8590C"), "#e8590c")

    def test_rechaza_inyeccion_en_la_config_de_sway(self):
        for malo in ["#e8590c\nexec rm -rf ~", "red", "#12345", "#1234567", "#e8590c; exec x", ""]:
            with self.assertRaises(gn.ErrorSesion, msg=malo):
                gn.validar_color(malo)


class Ordenes(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.s = sesion(self.tmp)

    def test_cid_y_puerto_propios_y_validos(self):
        self.assertGreaterEqual(self.s.cid, 3)
        self.assertTrue(1024 < self.s.puerto < 65536)
        otra = gn.nueva_sesion(self.tmp, self.tmp, "#000000", pid=4243)
        self.assertNotEqual((self.s.cid, self.s.puerto), (otra.cid, otra.puerto))

    def test_passt_no_lleva_al_loopback_del_anfitrion(self):
        o = gn.red_qemu("80.58.61.250")
        self.assertTrue(o.startswith("passt,"))
        self.assertIn("param=--no-map-gw", o)
        self.assertNotIn("map-host-loopback", o)
        # Nada entra desde fuera y el DNS va por una dirección propia.
        self.assertIn("tcp-ports=none", o)
        self.assertIn("udp-ports=none", o)
        self.assertIn("dns=80.58.61.250", o)
        self.assertNotIn("dns-forward", o)

    def test_dns_de_la_red_nunca_el_loopback_ni_inyeccion(self):
        tmp = Path(tempfile.mkdtemp())
        a, b = tmp / "a.conf", tmp / "b.conf"
        a.write_text("nameserver 127.0.0.53\nnameserver 80.58.61.250\n")
        self.assertEqual(gn.dns_de_la_red((tmp / "no", a)), "80.58.61.250")
        b.write_text("nameserver 127.0.0.53\nnameserver ::1\n")
        with self.assertRaises(gn.ErrorSesion):
            gn.dns_de_la_red((b,))
        with self.assertRaises(gn.ErrorSesion):
            gn.red_qemu("1.1.1.1,param=--map-host-loopback")

    def test_qemu_sin_canales_hacia_el_anfitrion(self):
        o = " ".join(gn.orden_qemu(self.s))
        # Ni red de usuario de QEMU (10.0.2.2 = 127.0.0.1 del anfitrión), ni
        # carpetas compartidas, ni SPICE (portapapeles), ni pantalla.
        for prohibido in ["-nic user", "-netdev user", "virtfs", "virtiofs", "9p", "-spice", "vdagent", "usb-redir"]:
            self.assertNotIn(prohibido, o)
        self.assertIn("-display none", o)
        self.assertIn(f"guest-cid={self.s.cid}", o)
        self.assertIn(f"string={self.s.puerto}", o)
        self.assertIn(str(self.s.disco), o)
        self.assertNotIn(str(self.s.plantilla), o, "la VM no debe escribir en la plantilla")

    def test_disco_temporal_sobre_la_plantilla(self):
        o = gn.orden_disco(self.s)
        self.assertEqual(o[o.index("-b") + 1], str(self.s.plantilla))
        self.assertEqual(o[-1], str(self.s.disco))
        self.assertEqual(self.s.disco.parent.name, "sesiones")

    def test_marco_con_borde_del_color_y_waypipe_en_el_puerto_de_la_sesion(self):
        c = gn.config_sway(self.s)
        self.assertIn("default_border pixel 6", c)
        self.assertIn("client.focused #e8590c #e8590c", c)
        self.assertIn(f"exec waypipe --vsock -s {self.s.puerto} client", c)
        self.assertEqual(c.count("exec "), 1)


class Shell(unittest.TestCase):
    def test_regla_por_pid_del_marco(self):
        r = gn.orden_regla_shell(1234)
        self.assertTrue(r.startswith("for_window [pid=1234] floating enable; for_window [pid=1234] border none"))
        self.assertNotIn(",", r)
        for malo in [0, 1, -5, "1234", None]:
            with self.assertRaises(gn.ErrorSesion):
                gn.orden_regla_shell(malo)

    def test_reserva_nace_en_el_scratchpad(self):
        self.assertNotIn("scratchpad", gn.orden_regla_shell(1234))
        r = gn.orden_regla_shell(1234, oculto=True)
        self.assertTrue(r.endswith("for_window [pid=1234] move scratchpad"))
        self.assertNotIn(",", r)

    def test_shell_en_marcha_valida_el_display(self):
        run = Path(tempfile.mkdtemp())
        with self.assertRaises(gn.ErrorSesion):
            gn.shell_en_marcha(run)
        d = run / "genesis-shell"
        d.mkdir()
        (d / "ipc.sock").write_text("")
        (d / "wayland").write_text("wayland-3\n")
        self.assertEqual(gn.shell_en_marcha(run), (d / "ipc.sock", "wayland-3"))
        (d / "wayland").write_text("../../tmp/x")
        with self.assertRaises(gn.ErrorSesion):
            gn.shell_en_marcha(run)


class Avisos(unittest.TestCase):
    def test_aviso_es_json_de_una_linea(self):
        import json
        linea = gn.aviso("marco", pid=42, sesion="1-2", color="#e8590c")
        self.assertNotIn("\n", linea)
        self.assertEqual(json.loads(linea), {"evento": "marco", "pid": 42, "sesion": "1-2", "color": "#e8590c"})

    def test_sin_plantilla_no_avisa_de_marco(self):
        tmp = Path(tempfile.mkdtemp())
        f = io.StringIO()
        with self.assertRaises(gn.ErrorSesion):
            gn.ejecutar(sesion(tmp), {"WAYLAND_DISPLAY": "wayland-0"}, registro=io.StringIO(), estado=f)
        self.assertEqual(f.getvalue(), "")


class Limpieza(unittest.TestCase):
    def test_borra_solo_lo_de_la_sesion(self):
        tmp = Path(tempfile.mkdtemp())
        s = sesion(tmp)
        s.disco.parent.mkdir(parents=True)
        s.disco.write_bytes(b"x")
        s.ejecucion.mkdir(parents=True)
        (s.ejecucion / "qemu.log").write_text("x")
        vecino = s.disco.parent / "otra-sesion.qcow2"
        vecino.write_bytes(b"y")
        s.plantilla.write_bytes(b"p")
        gn.limpiar(s)
        self.assertFalse(s.disco.exists())
        self.assertFalse(s.ejecucion.exists())
        self.assertTrue(vecino.exists())
        self.assertTrue(s.plantilla.exists())

    def test_para_solo_el_waypipe_de_la_sesion(self):
        tmp = Path(tempfile.mkdtemp())
        s = sesion(tmp)
        proc = tmp / "proc"
        otra = gn.nueva_sesion(tmp, tmp, "#000000", pid=4243)
        for pid, orden in [("999999", s.orden_waypipe), ("999998", otra.orden_waypipe),
                           ("999997", ["waypipe", "--vsock", "-s", str(s.puerto), "server"])]:
            (proc / pid).mkdir(parents=True)
            (proc / pid / "cmdline").write_bytes(("\0".join(orden) + "\0").encode())
        matados = []
        original = gn.os.kill
        gn.os.kill = lambda pid, sig: matados.append(pid)
        try:
            self.assertEqual(gn.parar_waypipe(s, proc), 1)
        finally:
            gn.os.kill = original
        self.assertEqual(matados, [999999])

    def test_un_proceso_que_no_se_deja_parar_no_impide_limpiar(self):
        class Terco:
            pid = 1

            def poll(self):
                return None

            def terminate(self):
                raise PermissionError(13, "Permission denied")

        with redirect_stdout(io.StringIO()):
            gn._parar(Terco())  # no debe lanzar

    def test_sin_plantilla_no_crea_nada(self):
        tmp = Path(tempfile.mkdtemp())
        s = sesion(tmp)
        with self.assertRaises(gn.ErrorSesion):
            gn.ejecutar(s, {"WAYLAND_DISPLAY": "wayland-0"}, registro=io.StringIO())
        self.assertFalse(s.disco.exists())
        self.assertFalse(s.ejecucion.exists())


class SinEjecutar(unittest.TestCase):
    def test_dry_run_no_crea_ficheros(self):
        tmp = Path(tempfile.mkdtemp())
        f = io.StringIO()
        with redirect_stdout(f):
            rc = gn.main(["--dry-run", "--dir", str(tmp / "nav")])
        self.assertEqual(rc, 0)
        self.assertIn("--no-map-gw", f.getvalue())
        self.assertFalse((tmp / "nav").exists())


if __name__ == "__main__":
    unittest.main()


class VMFalsa:
    """Agente de QEMU falso: lo que devuelve lo decide la prueba (VM hostil)."""

    def __init__(self, ficheros: dict[str, bytes], mentir_tam: dict[str, int] | None = None):
        self.ficheros = ficheros
        self.mentir = mentir_tam or {}

    def listar(self, carpeta):
        return [(n, self.mentir.get(n, len(d))) for n, d in self.ficheros.items()]

    def leer(self, ruta, escribir, limite):
        d = self.ficheros[ruta.rsplit("/", 1)[1]]
        total = 0
        for i in range(0, len(d), 4):
            total += len(d[i:i + 4])
            if total > limite:
                raise gn.ErrorSesion("el fichero supera el límite")
            escribir(d[i:i + 4])
        return total


class Descargas(unittest.TestCase):
    def setUp(self):
        self.raiz = Path(tempfile.mkdtemp()) / "cuarentena"

    def tearDown(self):
        shutil.rmtree(self.raiz.parent, ignore_errors=True)

    def test_nombres_seguros(self):
        u: set[str] = set()
        self.assertEqual(gn.nombre_seguro("informe.pdf", u), "informe.pdf")
        self.assertEqual(gn.nombre_seguro("Informe.PDF", u), "Informe (1).PDF")
        for malo in ["../../etc/passwd", ".bashrc", "a;rm -rf ~;.sh", "x\x00y", "‮gnp.exe", "", "....", "a" * 500]:
            n = gn.nombre_seguro(malo, u)
            self.assertNotIn("/", n)
            self.assertFalse(n.startswith("."), n)
            self.assertLessEqual(len(n), 130)
            self.assertTrue(n)
            self.assertNotIn(";", n)
            self.assertNotIn("‮", n)

    def test_listado_hostil(self):
        datos = b"10/bueno.txt\x00x/malo\x0012/\x00" + b"5/../x\x00" + b"7/con/barra\x003/ok\x01\x00" + b"9/\xff\xfe\x00"
        self.assertEqual(gn.parsear_listado(datos), [("bueno.txt", 10)])

    def test_copia_con_manifiesto_y_sin_permiso_de_ejecucion(self):
        q = gn.Cuarentena(self.raiz, "s1", registro=io.StringIO())
        vm = VMFalsa({"setup.exe": b"MZ" + b"\x00" * 30, "..;rm -rf ~.sh": b"#!/bin/sh\n"})
        nuevos = q.revisar(vm)
        self.assertEqual(len(nuevos), 2)
        d = self.raiz / "s1"
        self.assertEqual(stat.S_IMODE(d.stat().st_mode), 0o700)
        for f in d.iterdir():
            self.assertEqual(stat.S_IMODE(f.stat().st_mode), 0o600, f)
            self.assertEqual(f.parent, d)
        man = [json.loads(l) for l in (d / "manifiesto.jsonl").read_text().splitlines()]
        exe = next(m for m in man if m["original"] == "setup.exe")
        self.assertEqual(exe["sha256"], hashlib.sha256(b"MZ" + b"\x00" * 30).hexdigest())
        # Una segunda revisión no copia otra vez lo mismo.
        self.assertEqual(q.revisar(vm), [])

    def test_limites_de_tamano(self):
        q = gn.Cuarentena(self.raiz, "s2", registro=io.StringIO())
        # La VM dice que el fichero es pequeño pero manda más: se corta.
        with mock.patch.object(gn, "MAX_FICHERO", 16), mock.patch.object(gn, "MAX_SESION", 100):
            vm = VMFalsa({"grande.bin": b"x" * 64, "mentiroso.bin": b"y" * 64}, mentir_tam={"mentiroso.bin": 8})
            self.assertEqual(q.revisar(vm), [])
        d = self.raiz / "s2"
        self.assertEqual(sorted(p.name for p in d.iterdir()), ["manifiesto.jsonl"])
        man = [json.loads(l) for l in (d / "manifiesto.jsonl").read_text().splitlines()]
        self.assertTrue(all("rechazado" in m for m in man))

    def test_fuzz_listado_y_nombres(self):
        # 20 000 entradas pseudoaleatorias deterministas: nunca excepción, nunca
        # un nombre con «/», NUL o control, nunca un tamaño negativo.
        import random
        r = random.Random(4711)
        u: set[str] = set()
        for _ in range(20000):
            datos = bytes(r.randrange(256) for _ in range(r.randrange(64)))
            if r.random() < 0.5:
                datos = str(r.randrange(10 ** 6)).encode() + b"/" + datos + b"\0"
            for nombre, tam in gn.parsear_listado(datos):
                self.assertGreaterEqual(tam, 0)
                self.assertFalse(any(c in nombre for c in "/\0"))
                n = gn.nombre_seguro(nombre, u)
                self.assertTrue(n and "/" not in n and not n.startswith("."))
                self.assertFalse(any(ord(c) < 32 for c in n))


class Antivirus(unittest.TestCase):
    """Analizador con un clamscan falso (un script que responde como ClamAV)."""

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.q = gn.Cuarentena(self.tmp / "cuarentena", "s", registro=io.StringIO())
        self.q._preparar()
        self.avisos: list[dict] = []

    def tearDown(self):
        for f in (self.tmp / "cuarentena" / "s").glob("*"):
            os.chmod(f, 0o600)
        shutil.rmtree(self.tmp, ignore_errors=True)

    def falso(self, cuerpo: str) -> str:
        f = self.tmp / "clamscan"
        f.write_text("#!/bin/sh\n" + cuerpo)
        f.chmod(0o700)
        return str(f)

    def analizar(self, orden, ficheros: dict[str, bytes]) -> list[dict]:
        a = gn.Analizador(self.q, lambda ev, **d: self.avisos.append({"evento": ev, **d}), io.StringIO(), orden=orden)
        for n, b in ficheros.items():
            (self.q.dir / n).write_bytes(b)
            a.poner({"fichero": n, "bytes": len(b), "sha256": hashlib.sha256(b).hexdigest()})
        a.cerrar(30)
        self.assertFalse(a.hilo.is_alive())
        return self.avisos

    def test_sin_antivirus_se_avisa_sin_analizar(self):
        av = self.analizar(None, {"a.txt": b"hola"})
        self.assertEqual([(x["fichero"], x["analisis"]) for x in av], [("a.txt", "sin-antivirus")])
        self.assertTrue(av[0]["ruta"].endswith("/s/a.txt"))

    def test_limpio_infectado_y_limites(self):
        # Como clamscan: «ruta: OK», «ruta: Firma FOUND»; sale con 1 si hay algo.
        orden = self.falso("""for f; do case "$f" in
  --*) ;;
  *eicar*) echo "$f: Eicar-Test-Signature FOUND";;
  *grande*) echo "$f: Heuristics.Limits.Exceeded.MaxFileSize FOUND";;
  *roto*) echo "$f: Can't open file ERROR";;
  *) echo "$f: OK";;
esac; done; exit 1
""")
        av = self.analizar(orden, {"bueno.zip": b"PK", "eicar.com": b"X5O", "grande.iso": b"x", "roto.bin": b"?"})
        r = {x["fichero"]: x for x in av}
        self.assertEqual(r["bueno.zip"]["analisis"], "limpio")
        self.assertEqual(r["eicar.com"]["analisis"], "infectado")
        self.assertEqual(r["eicar.com"]["amenaza"], "Eicar-Test-Signature")
        self.assertEqual(r["grande.iso"]["analisis"], "sin-analizar")
        self.assertEqual(r["roto.bin"]["analisis"], "sin-analizar")
        # Lo infectado queda sin permisos y con otro nombre; el aviso apunta ahí.
        inf = self.q.dir / "eicar.com.infectado"
        self.assertEqual(stat.S_IMODE(inf.stat().st_mode), 0)
        self.assertEqual(r["eicar.com"]["ruta"], str(inf))
        self.assertFalse((self.q.dir / "eicar.com").exists())
        man = [json.loads(l) for l in (self.q.dir / "manifiesto.jsonl").read_text().splitlines()]
        self.assertEqual({m["fichero"]: m["analisis"] for m in man}["eicar.com"], "infectado")

    def test_antivirus_que_no_arranca(self):
        av = self.analizar(str(self.tmp / "no-existe"), {"a": b"1"})
        self.assertEqual(av[0]["analisis"], "sin-analizar")


class AgenteDeLaVM(unittest.TestCase):
    def test_cerrar_suelta_el_socket(self):
        # El agente de QEMU atiende a un cliente a la vez: al cerrar, el otro
        # extremo tiene que ver el cierre aunque el objeto siga vivo.
        import socket as so
        import threading
        d = Path(tempfile.mkdtemp())
        ruta = d / "qga.sock"
        srv = so.socket(so.AF_UNIX)
        srv.bind(str(ruta))
        srv.listen(1)
        cerrado = threading.Event()

        def servidor():
            c, _ = srv.accept()
            f = c.makefile("rwb")
            peticion = json.loads(f.readline())
            f.write(json.dumps({"return": peticion["arguments"]["id"]}).encode() + b"\n")
            f.flush()
            if f.readline() == b"":
                cerrado.set()

        h = threading.Thread(target=servidor, daemon=True)
        h.start()
        vm = gn.AgenteVM(ruta, espera=5)
        vm.cerrar()
        self.assertTrue(cerrado.wait(5))
        del vm
        srv.close()
        shutil.rmtree(d)
