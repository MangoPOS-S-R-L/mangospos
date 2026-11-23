"""Planilla de revisión del catálogo de LA BOCA LIQUOR STORE.

Lee `_fuente.csv` (export «ARTICULOS - CODIGOS» del POS anterior) y escribe
`revision_cajas.csv` para que el dueño la corrija antes de la carga.

El problema que resuelve: 212 productos vienen en CAJA, SIXPACK, MEDIA CAJA o
PAQUETE con el precio del paquete, pero su código de barras es el de la botella
suelta. Decisión del dueño (18-nov-2026): se vende la BOTELLA con ese código,
y la CAJA va como un segundo producto que descuenta N botellas.

Las unidades por caja no vienen en el archivo. Se proponen así, en orden:
  1. del nombre («24/1», «6/473ML», «12OZ/24», «6PAK», «HU 24», «1/12»);
  2. un valor estándar según la unidad, la categoría y el tamaño de la botella.
Todo valor del paso 2 queda marcado para confirmar.

Después se cruza con el menú que el negocio ya tiene en MangoPOS (sección 5 de
`_diagnostico_20261118.csv`). Ese menú no tiene códigos de barras, pero sí los
precios reales por botella y unas 50 cajas con sus unidades («caja de 24
corona»). Cuando hay par, mandan esos datos sobre las propuestas. Lo que el
menú actual tiene y el archivo no se lista en `menu_actual_sin_par.csv`, con una
categoría propuesta. En una caja de esa lista, `es_caja_de` = el código viejo de
la botella (columna codigo_viejo de revision_cajas.csv) y `unidades_caja` = N
hacen que la caja descuente N botellas; vacíos, la caja entra sin inventario.

Uso:  python3 -I build_revision.py
"""

import csv
import math
import re
import unicodedata
from collections import Counter
from difflib import SequenceMatcher
from pathlib import Path

AQUI = Path(__file__).resolve().parent
FUENTE = AQUI / "_fuente.csv"
DIAGNOSTICO = AQUI / "_diagnostico_20261118.csv"
SALIDA = AQUI / "revision_cajas.csv"
SIN_PAR = AQUI / "menu_actual_sin_par.csv"

LICORES = {"RON", "WHISKY", "VODKA", "GINEBRA", "TEQUILAS", "VINOS", "LICORES",
           "ESPUMANTES", "AGUARDIENTE", "COGÑAC", "ANIS"}

# Limpieza mínima de categorías aprobada el 18-nov-2026.
CATEGORIA_POR_NOMBRE = {"TEQUILA": "TEQUILAS", "MOJITO": "COCTELES LISTOS"}
CATEGORIA_POR_CODIGO_BARRAS = {
    "721733000036": "TEQUILAS",         # TEQUILA PATRON XO CAFE estaba en WHISKY
    "850035474006": "COCTELES LISTOS",  # TEQUILA RITA (BuzzBallz)
    "850035474037": "COCTELES LISTOS",  # BUZZBALLZ CHOCOLATE
    "850035474051": "COCTELES LISTOS",  # BUZZBALLZ LOTTA COLADA
    "850035474068": "COCTELES LISTOS",  # ESPRESSO MARTINI (BuzzBallz)
    "850035474082": "COCTELES LISTOS",  # CHILI MANGO (BuzzBallz)
    "850035474105": "COCTELES LISTOS",  # STRAWBERRY RITA (BuzzBallz)
    "764009011671": "COCTELES LISTOS",  # BAMBOO MOJITO
    "764009024497": "COCTELES LISTOS",  # BAMBOO DAIQUIRI FRESA
    "764009047984": "COCTELES LISTOS",  # BAMBOO PINA COLADA
    "7462324270232": "COCTELES LISTOS",  # MOTIV VODKA CRANBERRY COOLER
    "7462324270249": "COCTELES LISTOS",  # MOTIV VODKA GREEN APPLE COOLER
}

