"""Pruebas de frametime.py con CSV sintéticos de resultado conocido.

Ejecutar desde la raíz del repositorio:
  python -I -m unittest discover -s tools/benchmarks/tests -v
"""

from __future__ import annotations

import contextlib
import io
import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import frametime as ft  # noqa: E402

CABECERA_1X = ("Application,ProcessID,SwapChainAddress,Runtime,SyncInterval,PresentFlags,"
               "AllowsTearing,PresentMode,Dropped,TimeInSeconds,MsBetweenPresents,"
               "MsBetweenDisplayChange,MsInPresentAPI,MsUntilRenderComplete,MsUntilDisplayed")
CABECERA_2X_FRAMETIME = ("Application,ProcessID,SwapChainAddress,PresentRuntime,SyncInterval,PresentFlags,"
                         "AllowsTearing,PresentMode,FrameType,CPUStartTime,FrameTime,CPUBusy,CPUWait,"
                         "GPULatency,GPUTime,GPUBusy,GPUWait,DisplayLatency,DisplayedTime")
CABECERA_2X_AMBAS = ("Application,ProcessID,SwapChainAddress,PresentRuntime,SyncInterval,PresentFlags,"
                     "AllowsTearing,PresentMode,FrameType,CPUStartTime,MsBetweenSimulationStart,"
                     "MsBetweenPresents,MsBetweenDisplayChange,MsInPresentAPI,FrameTime")


def fila_1x(app: str, pid: int, t: float, ms: str) -> str:
    return f"{app},{pid},0x0000021A,DXGI,0,0,1,Hardware: Independent Flip,0,{t:.6f},{ms},{ms},0.1,0.2,0.3"


def fila_2x_frametime(app: str, pid: int, t: float, ms: str) -> str:
    return f"{app},{pid},0x0000021A,DXGI,0,0,1,Hardware: Independent Flip,Application,{t:.6f},{ms},1,1,1,1,1,1,1,1"


class Base(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self._tmp.name)

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def escribe(self, nombre: str, lineas: list[str], bom: bool = False) -> Path:
        ruta = self.dir / nombre
        texto = "\n".join(lineas) + "\n"
        ruta.write_bytes((b"\xef\xbb\xbf" if bom else b"") + texto.encode("utf-8"))
        return ruta

    def csv_1x(self, nombre: str, valores: list[float], app: str = "juego.exe", pid: int = 4242) -> Path:
        filas, t = [CABECERA_1X], 0.0
        for v in valores:
            t += v / 1000
            filas.append(fila_1x(app, pid, t, repr(v)))
        return self.escribe(nombre, filas)

    def ejecuta(self, argv: list[str]) -> tuple[int, str, str]:
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            codigo = ft.main(argv)
        return codigo, out.getvalue(), err.getvalue()


class TestPresentMon1x(Base):
    """990 frames de 10 ms y 10 de 30 ms: las dos definiciones de low difieren."""

    def setUp(self) -> None:
        super().setUp()
        self.ruta = self.csv_1x("v1.csv", [10.0] * 990 + [30.0] * 10)
        self.r = ft.analizar(self.ruta)

    def test_columna_y_frames(self) -> None:
        self.assertEqual(self.r["columna"], "MsBetweenPresents")
        self.assertEqual(self.r["frames"], 1000)
        self.assertEqual(self.r["filas_descartadas"], 0)

    def test_fps_medios_es_frames_entre_tiempo(self) -> None:
        # 1000 frames en 9900 + 300 = 10 200 ms.
        self.assertAlmostEqual(self.r["duracion_s"], 10.2)
        self.assertAlmostEqual(self.r["fps_medios"], 1000 / 10.2)

    def test_percentiles(self) -> None:
        f = self.r["frametime_ms"]
        self.assertEqual((f["p50"], f["p95"], f["p99"], f["p99_9"]), (10.0, 10.0, 10.0, 30.0))
        self.assertEqual((f["min"], f["max"]), (10.0, 30.0))

    def test_low_definicion_a_percentil(self) -> None:
        self.assertAlmostEqual(self.r["low_1"]["percentil_fps"], 100.0)
        self.assertAlmostEqual(self.r["low_0_1"]["percentil_fps"], 1000 / 30)

    def test_low_definicion_b_media_de_los_mas_lentos(self) -> None:
        self.assertEqual(self.r["low_1"]["frames_en_media"], 10)
        self.assertAlmostEqual(self.r["low_1"]["media_fps"], 1000 / 30)
        self.assertEqual(self.r["low_0_1"]["frames_en_media"], 1)
        self.assertAlmostEqual(self.r["low_0_1"]["media_fps"], 1000 / 30)

    def test_tirones(self) -> None:
        self.assertEqual(self.r["tirones"]["umbral_ms"], 20.0)
        self.assertEqual(self.r["tirones"]["cantidad"], 10)
        self.assertAlmostEqual(self.r["tirones"]["porcentaje"], 1.0)

    def test_sin_avisos_con_1000_frames(self) -> None:
        self.assertEqual(self.r["avisos"], [])


