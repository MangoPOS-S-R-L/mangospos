# Catálogo de bebidas de RIQA (business 24babbc7-5d00-4c99-85d5-203825f8e33c).
# Fuente: ~/Downloads/riqa_bebidas.csv del sistema anterior (22-oct-2026),
# copiado tal cual en _fuente.csv: 42 renglones con código, costo y precio,
# todos en la categoría BEBIDAS. Este archivo le pone las correcciones.
#
# Para cambiar un precio o un nombre: edita este archivo y corre
# `python3 build_import_24babbc7.py`. No edites los .sql.
#
# Precios: 34 de los 41 son base × 1.28 exacto (APEROL 350 × 1.28 = 448.00),
# o sea, el precio FINAL con ITBIS 18% + Ley 10%. Se cargan 'inclusive' con
# los dos impuestos: el cliente paga lo mismo que en el sistema viejo.

import csv
import os

HERE = os.path.dirname(os.path.abspath(__file__))

# (nombre, posición, área). Todo va al bar.
CATEGORIAS = [
    ('BEBIDAS', 30, 'bar'),
]

# Renglones que no se cargan.
OMITIR = {
    'ART00338': 'TEQUILA SUNRISE MIMOSA repetido, con 448 en la columna del costo y sin '
                'precio; se carga ART00340, que tiene el mismo nombre y precio 448',
}

# Errores de tipeo del sistema viejo. Un producto que ya exista con el nombre
# del CSV se renombra al corregido.
NOMBRES = {
    'ART00213': 'CAIPIRINHA',
    'ART00225': 'LONG ISLAND',
    'ART00223': 'MANHATTAN',
    'ART00202': 'MARGARITA FROZEN CHINOLA',
    'ART00055': 'MARGARITA FROZEN FRESA',
    'ART00052': 'MARGARITA FROZEN LIMON',
    'ART00224': 'OLD FASHIONED',
    'ART00261': 'PIÑA COLADA CON ALCOHOL',
    'ART00146': 'PIÑA COLADA SIN ALCOHOL',
    'ART00210': 'SPICY WATERMELON',
}

# El sistema viejo guardaba la base y redondeaba base × 1.28 al centavo:
# 390.63 × 1.28 = 500.01 y 296.87 × 1.28 = 379.99. El precio buscado es el
# redondo.
PRECIOS = {
    'ART00143': 500.00,  # EL INDIO RIQA 500.01
    'ART00115': 500.00,  # ORGASMO RIQA 500.01
    'ART00214': 380.00,  # TEQUI MULE 379.99
    'ART00212': 380.00,  # TEQUILA SUNRISE 379.99
}

# Códigos de productos que YA estaban en el catálogo antes de la carga (sale
# en la sección 6 del diagnóstico). El rollback no los borra.
EXISTENTES = set()


def productos():
    filas = list(csv.DictReader(open(os.path.join(HERE, '_fuente.csv'), encoding='utf-8')))
    assert len(filas) == 42, len(filas)
    for k in list(OMITIR) + list(NOMBRES) + list(PRECIOS) + list(EXISTENTES):
        assert any(f['codigo'] == k for f in filas), f'{k} no está en el CSV'

    ps = []
    for f in filas:
        code = f['codigo'].strip()
        if code in OMITIR:
            continue
        assert f['categoria'] == 'BEBIDAS', f
        # Los costos vienen todos en 0: no se cargan.
        assert float(f['costo']) == 0, f
        nombre_csv = ' '.join(f['nombre'].split())
        precio_csv = float(f['precio'])
        ps.append({
            'code': code,
            'name': NOMBRES.get(code, nombre_csv),
            'nombre_csv': nombre_csv,
            'categoria': 'BEBIDAS',
            'area': 'bar',
            'precio_csv': precio_csv,
            'price': PRECIOS.get(code, precio_csv),
            'posicion': len(ps) + 1,
            'existente': code in EXISTENTES,
        })
    assert len(ps) == 41, len(ps)
    return ps
