#!/usr/bin/env python3
"""Genera la carga del catálogo del negocio 5e5b2fb6 (tienda de bebidas).

Uso:
    python3 scripts/import_5e5b2fb6/build_import_5e5b2fb6.py [ruta/al/reporte.pdf]

Lee el reporte "INVENTARIO DE PRODUCTOS" del sistema anterior con
`pdftotext -layout` (por defecto `_fuente.pdf`, copia de
"Reporte de Productos boss.pdf" del 28/10/2026), clasifica en categorías y
escribe, desde las plantillas _tpl_*.sql:

    00_diagnostico.sql      solo lee; se corre primero
    IMPORT_COMPLETO.sql     la carga, una sola transacción
    99_rollback.sql         la deshace
    catalogo_revision.csv   una fila por producto, para revisar

Editar ESTE archivo (reglas, nombres, códigos repetidos) y regenerar; los .sql
generados no se tocan a mano. Mismo PDF = mismo SQL.
"""

import collections
import csv
import re
import subprocess
import sys
import unicodedata
from pathlib import Path

HERE = Path(__file__).resolve().parent
PDF = Path(sys.argv[1]).expanduser() if len(sys.argv) > 1 else HERE / '_fuente.pdf'

BUSINESS = '5e5b2fb6-04cf-482c-adbf-4fa6418977c6'
FECHA_FUENTE = '28/10/2026'

# Lo que dice el pie del reporte. Si el PDF cambia, esto avisa.
TOTAL_ESPERADO = 371
COSTO_ESPERADO = 1716116.00

# Renglón principal: C. BARRAS, NOMBRE, EXIS, $P.COMPRA, $P.VENTA, PROV, KIT,
# LOTE/CAD, GRANEL. El nombre largo y el código largo siguen en los renglones
# de abajo, junto a "Clave:", "Unidad:", "Mín:" y "Máx:".
ROW = re.compile(
    r'^(\S*)\s+(.*?)\s+(-?\d+(?:\.\d+)?)\s+\$(-?[\d,]+\.\d{2})\s+\$(-?[\d,]+\.\d{2})'
    r'\s+OTRO PROVEEDOR\s+NO ES KIT\s+SIN LOTES\s+NO ES GRANEL\s*$')
ENCABEZADO = re.compile(
    r'^\s*(XXXXXX|SUCURSAL:|CALLE:|MUNICIPIO:|INVENTARIO DE PRODUCTOS|C\. BARRAS'
    r'|Costo del Inventario:|\$[\d,]+\.\d{2}\s*$)')

# Orden en la caja. Picadera es la categoría que el dueño ya tenía (PALICHIP,
# posición 1): la carga la reusa para los snacks en vez de crear otra.
CATEGORIAS = [
    'Cervezas', 'Ron', 'Whisky', 'Vodka', 'Tequila',
    'Ginebra, coñac y licores', 'Vinos y espumantes', 'Premezclados',
    'Refrescos y energizantes', 'Jugos y mezcladores', 'Aguas',
    'Picadera', 'Hielo y desechables', 'Otros',
]
NO_BEBIDAS = {'Picadera', 'Hielo y desechables', 'Otros'}

