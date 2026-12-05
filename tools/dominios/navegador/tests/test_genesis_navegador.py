# SPDX-License-Identifier: GPL-3.0-only
"""Pruebas de genesis_navegador (sin VM: órdenes, configuración y limpieza)."""
import io
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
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
