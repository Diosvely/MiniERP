"""Pruebas de los dos informes de Power BI sin abrirlos: que todo lo que usan exista. Solo Python, sin librerías."""
import json
import re
import unittest
from pathlib import Path

RAIZ = Path(__file__).resolve().parents[2]
CARPETA = RAIZ / "powerbi"


def lee(fichero):
    return fichero.read_text(encoding="utf-8")


def lee_modelo(carpeta):
    """Tablas del modelo: columnas, medidas (con su fórmula) y consulta de origen."""
    tablas = {}
    for fichero in (carpeta / "tables").glob("*.tmdl"):
        texto = lee(fichero)
        nombre = re.search(r"^table '?([^'\n]+)'?$", texto, re.M).group(1)
        cuerpo, consulta = texto.split("\t\tsource =\n")
        medidas = re.findall(r"^\tmeasure (?:'([^']+)'|(\w+)) =(.*?)^\t\t(?:formatString:|displayFolder:)", cuerpo, re.M | re.S)
        tablas[nombre] = {
            "columnas": {a or b for a, b in re.findall(r"^\tcolumn (?:'([^']+)'|(\w+))$", cuerpo, re.M)},
            "medidas": {a or b: dax for a, b, dax in medidas},
            "total_medidas": len(re.findall(r"^\tmeasure ", cuerpo, re.M)),
            "orden": re.findall(r"^\t\tsortByColumn: '?([^'\n]+)'?$", cuerpo, re.M),
            "consulta": consulta,
        }
    return tablas


def columnas_de_oro():
    """Las columnas que publican los cuadernos: las de TABLAS y las de la tabla `carga`, las dos en 02_plata."""
    celdas = lambda n: ["".join(c["source"]) for c in json.loads(lee(RAIZ / "fabric" / f"{n}.ipynb"))["cells"]]
    trozo = next(c for c in celdas("02_plata") if "TABLAS = {" in c)
    oro = {}
    for nombre, cuerpo in re.findall(r'^    "(\w+)": \{(.*?)\}', trozo, re.M | re.S):
        oro[nombre] = set(re.findall(r'"(\w+)"', cuerpo))
    carga = next(c for c in celdas("02_plata") if 'nuevas["carga"] =' in c)
    oro["carga"] = set(re.findall(r'"(\w+)": \w+', re.search(r"schema=\{(.*?)\}", carga).group(1)))
    return oro


def recorre(nodo):
    if isinstance(nodo, dict):
        yield nodo
        for hijo in nodo.values():
            yield from recorre(hijo)
    elif isinstance(nodo, list):
        for hijo in nodo:
            yield from recorre(hijo)