# Reglas por palabra clave sobre el nombre (ya corregido). Gana la PRIMERA que
# calza, así que el orden importa: SMIRNOFF antes que el vodka, AGUA DE COCO
# antes que las aguas, CUBETAZO antes que todo.
REGLAS = [
    ('Cervezas', r'CUBETAZO|PRESIDENTE|\bONE\b|CORONA|HEINEKEN|MILLER|MICHELOB|MODELO|'
                 r'CORONITA|STELLA|COORS|BLUE MOON|PAULANER|BRAHMA|BOHEMIA|^5\.0 |GALLO|'
                 r'PADERBORNER|LUXUS|^VALE$|CERVEZA'),
    ('Premezclados', r'FOUR LOKO|FOUR MARACUYA|BUZZBALLZ|SMIRNOFF|MAMITAS|^MOJITO$'),
    ('Ron', r'BARCELO|BRUGAL|MACORIX|^RON '),
    ('Whisky', r'WHISKY|JOHNNIE|DEWARS|BUCHANAN|CHIVAS|GLENLIVET|GOLD LABEL|JACK DANIEL|'
               r'BALLANTINES|BLACK & WHITE|OLD PARR|LAWSON|SOMETHING SPECIAL|'
               r'MACK ALBERT|KINGS? LABEL|^KINGS PRIDE$|SOMETHING ESPECIAL'),
    ('Vodka', r'VODKA|ERISTOFF|GREY GOOSE'),
    ('Tequila', r'TEQUILA|DON JULIO'),
    ('Ginebra, coñac y licores', r'GINEBRA|COGNAC|HENNESSY|REMY MARTIN|APEROL|BAILEYS|'
                                 r'FRANGELICO|GRAND MARNIER|MALIBU|FIREBALL|MAMAJUANA|'
                                 r'BACANAL|KALEMBU|PONCHE|KANEL|CINNAMON'),
    ('Vinos y espumantes', r'\bVINO\b|CHAMPAGNE|MOET|CARLOS ROSSI|JP CHENET|CASILLERO|'
                           r'^VEGA |19 CRIMES|SIDRA'),
    ('Jugos y mezcladores', r'AGUA DE COCO|JUGO|MOTTS|CLAMATO|CRANBERRY|ALOE VERA|SANTAL|'
                            r'MASTER OF MIXES|PURE SQUEEZE|PETIT'),
    ('Aguas', r'AGUA|PELLEGRINO|SPARKLING'),
    ('Refrescos y energizantes', r'COCA COLA|PEPSI|7UP|SPRITE|RED ROCK|COUNTRY|CANADA DRY|'
                                 r'RED BULL|MONSTER|VIVE 100|GATORADE|^911$'),
    ('Picadera', r'HALLS|TRIDENT|\bMANI\b|CAJUIL|PRINGLES|CHIPS|BOLITA DE QUESO|'
                        r'CHOBIX|PRINCIPES|ALMENDRAS'),
    ('Hielo y desechables', r'HIELO|VASO|SERVILLETAS'),
    ('Otros', r'ENCENDEDORA|TROYANO'),
]

# Por sku, donde el nombre no dice lo que es.
CATEGORIA_POR_SKU = {
    '7460855233498-OFERTA': 'Ron',          # BRUGAL DOBLE RESERVA + MOTTS
    '031200342430': 'Jugos y mezcladores',  # se llama "607766167246"; 031200 = Ocean Spray
    '041580810009': 'Jugos y mezcladores',  # CHERRY: ¿cerezas para cócteles?
}

