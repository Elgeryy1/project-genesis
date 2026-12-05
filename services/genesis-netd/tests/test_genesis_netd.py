"""Pruebas de genesis-netd (sin NetworkManager: nmcli simulado y backend falso)."""
import io
import json
import logging
import os
import socket
import stat
import subprocess
import sys
import tempfile
import threading
import time
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import genesis_netd as gn  # noqa: E402


class Terse(unittest.TestCase):
    def test_divide_respetando_escapes(self):
        self.assertEqual(gn.split_terse(r"*:Mi\:Red:80:WPA2:5180 MHz"), ["*", "Mi:Red", "80", "WPA2", "5180 MHz"])
        self.assertEqual(gn.split_terse(r"a\\b:c"), ["a\\b", "c"])
        self.assertEqual(gn.split_terse(""), [""])

    def test_seguridad(self):
        self.assertEqual(gn.security_from_nm("WPA2 WPA3"), "wpa2-wpa3")
        self.assertEqual(gn.security_from_nm("WPA3"), "wpa3")
        self.assertEqual(gn.security_from_nm("WPA1 WPA2"), "wpa2")
        self.assertEqual(gn.security_from_nm("WPA2 802.1X"), "empresa")
        self.assertEqual(gn.security_from_nm("--"), "abierta")
        self.assertEqual(gn.security_from_nm(""), "abierta")


class Keyfile(unittest.TestCase):
    def test_wpa2_con_caracteres_raros(self):
        k = gn.build_keyfile("Casa ñ;=", "wpa2", "a\\b\nc ;=xyz", None, True, False)
        self.assertIn("key-mgmt=wpa-psk", k)
        self.assertIn("psk=a\\\\b\\nc ;=xyz", k)
        self.assertIn("ssid=" + ";".join(str(b) for b in "Casa ñ;=".encode()) + ";", k)
        self.assertIn("autoconnect=true", k)

    def test_wpa3_usa_sae_y_no_admite_hex(self):
        self.assertIn("key-mgmt=sae", gn.build_keyfile("R", "wpa3", "contraseña1", None, True, False))
        with self.assertRaises(gn.NetError):
            gn.build_keyfile("R", "wpa3", "a" * 64, None, True, False)

    def test_empresa(self):
        k = gn.build_keyfile("Insti", "empresa", "secreto", "alumno", False, False)
        self.assertIn("key-mgmt=wpa-eap", k)
        self.assertIn("eap=peap;", k)
        self.assertIn("phase2-auth=mschapv2", k)
        self.assertIn("identity=alumno", k)
        self.assertIn("autoconnect=false", k)
        with self.assertRaises(gn.NetError):
            gn.build_keyfile("Insti", "empresa", "secreto", None, True, False)

    def test_contraseñas_no_validas(self):
        for mala in (None, "corta", "x" * 64, "y" * 70):
            with self.subTest(mala=mala), self.assertRaises(gn.NetError):
                gn.build_keyfile("R", "wpa2", mala, None, True, False)
        gn.build_keyfile("R", "wpa2", "0" * 64, None, True, False)   # PSK hexadecimal sí

    def test_ssid(self):
        for malo in ("", None, "x" * 33, "a\nb", "ñ" * 17):
            with self.subTest(malo=malo), self.assertRaises(gn.NetError):
                gn.validate_ssid(malo)
        self.assertEqual(gn.validate_ssid("ñ" * 16), "ñ" * 16)


