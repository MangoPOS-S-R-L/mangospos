"""Genera la carga del menú nuevo de LA BOCA LICOR STORE a partir de las planillas.

Entradas (las que devuelve el dueño, corregidas en Excel):
  revision_cajas.csv       una fila por botella del archivo del sistema anterior
  menu_actual_sin_par.csv  lo que el menú actual tiene y el archivo no

Salidas:
  00_diagnostico.sql   solo lee
  IMPORT_COMPLETO.sql  todo o nada, con reporte final
  99_rollback.sql      la deshace
  02_borrar_menu_viejo.sql  borra el menú viejo que la carga apagó (con respaldo)

Reglas de lectura de las planillas:
  * revision_cajas.csv: se carga la botella con `precio_botella`. Si `vender_caja`
    dice «sí» y hay `unidades_por_caja` ≥ 2 y `precio_caja`, también va la caja,
    que descuenta N botellas. «QUITAR» en `revisar` = no se carga.
  * menu_actual_sin_par.csv: solo las filas con `que_hacer` = «agregar…». Una caja
    de esa lista descuenta su botella si `es_caja_de` trae el código viejo de la
    botella y `unidades_caja` el número; si no, entra sin inventario.
  * Sin precio (vacío o 0) no se carga, y se avisa.

Uso:
  python3 -I build_import.py                    # Barra sin impresora
  python3 -I build_import.py --impresora caja   # las comandas de Barra salen por «caja»
"""

import argparse
import csv
import hashlib
import re
import sys
import unicodedata
from datetime import date
from pathlib import Path

AQUI = Path(__file__).resolve().parent
BUSINESS = "45f7b538-b511-4a43-a7f8-0a965e81e0c1"
CAT_CAJAS = "CAJAS Y PAQUETES"

ORDEN_CATEGORIAS = [
    "CERVEZAS", "RON", "WHISKY", "VODKA", "TEQUILAS", "GINEBRA", "COGÑAC", "LICORES", "AGUARDIENTE",
    "ANIS", "VINOS", "ESPUMANTES", "SANGRIA", "COCTELES LISTOS", "MALTA", "REFRESCO", "ENERGIZANTE",
    "SUERO", "JUGO", "AGUA", "AGUA CARBONATADA", "HIELO", "VASO", "PAPITA", "MANI", "ACEITUNA",
    "CHICLE", "MENTAS", "CIGARRILLO", "PASTILLA", "ESTIMULANTE", "VIAJE", "OTROS",
]
NO_BEBIDA = {"PAPITA", "MANI", "ACEITUNA", "CHICLE", "MENTAS", "CIGARRILLO", "PASTILLA",
             "ESTIMULANTE", "VASO", "VIAJE", "HIELO", "OTROS"}
SIN_INVENTARIO = {"VIAJE"}  # el delivery es un servicio


def numero(texto) -> float:
    t = str(texto or "").replace("RD$", "").replace("$", "").replace(",", "").strip()
    try:
        return float(t) if t else 0.0
    except ValueError:
        sys.exit(f"Número que no se entiende en la planilla: {texto!r}")


def limpio(texto: str) -> str:
    return re.sub(r"\s+", " ", (texto or "").strip())


def normal(texto: str) -> str:
    t = unicodedata.normalize("NFKD", texto.upper())
    return re.sub(r"\s+", " ", "".join(c for c in t if not unicodedata.combining(c))).strip()


def q(valor) -> str:
    """Literal SQL."""
    if valor is None or valor == "":
        return "null"
    if isinstance(valor, bool):
        return "true" if valor else "false"
    if isinstance(valor, (int, float)):
        return repr(round(valor, 4)) if isinstance(valor, float) else str(valor)
    return "'" + str(valor).replace("'", "''") + "'"


def es_si(texto: str) -> bool:
    return normal(texto) in ("SI", "S", "X", "YES", "1")