# Nombres corregidos (nombre del reporte → nombre en la caja). Solo errores de
# tipeo evidentes; las marcas y presentaciones dudosas se quedan como vienen.
# SOMETHING ESPECIAL y VINO CARLOS ROSI RED tampoco se corrigen: quedarían
# con el mismo nombre que otro producto de otro precio.
NOMBRES = {
    '19 CRIMES RESBLEND': '19 CRIMES RED BLEND',
    'BARCELO GRANAÑEJO 350 ML': 'BARCELO GRAN AÑEJO 350 ML',
    'BARCELO N0W': 'BARCELO NOW',
    'BLACK & WHITE 37.5 ML': 'BLACK & WHITE 375 ML',
    'BLACK & WHITHE 750 ML': 'BLACK & WHITE 750 ML',
    'BUCHANAN S DE LUXE 1L': "BUCHANAN'S DELUXE 1L",
    'BUCHANAN S DELUXE LATA': "BUCHANAN'S DELUXE LATA",
    'BUCHANAN S PINEAPPLE': "BUCHANAN'S PINEAPPLE",
    'BUCHANAN TWO SOUL': "BUCHANAN'S TWO SOULS",
    'BUCHANANS DELUXE 750 ML': "BUCHANAN'S DELUXE 750 ML",
    'BUCHANANS MASTER': "BUCHANAN'S MASTER",
    'BUZZ BALL LOTTA COLADA': 'BUZZBALLZ LOTTA COLADA',
    'BUZZ BALLZ': 'BUZZBALLZ',
    'BUZZ BALLZ CHOC TEASE': 'BUZZBALLZ CHOC TEASE',
    'BUZZABALLZ ESPRESO MARTINI': 'BUZZBALLZ ESPRESSO MARTINI',
    'CASILLERO D DIABLO': 'CASILLERO DEL DIABLO',
    'CERVEZA PAULANER MUNCHEZ DUNKEL': 'CERVEZA PAULANER MUNCHNER DUNKEL',
    'CHIVA REGAL': 'CHIVAS REGAL',
    'CHIVA REGAL 18 AÑO + 2 VASO': 'CHIVAS REGAL 18 AÑOS + 2 VASOS',
    'CHIVA REGAL 21 AÑO': 'CHIVAS REGAL 21 AÑOS',
    'CHIVA REGAL 375 ML': 'CHIVAS REGAL 375 ML',
    'CHIVA REGAL 750 ML': 'CHIVAS REGAL 750 ML',
    'COGNAC D USSE': "COGNAC D'USSE",
    'COUBTRY MERENGUE': 'COUNTRY MERENGUE',
    'DEWARS POTUGUESE SMOOT': 'DEWARS PORTUGUESE SMOOTH',
    'F0UR LOKO GREEN': 'FOUR LOKO GREEN',
    'GRAND MANIER': 'GRAND MARNIER',
    'GRANBERRY MEDIANO': 'CRANBERRY MEDIANO',
    'HALLS NEFRA': 'HALLS NEGRA',
    'JACK DANIEL HONEY': "JACK DANIEL'S HONEY",
    'JACK DANIEL OLD NO7 BRAND': "JACK DANIEL'S OLD NO.7",
    'JACKDANIEL FIRE': "JACK DANIEL'S FIRE",
    'JOHNNIE BLACK LABEL 37.5 ML': 'JOHNNIE BLACK LABEL 375 ML',
    'JOHNNIE ROJO 37.5ML': 'JOHNNIE ROJO 375 ML',
    'JOHNNIE WALKER RED700 ML': 'JOHNNIE WALKER RED 700 ML',
    'JOHNNIE WALKER VASO TUMBLE': 'JOHNNIE WALKER + VASO TUMBLER',
    'JONNIE WALKER BLUE': 'JOHNNIE WALKER BLUE',
    'JUGOS GRANBERRY': 'JUGOS CRANBERRY',
    'MICHELOD ULTRA LATA': 'MICHELOB ULTRA LATA',
    'MILCHELOD ULTRAS': 'MICHELOB ULTRA',
    'MOET CHADON ICE IMPERIAL': 'MOET CHANDON ICE IMPERIAL',
    'PRESIDENTE LIGTH PAQUETE': 'PRESIDENTE LIGHT PAQUETE',
    'PURE SGUEEZE': 'PURE SQUEEZE',
    'SIDRA MANZANA SIN ALCOHO': 'SIDRA MANZANA SIN ALCOHOL',
    'SMIRNOFF ICE GREE APPLE': 'SMIRNOFF ICE GREEN APPLE',
    'SOMETHINH SPECIAL 350 ML': 'SOMETHING SPECIAL 350 ML',
    'TEQUILA CASAMIGOS AÑEJADO': 'TEQUILA CASAMIGOS AÑEJO',
    'TEQUILA DON JULIO AÑOS 1942': 'TEQUILA DON JULIO 1942',
    'TEQUILA PATRON SILVEN': 'TEQUILA PATRON SILVER',
    'TEQUILA PATRON XO CFE': 'TEQUILA PATRON XO CAFE',
    'TRIDENTX SANDIA': 'TRIDENT X SANDIA',
    'TRIDENTX SPLASH FRUTULLA': 'TRIDENT X SPLASH FRUTILLA',
    'TRIDENX YERBABUENA': 'TRIDENT X YERBABUENA',
    'VINO CASILLERO D DIABLO': 'VINO CASILLERO DEL DIABLO',
    'VINO CULITO MERLOS': 'VINO CULITOS MERLOT',
    'VIVE 100 BLUEBERY': 'VIVE 100 BLUEBERRY',
    'VODKA ABSOLUDT': 'VODKA ABSOLUT',
    'VODKA ABSOLUDT MINI': 'VODKA ABSOLUT MINI',
    'VODKA STOLICGNAYA 750 ML': 'VODKA STOLICHNAYA 750 ML',
    'VODKA STOLICHNAYA 37.5 ML': 'VODKA STOLICHNAYA 375 ML',
    'VODKA STOLINAYA MINI': 'VODKA STOLICHNAYA MINI',
}