class TestPresentMon2xFrameTime(Base):
    """2.x solo con FrameTime, dos procesos y frametimes 1, 2, …, 1000 ms."""

    def setUp(self) -> None:
        super().setUp()
        filas, t = [CABECERA_2X_FRAMETIME], 0.0
        for i in range(1, 1001):
            t += i / 1000
            filas.append(fila_2x_frametime("Juego.exe", 777, t, str(i)))
            filas.append(fila_2x_frametime("dwm.exe", 1200, t, "16.6"))
        self.ruta = self.escribe("v2.csv", filas)

    def test_varios_procesos_sin_filtro_es_error(self) -> None:
        with self.assertRaises(ft.FrametimeError) as ctx:
            ft.analizar(self.ruta)
        self.assertIn("--proceso", str(ctx.exception))
        self.assertIn("dwm.exe", str(ctx.exception))

    def test_filtro_por_nombre_sin_exe_y_sin_mayusculas(self) -> None:
        r = ft.analizar(self.ruta, proceso="juego")
        self.assertEqual(r["columna"], "FrameTime")
        self.assertEqual(r["frames"], 1000)
        self.assertAlmostEqual(r["fps_medios"], 1000 * 1000 / 500500)
        f = r["frametime_ms"]
        self.assertEqual((f["p50"], f["p95"], f["p99"], f["p99_9"]), (500.0, 950.0, 990.0, 999.0))
        self.assertAlmostEqual(r["low_1"]["percentil_fps"], 1000 / 990)
        self.assertAlmostEqual(r["low_0_1"]["percentil_fps"], 1000 / 999)
        # Los 10 más lentos: 991…1000 ms, media 995,5 ms.
        self.assertAlmostEqual(r["low_1"]["media_fps"], 1000 / 995.5)
        self.assertAlmostEqual(r["low_0_1"]["media_fps"], 1.0)
        # Umbral 1000 ms: el frame de 1000 ms no lo supera.
        self.assertEqual(r["tirones"]["cantidad"], 0)

    def test_filtro_por_pid(self) -> None:
        r = ft.analizar(self.ruta, proceso="1200")
        self.assertEqual(r["frames"], 1000)
        self.assertAlmostEqual(r["frametime_ms"]["p99_9"], 16.6)

    def test_proceso_inexistente(self) -> None:
        with self.assertRaises(ft.FrametimeError):
            ft.analizar(self.ruta, proceso="otro.exe")


class TestDeteccionDeColumna(Base):
    def test_prefiere_msbetweenpresents_si_hay_las_dos(self) -> None:
        filas = [CABECERA_2X_AMBAS]
        for i in range(200):
            filas.append(f"j.exe,1,0x1,DXGI,0,0,1,Hardware,Application,{i / 100:.3f},10,10,10,0.1,99")
        r = ft.analizar(self.escribe("ambas.csv", filas))
        self.assertEqual(r["columna"], "MsBetweenPresents")
        self.assertAlmostEqual(r["fps_medios"], 100.0)

    def test_columna_forzada(self) -> None:
        filas = [CABECERA_2X_AMBAS]
        for i in range(200):
            filas.append(f"j.exe,1,0x1,DXGI,0,0,1,Hardware,Application,{i / 100:.3f},10,10,10,0.1,20")
        r = ft.analizar(self.escribe("forzada.csv", filas), columna="frametime")
        self.assertEqual(r["columna"], "FrameTime")
        self.assertAlmostEqual(r["fps_medios"], 50.0)

    def test_sin_columna_reconocida(self) -> None:
        ruta = self.escribe("raro.csv", ["a,b,c", "1,2,3"])
        with self.assertRaises(ft.FrametimeError):
            ft.analizar(ruta)

    def test_bom_y_valores_no_validos(self) -> None:
        filas = [CABECERA_1X]
        filas += [fila_1x("j.exe", 1, 0.0, v) for v in ("NA", "", "0", "-3", "nan")]
        filas += [fila_1x("j.exe", 1, 0.0, "8") for _ in range(100)]
        r = ft.analizar(self.escribe("bom.csv", filas, bom=True))
        self.assertEqual(r["frames"], 100)
        self.assertEqual(r["filas_descartadas"], 5)
        self.assertAlmostEqual(r["fps_medios"], 125.0)