# Casos que una regla no detecta. Clave: código del sistema anterior.
NOTAS = {
    "291": "¿Es el cargo de delivery? Entra como servicio sin inventario y sin caja; confirmar el precio de 30",
    "278": "¿Repetido? Parece la misma caja que AGUA DE COCO GOYA 24/17.6OZ (041331027878)",
    "272": "Precio de 78,750 y costo de 63,000: ¿es un bulto de varios cartones?",
}
SIN_CAJA = {"291"}  # se venden sueltos aunque el archivo diga CAJA


def numero(texto: str) -> float:
    return float(texto.replace(",", "").strip() or 0)


def mililitros(desc: str):
    """Tamaño de la botella en ml, si el nombre lo dice."""
    d = desc.upper()
    if "GALON" in d:
        return 1900 if re.search(r"1\s*/\s*2\s*GALON|0\.5\s*GALON", d) else 3785
    # ML/CL/OZ pueden ir pegados a otra palabra («350MLREDONDA»); L y LT no.
    m = re.search(r"(\d+(?:[.,]\d+)?)\s*(ML|CL|ONZ|OZ|LTS?\b|L\b)", d)
    if not m:
        return None
    valor = float(m.group(1).replace(",", "."))
    unidad = m.group(2)
    if unidad == "CL" and valor >= 100:  # «700CL» quiere decir 700 ml
        return valor
    factor = {"ML": 1, "CL": 10, "L": 1000, "LT": 1000, "LTS": 1000, "OZ": 29.57, "ONZ": 29.57}[unidad]
    return valor * factor


def unidades_del_nombre(desc: str):
    d = desc.upper()
    reglas = [
        r"(\d{1,2})\s*/\s*\d",                    # 24/1, 6/473ML, 12/17OZ, PET6/2LTS
        r"OZ\s*/\s*(\d{1,2})",                    # 12OZ/24PACK, 8OZ/6
        r"(\d{1,2})\s*PA?C?K",                    # 6PAK250ML
        r"\bHU(?:ACAL)?\s*(\d{1,2})\b",           # HU 24
        r"\b1\s*/\s*(\d{1,2})(?![\d.,]|\s*(?:ML|OZ|LTS?|L|CL|GALON))",  # 1/12 1.5LT
    ]
    for regla in reglas:
        for m in re.finditer(regla, d):
            n = int(m.group(1))
            if n > 1:
                return n
    return None


def unidades_estandar(unidad: str, categoria: str, desc: str):
    if unidad == "SIXPACK":
        return 6, "sixpack = 6"
    if unidad == "PAQUETE":
        if categoria == "CIGARRILLO":
            return 10, "cartón = 10 cajetillas"
        return None, ""
    media = unidad == "MEDIA CAJA"
    ml = mililitros(desc)
    if categoria in LICORES:
        if ml is None or 500 <= ml <= 1100:
            n = 12
        elif ml > 1100:
            n = 6
        elif ml >= 300:
            n = 24
        else:
            n = 48
    elif ml is not None and ml >= 1500:
        n = 6
    elif ml is not None and ml >= 600:
        n = 12
    else:
        n = 24
    if media:
        n //= 2
    tam = f"{ml:.0f} ml" if ml else "sin tamaño"
    return n, f"estándar {unidad.lower()} ({tam})"


def arriba_a_5(valor: float) -> float:
    return math.ceil(round(valor, 2) / 5) * 5


def nombre_botella(desc: str) -> str:
    n = desc.upper().strip()
    n = re.sub(r"\b\d{1,2}\s*/\s*1\b(?![.,]\d)", "", n)        # 24/1 (no 1/1.5L)
    n = re.sub(r"\b1\s*/\s*\d{1,2}\b(?![\d.,])", "", n)          # 1/12 1.5LT
    n = re.sub(r"\b\d{1,2}\s*/\s*(?=\d)", "", n)               # 24/355ML -> 355ML
    n = re.sub(r"(?<=OZ)\s*/\s*\d{1,2}\s*(PACK|PAK)?\b", "", n)
    n = re.sub(r"\b\d{1,2}\s*PA?C?K\s*", "", n)
    n = re.sub(r"\s{2,}", " ", n)
    return n.strip(" /")