# El sistema anterior le puso el MISMO código a dos productos. El código de
# barras se queda con el que la pistola lee de verdad (la botella suelta, o el
# que tiene existencia); el otro entra con un sku propio y sin código de barras.
# Clave: (código, nombre del reporte) → sku.
COMPARTIDOS = {
    ('74601325', 'CUBETAZO ONE'): '74601325-CUBETAZO',
    ('74621774', 'CUBETAZO PRESIDENTE LIGHT Y NORMAL'): '74621774-CUBETAZO',
    ('7460855233498', 'OFERTA +MOTTS 32 ONZA'): '7460855233498-OFERTA',
    ('744607002295', 'SHOT DE TEQUILA EL JIMADOR'): '744607002295-SHOT',
    ('7461323129565', 'RON BARCELO BLANCO AÑEJO'): '7461323129565-B',
    ('7461323129541', 'RON BARCELO'): '7461323129541-B',
    ('658325189155', 'BACANAL 700ML'): '658325189155-B',
    ('7468572211201', 'VASO FON CON HIELO'): '7468572211201-B',
    ('085000006986', 'VINO CARLOS ROSSI RED'): '085000006986-B',
}

# Seis Barceló con el QR de la botella como "código": la pistola, con el
# teclado en español, lo leyó como HTTPÑ--WWW.RONBARCELO.COM. No es un código
# de barras: entran sin él y con un sku propio.
QR_BARCELO = 'HTTPÑ--WWW.RONBARCELO.COM'
SKU_QR = {
    'BARCELO AÑEJO 700ML': 'BARCELO-QR-1',
    'BARCELO AÑEJO 350 ML': 'BARCELO-QR-2',
    'BARCELO GRAN AÑEJO 1000 ML': 'BARCELO-QR-3',
    'BARCELO GRAN AÑEJO 700ML': 'BARCELO-QR-4',
    'BARCELO GRANAÑEJO 350 ML': 'BARCELO-QR-5',
    'RON BARCELO GRAN AÑEJO 1750 ML': 'BARCELO-QR-6',
}

# Productos o insumos que YA existían antes de la carga (sección 3 del
# diagnóstico), por sku. La carga los actualiza; el rollback no los borra.
# Diagnóstico de prod (28-oct): solo PALICHIP (barcode 7462810126043, con ventas,
# en PICADERA) = PALI CHIPS del reporte.
EXISTENTES = {'7462810126043'}