class TestRecorte(Base):
    def test_recorte_por_tiempo_acumulado(self) -> None:
        # 10 frames de 100 ms; los 5 primeros terminan en ≤ 0,5 s.
        self.assertEqual(ft.recortar([100.0] * 10, 0.5), [100.0] * 5)
        self.assertEqual(ft.recortar([100.0] * 10, 0), [100.0] * 10)
        self.assertEqual(ft.recortar([100.0] * 10, 5), [])

    def test_recorte_en_el_analisis(self) -> None:
        # 2 s de carga a 50 ms y después 1000 frames de 10 ms.
        ruta = self.csv_1x("carga.csv", [50.0] * 40 + [10.0] * 1000)
        r = ft.analizar(ruta, recorte_s=2)
        self.assertEqual(r["frames_recortados"], 40)
        self.assertEqual(r["frames"], 1000)
        self.assertAlmostEqual(r["fps_medios"], 100.0)
        self.assertEqual(r["tirones"]["cantidad"], 0)

    def test_recorte_que_lo_quita_todo(self) -> None:
        ruta = self.csv_1x("corto.csv", [10.0] * 10)
        with self.assertRaises(ft.FrametimeError):
            ft.analizar(ruta, recorte_s=60)


class TestPercentilesYAvisos(Base):
    def test_percentil_por_rango_mas_cercano(self) -> None:
        datos = [float(i) for i in range(1, 101)]
        self.assertEqual(ft.percentil(datos, "50"), 50.0)
        self.assertEqual(ft.percentil(datos, "99"), 99.0)
        self.assertEqual(ft.percentil(datos, "99.9"), 100.0)
        # Sin error de coma flotante: 99,9 % de 1000 es la posición 999, no la 1000.
        mil = [float(i) for i in range(1, 1001)]
        self.assertEqual(ft.percentil(mil, "99.9"), 999.0)

    def test_coincide_con_frames_cjs_en_la_definicion_b(self) -> None:
        # frames.cjs: low1 = 1000 / media(cola), cola = ceil(1 % de n) frames más lentos.
        datos = [5.0] * 150 + [7.0, 9.0]
        r = ft.resumir(datos)
        self.assertEqual(r["low_1"]["frames_en_media"], 2)
        self.assertAlmostEqual(r["low_1"]["media_fps"], 1000 / 8.0)

    def test_avisos_con_pocos_frames(self) -> None:
        r = ft.resumir([10.0] * 50)
        self.assertEqual(len(r["avisos"]), 2)

    def test_serie_vacia(self) -> None:
        with self.assertRaises(ft.FrametimeError):
            ft.resumir([])


class TestLineaDeOrdenes(Base):
    def test_json(self) -> None:
        ruta = self.csv_1x("cli.csv", [10.0] * 990 + [30.0] * 10)
        codigo, out, err = self.ejecuta([str(ruta), "--formato", "json"])
        self.assertEqual(codigo, 0, err)
        datos = json.loads(out)
        self.assertEqual(len(datos["resultados"]), 1)
        self.assertEqual(datos["resultados"][0]["tirones"]["cantidad"], 10)

    def test_tabla(self) -> None:
        ruta = self.csv_1x("tabla.csv", [10.0] * 1000)
        codigo, out, _ = self.ejecuta([str(ruta)])
        self.assertEqual(codigo, 0)
        self.assertIn("FPS medios", out)
        self.assertIn("100,00", out)
        self.assertIn("0,1 % low (b) media", out)

    def test_error_devuelve_2(self) -> None:
        ruta = self.escribe("malo.csv", ["a,b", "1,2"])
        codigo, _, err = self.ejecuta([str(ruta)])
        self.assertEqual(codigo, 2)
        self.assertIn("Error", err)

    def test_varios_ficheros(self) -> None:
        a = self.csv_1x("a.csv", [10.0] * 200)
        b = self.csv_1x("b.csv", [20.0] * 200)
        codigo, out, _ = self.ejecuta([str(a), str(b), "-f", "json"])
        self.assertEqual(codigo, 0)
        fps = [x["fps_medios"] for x in json.loads(out)["resultados"]]
        self.assertEqual([round(v, 6) for v in fps], [100.0, 50.0])


if __name__ == "__main__":
    unittest.main()
