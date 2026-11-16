# Catálogo del negocio f20cd0d2 (pizzería: pizzas personales, grandes y
# familiares, pedazos, refrescos, helados, más tartas, ingredientes y
# desechables). Fuente: «Consultar Artículos de Venta» exportado del sistema
# anterior el 10/11/2026 (fuente/articulos_de_venta.txt): código, descripción,
# 7 precios (todos iguales en Local, Domicilio, Mesa, Barra, Terraza y Online),
# grupo y familia. No trae costos, descripciones ni modificadores.
#
# El nombre en la caja va en mayúsculas y minúsculas, con la ortografía
# corregida. El nombre del sistema anterior (`impreso`) sirve para emparejar
# con un producto que ya exista en el negocio.
#
# Para cambiar un precio, un nombre o una categoría: edita este archivo y corre
# `python3 build.py`. No edites los .sql.

from comun import P

NEGOCIO = dict(
    clave='f20cd0d2',
    id='f20cd0d2-d8ba-49fc-aa8c-d7ca6cbe5971',
    nombre='Pizza Fornaretto',
    fuente='Consultar Artículos de Venta (sistema anterior, 10/11/2026)',
    # True = ITBIS 18% + Ley 10% incluidos; False = solo ITBIS 18% incluido.
    # Diagnóstico de prod (10-nov): solo ITBIS 18%, sin Ley, y
    # service_fee_enabled = false.
    con_ley=False,
    ejemplo='Grande Pepperoni',
    ejemplo_mod=None,
)

# (nombre, posición, área, bebida). Área: 'cocina' o 'bar'. Bebida es
# menu_items.is_beverage, aparte del área.
# Diagnóstico de prod (10-nov): el negocio ya tiene las categorías «Familiar»
# (posición 1) y «Bebidas» (posición 2), hechas a mano. Se sigue ese esquema
# (por tamaño) y se reusan: la carga respeta su nombre y su posición. Las
# nuevas van detrás.
# Una sola área de comanda, «Cocina» (code cocina), con printerless_kitchen =
# true (KDS, sin impresora): todo va a la cocina.
CATEGORIAS = [
    ('Familiar',  1, 'cocina', False),
    ('Bebidas',   2, 'cocina', True),
    ('Personal',  3, 'cocina', False),
    ('Grande',    4, 'cocina', False),
    ('Pedazos',   5, 'cocina', False),
    ('Helados',   6, 'cocina', False),
    ('Delivery',  7, 'cocina', False),
]

GRUPOS = []

# Artículos del archivo que NO se cargan.
SIN_PRECIO = [
    'SUBSIDIO FECHA VIGENTE (código FACTURA, RD$56,644.72, grupo Bebidas): no es un producto',
    'Tartas e Ingredientes y Desechables (25 artículos del archivo): son insumos. 24 van en '
    'IMPORT_INSUMOS_F20CD0D2.sql; la SALCHICHA ITALIANA más barata (SALCITAL, 1,100) no se carga',
]

PEPP = 'Pepperoni: el archivo dice «Pepperony» y «Pepperonny»; va como «Pepperoni».'