# Para revisar con el dueño. No frenan la carga: salen en la columna `nota`.
NOTAS = {
    '74601325-CUBETAZO': 'combo de cervezas con existencia propia, como en el sistema anterior; '
                         'vender uno NO descuenta las ONE PEQUEÑA',
    '74621774-CUBETAZO': 'combo de cervezas con existencia propia, como en el sistema anterior; '
                         'vender uno NO descuenta las PRESIDENTE',
    '7460855233498-OFERTA': 'combo con existencia propia; no descuenta la BRUGAL DOBLE RESERVA '
                            'ni el MOTTS',
    '744607002295-SHOT': 'shot con existencia propia; no descuenta la botella de JIMADOR',
    '7461323129565-B': 'costo 3,900 = 6 × 650 de la BARCELO BLANCO AÑEJADO 1000 ML: ¿caja de 6?',
    '7461323129541-B': 'mismo código que RON BARCELO GRAN AÑEJO; ¿qué botella es?',
    '658325189155-B': '¿repetido de MAMAJUANA BACANAL PREMIUM (mismo código, sin existencia)?',
    '7468572211201-B': 'mismo código que VASO FOAM 12 ONZA',
    '085000006986-B': 'mismo código que VINO CARLOS RED, otro precio',
    '031200342430': 'el reporte lo llama "607766167246": ¿qué producto es? (031200 = Ocean Spray)',
    '760573080730': 'costo 0 en el reporte: entra sin costo',
    '6L280007': 'código interno: solo sku',
    '2SSB1902': 'código interno: solo sku',
    'WCR08': 'código interno: solo sku',
    'ENIQUILLO': 'código interno: solo sku',
    '7463172803856': 'categoría por adivinanza: ¿qué es el «911»?',
    '041580810009': 'categoría por adivinanza: ¿cerezas para cócteles?',
    '8711574550243': 'categoría por precio (¿cerveza?)',
    '5411616004668': 'categoría por precio (¿cerveza?)',
    '024474007181': 'categoría por adivinanza',
    '7460736910296': 'categoría por adivinanza (¿whisky o ron?)',
}


def num(s):
    return float(s.replace(',', ''))


def gtin_valido(code):
    digits = [int(c) for c in code]
    body, check = digits[:-1], digits[-1]
    total = sum(d * (3 if i % 2 == 0 else 1) for i, d in enumerate(reversed(body)))
    return (10 - total % 10) % 10 == check


def barcode_de(code):
    """El código que emite la pistola, o None si es un código interno.

    8/12/13/14 dígitos entran tal cual, aunque el dígito de control no valide:
    es lo que el sistema anterior tenía guardado. Con 11 dígitos, si con un 0
    delante valida como UPC-A, el sistema anterior se comió el 0.
    """
    if not code.isdigit():
        return None
    if len(code) in (8, 12, 13, 14):
        return code
    if len(code) == 11 and gtin_valido('0' + code):
        return '0' + code
    return None


def precio(p):
    """Al peso entero: el sistema anterior dejaba centavos sueltos (500.50,
    75.02, 25.05) en productos hermanos que valen el entero. .50 baja."""
    entero = int(p)
    return float(entero + 1 if p - entero > 0.5 else entero)


def leer_reporte():
    txt = subprocess.run(['pdftotext', '-layout', str(PDF), '-'],
                         check=True, capture_output=True, text=True).stdout
    filas, cur = [], None
    for line in txt.splitlines():
        if not line.strip():
            continue
        m = ROW.match(line)
        if m:
            code, name, qty, cost, price = m.groups()
            cur = dict(code=code, name=name.strip(), qty=float(qty), cost=num(cost),
                       price=num(price), minimo=None)
            filas.append(cur)
            continue
        if cur is None or ENCABEZADO.match(line):
            continue
        mm = re.search(r'Mín:\s*(\d+)', line)
        if mm:
            cur['minimo'] = int(mm.group(1))
        resto = re.sub(r'Clave:\s*\S+|Unidad:\s*\S+|Mín:\s*\d+|Máx:\s*\d+', ' ', line)
        if not resto.strip():
            continue
        if not line.startswith(' '):          # sigue el código en la 1.ª columna
            tok, _, resto = resto.partition(' ')
            cur['code'] += tok
        if resto.strip():
            cur['name'] += ' ' + resto.strip()

    for f in filas:
        f['name'] = unicodedata.normalize('NFC', re.sub(r'\s+', ' ', f['name']).strip())
    if len(filas) != TOTAL_ESPERADO:
        sys.exit(f'Leí {len(filas)} productos y el reporte tiene {TOTAL_ESPERADO}.')
    costo = round(sum(f['qty'] * f['cost'] for f in filas), 2)
    if costo != COSTO_ESPERADO:
        sys.exit(f'Costo del inventario leído {costo:,.2f}; el pie dice {COSTO_ESPERADO:,.2f}.')
    sin_min = [f['name'] for f in filas if f['minimo'] is None]
    if sin_min:
        sys.exit(f'Sin "Mín:": {sin_min}')
    return filas