def prefijo_caja(viene_en: str, n: int) -> str:
    if viene_en == "MEDIA CAJA":
        return "MEDIA CAJA"
    if viene_en in ("SIXPACK", "PAQUETE"):
        return "SIX PACK" if n == 6 and viene_en == "SIXPACK" else "PAQUETE"
    return "CAJA"


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--impresora", help="nombre de la impresora que imprime las comandas de Barra")
    args = ap.parse_args()

    filas, avisos, errores = [], [], []

    # --- botellas y sus cajas ------------------------------------------------
    for r in csv.DictReader((AQUI / "revision_cajas.csv").open(encoding="utf-8-sig")):
        codigo = limpio(r["codigo_viejo"])
        nombre = limpio(r["nombre_botella"]) or limpio(r["producto_archivo"])
        if "QUITAR" in normal(r.get("revisar", "")):
            avisos.append(f"no se carga (QUITAR): {nombre}")
            continue
        precio = numero(r["precio_botella"])
        if precio <= 0:
            avisos.append(f"no se carga, sin precio: {nombre} (código {codigo})")
            continue
        categoria = normal(r["categoria"]) or "OTROS"
        n = int(numero(r["unidades_por_caja"]) or 1)
        viene = normal(r["viene_en"])
        costo = numero(r["costo_botella"]) or None
        es_bebida = categoria not in NO_BEBIDA
        filas.append({
            "sku": codigo, "tipo": "sin_inventario" if categoria in SIN_INVENTARIO else "botella",
            "name": nombre.upper(), "categoria": categoria, "price": precio, "cost": costo,
            "barcode": limpio(r["codigo_barras"]) or None, "is_bev": es_bebida,
            "botella_sku": None, "unidades": n if n > 1 else None,
            "purchase_unit": (None if n <= 1 else "Caja" if viene in ("CAJA", "MEDIA CAJA") else "Paquete"),
        })
        precio_caja = numero(r["precio_caja"])
        if es_si(r["vender_caja"]):
            if n < 2 or precio_caja <= 0:
                errores.append(f"{nombre} (código {codigo}): vender_caja = sí pero faltan unidades (≥ 2) o precio_caja")
                continue
            filas.append({
                "sku": f"{codigo}-C{n}", "tipo": "caja",
                "name": f"{prefijo_caja(viene, n)} {n} {nombre.upper()}", "categoria": CAT_CAJAS,
                "price": precio_caja, "cost": round(costo * n, 2) if costo else None, "barcode": None,
                "is_bev": es_bebida, "botella_sku": codigo, "unidades": n, "purchase_unit": None,
            })

    botellas = {f["sku"] for f in filas if f["tipo"] in ("botella", "suelto")}

    # --- lo que solo estaba en el menú actual -------------------------------
    for r in csv.DictReader((AQUI / "menu_actual_sin_par.csv").open(encoding="utf-8-sig")):
        nombre = limpio(r["producto_menu_actual"]).upper()
        if not normal(r["que_hacer"]).startswith("AGREGAR"):
            continue
        precio = numero(r["precio"])
        if precio <= 0:
            avisos.append(f"no se carga, sin precio: {nombre} (menú actual)")
            continue
        sku = "MA-" + hashlib.md5(f"{normal(nombre)}|{precio:.2f}".encode()).hexdigest()[:6].upper()
        caja_de = limpio(r.get("es_caja_de", ""))
        n = int(numero(r.get("unidades_caja", "")) or 0)
        if caja_de:
            if caja_de not in botellas or n < 2:
                errores.append(f"{nombre}: es_caja_de = {caja_de!r} no es una botella cargada, o unidades_caja < 2")
                continue
            filas.append({"sku": sku, "tipo": "caja", "name": nombre, "categoria": CAT_CAJAS, "price": precio,
                          "cost": None, "barcode": None, "is_bev": True, "botella_sku": caja_de,
                          "unidades": n, "purchase_unit": None})
        else:
            categoria = normal(r["categoria"]) or "OTROS"
            sin_inv = r["tipo"] != "suelto" or categoria in SIN_INVENTARIO
            filas.append({"sku": sku, "tipo": "sin_inventario" if sin_inv else "suelto", "name": nombre,
                          "categoria": CAT_CAJAS if r["tipo"] != "suelto" else categoria, "price": precio,
                          "cost": None, "barcode": None, "is_bev": categoria not in NO_BEBIDA,
                          "botella_sku": None, "unidades": None, "purchase_unit": None})

    # --- validaciones -------------------------------------------------------
    for campo in ("sku", "barcode"):
        vistos = {}
        for f in filas:
            if f[campo]:
                vistos.setdefault(f[campo], []).append(f["name"])
        for valor, nombres in vistos.items():
            if len(nombres) > 1:
                errores.append(f"{campo} repetido {valor}: {' / '.join(nombres)}")
    if errores:
        print("NO SE GENERÓ NADA. Corrige las planillas:")
        for e in errores:
            print("  -", e)
        sys.exit(1)

    # --- posiciones ---------------------------------------------------------
    categorias = sorted({f["categoria"] for f in filas},
                        key=lambda c: (c == CAT_CAJAS, ORDEN_CATEGORIAS.index(c) if c in ORDEN_CATEGORIAS else 99, c))
    for cat in categorias:
        del_cat = sorted((f for f in filas if f["categoria"] == cat), key=lambda f: f["name"])
        for k, f in enumerate(del_cat, start=1):
            f["posicion"] = k
    filas.sort(key=lambda f: (categorias.index(f["categoria"]), f["posicion"]))

    # --- SQL ----------------------------------------------------------------
    columnas = ["sku", "tipo", "name", "categoria", "price", "cost", "barcode", "is_bev", "posicion",
                "botella_sku", "unidades", "purchase_unit"]
    data = ("insert into _lb (" + ", ".join(columnas) + ") values\n"
            + ",\n".join("  (" + ", ".join(q(f[c]) for c in columnas) + ")" for f in filas) + ";")
    cats_sql = ",\n".join(f"  ({q(c)}, {k})" for k, c in enumerate(categorias, start=1))

    cuenta = lambda *tipos: sum(1 for f in filas if f["tipo"] in tipos)
    imp = args.impresora
    reemplazos = {
        "__BUSINESS__": BUSINESS,
        "__GENERADO__": date.today().strftime("%d-%m-%Y"),
        "__N_TOTAL__": str(len(filas)),
        "__N_BOTELLAS__": str(cuenta("botella")),
        "__N_BARCODE__": str(sum(1 for f in filas if f["barcode"])),
        "__N_CAJAS__": str(cuenta("caja")),
        "__N_SIN__": str(cuenta("sin_inventario")),
        "__N_SUELTOS__": str(sum(1 for f in filas if f["sku"].startswith("MA-"))),
        "__N_INV__": str(cuenta("botella", "suelto")),
        "__IMPRESORA_TXT__": f"«{imp}» (imprime las comandas)" if imp else "NINGUNA (el área existe para que «Enviar» no falle; las comandas no se imprimen)",
        "__IMPRESORA_SQL__": q(imp) if imp else "null",
        "__IMPRESORA_ESPERADA__": imp if imp else "no se pidió",
        "__IMPRESORA_OK__": (
            "exists (select 1 from public.print_area_printers x join public.printers p on p.id = x.printer_id "
            f"where x.area_id = (select id from barra) and x.enabled and x.prints_orders "
            f"and lower(btrim(p.name)) = lower({q(imp)}))") if imp else "true",
        "__IMPRESORA_DIAG__": (
            f"coalesce((select p.name || ' · existe' from public.printers p where p.business_id = (select id from biz) "
            f"and lower(btrim(p.name)) = lower({q(imp)}) limit 1), 'NO EXISTE: la carga aborta')")
            if imp else "'ninguna: las comandas de Barra no se imprimen'",
        "__SKUS__": ",".join(f["sku"] for f in filas),
        "__SKUS_CAJA__": ",".join(f["sku"] for f in filas if f["tipo"] == "caja"),
        "__BARCODES__": ",".join(f["barcode"] for f in filas if f["barcode"]),
        "__CATEGORIAS_LISTA__": "|".join(categorias),
        "__DATA__": data,
        "__CATEGORIAS__": cats_sql,
    }
    for tpl, salida in (("_tpl_diagnostico.sql", "00_diagnostico.sql"),
                        ("_tpl_import.sql", "IMPORT_COMPLETO.sql"),
                        ("_tpl_rollback.sql", "99_rollback.sql"),
                        ("_tpl_borrar_viejo.sql", "02_borrar_menu_viejo.sql")):
        texto = (AQUI / tpl).read_text()
        for k, v in reemplazos.items():
            texto = texto.replace(k, v)
        sobra = sorted(set(re.findall(r"__[A-Z_]+__", texto)) - {"__IN_TRANSIT__"})
        if sobra:
            sys.exit(f"{tpl}: marcadores sin reemplazar {sobra}")
        (AQUI / salida).write_text(texto)

    print(f"productos {len(filas)}: botellas {cuenta('botella')} · cajas {cuenta('caja')} · "
          f"sueltos del menú actual {cuenta('suelto')} · sin inventario {cuenta('sin_inventario')}")
    print(f"con código de barras {reemplazos['__N_BARCODE__']} · categorías {len(categorias)} · "
          f"impresora de Barra: {imp or 'ninguna'}")
    for a in avisos:
        print("  aviso:", a)


if __name__ == "__main__":
    main()
