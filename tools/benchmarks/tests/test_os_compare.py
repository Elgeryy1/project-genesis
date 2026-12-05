"""Pruebas de os_compare.py con carpetas sintéticas de measure-idle.sh.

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

import os_compare as oc  # noqa: E402

CABECERA = ("t_ms,potencia_mw,fuente_potencia,capacidad_pct,energia_uwh,ac,cpu_total,cpu_inactiva,"
            "interrupciones,ctxt,mem_total_kib,mem_disponible_kib,mem_usada_kib,rtx,platform_profile")


def carpeta(base: Path, nombre: str, distro: str, potencias: list[int], *, valida: bool = True,
            mem_kib: int = 1_000_000, inicio: str = "2026-12-10T10:00:00Z", energia: int = 50_000_000,
            fallidas: int = 0, paso_ms: int = 60_000) -> Path:
    """Crea una pasada: una muestra por potencia, cada `paso_ms`.

    Cada muestra suma 100 jiffies de CPU con 98 inactivos (2 % ocupada),
    600 interrupciones y 1200 cambios de contexto por cada paso.
    """
    d = base / nombre
    d.mkdir(parents=True)
    ctx = {"distro_id": distro, "etiqueta": nombre, "inicio_utc": inicio, "valida": valida,
           "avisos": [] if valida else ["El cargador estuvo conectado: la medición de consumo no vale."],
           "epp_cpu0": "balance_power", "platform_profile": "balanced", "kernel": "x",
           "bateria_energia_llena_uwh": 66_700_000, "suspensiones_fallidas": fallidas}
    (d / "contexto.json").write_text(json.dumps(ctx), encoding="utf-8")
    filas = [CABECERA]
    for i, p in enumerate(potencias):
        filas.append(f"{i * paso_ms},{p},power_now,80,{energia},0,{1000 + 100 * i},{900 + 98 * i},"
                     f"{10_000 + 600 * i},{20_000 + 1200 * i},32000000,{32_000_000 - mem_kib},{mem_kib},"
                     f"fuera_del_bus,balanced")
    (d / "muestras.csv").write_text("\n".join(filas) + "\n", encoding="utf-8")
    return d


class Reposo(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.base = Path(self._tmp.name)

    def tearDown(self):
        self._tmp.cleanup()

    def test_descarta_el_calentamiento_y_calcula_tasas(self):
        # Muestras a 0, 60, …, 600 s; las de antes de 300 s valen 20 W y no cuentan.
        d = carpeta(self.base, "u1", "ubuntu", [20_000] * 5 + [7_000, 8_000, 7_000, 8_000, 7_000, 8_000])
        p = oc.resumir_reposo(d)
        self.assertAlmostEqual(p.potencia_mw, 7_500)
        self.assertAlmostEqual(p.cpu_ocupada_pct, 2.0)
        self.assertAlmostEqual(p.interrupciones_s, 10.0)
        self.assertAlmostEqual(p.ctxt_s, 20.0)
        self.assertEqual(p.mem_usada_kib, 1_000_000)
        self.assertTrue(p.valida)

    def test_pocas_muestras_no_valen(self):
        d = carpeta(self.base, "corta", "ubuntu", [7_000, 7_000])
        p = oc.resumir_reposo(d)
        self.assertFalse(p.valida)
        self.assertIsNone(p.potencia_mw)

    def test_las_pasadas_no_validas_no_cuentan(self):
        ps = [oc.resumir_reposo(carpeta(self.base, "u1", "ubuntu", [8_000] * 8)),
              oc.resumir_reposo(carpeta(self.base, "u2", "ubuntu", [1_000] * 8, valida=False))]
        g = oc.agrupar(ps)
        self.assertEqual(g["ubuntu"].pasadas, 1)
        self.assertAlmostEqual(g["ubuntu"].potencia_media_mw, 8_000)

    def _grupos(self, u: list[int], f: list[int], mem_u: int = 1_000_000, mem_f: int = 1_000_000):
        base = Path(tempfile.mkdtemp(dir=self.base))
        ps = [oc.resumir_reposo(carpeta(base, f"u{i}", "ubuntu", [w] * 8, mem_kib=mem_u)) for i, w in enumerate(u)]
        ps += [oc.resumir_reposo(carpeta(base, f"f{i}", "fedora", [w] * 8, mem_kib=mem_f)) for i, w in enumerate(f)]
        g = oc.agrupar(ps)
        return {c.nombre: c for c in oc.criterios_reposo(g["ubuntu"], g["fedora"])}

    def test_consumo_gana_con_margen_y_sin_solape(self):
        c = self._grupos([8_000, 8_100, 8_200], [7_300, 7_400, 7_500])["consumo (punto 2)"]
        self.assertTrue(c.a_favor_de_la_otra, c.detalle)

    def test_consumo_no_gana_por_debajo_del_umbral(self):
        # 400 mW menos: por debajo de 0,5 W (y del 5 % de 8,1 W = 405 mW).
        c = self._grupos([8_000, 8_100, 8_200], [7_600, 7_700, 7_800])["consumo (punto 2)"]
        self.assertFalse(c.a_favor_de_la_otra)

    def test_consumo_usa_el_mayor_de_los_dos_margenes(self):
        # Referencia 12 W: el 5 % son 600 mW, más que 500. 550 mW menos no basta.
        c = self._grupos([12_000] * 3, [11_450] * 3)["consumo (punto 2)"]
        self.assertFalse(c.a_favor_de_la_otra)
        c = self._grupos([12_000] * 3, [11_350] * 3)["consumo (punto 2)"]
        self.assertTrue(c.a_favor_de_la_otra)

    def test_consumo_no_gana_si_los_rangos_se_solapan(self):
        # Media 600 mW menor, pero una pasada de Fedora supera la mejor de Ubuntu.
        c = self._grupos([7_500, 8_500, 9_000], [6_500, 7_000, 7_700])["consumo (punto 2)"]
        self.assertFalse(c.a_favor_de_la_otra, c.detalle)

    def test_memoria_solo_decide_desde_500_mib(self):
        c = self._grupos([8_000], [8_000], mem_u=1_600_000, mem_f=1_100_000)["memoria (OS-1b)"]
        self.assertFalse(c.a_favor_de_la_otra)
        c = self._grupos([8_000], [8_000], mem_u=1_700_000, mem_f=1_100_000)["memoria (OS-1b)"]
        self.assertTrue(c.a_favor_de_la_otra)

    def test_cli_texto_y_json(self):
        dirs = [carpeta(self.base, "u1", "ubuntu", [8_000] * 8), carpeta(self.base, "f1", "fedora", [7_000] * 8)]
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            rc = oc.main(["reposo", "--formato", "json", *map(str, dirs)])
        self.assertEqual(rc, 0)
        datos = json.loads(out.getvalue())
        self.assertEqual(set(datos["grupos"]), {"ubuntu", "fedora"})
        self.assertTrue(datos["criterios"][0]["a_favor_de_la_otra"])
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            oc.main(["reposo", *map(str, dirs)])
        self.assertIn("A FAVOR DE LA OTRA", out.getvalue())
        self.assertIn("propietario (D9)", out.getvalue())

    def test_sin_dos_distribuciones_no_compara(self):
        d = carpeta(self.base, "u1", "ubuntu", [8_000] * 8)
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            rc = oc.main(["reposo", str(d)])
        self.assertEqual(rc, 0)
        self.assertIn("Sin comparación", out.getvalue())

    def test_carpeta_mala_da_error_2(self):
        (self.base / "vacia").mkdir()
        err = io.StringIO()
        with contextlib.redirect_stderr(err):
            rc = oc.main(["reposo", str(self.base / "vacia")])
        self.assertEqual(rc, 2)
        self.assertIn("falta contexto.json", err.getvalue())


class Suspension(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.base = Path(self._tmp.name)

    def tearDown(self):
        self._tmp.cleanup()

    def _ciclo(self, distro: str, n: int, caida_uwh: int, fallo: bool = False, base_f: int = 0):
        # Antes a las HH:00, después a las HH:30 (media hora suspendido).
        antes = carpeta(self.base, f"{distro}-{n}a", distro, [7_000], inicio=f"2026-12-10T{10 + n:02d}:00:00Z",
                        energia=50_000_000, fallidas=base_f)
        despues = carpeta(self.base, f"{distro}-{n}d", distro, [7_000], inicio=f"2026-12-10T{10 + n:02d}:30:00Z",
                          energia=50_000_000 - caida_uwh, fallidas=base_f + int(fallo))
        return [antes, despues]

    def test_drenaje_por_hora(self):
        # 667 000 µWh de 66,7 Wh en media hora = 1 % en 0,5 h = 2 %/h.
        dirs = self._ciclo("ubuntu", 0, 667_000)
        s = oc.resumir_suspension(dirs)["ubuntu"]
        self.assertEqual(s.ciclos, 1)
        self.assertAlmostEqual(s.drenaje_pct_h, 2.0)
        self.assertEqual(s.fallos, 0)

    def test_empareja_por_hora_aunque_lleguen_desordenadas(self):
        dirs = self._ciclo("ubuntu", 0, 667_000) + self._ciclo("ubuntu", 1, 333_500)
        s = oc.resumir_suspension(list(reversed(dirs)))["ubuntu"]
        self.assertEqual(s.ciclos, 2)
        self.assertAlmostEqual(s.drenaje_pct_h, 1.5)

    def test_numero_impar_es_error(self):
        dirs = self._ciclo("ubuntu", 0, 667_000)[:1]
        with self.assertRaises(oc.ErrorDatos):
            oc.resumir_suspension(dirs)

    def test_criterio_por_drenaje_y_por_fallos(self):
        dirs = self._ciclo("ubuntu", 0, 667_000) + self._ciclo("fedora", 0, 300_000)
        s = oc.resumir_suspension(dirs)
        self.assertTrue(oc.criterio_suspension(s["ubuntu"], s["fedora"]).a_favor_de_la_otra)
        dirs = self._ciclo("ubuntu", 1, 667_000, fallo=True) + self._ciclo("fedora", 1, 667_000)
        s = oc.resumir_suspension(dirs)
        c = oc.criterio_suspension(s["ubuntu"], s["fedora"])
        self.assertTrue(c.a_favor_de_la_otra, c.detalle)

    def test_menos_drenaje_no_gana_si_falla_mas(self):
        dirs = self._ciclo("ubuntu", 0, 667_000) + self._ciclo("fedora", 0, 100_000, fallo=True)
        s = oc.resumir_suspension(dirs)
        self.assertFalse(oc.criterio_suspension(s["ubuntu"], s["fedora"]).a_favor_de_la_otra)


if __name__ == "__main__":
    unittest.main()
