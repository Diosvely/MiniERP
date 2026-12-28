"""Pruebas de los cuadernos de Fabric (v1.13.0, ampliadas en la v1.14.0; ADR 0124), sin Fabric y sin internet.

Ejecutan las celdas de los tres cuadernos, tal como están en el repositorio, sobre una carpeta que hace de Lakehouse y contra una API de mentira con dos empresas ficticias.
Se lanzan desde la raíz: python fabric/pruebas/prueba_cuadernos.py
"""
import contextlib
import io
import json
import re
import sys
import tempfile
import types
import unittest
from datetime import date, datetime, timedelta, timezone
from decimal import Decimal
from pathlib import Path
from unittest import mock

import polars as pl
import requests

CARPETA = Path(__file__).resolve().parents[1]
CUADERNOS = ("01_bronce", "02_plata", "03_oro")
CLAVE = "merp_00000000_" + "x" * 32          # inventada
FIN_MES = "2026-01-31"


def celdas(nombre):
    cuaderno = json.loads((CARPETA / f"{nombre}.ipynb").read_text(encoding="utf-8"))
    return "\n".join("".join(c["source"]) for c in cuaderno["cells"] if c["cell_type"] == "code")


class ApiDeMentira:
    """Lo justo de /api/export/v1/: páginas, modified_since, borrados y totales de control."""

    def __init__(self):
        self.reloj = datetime(2026, 12, 27, 12, tzinfo=timezone.utc)
        self.empresas = {"e1": "Hotel de prueba (ficticio)", "e2": "Tienda de prueba (ficticia)"}
        self.apuntes, self.borrados, self.llamadas = [], [], []
        self.saturada = 0
        self.retoca = lambda ruta, cuerpo: cuerpo      # para estropear una respuesta a propósito
        for e in self.empresas:
            self.asiento(e, "a1", "1000.10")
            self.asiento(e, "a2", "0.20")

    def pasa(self, **tiempo):
        self.reloj += timedelta(**tiempo)

    def asiento(self, empresa, codigo, importe):
        """Ventas cobradas por el banco: 572 al debe, 700 al haber."""
        for n, (cuenta, debe, haber) in enumerate((("572", importe, "0"), ("700", "0", importe))):
            self.apuntes.append({
                "apunte_id": f"{empresa}-{codigo}-{n}", "empresa_id": empresa, "asiento_id": f"{empresa}-{codigo}", "ejercicio": 2026, "numero": int(codigo[1:]), "fecha": "2026-01-15",
                "tipo_asiento": "manual", "concepto": "Venta", "documento": None, "cuenta_id": f"{empresa}-{cuenta}", "debe": Decimal(debe), "haber": Decimal(haber),
                "importe": Decimal(debe) - Decimal(haber), "registrado_en": self.reloj.isoformat()})

    def borra(self, asiento):
        self.apuntes = [a for a in self.apuntes if a["asiento_id"] != asiento]
        self.borrados.append({"entity": "fact_apuntes", "empresa_id": asiento[:2], "record_id": asiento, "deleted_at": self.reloj.isoformat()})

    def total(self, empresa):
        return sum(a["debe"] for a in self.apuntes if a["empresa_id"] == empresa)

    def filas(self, ruta, p):
        e = p.get("company_id")
        if ruta == "dim_empresa":
            return [{"empresa_id": k, "empresa": v, "territorio": "CANARIAS", "impuesto": "IGIC", "sector": "hotel", "digitos_subcuenta": 7} for k, v in self.empresas.items()]
        if ruta == "dim_ejercicio":
            return [{"empresa_id": k, "ejercicio": 2026, "fecha_inicio": "2026-01-01", "fecha_fin": "2026-12-31", "estado": "open"} for k in self.empresas]
        if ruta == "dim_fecha":
            return [{"fecha": d, "anio": 2026, "trimestre": 1, "mes": 1, "nombre_mes": "enero", "anio_mes": "2026-01", "fin_mes": FIN_MES, "es_fin_mes": d == FIN_MES} for d in ("2026-01-15", FIN_MES)]
        if ruta == "dim_linea":
            return [{"clave_linea": c, "estado": c.split("|")[0], "codigo": c.split("|")[1], "clave_padre": None, "orden": n, "nivel": 1, "texto": c, "texto_en": c, "es_total": True, "lado": None,
                     "orden_informe": n} for n, c in enumerate(("balance|ACT", "balance|PNP", "pyg|PD", "efe_directo|DE", "efe_indirecto|IE"))]
        if ruta == "puente_linea":
            return [{"clave_linea": c, "clave_hoja": h, "estado": c.split("|")[0]} for c, h in (("balance|ACT", "balance|TES"), ("balance|PNP", "balance|RES"), ("pyg|PD", "pyg|VEN"),
                                                                                                              ("efe_directo|DE", "efe_directo|DA1"), ("efe_indirecto|IE", "efe_indirecto|IA1"))]
        if ruta == "dim_ratio":
            return [{"ratio": "liquidez", "grupo": "corto", "orden": 1, "nombre": "Liquidez", "nombre_en": "Current ratio", "formula": "AC / PC", "formula_en": "CA / CL", "unidad": "x",
                     "referencia_min": Decimal("1.5"), "referencia_max": 2, "ayuda": None, "primera_entrega": True}]
        if ruta == "dim_cuenta":
            return [{"cuenta_id": f"{e}-{c}", "empresa_id": e, "subcuenta": c, "nombre": c, "nombre_en": c, "cuenta_pgc": c, "nombre_cuenta_pgc": c, "subgrupo": c[:2], "nombre_subgrupo": c[:2],
                     "grupo": c[0], "nombre_grupo": c[0]} for c in ("572", "700")]
        if ruta == "fact_apuntes":
            desde = datetime.fromisoformat(p["modified_since"].replace("Z", "+00:00")) if "modified_since" in p else datetime.min.replace(tzinfo=timezone.utc)
            return [a for a in self.apuntes if a["empresa_id"] == e and datetime.fromisoformat(a["registrado_en"]) >= desde]
        if ruta == "tombstones":
            return self.borrados
        if ruta == "fact_saldos_mes":
            t = self.total(e)
            return [{"empresa_id": e, "ejercicio": 2026, "fin_mes": FIN_MES, "cuenta_id": f"{e}-{c}", "subcuenta": c, "estado": h.split("|")[0], "clave_hoja": h, "saldo": s, "importe": t}
                    for c, h, s in (("572", "balance|TES", t), ("700", "balance|RES", -t), ("700", "pyg|VEN", -t))]
        if ruta == "fact_flujos":
            return [{"empresa_id": e, "ejercicio": 2026, "estado": h.split("|")[0], "clave_hoja": h, "subcuenta": "572", "nombre": "Bancos", "importe": self.total(e)}
                    for h in ("efe_directo|DA1", "efe_indirecto|IA1")]
        if ruta == "control_estados":
            return [{"empresa_id": e, "ejercicio": 2026, "fecha": FIN_MES, "estado": "balance", "clave_linea": "balance|ACT", "importe": self.total(e), "numerador": None, "denominador": None}]
        if ruta == "control_tablero":
            return [{"empresa_id": e, "ejercicio": 2026, "fecha": FIN_MES, "codigo": "caja", "valor": self.total(e)}]
        return []                                      # control_saldos_reves: ninguna cuenta al revés

    def get(self, url, params=None, headers=None, timeout=None):
        assert headers["Authorization"] == f"Bearer {CLAVE}" and CLAVE not in url and CLAVE not in str(params)
        ruta, p = url.split("/api/export/v1/")[1], params or {}
        self.llamadas.append((ruta, dict(p)))
        r = requests.Response()
        if self.saturada:
            self.saturada -= 1
            r.status_code, cuerpo = 429, {"error": "rate_limited"}
            r.headers["Retry-After"] = "7"
        elif ruta == "":
            r.status_code, cuerpo = 200, {"generated_at": self.reloj.isoformat()}
        elif ruta == "control":
            e, t = p["company_id"], self.total(p["company_id"])
            r.status_code, cuerpo = 200, {
                "company_id": e, "year": 2026, "apuntes": {"filas": sum(a["empresa_id"] == e for a in self.apuntes), "debe": t, "haber": t, "diferencia": 0},
                "filas": {n: len(self.filas(n, p)) for n in ("fact_saldos_mes", "fact_flujos", "control_estados")},
                "estados": [{"fecha": FIN_MES, "activo": t, "patrimonio_neto_y_pasivo": t, "resultado": t}],
                "apuntes_mes": [{"fin_mes": FIN_MES, "filas": sum(a["empresa_id"] == e for a in self.apuntes), "debe": t, "haber": t, "diferencia": 0}],
                "flujos": [{"estado": x.split("|")[0], "clave_linea": x, "importe": t} for x in ("efe_directo|DE", "efe_indirecto|IE")]}
        else:
            todas = self.filas(ruta, p)                # de dos en dos, para que haya varias páginas
            desde = int(p.get("cursor", 0))
            r.status_code, cuerpo = 200, {"rows": todas[desde:desde + 2], "count": len(todas[desde:desde + 2]), "next_cursor": str(desde + 2) if desde + 2 < len(todas) else None}
        if r.status_code == 200:
            cuerpo = {"api": "mini-erp-export", "version": "1", "datos_ficticios": True, **cuerpo}
        r._content = json.dumps(self.retoca(ruta, cuerpo), default=lambda d: float(d)).encode()
        return r


