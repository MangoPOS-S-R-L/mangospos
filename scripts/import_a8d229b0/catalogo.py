# Catálogo de Edgar's (hamburguesas, rikis, sándwiches, hot dogs, francés,
# tacos, burritos y quesadillas). Fuente: menu_edgars.csv enviado el
# 2026-11-04 (categoría, producto y precio). No hay códigos, costos,
# descripciones ni modificadores: se empareja por nombre.
#
# Para cambiar un precio, un nombre o una categoría: edita este archivo y corre
# `python3 build.py`. No edites los .sql.

from comun import P

NEGOCIO = dict(
    clave='a8d229b0',
    id='a8d229b0-5d7d-441a-8869-a41fbd98b394',
    nombre="Edgar's",
    fuente='menu_edgars.csv (2026-11-04)',
    # True = ITBIS 18% + Ley 10% incluidos; False = solo ITBIS 18% incluido.
    # Con True, el import aborta si el negocio no tiene una Ley 10%.
    # Diagnóstico de prod (04-nov): el negocio solo tiene ITBIS 18%, sin Ley.
    # Si cobran Ley: crearla en la app, poner True, build y volver a correr
    # el import (actualiza los impuestos de los mismos productos).
    con_ley=False,
    ejemplo='Cheese Burguer',
    # (producto, opción) para el reporte; None si la carta no trae modificadores.
    ejemplo_mod=None,
)

# (nombre, posición, área, bebida). Área: 'cocina' o 'bar'. Bebida es
# menu_items.is_beverage, aparte del área.
CATEGORIAS = [
    ('Hamburguer',  10, 'cocina', False),
    ('Riki',        11, 'cocina', False),
    ('Sandwich',    12, 'cocina', False),
    ('Hot Dog',     13, 'cocina', False),
    ('Frances',     14, 'cocina', False),
    ('Taco',        15, 'cocina', False),
    ('Burrito',     16, 'cocina', False),
    ('Quesadilla',  17, 'cocina', False),
    ('Adicionales', 18, 'cocina', False),
]

# La carta no trae modificadores. Los adicionales van como productos sueltos,
# igual que en la carta.
GRUPOS = []

# La carta trae 3 bebidas SIN precio. No se cargan: un producto a $0 se
# vendería gratis. Cuando el dueño dé los precios, van en una categoría
# 'Bebidas' con área 'bar' o 'cocina'.
SIN_PRECIO = ['Refrescos', 'Jugos', 'Agua']


def con_prefijo(categoria, filas):
    # La carta repite «Pechuga Queso», «Res Queso»… en varias categorías. En la
    # caja y en la comanda el nombre lleva la categoría delante («Riki Pechuga
    # Queso»). alias=False: el nombre corto de la carta no sirve para emparejar
    # porque cae en varias categorías.
    return [P(f'{categoria} {n}', precio, impreso=n, alias=False) for n, precio in filas]


CARTA = {
    'Hamburguer': [
        P('Hamburguer', 225),
        P('Cheese Burguer', 265),
        P('Bacon Cheeseburguer', 365),
        P('Bacon Burguer', 325, impreso='Bacon burguer'),
        P('Doble Burguer', 350),
        P('Doble Cheeseburguer', 395),
        P('Doble Bacon Cheeseburguer', 495),
        P('Bacon Full 26', 510, duda='¿Qué es el «26» de «Bacon Full 26»? Va tal cual.'),
    ],
    'Riki': con_prefijo('Riki', [
        ('Pechuga Regular', 175),
        ('Pechuga Queso', 215),
        ('Pechuga Queso Tocineta', 265),
        ('Res Regular', 175),
        ('Res Queso', 215),
        ('Res Queso Tocineta', 265),
        ('Mixto Regular', 175),
        ('Mixto Queso', 215),
        ('Mixto Queso Tocineta', 265),
    ]),
    'Sandwich': con_prefijo('Sandwich', [
        ('Pechuga Queso', 220),
        ('Pechuga Queso Tocineta', 320),
        ('Res Queso', 220),
        ('Res Queso Tocineta', 320),
        ('Mixto Queso', 220),
        ('Mixto Queso Tocineta', 320),
        ('Queso', 190),
    ]),
    'Hot Dog': con_prefijo('Hot Dog', [
        ('Regular', 140),
        ('Queso', 180),
        ('Queso Tocineta', 280),
        ('Pechuga Queso', 230),
        ('Pechuga Queso Tocineta', 330),
        ('Res Queso', 230),
        ('Res Queso Tocineta', 330),
    ]),
    'Frances': con_prefijo('Frances', [
        ('Pechuga Queso', 350),
        ('Res Queso', 350),
        ('Mixto Queso', 350),
        ('Doble Queso', 280),
    ]),
    'Taco': [
        P('Taco Duro de Pechuga', 100),
        P('Taco Suave de Pechuga', 120),
        P('Taco Doble de Pechuga', 130),
        P('Taco Duro de Res', 100),
        P('Taco Suave de Res', 120),
        P('Taco Doble de Res', 130),
        P('Taco Suave de Queso', 100),
        P('Taco Duro de Queso', 80),
    ],
    'Burrito': con_prefijo('Burrito', [
        ('Pechuga Queso', 350),
        ('Pechuga Queso Tocineta', 450),
        ('Res Queso', 350),
        ('Res Queso Tocineta', 450),
        ('Mixto Queso', 350),
        ('Mixto Queso Tocineta', 450),
    ]),
    'Quesadilla': con_prefijo('Quesadilla', [
        ('Pechuga Queso', 350),
        ('Pechuga Queso Tocineta', 450),
        ('Res Queso', 350),
        ('Res Queso Tocineta', 450),
        ('Mixta Queso', 350),
        ('Mixta Queso Tocineta', 450),
        ('Queso', 310),
    ]),
    'Adicionales': [
        P('Queso Adicional', 40),
        P('Tocineta Adicional', 100),
        P('Salchicha Adicional', 100),
        P('Pan Adicional', 70),
        P('Pechuga Adicional', 120),
        P('Res Adicional', 120),
        P('Mixto Adicional', 120),
        P('Vaso con Hielo', 25),
    ],
}