class Comunes:
    """Lo que se comprueba en cualquier informe. Cada clase de abajo dice cuál."""

    @classmethod
    def setUpClass(cls):
        cls.informe = CARPETA / f"{cls.nombre}.Report"
        cls.modelo = CARPETA / f"{cls.nombre}.SemanticModel" / "definition"
        cls.tablas = lee_modelo(cls.modelo)
        cls.visuales = {f: json.loads(lee(f)) for f in cls.informe.glob("definition/pages/*/visuals/*/visual.json")}

    def test_todos_los_json_se_leen(self):
        for fichero in [*self.informe.rglob("*.json"), *CARPETA.glob("*.pbip"), *CARPETA.rglob("*.pbir"), *CARPETA.rglob("*.pbism"), *CARPETA.rglob(".platform")]:
            with self.subTest(fichero.name):
                json.loads(lee(fichero))

    def test_paginas(self):
        paginas = json.loads(lee(self.informe / "definition/pages/pages.json"))["pageOrder"]
        self.assertEqual(sorted(paginas), sorted(p.name for p in (self.informe / "definition/pages").iterdir() if p.is_dir()))

    def test_los_graficos_usan_campos_que_existen(self):
        vistos = 0
        for fichero, visual in self.visuales.items():
            for nodo in recorre(visual):
                for tipo, donde in (("Measure", "medidas"), ("Column", "columnas")):
                    campo = nodo.get(tipo)
                    if not isinstance(campo, dict):
                        continue
                    origen = campo["Expression"]["SourceRef"]
                    if "Entity" not in origen:
                        continue
                    vistos += 1
                    self.assertIn(campo["Property"], self.tablas[origen["Entity"]][donde], fichero)
        self.assertGreater(vistos, 80)

    def test_los_filtros_usan_campos_que_existen(self):
        for fichero, visual in self.visuales.items():
            for nodo in recorre(visual):
                if "From" in nodo and "Where" in nodo:
                    alias = {f["Name"]: f["Entity"] for f in nodo["From"]}
                    for hijo in recorre(nodo["Where"]):
                        if "Column" in hijo:
                            columna = hijo["Column"]
                            tabla = alias[columna["Expression"]["SourceRef"]["Source"]]
                            self.assertIn(columna["Property"], self.tablas[tabla]["columnas"], fichero)

    def test_las_formulas_usan_campos_que_existen(self):
        medidas = {m for t in self.tablas.values() for m in t["medidas"]}
        self.assertEqual(len(medidas), sum(t["total_medidas"] for t in self.tablas.values()))
        for t in self.tablas.values():
            for nombre, dax in t["medidas"].items():
                dax = re.sub(r'"[^"]*"', '""', dax)
                self.assertEqual(dax.count("("), dax.count(")"), nombre)
                for tabla, campo in re.findall(r"(\w*)\[([^\]]+)\]", dax):
                    with self.subTest(medida=nombre, campo=campo):
                        self.assertIn(campo, self.tablas[tabla]["columnas"] if tabla else medidas)

    def test_relaciones_y_orden(self):
        for tabla, columna in re.findall(r"^\t(?:from|to)Column: (\w+)\.(\w+)$", lee(self.modelo / "relationships.tmdl"), re.M):
            self.assertIn(columna, self.tablas[tabla]["columnas"])
        for tabla in self.tablas.values():
            for columna in tabla["orden"]:
                self.assertIn(columna, tabla["columnas"])

    def test_las_consultas_piden_columnas_que_publica_oro(self):
        oro, vistas = columnas_de_oro(), 0
        for nombre, tabla in self.tablas.items():
            pedidas = re.findall(r'SelectColumns\(Origen\{\[Schema = "oro", Item = "(\w+)"\]\}\[Data\], \{([^}]*)\}', tabla["consulta"])
            self.assertEqual(len(pedidas), tabla["consulta"].count("[Schema ="), nombre)
            for origen, lista in pedidas:
                vistas += 1
                self.assertEqual(set(re.findall(r'"(\w+)"', lista)) - oro[origen], set(), f"{nombre} pide a {origen}")
        self.assertGreaterEqual(vistas, 12)

    def test_ninguna_consulta_se_apoya_en_otra(self):
        """Una consulta que lee de la fuente y a la vez de otra consulta la para el cortafuegos de Power Query."""
        for nombre, tabla in self.tablas.items():
            sin_textos = re.sub(r'"[^"]*"|\[[^\]]*\]', "", tabla["consulta"])  # ni textos ni nombres de columna
            for otra in self.tablas:
                self.assertIsNone(re.search(rf"\b{otra}\b", sin_textos), f"{nombre} usa {otra}")

    def test_sin_servidor_ni_datos(self):
        self.assertIn('expression Servidor = "PEGA-AQUI-TU-SERVIDOR.', lee(self.modelo / "expressions.tmdl"))
        for fichero in (*CARPETA.rglob("*"), *(RAIZ / "docs").rglob("*.md")):
            if fichero.is_file() and ".pbi" not in fichero.parts and fichero.suffix != ".py":
                for servidor in re.findall(r"([\w-]+)\.datawarehouse\.fabric\.microsoft\.com", lee(fichero)):
                    self.assertIn(servidor, ("PEGA-AQUI-TU-SERVIDOR", "xxxx"), fichero.name)

    def paginas(self):
        for pagina in (self.informe / "definition/pages").iterdir():
            if pagina.is_dir():
                yield pagina, json.loads(lee(pagina / "page.json")), [v for f, v in self.visuales.items() if pagina in f.parents]


