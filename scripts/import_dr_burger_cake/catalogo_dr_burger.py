# Catálogo de Dr. Burger (hamburguesas, chimis, wraps y para compartir).
# Fuente: menu_dr_burger.csv enviado el 2026-10-31 (categoría, producto,
# descripción y precio). No hay códigos ni costos: se empareja por nombre.
#
# Para cambiar un precio, un nombre, una categoría o un modificador: edita
# este archivo y corre `python3 build.py`. No edites los .sql.

from comun import P

NEGOCIO = dict(
    clave='dr_burger',
    id='f620f590-2f8d-455d-9365-618fab569bea',
    nombre='Dr. Burger',
    fuente='menu_dr_burger.csv (2026-10-31)',
    # True = ITBIS 18% + Ley 10% incluidos; False = solo ITBIS 18% incluido.
    # Con True, el import aborta si el negocio no tiene una Ley 10%.
    # Diagnóstico de prod (31-oct): el negocio solo tiene ITBIS 18%, sin Ley.
    # Si cobran Ley: crearla en la app, poner True, build y volver a correr
    # el import (actualiza los impuestos de los mismos productos).
    con_ley=False,
    ejemplo='Cheese Burger',
    ejemplo_mod=('Chicken Sandwich', 'A la plancha'),
)

# (nombre, posición, área, bebida). Área: 'cocina' o 'bar'. Bebida es
# menu_items.is_beverage, aparte del área.
CATEGORIAS = [
    ('Hamburguesas',   10, 'cocina', False),
    ('Otro Way',       11, 'cocina', False),
    ('Para Compartir', 12, 'cocina', False),
    ('Extras',         13, 'cocina', False),
]

# Grupos de modificadores. Son del negocio entero y se buscan por nombre.
#   tipo 'uno'   → obligatorio, se escoge exactamente 1.
#   tipo 'extra' → opcional, se pueden marcar varios.
# opciones: (nombre, recargo)
GRUPOS = [
    ('Pollo crispy o a la plancha', 'uno', [('Crispy', 0), ('A la plancha', 0)]),
    ('Proteína del burrito', 'uno', [('Pechuga de pollo', 0), ('Pulled pork', 0)]),
]

# La carta trae 4 bebidas SIN precio. No se cargan: un producto a $0 se
# vendería gratis. Cuando el dueño dé los precios, van en una categoría
# 'Bebidas' con área 'bar'.
SIN_PRECIO = [
    'Agua',
    'Coca Cola / CC Zero / Sprite',
    'Jugos Naturales',
    'Cervezas (Varias)',
]

CARTA = {
    'Hamburguesas': [
        P('Madura', 725,
          'Pan de papas, doble carne angus smash, queso mozzarella, plátano maduro, '
          'cream cheese, aros de cebolla y salsa clásica'),
        P('Spicy Burger', 675,
          'Pan de papas, mezcla de pulled pork con carne angus, crocante de doritos, '
          'queso pepper jack, jalapeños, coleslaw y salsa clásica'),
        P('Cheese Burger', 550,
          'Pan de papas, doble carne angus smash, queso americano, lechuga, tomate, '
          'cebolla y salsa clásica'),
        P('Epic Burger', 695,
          'Pan brioche, doble carne smash, queso mozzarella, queso frito, mermelada de '
          'pimientos y salsa clásica'),
        P('Bacon Cheese Burger', 600,
          'Pan de papas, doble carne angus smash, queso americano, bacon, lechuga, '
          'tomate, cebolla y salsa clásica'),
        P('Dr. Burger', 625,
          'Pan de papas, doble carne angus smash, queso americano, cebolla '
          'caramelizada, bacon y salsa dr burger'),
        P('Single Burger', 425,
          'Pan de papas, carne smash cubierta de queso americano, pepinillos, '
          'cebollas en rodajas y salsa de la casa'),
        P('Etandal Burger', 550,
          'Pan de papas, doble carne smash cubierta de queso americano, pepinillos, '
          'cebollas en rodajas y aderezos tradicionales',
          duda='«Etandal» va como en la carta: ¿es «Estándar»?'),
        P('Chicken Sandwich', 625,
          'Pan de papas, pechuga de pollo (crispy o a la plancha), bacon, queso '
          'americano, lechuga, tomate, pepinillos y salsa alioli',
          grupos=['Pollo crispy o a la plancha']),
    ],
    'Otro Way': [
        P('Empanada Dr. Burger', 296,
          'Carne de hamburguesa, bacon, queso americano y cebolla',
          duda='$296 es el único precio que no termina en 0 o 5: ¿es $295 o $300?'),
        P('Empanada Pulled Pork', 300,
          'Pulled pork, queso crema, cebollas caramelizadas y salsa dr burger'),
        P('Clasic Dog', 250,
          'Pan, salchicha al vapor, coleslaw, ketchup, mayonesa, mostaza y crocante '
          'dr burger'),
        P('Burritos', 680,
          'Tortilla trigo XL, proteína (pechuga de pollo o pulled pork), queso '
          'mozzarella y bacon',
          grupos=['Proteína del burrito']),
        P('Tacos Pulled', 650,
          '3 unidades tacos doble decker rellenos de pulled pork, queso mozzarella, '
          'coleslaw y salsa alioli'),
        P('Clasic Chimi', 400,
          'Pan de agua, carne angus, coleslaw, tomate, cebolla, ketchup y mayonesa'),
        P('Full Chimi', 585,
          'Pan de agua, carne angus, coleslaw, bacon, queso frito, plátano maduro, '
          'tomate, cebolla, ketchup y mayonesa'),
        P('Crispy Caesar Sandwich', 695,
          'Crujiente pechuga de pollo, bacon, lechuga romana, aderezo Caesar, queso '
          'parmesano americano'),
        P('Caesar Wrap', 675,
          'Base de lechuga romana, pechuga de pollo a la plancha, aderezo Caesar, '
          'queso parmesano y crutones'),
        P('Chipotle Wrap', 675,
          'Base de lechuga romana, pechuga de pollo a la plancha, tocineta, plátano '
          'maduro, maíz, habichuelas negras, queso parmesano, crutones y aderezo '
          'chipotle'),
    ],
    'Para Compartir': [
        P('Burger Nachos', 600,
          'Base de doritos, doble carne smash cubierta de queso americano, cebollas '
          'caramelizadas y salsa dr burger'),
        P('Dr. Fries', 650,
          'Papas fritas, carne de hamburguesa, queso americano, coleslaw, bacon y '
          'salsa dr burger'),
        P('Pulled Pork Fries', 685,
          'Base de papas fritas, pulled pork, queso mozzarella, salsa alioli'),
        P('Chicken Bites', 400,
          'Bites de pollo crispy, papas y honey mustard y salsa de la casa'),
        P('Burger Fries', 625,
          'Papas fritas, doble carne smash cubierta de queso americano, cebollas '
          'caramelizadas y salsa dr burger'),
        P('Dr. Club', 725,
          'Pan chino tostado, pasta de pechuga de pollo, bacon, jamón cocido, queso '
          'americano, lechuga, tomate, ketchup y mayonesa'),
    ],
    'Extras': [
        P('Papas Fritas', 175),
        P('Batatas Chips', 175),
        P('Onion Rings', 175),
    ],
}