# ---------------------------------------------------------------------------
# Cruce con el menú actual
# ---------------------------------------------------------------------------
RUIDO = {"CERVEZA", "CERVEZAS", "CERVAZA", "RON", "WHISKY", "VINO", "TEQUILA", "GINEBRA",
         "VODKA", "DE", "LA", "EL", "Y", "CON", "BOT", "BOTELLA", "PEQUENA", "PEQUENO",
         "MEDIANA", "MEDIANO", "GRANDE", "NORMAL", "DURA", "THE", "ANOS", "ANO", "PARA", "NEGOCIO",
         "ICE", "ENERGY", "ENERGI", "DRINK", "DRENK", "ORIGINAL", "SABOR", "REFRESCO"}
# Presidente «dura» = «normal»; el archivo mezcla inglés y español.
SINONIMOS = {"APPLE": "MANZANA", "GREEN": "VERDE", "RASPBERRY": "FRAMBUESA", "STRAWBERRY": "FRESA",
             "PINAPPLE": "PINA", "PINEAPPLE": "PINA"}
TAMANO = re.compile(r"(\d+(?:[.,]\d+)?)\s*(ML|CL|ONZ|OZ|LTS?\b|L\b)")
UNIDADES_COMUNES = [4, 6, 8, 12, 16, 24, 48]
# Categoría para lo que solo está en el menú actual, por palabra clave (en orden).
CATEGORIA_POR_PALABRA = [
    (r"DORITOS|LAYS|RUFLES|CHETOS|TOSTICO|HOJUELITAS|TAQUERITOS|NATUCHIPS|ZAMBO|PAPITA|CHICHARRON|RANCHITA", "PAPITA"),
    (r"\bMANI\b", "MANI"), (r"TRIDENT|CHICLE", "CHICLE"), (r"BOLONES|MENTA", "MENTAS"),
    (r"TEQUILA|DON JULIO|PATRON", "TEQUILAS"), (r"\bVINO\b|CULITO|FRONTERA|CHENET|PRIMAL", "VINOS"),
    (r"FREIXENET|CAVA|SIDRA", "ESPUMANTES"),
    (r"WHISKY|BALLANTINE|JACK DANIEL|OLD PARR|DEWAR|KINGS? PRIDE|ROYAL HONEY|BLACK LEVEL|CIMAMON", "WHISKY"),
    (r"\bRON\b|BRUGAL|BARCELO|BACARDI|DOBLE RESERVA|CONTRA ?BANDO", "RON"), (r"PONCHE|BAILEYS", "LICORES"),
    (r"CERVEZA|CERVAZA|PRESIDENTE|MODELO|HEINEK|DESPERADO|ESTRELLA|MILLER|SMIRNOFF|ONE\b|BOHEMIA|BRAHA?MA", "CERVEZAS"),
    (r"GATORADE|CICLON|911|RED ?BULL", "ENERGIZANTE"), (r"JUGO|CRANBERRY|JUVER|YOGURT", "JUGO"),
    (r"COCA ?COLA|RED ?ROCK|PEPSI|SEVEN", "REFRESCO"), (r"CANADA DRY|SODA|ENRR?IQUILL", "AGUA CARBONATADA"),
    (r"\bAGUA\b|PERRIER|PLANETA", "AGUA"), (r"HIELO", "HIELO"), (r"VASO", "VASO"), (r"CIGARRILLO", "CIGARRILLO"),
    (r"CONDON|MIEL DEL AMOR|TROYANO", "ESTIMULANTE"),
]
CAJA_ACTUAL = re.compile(r"^(?:CAJA|PAQUETE)\s*(?:DE\s*)?(\d{1,2})?\b\s*(?:DE\s+)?(.*)$")


def normal(texto: str) -> str:
    t = unicodedata.normalize("NFKD", texto.upper())
    t = "".join(c for c in t if not unicodedata.combining(c))
    t = re.sub(r"[^A-Z0-9./ ]", " ", t)
    t = re.sub(r"\bRED ROCK\b", "REDROCK", t)
    t = re.sub(r"(?<=[A-Z])(?=\d)|(?<=\d)(?=[A-Z])", " ", t)  # NORMAL12OZ, 911ENERGI
    t = " ".join(SINONIMOS.get(w, w) for w in t.split())
    return re.sub(r"\s+", " ", t).strip()