class HotelFabric(Comunes, unittest.TestCase):
    nombre = "hotel-fabric"

    def test_nada_se_solapa_ni_se_sale(self):
        for pagina, _, visuales in self.paginas():
            cajas = [v["position"] for v in visuales if v["position"]["x"] >= 200]
            for i, a in enumerate(cajas):
                self.assertLessEqual(a["x"] + a["width"], 1440.5)
                self.assertLessEqual(a["y"] + a["height"], 810)
                for b in cajas[i + 1:]:
                    self.assertFalse(a["x"] < b["x"] + b["width"] and b["x"] < a["x"] + a["width"] and a["y"] < b["y"] + b["height"] and b["y"] < a["y"] + a["height"], pagina.name)


class BrujulaFabric(Comunes, unittest.TestCase):
    nombre = "brujula-fabric"

    def paneles(self):
        """Los dibujos: cada uno es una medida que devuelve un SVG."""
        for fichero, visual in self.visuales.items():
            if visual["visual"]["visualType"].startswith("htmlContent"):
                medida = visual["visual"]["query"]["queryState"]["content"]["projections"][0]["field"]["Measure"]["Property"]
                yield fichero, visual["position"], self.tablas["Medidas"]["medidas"][medida]

    def test_cada_dibujo_mide_lo_que_su_hueco(self):
        vistos = 0
        for fichero, caja, dax in self.paneles():
            ancho, alto = re.search(r"viewBox='0 0 (\d+) (\d+)'", dax).groups()
            self.assertEqual((int(ancho), int(alto)), (caja["width"], caja["height"]), fichero)
            vistos += 1
        self.assertGreater(vistos, 40)

    def test_los_dibujos_no_salen_a_internet(self):
        for fichero, _, dax in self.paneles():
            sin_espacio_de_nombres = dax.replace("http://www.w3.org/2000/svg", "")
            self.assertIsNone(re.search(r"https?:|<script|<img|\bon\w+=", sin_espacio_de_nombres), fichero)

    def test_los_botones_llevan_a_paginas_que_existen(self):
        paginas = set(json.loads(lee(self.informe / "definition/pages/pages.json"))["pageOrder"])
        for pagina, _, visuales in self.paginas():
            botones = [v["visual"]["visualContainerObjects"]["visualLink"][0]["properties"] for v in visuales if v["visual"]["visualType"] == "actionButton"]
            destinos = {b["navigationSection"]["expr"]["Literal"]["Value"].strip("'") for b in botones}
            self.assertEqual(destinos, paginas, f"{pagina.name}: el menú no llega a todas las páginas")

    def test_tablas_y_dibujos_no_se_tapan(self):
        """Los filtros y los botones sí van encima de su dibujo; las tablas, los dibujos y el borde de la página, no."""
        for pagina, hoja, visuales in self.paginas():
            for visual in visuales:
                caja = visual["position"]
                self.assertLessEqual(caja["x"] + caja["width"], hoja["width"], pagina.name)
                self.assertLessEqual(caja["y"] + caja["height"], hoja["height"], pagina.name)
            cajas = [v["position"] for v in visuales if v["visual"]["visualType"] not in ("slicer", "actionButton")]
            for i, a in enumerate(cajas):
                for b in cajas[i + 1:]:
                    self.assertFalse(a["x"] < b["x"] + b["width"] and b["x"] < a["x"] + a["width"] and a["y"] < b["y"] + b["height"] and b["y"] < a["y"] + a["height"], pagina.name)

    def test_elegir_en_una_tabla_no_cambia_los_dibujos(self):
        for pagina, hoja, visuales in self.paginas():
            tablas = {v["name"] for v in visuales if v["visual"]["visualType"] in ("tableEx", "pivotTable")}
            dibujos = {v["name"] for v in visuales if v["visual"]["visualType"].startswith("htmlContent")}
            cortadas = {(i["source"], i["target"]) for i in hoja.get("visualInteractions", []) if i["type"] == "NoFilter"}
            self.assertEqual({(t, d) for t in tablas for d in dibujos} - cortadas, set(), pagina.name)


if __name__ == "__main__":
    unittest.main()