def armar(filas):
    reglas = [(cat, re.compile(p)) for cat, p in REGLAS]
    usados_compartidos, usados_qr = set(), set()
    for f in filas:
        f['nombre_reporte'] = f['name']
        f['name'] = NOMBRES.get(f['name'], f['name'])
        clave = (f['code'], f['nombre_reporte'])
        if f['code'] == QR_BARCELO:
            f['sku'], f['barcode'] = SKU_QR[f['nombre_reporte']], None
            usados_qr.add(f['nombre_reporte'])
        elif clave in COMPARTIDOS:
            f['sku'], f['barcode'] = COMPARTIDOS[clave], None
            usados_compartidos.add(clave)
        else:
            f['sku'], f['barcode'] = f['code'], barcode_de(f['code'])
        f['cat'] = CATEGORIA_POR_SKU.get(f['sku']) or next(
            (c for c, p in reglas if p.search(f['name'])), None)
        f['price0'] = f['price']
        f['price'] = precio(f['price'])
        f['is_bev'] = f['cat'] not in NO_BEBIDAS
        f['nota'] = NOTAS.get(f['sku'], '')

    errores = []
    errores += [f"sin categoría: {f['code']} {f['name']}" for f in filas if f['cat'] is None]
    errores += [f'COMPARTIDOS sin usar: {k}' for k in set(COMPARTIDOS) - usados_compartidos]
    errores += [f'SKU_QR sin usar: {k}' for k in set(SKU_QR) - usados_qr]
    errores += [f'NOMBRES sin usar: {k}' for k in
                set(NOMBRES) - {f['nombre_reporte'] for f in filas}]
    errores += [f'NOTAS sin usar: {k}' for k in set(NOTAS) - {f['sku'] for f in filas}]
    errores += [f'EXISTENTES sin usar: {k}' for k in EXISTENTES - {f['sku'] for f in filas}]
    for campo in ('sku', 'barcode'):
        cuenta = collections.Counter(f[campo] for f in filas if f[campo])
        errores += [f'{campo} repetido: {v}' for v, n in cuenta.items() if n > 1]
    if errores:
        sys.exit('\n'.join(errores))

    for cat in CATEGORIAS:
        grupo = sorted((f for f in filas if f['cat'] == cat), key=lambda f: (f['name'], f['sku']))
        for i, f in enumerate(grupo, 1):
            f['pos'] = i
    return filas


def q(s):
    return "'" + s.replace("'", "''") + "'"


def n(x, dec):
    return f'{x:.{dec}f}'