class Cuadernos(unittest.TestCase):
    def setUp(self):
        temporal = tempfile.TemporaryDirectory()
        self.addCleanup(temporal.cleanup)
        self.raiz = Path(temporal.name)
        (self.raiz / "Files").mkdir()
        self.api = ApiDeMentira()
        self.esperas = []
        self.pegado = f" {CLAVE}\n"
        self.recuadro = None
        sys.modules["ipywidgets"] = types.SimpleNamespace(Password=self.crea_recuadro)      # en Fabric ya viene; aquí basta con el recuadro

    def crea_recuadro(self, **_):
        self.recuadro = types.SimpleNamespace(value=self.pegado)
        return self.recuadro

    def ejecuta(self, *nombres, completa=False):
        salida = io.StringIO()
        for nombre in nombres or CUADERNOS:
            codigo = celdas(nombre).replace("/lakehouse/default", str(self.raiz))
            if completa:
                codigo = codigo.replace("COMPLETA = False", "COMPLETA = True")
            with mock.patch.object(requests, "get", self.api.get), mock.patch("time.sleep", self.esperas.append), contextlib.redirect_stdout(salida):
                exec(compile(codigo, nombre, "exec"), {"display": lambda *_: None})
        return salida.getvalue()

    def lee(self, tabla, capa="oro"):
        return pl.read_delta(str(self.raiz / "Tables" / capa / tabla))

    def falla(self, texto, *nombres):
        with self.assertRaisesRegex(RuntimeError, texto):
            self.ejecuta(*nombres)

    def test_carga_completa(self):
        salida = self.ejecuta()
        apuntes = self.lee("fact_apuntes")
        self.assertEqual(apuntes.height, 8)
        self.assertEqual(apuntes.filter(pl.col("empresa_id") == "e1")["debe"].sum(), Decimal("1000.30"))     # exacto, sin coma flotante
        self.assertEqual(apuntes.schema["debe"], pl.Decimal(18, 2))
        self.assertEqual(apuntes.schema["fecha"], pl.Date)
        self.assertNotIn("registrado_en", apuntes.columns)
        self.assertEqual(self.lee("control_saldos_reves").height, 0)        # una tabla vacía también se publica, con sus columnas
        self.assertIn("gravedad", self.lee("control_saldos_reves").columns)
        self.assertEqual(self.lee("dim_fecha")["fecha"].max(), date(2026, 1, 31))
        self.assertIn("Oro publicado", salida)
        self.assertNotIn(CLAVE, salida)

    def test_dos_veces_no_duplica_y_solo_pide_lo_nuevo(self):
        self.ejecuta()
        antes = self.lee("fact_apuntes")
        self.api.pasa(hours=1)
        self.api.llamadas.clear()
        self.ejecuta()
        self.assertTrue(antes.equals(self.lee("fact_apuntes")))
        pedidas = [p for ruta, p in self.api.llamadas if ruta == "fact_apuntes"]
        self.assertEqual({p["modified_since"] for p in pedidas}, {"2026-12-27T11:50:00Z"})       # la marca, menos 10 minutos

    def test_llega_lo_nuevo_y_se_va_lo_borrado(self):
        self.ejecuta()
        self.api.pasa(hours=1)
        self.api.asiento("e1", "a3", "50")
        self.api.borra("e1-a2")
        self.ejecuta()
        for capa in ("plata", "oro"):
            asientos = set(self.lee("fact_apuntes", capa).filter(pl.col("empresa_id") == "e1")["asiento_id"])
            self.assertEqual(asientos, {"e1-a1", "e1-a3"})

    def test_empresa_nueva_despublicada_y_republicada(self):
        self.ejecuta()
        self.api.pasa(hours=1)
        tienda = self.api.empresas.pop("e2")
        self.api.borrados.append({"entity": "empresa", "empresa_id": "e2", "record_id": "e2", "deleted_at": self.api.reloj.isoformat()})
        self.ejecuta()
        self.assertEqual(set(self.lee("fact_apuntes")["empresa_id"]), {"e1"})
        self.api.empresas["e2"] = tienda               # vuelve con asientos más antiguos que la marca
        self.api.pasa(hours=1)
        self.ejecuta()
        self.assertEqual(self.lee("fact_apuntes").height, 8)
        # despublicada y publicada otra vez entre dos cargas: no se nota en la lista de empresas, pero hay un borrado
        self.api.pasa(hours=1)
        self.api.llamadas.clear()
        self.ejecuta()
        self.assertNotIn("modified_since", next(p for ruta, p in self.api.llamadas if ruta == "fact_apuntes" and p["company_id"] == "e2"))

    def test_si_no_cuadra_no_cambia_nada(self):
        self.ejecuta()
        oro, plata = self.lee("fact_apuntes"), self.lee("fact_apuntes", "plata")
        marca = (self.raiz / "Files/control/marca.json").read_text()
        self.api.pasa(hours=1)
        self.api.asiento("e1", "a3", "50")

        def altera(ruta, cuerpo):                      # un céntimo de más en un apunte
            for f in cuerpo.get("rows", []) if ruta == "fact_apuntes" else []:
                if f["apunte_id"] == "e1-a3-0":
                    cuerpo = {**cuerpo, "rows": [{**x, "debe": x["debe"] + Decimal("0.01")} if x is f else x for x in cuerpo["rows"]]}
            return cuerpo

        self.api.retoca = altera
        self.falla(r"NO CUADRA[\s\S]*debe: aquí 1050.31, en el Mini ERP 1050.30")
        self.assertTrue(plata.equals(self.lee("fact_apuntes", "plata")))
        self.assertTrue(oro.equals(self.lee("fact_apuntes")))
        self.assertEqual(marca, (self.raiz / "Files/control/marca.json").read_text())
        # la siguiente repite el tramo y se arregla sola
        self.api.retoca = lambda ruta, cuerpo: cuerpo
        self.api.pasa(hours=1)
        self.ejecuta()
        self.assertEqual(self.lee("fact_apuntes").height, 10)

    def test_un_estado_que_no_cuadra_tambien_para(self):
        self.api.retoca = lambda ruta, c: {**c, "estados": [{**e, "resultado": 1} for e in c["estados"]]} if ruta == "control" else c
        self.falla("resultado a 2026-01-31")

    def test_sin_la_marca_de_datos_ficticios_no_entra_nada(self):
        # regresión (AF-157): la API lo dice en cada respuesta, y bronce no lo miraba
        for ruta_mala, valor in (("", None), ("fact_apuntes", False), ("control", "true")):
            self.api.retoca = lambda ruta, c, mala=ruta_mala, v=valor: {**c, "datos_ficticios": v} if ruta == mala else c
            self.falla("no dice que los datos sean ficticios", "01_bronce")
            self.api.pasa(minutes=1)
        self.falla("ejecuta antes 01_bronce", "02_plata")                  # ninguna de las tres cargas vale

    def test_plata_tambien_mira_la_marca_y_la_guarda(self):
        self.ejecuta()
        self.assertEqual(self.lee("carga")["datos_ficticios"].to_list(), [True, True])
        fichero = next((self.raiz / "Files/bronce").glob("*/*_fact_apuntes.json"))
        fichero.write_text(fichero.read_text().replace('"datos_ficticios": true', '"datos_ficticios": false'))
        self.falla("sin la marca de datos ficticios", "02_plata")

    def test_flujos_y_apuntes_por_mes(self):
        # regresión (AF-158): un flujo distinto o un apunte en otro mes pasaban sin que nadie lo viera
        def otro_flujo(ruta, c):
            return {**c, "rows": [{**f, "importe": 1} if f["clave_hoja"].startswith("efe_directo") else f for f in c["rows"]]} if ruta == "fact_flujos" else c

        def otro_mes(ruta, c):
            return {**c, "rows": [{**f, "fecha": "2026-02-15"} if f["asiento_id"] == "e1-a2" else f for f in c["rows"]]} if ruta == "fact_apuntes" else c

        def otra_cuenta(ruta, c):                       # el debe y el haber del mes son los mismos; la cuenta, no
            return {**c, "rows": [{**f, "cuenta_id": "e1-700"} if f["apunte_id"] == "e1-a2-0" else f for f in c["rows"]]} if ruta == "fact_apuntes" else c

        for retoca, texto in ((otro_flujo, r"flujos efe_directo\|DE: aquí 1.00, en el Mini ERP 1000.30"), (otro_mes, "apuntes, debe y haber de 2026-02-28"),
                              (otra_cuenta, "saldos que no salen de sus apuntes: aquí 2, en el Mini ERP 0")):
            self.api.retoca = retoca
            self.falla(r"NO CUADRA[\s\S]*" + texto)
            self.api.pasa(hours=1)

    def test_los_asientos_de_cierre_no_cuentan_en_los_saldos(self):
        self.api.asiento("e1", "a3", "50")
        for a in self.api.apuntes[-2:]:
            a["tipo_asiento"] = "closing"
        cierre = Decimal("50")
        self.api.retoca = lambda ruta, c: ({**c, "rows": [{**f, "saldo": f["saldo"] - (cierre if f["saldo"] > 0 else -cierre) * (f["empresa_id"] == "e1")} for f in c["rows"]]}
                                           if ruta == "fact_saldos_mes" else c)
        self.assertIn("Plata lista", self.ejecuta("01_bronce", "02_plata"))

    def test_control_de_una_version_anterior(self):
        self.api.retoca = lambda ruta, c: {k: v for k, v in c.items() if k != "flujos"} if ruta == "control" else c
        self.falla("Ejecuta la migración 0151")

    def test_carga_a_medias(self):
        self.ejecuta()
        self.api.pasa(hours=1)

        def corta(ruta, cuerpo):
            if ruta == "control":
                raise requests.ConnectionError("cortada a propósito")
            return cuerpo

        self.api.retoca = corta
        with self.assertRaises(requests.ConnectionError):
            self.ejecuta("01_bronce")
        self.assertIn("20261227T120000", self.ejecuta("02_plata"))         # plata coge la última completa

    def test_completa_y_marca_antigua(self):
        self.ejecuta()
        for preparar, completa in ((lambda: self.api.pasa(hours=1), True), (lambda: self.api.pasa(days=391), False)):
            preparar()
            self.api.llamadas.clear()
            self.ejecuta(completa=completa)
            self.assertFalse([p for _, p in self.api.llamadas if "modified_since" in p or "since" in p])
            self.assertEqual(self.lee("fact_apuntes").height, 8)

    def test_limite_de_llamadas(self):
        self.api.saturada = 2
        self.ejecuta("01_bronce")
        self.assertEqual(self.esperas, [7, 7])

    def test_la_clave_va_en_el_recuadro_y_no_se_queda(self):
        # regresión: con getpass, la celda se quedaba esperando sin enseñar dónde escribir
        self.assertNotIn("getpass", celdas("01_bronce"))
        for pegado in ("", "otra cosa"):
            self.pegado = pegado
            self.falla("Falta la clave", "01_bronce")
        self.assertEqual(self.api.llamadas, [])
        self.pegado = CLAVE
        self.ejecuta("01_bronce")
        self.assertEqual(self.recuadro.value, "")

    def test_contrato_cambiado(self):
        self.api.retoca = lambda ruta, c: {**c, "rows": [{k: v for k, v in f.items() if k != "sector"} for f in c["rows"]]} if ruta == "dim_empresa" else c
        self.falla("dim_empresa: la API ya no trae")

    def test_columna_de_mas_no_molesta(self):
        self.api.retoca = lambda ruta, c: {**c, "rows": [{**f, "nueva": 1} for f in c["rows"]]} if ruta == "dim_empresa" else c
        self.ejecuta()
        self.assertNotIn("nueva", self.lee("dim_empresa").columns)

    def test_orden_equivocado(self):
        self.falla("ejecuta antes 02_plata", "03_oro")
        self.falla("ejecuta antes 01_bronce", "02_plata")
        (self.raiz / "Files").rmdir()
        self.falla("no tiene Lakehouse", "01_bronce")

    def test_oro_no_publica_un_hecho_sin_dimension(self):
        self.api.retoca = lambda ruta, c: {**c, "rows": [f for f in c["rows"] if f["cuenta_id"] != "e1-700"]} if ruta == "dim_cuenta" else c
        self.falla("fact_apuntes: 2 filas sin su dim_cuenta")
        self.assertFalse((self.raiz / "Tables/oro").exists())

    def test_oro_no_lee_plata_a_medias(self):
        self.ejecuta()
        marca = self.raiz / "Files/control/marca.json"
        marca.write_text(marca.read_text().replace("lista", "escribiendo"))
        self.falla("Plata no está lista", "03_oro")

    def test_los_cuadernos_no_llevan_la_clave_ni_resultados(self):
        for fichero in CARPETA.rglob("*"):
            if fichero.is_file() and fichero.suffix in (".ipynb", ".py", ".md"):
                self.assertIsNone(re.search(r"merp_[0-9a-f]{8}_[\w-]{20}", fichero.read_text(encoding="utf-8")), fichero.name)
        for nombre in CUADERNOS:
            cuaderno = json.loads((CARPETA / f"{nombre}.ipynb").read_text(encoding="utf-8"))
            self.assertFalse([c for c in cuaderno["cells"] if c.get("outputs")], f"{nombre} se ha subido con resultados")


if __name__ == "__main__":
    unittest.main()