def fichas(texto: str) -> set:
    """Palabras que identifican el producto, sin tamaños, empaques ni relleno."""
    t = normal(texto)
    t = re.sub(r"\d+\s*/\s*\d+(?:[.,]\d+)?\s*(?:ML|CL|ONZ|OZ|LTS?|L)?", " ", t)
    t = TAMANO.sub(" ", t)
    t = re.sub(r"\d+\s*PA?C?K\b", " ", t)
    salida = set()
    for w in t.split():
        w = w.strip("./")
        if w and w not in RUIDO and (len(w) > 1 or w.isdigit()):
            salida.add(w)
    return salida


def parecido(a: set, b: set) -> float:
    if not a or not b:
        return 0.0
    usados, iguales = set(), 0
    for x in a:
        for y in b:
            if y in usados:
                continue
            if x == y or (len(x) > 3 and len(y) > 3 and SequenceMatcher(None, x, y).ratio() >= 0.85):
                iguales += 1
                usados.add(y)
                break
    return iguales / (len(a) + len(b) - iguales)


def tamanos_compatibles(a, b) -> bool:
    return a is None or b is None or abs(a - b) <= 0.08 * max(a, b)


def menu_actual():
    """Productos de la sección 5 del diagnóstico: (nombre, precio)."""
    productos = []
    for fila in csv.DictReader(DIAGNOSTICO.open(encoding="utf-8-sig")):
        if fila["seccion"] != "5 producto":
            continue
        resto = fila["detalle"].split(" › ", 1)[1]
        nombre, _, cola = resto.partition(" · $")
        productos.append((re.sub(r"\s+", " ", nombre).strip(), float(cola.split(" ")[0])))
    return productos


def emparejar(candidatos):
    """candidatos: {actual: [(puntaje, fila), ...]}. Uno a uno, de mayor a menor puntaje.

    Si la fila preferida ya tiene dueño, el producto sigue con su siguiente opción.
    """
    todos = sorted(((p, a, f) for a, lista in candidatos.items() for p, f in lista), key=lambda x: -x[0])
    pares, filas_usadas = {}, set()
    for puntaje, actual, fila in todos:
        if actual in pares or fila in filas_usadas:
            continue
        pares[actual] = (fila, puntaje)
        filas_usadas.add(fila)
    return pares