def main():
    filas = armar(leer_reporte())
    orden = {c: i for i, c in enumerate(CATEGORIAS)}
    filas.sort(key=lambda f: (orden[f['cat']], f['pos']))

    valores = ',\n'.join(
        '  ({}, {}, {}, {}, {}, {}, {}, {}, {}, {}, {})'.format(
            q(f['sku']), q(f['code']), q(f['name']), q(f['cat']), n(f['price'], 2),
            n(f['cost'], 2) if f['cost'] > 0 else 'null',
            n(f['qty'], 2), f['minimo'],
            q(f['barcode']) if f['barcode'] else 'null',
            'true' if f['is_bev'] else 'false', f['pos'])
        for f in filas)
    data = ('insert into _p5e5 (sku, codigo, name, categoria, price, cost, qty, '
            'min_stock, barcode, is_bev, posicion) values\n' + valores + ';')

    con_stock = [f for f in filas if f['qty'] > 0]
    valor = round(sum(f['qty'] * f['cost'] for f in con_stock), 2)
    unidades = sum(f['qty'] for f in con_stock)
    barcodes = [f['barcode'] for f in filas if f['barcode']]

    subs = {
        '__BUSINESS__': BUSINESS,
        '__FECHA_FUENTE__': FECHA_FUENTE,
        '__DATA__': data,
        '__CATEGORIAS__': ',\n'.join(
            f'  ({q(c)}, {(i + 1) * 10})' for i, c in enumerate(CATEGORIAS)),
        '__CAT_NAMES_LOWER__': ', '.join(q(c.lower()) for c in CATEGORIAS),
        '__SKUS__': ','.join(f['sku'] for f in filas),
        '__CODES__': ','.join(sorted({f['code'] for f in filas})),
        '__EXISTENTES__': ','.join(sorted(EXISTENTES)),
        '__BARCODES__': ','.join(barcodes),
        '__N_TOTAL__': str(len(filas)),
        '__N_STOCK__': str(len(con_stock)),
        '__UNIDADES__': f'{unidades:g}',
        '__VALOR__': f'{valor:,.2f}',
        '__VALOR_NUM__': f'{valor:.2f}',
        '__N_BARCODE__': str(len(barcodes)),
        '__N_CATEGORIAS__': str(len(CATEGORIAS)),
        '__N_MINIMO__': str(sum(1 for f in filas if f['minimo'] > 0)),
    }

    for tpl, out in (('_tpl_diagnostico.sql', '00_diagnostico.sql'),
                     ('_tpl_import.sql', 'IMPORT_COMPLETO.sql'),
                     ('_tpl_rollback.sql', '99_rollback.sql')):
        sql = (HERE / tpl).read_text(encoding='utf-8')
        for k, v in subs.items():
            sql = sql.replace(k, v)
        sobrantes = re.findall(r'__[A-Z_]+__', sql.replace('__IN_TRANSIT__', ''))
        if sobrantes:
            sys.exit(f'{tpl}: placeholders sin reemplazar: {sorted(set(sobrantes))}')
        (HERE / out).write_text(sql, encoding='utf-8')

    with open(HERE / 'catalogo_revision.csv', 'w', newline='', encoding='utf-8') as fh:
        w = csv.writer(fh)
        w.writerow(['categoria', 'sku', 'codigo_reporte', 'codigo_barras', 'nombre',
                    'nombre_reporte', 'precio', 'precio_reporte', 'costo', 'existencia',
                    'minimo', 'nota'])
        for f in filas:
            w.writerow([f['cat'], f['sku'], f['code'], f['barcode'] or '', f['name'],
                        f['nombre_reporte'] if f['nombre_reporte'] != f['name'] else '',
                        n(f['price'], 2),
                        n(f['price0'], 2) if f['price0'] != f['price'] else '',
                        n(f['cost'], 2), f'{f["qty"]:g}', f['minimo'], f['nota']])

    cuenta = collections.Counter(f['cat'] for f in filas)
    for c in CATEGORIAS:
        print(f'{cuenta[c]:4d}  {c}')
    print(f"total {subs['__N_TOTAL__']} · con código de barras {subs['__N_BARCODE__']} · "
          f"con existencia {subs['__N_STOCK__']} ({subs['__UNIDADES__']} u, "
          f"RD${subs['__VALOR__']}) · con mínimo {subs['__N_MINIMO__']}")
    print(f"nombres corregidos {sum(f['nombre_reporte'] != f['name'] for f in filas)} · "
          f"precios redondeados {sum(f['price0'] != f['price'] for f in filas)}")


if __name__ == '__main__':
    main()