class NmcliFalso:
    """nmcli de mentira: responde según la orden y apunta las llamadas."""

    def __init__(self):
        self.llamadas = []
        self.colgado = False
        self.respuestas = {
            ("-t", "-f", "DEVICE,TYPE", "device"): "wlp99s0:wifi\nlo:loopback\n",
            ("-t", "-f", "NAME,TYPE,AUTOCONNECT", "connection", "show"): "genesis-abc:802-11-wireless:yes\nlo:loopback:no\n",
            ("-t", "-f", "802-11-wireless.ssid,802-11-wireless-security.key-mgmt", "connection", "show", "genesis-abc"):
                "802-11-wireless.ssid:Casa\n802-11-wireless-security.key-mgmt:wpa-psk\n",
            ("radio", "wifi"): "enabled\n",
            ("-t", "-f", "DEVICE,TYPE,STATE,CONNECTION", "device"): "wlp99s0:wifi:connected:genesis-abc\n",
            ("networking", "connectivity"): "full\n",
            ("-t", "-f", "IP4.ADDRESS", "device", "show", "wlp99s0"): "IP4.ADDRESS[1]:192.168.1.7/24\n",
        }

    def __call__(self, argv, timeout):
        self.llamadas.append(argv)
        if self.colgado:
            raise subprocess.TimeoutExpired(argv, timeout)
        args = tuple(argv[1:])
        if args[:6] == ("-t", "-f", "IN-USE,SSID,SIGNAL,SECURITY,FREQ", "device", "wifi", "list"):
            out = "*:Casa:80:WPA2 WPA3:5180 MHz\n :Casa:40:WPA2 WPA3:2412 MHz\n :Vecino:30:WPA2:2437 MHz\n ::20:WPA2:2412 MHz\n :Insti:55:WPA2 802.1X:5500 MHz\n"
            return subprocess.CompletedProcess(argv, 0, out, "")
        if args[:6] == ("-t", "-f", "IN-USE,SSID,SIGNAL", "device", "wifi", "list"):
            return subprocess.CompletedProcess(argv, 0, "*:Casa:80\n :Vecino:30\n", "")
        if args in self.respuestas:
            return subprocess.CompletedProcess(argv, 0, self.respuestas[args], "")
        return subprocess.CompletedProcess(argv, 0, "", "")


class Nmcli(unittest.TestCase):
    def setUp(self):
        self.nm = NmcliFalso()
        self.dir = tempfile.mkdtemp()
        self.b = gn.NmcliBackend(run=self.nm, conn_dir=self.dir)

    def test_estado(self):
        st = self.b.status()
        self.assertEqual((st.state, st.ssid, st.signal, st.ipv4, st.internet),
                         ("conectado", "Casa", 80, "192.168.1.7/24", "completa"))

    def test_escaneo_agrupa_y_ordena(self):
        redes = self.b.scan()
        self.assertEqual([n.ssid for n in redes], ["Casa", "Insti", "Vecino"])   # sin la oculta
        casa = redes[0]
        self.assertTrue(casa.in_use and casa.saved)
        self.assertEqual((casa.signal, casa.security), (80, "wpa2-wpa3"))
        self.assertEqual(redes[1].security, "empresa")

    def test_conectar_no_pone_la_contrasena_en_la_orden(self):
        secreta = "No-La-Pongas-En-Argv-123"
        self.b.connect("Vecino", None, secreta, None, True, False)
        for argv in self.nm.llamadas:
            self.assertNotIn(secreta, " ".join(argv))
        f = os.path.join(self.dir, gn.conn_name("Vecino") + ".nmconnection")
        if os.name == "posix":
            self.assertEqual(stat.S_IMODE(os.stat(f).st_mode), 0o600)
        with open(f, encoding="utf-8") as fh:
            self.assertIn("psk=" + secreta, fh.read())
        self.assertIn(["nmcli", "connection", "load", f], self.nm.llamadas)

    def test_red_guardada_conecta_sin_clave(self):
        self.b.connect("Casa", None, None, None, True, False)
        self.assertIn(["nmcli", "--wait", "45", "connection", "up", "id", "genesis-abc"], self.nm.llamadas)
        self.assertEqual(os.listdir(self.dir), [])

    def test_nmcli_colgado_da_error_y_no_se_queda_esperando(self):
        self.nm.colgado = True
        with self.assertRaises(gn.NetError) as e:
            self.b.status()
        self.assertEqual(e.exception.code, "timeout")