def main() -> None:
    filas = list(csv.reader(FUENTE.open(encoding="utf-8-sig")))
    i = next(k for k, f in enumerate(filas) if f and f[0] == "codigo")
    cab = filas[i]
    datos = [dict(zip(cab, f)) for f in filas[i + 1:] if any(c.strip() for c in f)]

    salida = []
    for d in datos:
        codigo = d["codigo"].strip()
        barras = d["codigo internacional"].strip()
        desc = re.sub(r"\s{2,}", " ", d["descripcion"].strip())
        unidad = d["unidad"].strip()
        precio = numero(d["precio1"])
        costo = numero(d["costo"])

        cat_archivo = d["categoria"].strip()
        categoria = CATEGORIA_POR_CODIGO_BARRAS.get(barras) or CATEGORIA_POR_NOMBRE.get(cat_archivo, cat_archivo)

        revisar = []
        if codigo in NOTAS:
            revisar.append(NOTAS[codigo])
        if not barras:
            revisar.append("sin código de barras: se busca por nombre")
        if categoria != cat_archivo:
            revisar.append(f"categoría cambiada de {cat_archivo}")

        confirmar = ""
        if unidad == "UNIDAD" or codigo in SIN_CAJA:
            n, fuente = 1, "se vende suelto"
        else:
            n = unidades_del_nombre(desc)
            fuente = "del nombre" if n else ""
            if n and unidad == "CAJA" and n <= 6:
                confirmar = "confirmar unidades por caja (¿el nombre dice el paquete y no la caja?)"
            if not n:
                n, fuente = unidades_estandar(unidad, categoria, desc)
                confirmar = "confirmar unidades por caja" if n else "FALTA: unidades por paquete"

        salida.append({
            "codigo_viejo": codigo,
            "codigo_barras": barras,
            "categoria": categoria,
            "producto_archivo": desc,
            "nombre_botella": nombre_botella(desc) if n and n > 1 else desc,
            "producto_menu_actual": "",
            "viene_en": unidad,
            "unidades_por_caja": n or "",
            "de_donde_sale": fuente,
            "precio_botella": "",
            "precio_de": "",
            "precio_archivo": f"{precio:.2f}",
            "costo_archivo": f"{costo:.2f}",
            "costo_botella": "",
            "vender_caja": "",
            "precio_caja": f"{precio:.2f}" if n and n > 1 else "",
            "caja_menu_actual": "",
            "revisar": "",
            # internos (no salen en la planilla)
            "_precio": precio, "_costo": costo, "_ml": mililitros(desc), "_fichas": fichas(desc),
            "_revisar": revisar, "_confirmar": confirmar, "_precio_actual": None,
        })

    # --- cruce con el menú actual -------------------------------------------
    actuales = menu_actual()
    botellas_act = [(nm, pr) for nm, pr in actuales if not re.match(r"^(CAJA|PAQUETE|SIX ?PACK)", normal(nm))]
    cajas_act = [(nm, pr) for nm, pr in actuales if re.match(r"^(CAJA|PAQUETE|SIX ?PACK)", normal(nm))]

    cand = {}
    for k, (nm, pr) in enumerate(botellas_act):
        f_act, ml_act = fichas(nm), mililitros(nm)
        for j, r in enumerate(salida):
            if not tamanos_compatibles(r["_ml"], ml_act):
                continue
            p = parecido(r["_fichas"], f_act)
            # Un producto suelto con el mismo precio confirma un nombre a medias.
            mismo_precio = r["viene_en"] == "UNIDAD" and r["_precio"] and abs(pr - r["_precio"]) <= 0.03 * r["_precio"]
            if p >= 0.5 or (p >= 0.33 and mismo_precio):
                if r["_ml"] is None or ml_act is None:  # con tamaño en ambos lados gana
                    p *= 0.9
                p += 0.2 if mismo_precio else 0
                # desempate: el nombre más parecido letra a letra
                p += 0.01 * SequenceMatcher(None, normal(r["producto_archivo"]), normal(nm)).ratio()
                cand.setdefault(k, []).append((round(p, 4), j))
    pares_botella = emparejar(cand)

    cand = {}
    for k, (nm, pr) in enumerate(cajas_act):
        nn = normal(nm)
        if nn.startswith(("SIX PACK", "SIXPACK")):
            resto = nn.split("PACK", 1)[1]
        else:
            m = CAJA_ACTUAL.match(nn)
            resto = m.group(2) if m else nn
        f_act, ml_act = fichas(resto), mililitros(resto)
        n_nombre_caja = int(m.group(1)) if not nn.startswith(("SIX PACK", "SIXPACK")) and m and m.group(1) else None
        for j, r in enumerate(salida):
            # también filas sueltas: el menú actual vende por caja cosas que el archivo no
            if not tamanos_compatibles(r["_ml"], ml_act):
                continue
            # «caja de 8 …» no puede ser la fila que en su nombre dice 12/700ML
            if n_nombre_caja and r["de_donde_sale"] == "del nombre" and r["unidades_por_caja"] != n_nombre_caja:
                continue
            p = parecido(r["_fichas"], f_act)
            mismo_precio = r["_precio"] and abs(pr - r["_precio"]) <= 0.03 * r["_precio"]
            if p >= 0.5 or (p >= 0.33 and mismo_precio):
                p += (0.6 if mismo_precio else 0)
                p += 0.01 * SequenceMatcher(None, normal(r["producto_archivo"]), resto).ratio()
                cand.setdefault(k, []).append((round(p, 4), j))
    pares_caja = emparejar(cand)

    for k, (j, puntaje) in pares_botella.items():
        nm, pr = botellas_act[k]
        r = salida[j]
        r["producto_menu_actual"] = nm
        r["nombre_botella"] = re.sub(r"\s+", " ", nm.upper()).strip()
        r["_precio_actual"] = pr
        if puntaje < 0.75:
            r["_revisar"].append("verificar que sea el mismo producto del menú actual")

    for k, (j, puntaje) in pares_caja.items():
        nm, pr = cajas_act[k]
        r = salida[j]
        r["caja_menu_actual"] = f"{nm} · {pr:.2f}"
        nn = normal(nm)
        m = CAJA_ACTUAL.match(nn)
        n_act = 6 if nn.startswith(("SIX PACK", "SIXPACK")) else (int(m.group(1)) if m and m.group(1) else None)
        if n_act:
            r["unidades_por_caja"], r["de_donde_sale"], r["_confirmar"] = n_act, "menú actual", ""
        if pr > 0:
            r["precio_caja"] = f"{pr:.2f}"
        else:
            r["_revisar"].append("el menú actual tiene la caja en $0: va el precio del archivo")
        if puntaje < 0.75:
            r["_revisar"].append("verificar que la caja del menú actual sea esta")

    # --- precios finales y avisos -------------------------------------------
    for r in salida:
        n = r["unidades_por_caja"] or None
        vende_caja = bool(n and n > 1)
        precio_caja = float(r["precio_caja"]) if r["precio_caja"] else None
        actual = r["_precio_actual"]
        if actual == 0:
            r["_revisar"].append("el menú actual la tiene en $0")
            actual = None
        # Con el precio real de la botella, caja ÷ botella delata unidades mal supuestas
        # (Beefeater: 9,945 ÷ 1,800 = 5.5, la caja es de 6 y no de 12).
        # Solo se corrige lo imposible: la caja más cara que sus botellas, o un
        # descuento de más del 40 %. Un 20-30 % es normal (la caja va a precio de mayorista).
        # Lo que dice el nombre («24/355ML») no se toca, salvo una CAJA de ≤ 6 que ya era dudosa.
        nombre_firme = r["de_donde_sale"] == "del nombre" and not (r["viene_en"] == "CAJA" and n and n <= 6)
        if (actual and vende_caja and precio_caja and r["de_donde_sale"] != "menú actual"
                and not nombre_firme and r["categoria"] != "CIGARRILLO"):
            proporcion = precio_caja / actual
            if proporcion > 1.05 * n or proporcion < 0.6 * n:
                deducido = next((c for c in UNIDADES_COMUNES if c >= proporcion * 0.9), None)
                if deducido and deducido != n:
                    n = deducido
                    r["unidades_por_caja"], r["de_donde_sale"] = n, "deducido de los precios"
                    r["_confirmar"] = "confirmar unidades por caja (deducidas: precio de caja ÷ precio de botella)"
        if actual and n == 1 and r["_precio"] and not 0.67 <= actual / r["_precio"] <= 1.5:
            r["_revisar"].append(f"el archivo dice {r['_precio']:.2f} y el menú actual {actual:.2f}")
        if actual:
            precio_botella, r["precio_de"] = actual, "menú actual"
        elif n == 1 and r["_precio"]:
            precio_botella, r["precio_de"] = r["_precio"], "archivo"
        elif vende_caja and precio_caja:
            precio_botella, r["precio_de"] = arriba_a_5(precio_caja / n), "caja ÷ unidades (propuesto)"
        else:
            precio_botella = None
        costo_botella = round(r["_costo"] / n, 2) if n and r["_costo"] else None

        avisos = list(r["_revisar"])
        if r["_confirmar"]:
            avisos.append(r["_confirmar"])
        if not precio_botella:
            avisos.append("FALTA: precio de la botella")
        if vende_caja and not precio_caja:
            avisos.append("FALTA: precio de la caja")
        if precio_botella and costo_botella:
            margen = precio_botella / costo_botella
            if margen < 1:
                avisos.append("precio por debajo del costo")
            elif vende_caja and margen > 1.8 and r["precio_de"] != "menú actual":
                avisos.append("costo y precio no cuadran (¿uno es de botella y el otro de caja?)")
        if vende_caja and precio_botella and precio_caja and precio_caja > precio_botella * n:
            avisos.append(f"la caja sale más cara que {n} botellas sueltas")

        r["precio_botella"] = f"{precio_botella:.2f}" if precio_botella else ""
        r["costo_botella"] = f"{costo_botella:.2f}" if costo_botella else ""
        r["vender_caja"] = "sí" if vende_caja else "no"
        if not vende_caja:
            r["precio_caja"] = ""
        r["revisar"] = " · ".join(avisos)

    salida.sort(key=lambda r: (r["categoria"], r["nombre_botella"]))
    columnas = [c for c in salida[0] if not c.startswith("_")]
    with SALIDA.open("w", encoding="utf-8-sig", newline="") as f:
        w = csv.DictWriter(f, fieldnames=columnas, extrasaction="ignore")
        w.writeheader()
        w.writerows(salida)

    # --- lo que el menú actual tiene y el archivo no ------------------------
    sin_par = []
    for k, (nm, pr) in enumerate(botellas_act):
        if k not in pares_botella:
            sin_par.append({"producto_menu_actual": nm, "precio": f"{pr:.2f}", "tipo": "suelto"})
    for k, (nm, pr) in enumerate(cajas_act):
        if k not in pares_caja:
            sin_par.append({"producto_menu_actual": nm, "precio": f"{pr:.2f}", "tipo": "caja o paquete"})
    for s in sin_par:
        s["parecido_en_archivo"] = ""
        nombre = s["producto_menu_actual"]
        nn = normal(nombre)
        es_caja = s["tipo"] != "suelto"
        f_act = fichas(CAJA_ACTUAL.match(nn).group(2) if es_caja and CAJA_ACTUAL.match(nn) else nombre)
        mejor = max(salida, key=lambda r: parecido(r["_fichas"], f_act))
        if parecido(mejor["_fichas"], f_act) >= 0.34:
            s["parecido_en_archivo"] = f"{mejor['producto_archivo']} (código {mejor['codigo_viejo']})"
        if es_caja:
            s["categoria"] = "CAJAS Y PAQUETES"
        else:
            s["categoria"] = next((c for patron, c in CATEGORIA_POR_PALABRA if re.search(patron, nn)),
                                  mejor["categoria"] if s["parecido_en_archivo"] else "OTROS")
        m = CAJA_ACTUAL.match(nn)
        s["unidades_caja"] = (6 if nn.startswith(("SIX PACK", "SIXPACK")) else
                              int(m.group(1)) if es_caja and m and m.group(1) else "")
        s["es_caja_de"] = ""
        s["que_hacer"] = "agregar (sin código de barras)"
    # Repetido = mismo nombre y mismo precio que otro producto del menú actual. Si
    # ninguno del grupo tuvo par en el archivo, el primero se queda («agregar»).
    con_par = {(normal(botellas_act[k][0]), botellas_act[k][1]) for k in pares_botella}
    con_par |= {(normal(cajas_act[k][0]), cajas_act[k][1]) for k in pares_caja}
    ya_queda = set()
    for s in sin_par:
        clave = (normal(s["producto_menu_actual"]), float(s["precio"]))
        if float(s["precio"]) == 0:
            s["que_hacer"] = "FALTA: precio"
        elif clave in con_par or clave in ya_queda:
            s["que_hacer"] = "quitar (repetido)"
        else:
            ya_queda.add(clave)
    sin_par.sort(key=lambda s: (s["tipo"], normal(s["producto_menu_actual"])))
    with SIN_PAR.open("w", encoding="utf-8-sig", newline="") as f:
        w = csv.DictWriter(f, fieldnames=["producto_menu_actual", "precio", "tipo", "categoria", "parecido_en_archivo",
                                          "es_caja_de", "unidades_caja", "que_hacer"])
        w.writeheader()
        w.writerows(sin_par)

    print("productos del archivo", len(salida))
    print("venden caja", sum(r["vender_caja"] == "sí" for r in salida))
    print("menú actual:", len(actuales), "· sueltos", len(botellas_act), "· cajas", len(cajas_act))
    print("pares botella", len(pares_botella), "· pares caja", len(pares_caja), "· sin par", len(sin_par))
    print("precio de:", Counter(r["precio_de"] for r in salida))
    print("unidades de:", Counter(r["de_donde_sale"].split(" (")[0] for r in salida if r["vender_caja"] == "sí"))
    print("con algo que revisar", sum(bool(r["revisar"]) for r in salida))


if __name__ == "__main__":
    main()