CARTA = {
    'Personal': [
        P('Personal Queso', 230, impreso='PERSONAL QUESO'),
        P('Personal Jamón', 230, impreso='Personal Jamón'),
        P('Personal Pepperoni', 230, impreso='Personal Pepperony', duda=PEPP),
        P('Personal Maíz', 230, impreso='Personal Maíz'),
        P('Personal Salchicha Italiana', 230, impreso='Personal Salchicha Italiana'),
        P('Personal Vegetales', 230, impreso='Personal Vegetales'),
        P('Personal Pollo', 350, impreso='PERSONAL POLLO'),
        P('Personal Pierna', 350, impreso='PERSONAL PIERNA'),
        P('Personal Fornaretto', 350, impreso='Personal Fornaretto'),
    ],
    'Grande': [
        P('Grande Queso', 550, impreso='GRANDE QUESO'),
        P('Grande Jamón', 550, impreso='GRANDE JAMON'),
        P('Grande Pepperoni', 550, impreso='GRANDE PEPPERONNY', duda=PEPP),
        P('Grande Maíz', 550, impreso='GRANDE MAIZ'),
        P('Grande Salchicha Italiana', 550, impreso='GRANDE SALCHICHA',
          duda='El archivo dice «GRANDE SALCHICHA»; personal y familiar dicen '
               '«Salchicha Italiana». Va como «Grande Salchicha Italiana».'),
        P('Grande Vegetales', 550, impreso='GRANDE VEGETALES'),
        P('Grande Pollo', 650, impreso='GRANDE POLLO'),
        P('Grande Pierna', 650, impreso='GRANDE PIERNA'),
        P('Grande Fornaretto', 750, impreso='GRANDE FORNARETTO'),
    ],
    'Familiar': [
        P('Familiar Queso', 650, impreso='FAMILIAR QUESO'),
        P('Familiar Jamón', 650, impreso='Familiar Jamón'),
        # Ya existe en prod, hecho a mano: «Familiar Pepperonni» a $600, con el
        # grupo «Ingredietes» (la carga no toca grupos que no son suyos). Se
        # renombra y queda al precio del archivo.
        P('Familiar Pepperoni', 650, impreso='Familiar Pepperony', alias='Familiar Pepperonni',
          existente=True,
          duda='En MangoPOS estaba a $600; el archivo dice $650 (como todas las familiares '
               'de 650). Va a $650. ' + PEPP),
        P('Familiar Maíz', 650, impreso='Familiar Maíz'),
        P('Familiar Salchicha Italiana', 650, impreso='Familiar Salchicha Italiana'),
        P('Familiar Vegetales', 650, impreso='Familiar Vegetales'),
        P('Familiar Pollo', 750, impreso='FAMILAR POLLO',
          duda='El archivo dice «FAMILAR POLLO»; va como «Familiar Pollo».'),
        P('Familiar Pierna', 750, impreso='FAMILIAR PIERNA'),
        P('Familiar Fornaretto', 850, impreso='Familiar Fornaretto'),
    ],
    'Pedazos': [
        P('Pedazo Queso', 80, impreso='Pedazo Queso'),
        P('Pedazo Jamón', 80, impreso='Pedazo Jamon'),
        P('Pedazo Pepperoni', 80, impreso='Pedazo Pepperonny', duda=PEPP),
        P('Pedazo Maíz', 80, impreso='Pedazo Maíz'),
        P('Pedazo Salchicha', 80, impreso='Pedazo Salchica',
          duda='El archivo dice «Pedazo Salchica»; va como «Pedazo Salchicha».'),
        P('Pedazo Vegetales', 80, impreso='Pedazo Vegetales'),
    ],
    'Bebidas': [
        P('Coca-Cola 10 oz', 30, impreso='COCA-COLA 10 Oz'),
        P('Coca-Cola 400', 35, impreso='COCA-COLA 400'),
        P('Sprite 400', 30, impreso='SPRITE 400'),
        P('Merengue 400', 30, impreso='MERENGUE 400'),
        P('Naranja 400', 30, impreso='NARANJA 400'),
        P('Rojo 400', 30, impreso='ROJO 400'),
        P('Uva 400', 30, impreso='UVA 400'),
        # Ya existe en prod, hecho a mano y con una venta: «Coca Cola 1.25».
        P('Coca-Cola 1.25 L', 80, impreso='Coca Cola 1.25 LT', alias='Coca Cola 1.25',
          existente=True),
        P('Sprite 1.25 L', 80, impreso='SPRITE 1.25 LT'),
        P('Coca-Cola 2 L', 100, impreso='Coca Cola 2L'),
        P('Agua Dasani 20 oz', 30, impreso='AGUA DASANI 20 OZ'),
    ],
    'Helados': [
        # PALSAB* = paletas de sabor. «Uva» solo chocaría con el refresco
        # «Uva 400» en la búsqueda de la caja: van con «Paleta» delante.
        P('Paleta Cherry', 35, impreso='CHERRY'),
        P('Paleta Frambuesa', 35, impreso='FRAMBUESA'),
        P('Paleta Manzana', 35, impreso='MANZANA'),
        P('Paleta Uva', 35, impreso='UVA'),
        P('Bizcocho', 45, impreso='BIZCOCHO'),
        P('Chocolate', 45, impreso='CHOCOLATE'),
        P('Fruta Coco', 75, impreso='FRUTA COCO'),
        P('Choco Choco', 85, impreso='CHOCO CHOCO'),
        P('Choco Crema', 85, impreso='CHOCO CREMA'),
        P('Choco Crema Maní', 85, impreso='CHOCO CREMA MANI'),
        P('Choco Dulce de Leche', 85, impreso='CHOCO DULCE DE LECHE'),
        P('Sandwich Bon', 110, impreso='SANDWICH BON'),
        P('Magnum Almendra', 160, impreso='MAGNUM ALMENDRA'),
    ],
    'Delivery': [
        P('Delivery', 70, impreso='DELIVERY'),
        P('Delivery 1', 80, impreso='DELIVERY 1'),
        P('Delivery 2', 100, impreso='DELIVERY2'),
        P('Delivery 3', 120, impreso='DELIVERY3'),
        P('Delivery 4', 150, impreso='DELIVERY 4'),
        P('Delivery 5', 200, impreso='DELIVERY5'),
    ],
}