class Servicio(unittest.TestCase):
    def setUp(self):
        self.svc = gn.Service(gn.FakeBackend())

    def pide(self, op, **params):
        return self.svc.handle({"v": gn.API, "id": "t1", "op": op, "params": params})

    def test_flujo_completo(self):
        self.assertEqual(self.pide("status")["result"]["state"], "desconectado")
        redes = self.pide("scan")["result"]["networks"]
        self.assertEqual(redes[0]["ssid"], "Casa")
        mal = self.pide("connect", ssid="Casa", password="incorrecta1")
        self.assertEqual(mal["error"]["code"], "auth_failed")
        ok = self.pide("connect", ssid="Casa", password="clave-de-prueba", autoconnect=True)
        self.assertTrue(ok["ok"], ok)
        self.assertEqual(ok["result"]["ssid"], "Casa")
        self.assertEqual(self.pide("saved")["result"]["saved"][0]["ssid"], "Casa")
        self.assertTrue(self.pide("autoconnect", ssid="Casa", on=False)["ok"])
        self.assertFalse(self.pide("saved")["result"]["saved"][0]["autoconnect"])
        self.assertEqual(self.pide("disconnect")["result"]["state"], "desconectado")
        self.assertTrue(self.pide("connect", ssid="Casa")["ok"])      # guardada: sin clave
        self.assertTrue(self.pide("forget", ssid="Casa")["ok"])
        self.assertEqual(self.pide("saved")["result"]["saved"], [])
        self.assertTrue(self.pide("connect", ssid="Insti", identity="alumno", password="x")["ok"])

    def test_peticiones_malas(self):
        self.assertEqual(self.svc.handle({"op": "status"})["error"]["code"], "bad_request")
        self.assertEqual(self.pide("borrar_todo")["error"]["code"], "unknown_op")
        self.assertEqual(self.pide("connect", ssid="Casa", password=123)["error"]["code"], "invalid_params")
        self.assertEqual(self.pide("connect", ssid="Casa", security="wep")["error"]["code"], "invalid_params")
        self.assertEqual(self.svc.handle("hola")["error"]["code"], "bad_request")

    def test_la_contrasena_no_sale_en_el_registro(self):
        buf = io.StringIO()
        h = logging.StreamHandler(buf)
        gn.log.addHandler(h)
        gn.log.setLevel(logging.DEBUG)
        try:
            self.pide("connect", ssid="Casa", password="clave-de-prueba")
            self.pide("connect", ssid="Insti", identity="alumno", password="Secreto-Empresa-9")
        finally:
            gn.log.removeHandler(h)
        self.assertNotIn("clave-de-prueba", buf.getvalue())
        self.assertNotIn("Secreto-Empresa-9", buf.getvalue())


class Red(unittest.TestCase):
    """El servicio de verdad por TCP, con el backend falso."""

    def setUp(self):
        self.srv = gn.Server(("127.0.0.1", 0), gn.Service(gn.FakeBackend()))
        self.port = self.srv.server_address[1]
        threading.Thread(target=self.srv.serve_forever, daemon=True).start()

    def tearDown(self):
        self.srv.shutdown()
        self.srv.server_close()

    def test_peticiones_por_tcp(self):
        with socket.create_connection(("127.0.0.1", self.port), timeout=5) as s:
            f = s.makefile("rwb")
            for op in ("version", "status", "scan"):
                f.write(json.dumps({"v": gn.API, "id": op, "op": op}).encode() + b"\n")
                f.flush()
                r = json.loads(f.readline())
                self.assertTrue(r["ok"], r)
                self.assertEqual(r["id"], op)
            f.write(b"esto no es json\n")
            f.flush()
            self.assertEqual(json.loads(f.readline())["error"]["code"], "bad_request")

    def test_peticion_enorme_se_rechaza(self):
        with socket.create_connection(("127.0.0.1", self.port), timeout=5) as s:
            s.sendall(b"x" * (gn.MAX_REQUEST + 10) + b"\n")
            r = json.loads(s.makefile("rb").readline())
            self.assertEqual(r["error"]["code"], "too_large")

    def test_no_escucha_fuera_del_bucle_local(self):
        with self.assertRaises(SystemExit):
            gn.Server(("0.0.0.0", 0), gn.Service(gn.FakeBackend()))


if __name__ == "__main__":
    unittest.main()