# ---------------------------------------------------------------------------
# INSUMOS (inventory_items). El usuario (10/11): las familias TARTA e
# INGRED/DESECH «van a insumos», no a la venta. Se crean como los crea la app
# (InventoryRepository.createItem): unidad «unidad», el costo y la clase, y
# existencia 0 en el almacén principal.
#   (nombre, código del sistema anterior → sku, costo, clase, nombre del archivo)
# Costo = el precio del archivo, como referencia: la primera compra lo
#   reemplaza (costo = último precio).
# Clase: 'simple' = insumo de cocina; 'supply' = gastable (se compra y se
#   consume: cajas, fundas, servilletas, platos). Si la base no tiene todavía
#   la clase gastable (mig 20260930_0051), el import los deja en 'simple'.
# Unidad: «unidad» para todos (lo que pone la app). El nombre dice la
#   presentación (galón, funda, barra, paquete). Al armar recetas, el dueño
#   ajusta la unidad o la equivalencia en la ficha del insumo.
# Dos «SALCHICHA ITALIANA» en el archivo: va solo la más cara (SALITA,
#   1,200), decisión del usuario 10/11. SALCITAL (1,100) no se carga.
INSUMOS = [
    # Tartas (masas) y embutidos/quesos
    ('Paq. Tartas Personales', 'MASPERS', 350, 'simple', 'PAQ TARTAS PERSONALES'),
    ('Paq. Tartas Medianas', 'MASMED', 450, 'simple', 'PAQ TARTAS MEDIANAS'),
    ('Paq. Tartas Grandes', 'MASGRD', 500, 'simple', 'PAQ TARTAS GRANDES'),
    ('Paq. Tartas Familiares', 'MASFAM', 550, 'simple', 'PAQ TARTAS FAMILIARES'),
    ('Jamón', 'JAMON', 100, 'simple', 'JAMON'),
    ('Pepperoni', 'PEPPERONN', 1350, 'simple', 'PEPPERONNY'),
    ('Queso Mozzarella Funda', 'QMFUN', 1100, 'simple', 'QUESO MOZZARELLA FUNDA'),
    ('Queso Mozzarella Barra', 'QUEMZ', 1150, 'simple', 'QUESO MOZZARELLA BARRA'),
    ('Salchicha Italiana', 'SALITA', 1200, 'simple', 'SALCHICHA ITALIANA'),
    # Ingredientes
    ('Pollo', 'POLLO', 150, 'simple', 'POLLO'),
    ('Pierna', 'PIERNA', 150, 'simple', 'PIERNA'),
    ('Salsa para Pizza', 'SALSA', 320, 'simple', 'SALSA PARA PIZZA'),
    ('Maíz Galón', 'LATMAIZ', 460, 'simple', 'MAIZ GALON'),
    ('Ajo Granulado 1.5 lb', 'AJOGRAN', 470, 'simple', 'AJO GRANULADO 1.5 Lbs'),
    ('Orégano o Albahaca', 'ALBAHACA', 195, 'simple', 'OREGANO O ALBAHACA'),
    ('Pimienta Roja 12 oz', 'PICANTE', 500, 'simple', 'PIMIENTA ROJA 12 oz'),
    # Desechables (gastables)
    ('Cajas Personales #9', 'CAJASPERS', 1150, 'supply', 'CAJAS PERSONALES #9'),
    ('Cajas #12', 'CAJAMED', 1600, 'supply', 'Cajas # 12'),
    ('Cajas Grandes #14', 'CAJASMED', 1650, 'supply', 'CAJAS GRANDE #14'),
    ('Cajas Familiares #16', 'CAJASFAM', 1950, 'supply', 'CAJAS FAMILIARES #16'),
    ('Servilletas 500', 'CERVILLETA', 110, 'supply', 'CERVILLETAS 500'),
    ('Fundas 51', 'FUNDAS', 100, 'supply', 'FUNDAS 51'),
    ('Fundas para Salsa', 'FUNSALS', 30, 'supply', 'FUNDAS PARA SALSA'),
    ('Platos 9', 'PLATOS', 65, 'supply', 'PLATOS 9'),
]
