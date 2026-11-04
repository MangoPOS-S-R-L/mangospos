# Catálogo de Dr. Cake (postres, bizcochos, salados, picadera, cafés).
# Fuente: menu_dr_cake.csv enviado el 2026-10-31 (categoría, producto y
# precio; sin descripciones). No hay códigos ni costos: se empareja por nombre.
#
# Para cambiar un precio, un nombre, una categoría o un modificador: edita
# este archivo y corre `python3 build.py`. No edites los .sql.

from comun import P

NEGOCIO = dict(
    clave='dr_cake',
    id='f74d2f75-ae8f-4f63-bdd0-d9b5e287b626',
    nombre='Dr. Cake',
    fuente='menu_dr_cake.csv (2026-10-31)',
    # True = ITBIS 18% + Ley 10% incluidos; False = solo ITBIS 18% incluido.
    # Con True, el import aborta si el negocio no tiene una Ley 10%.
    # Diagnóstico de prod (31-oct): el negocio solo tiene ITBIS 18%, sin Ley.
    # Si cobran Ley: crearla en la app, poner True, build y volver a correr
    # el import (actualiza los impuestos de los mismos productos).
    con_ley=False,
    ejemplo='Cookie Monster',
    ejemplo_mod=('Malteada', 'Oreo'),
)

# (nombre, posición, área, bebida). Área: 'cocina' o 'bar'. Bebida es
# menu_items.is_beverage, aparte del área: los postres van al bar pero no
# son bebidas.
# Por confirmar: los postres, bizcochos y bañitos van al BAR (la barra o la
# vitrina, donde se sirven con el café), no a la cocina.
CATEGORIAS = [
    ('Postres',               10, 'bar',    False),
    ('Porciones de bizcocho', 11, 'bar',    False),
    ('Bañitos',               12, 'bar',    False),
    ('Salados',               13, 'cocina', False),
    ('Picadera',              14, 'cocina', False),
    ('Mexican',               15, 'cocina', False),
    ('Cafés',                 30, 'bar',    True),
    ('Bebidas',               31, 'bar',    True),
]

# Grupos de modificadores. tipo 'uno' → obligatorio, se escoge exactamente 1.
GRUPOS = [
    ('Sabor del topping', 'uno', [
        ('Nutella', 0), ('Dulce de leche', 0), ('Guayaba', 0), ('Fresa', 0)]),
    ('Proteína de los nachos', 'uno', [('Pollo', 0), ('Pierna', 0)]),
    ('Frío o caliente', 'uno', [('Frío', 0), ('Caliente', 0)]),
    ('Sabor de la malteada', 'uno', [
        ('Oreo', 0), ('Dulce de leche', 0), ('Pistacho', 0)]),
]

# La carta trae 2 bebidas SIN precio. No se cargan: un producto a $0 se
# vendería gratis.
SIN_PRECIO = [
    'Jugos naturales',
    'Cervezas Variadas',
]

CARTA = {
    'Postres': [
        P('Cookie Monster', 600),
        P('Brownie a la moda', 550),
        P('4 leche tradicional', 350),
        P('Tres Leche pistacho', 375),
        P('Tres Leche brownie', 375),
        P('Vasito de Majarete', 200),
        P('Pecan Pie', 450),
        P('Flan de coco', 425),
        P('Flan de dulce de leche', 350),
        P('Pudín de pan de ciruela', 350),
        P('Pudín de pan de guayaba', 350),
        P('Pie de limón', 350),
        P('Cheesecake dulce de leche', 375),
        P('Cheesecake Oreo', 400),
        P('Cheesecake Vasco', 350),
        P('Topping adicional', 75, grupos=['Sabor del topping'],
          impreso='Toppings adicionales (Nutella, dulce de leche, guayaba, fresa)'),
        P('Cheesecake Vasco Pistacho', 500),
        P('Cheesecake Guava Crumbl Limón', 425),
        P('Samoas Cookies (10 unds)', 550),
        P('Muffin de zanahoria', 250),
        P('Cortado de dulce de leche (vasito)', 275),
        P('Cheesecake Vasco Dulce de leche', 425),
        P('Mousse de chinola', 425),
        P('Tiramisú', 470),
    ],
    'Porciones de bizcocho': [
        P('Dubai chocolate cake', 550),
        P('Fifty fifty', 400),
        P('Caramel Crunch', 400),
        P('Orange Cake', 425),
        P('Morir Soñando', 550),
        P('Ciruela y Caramelo', 425),
        P('Ciruela Cortado', 600),
        P('Zanahoria y Piña', 525),
        P('Chocolate lovers', 550),
        P('Red Velvet', 550),
        P('Mármol Cake', 500),
        P('Guava cortada', 600),
        P('Guayaba y caramelo', 400),
        P('Caramel pistacho', 550),
        P('Mármol cake bañado en crema de chocolate blanco y oreo', 600),
        P('Chocolate lovers extra caramelo', 600),
        P('Chocolate Lovers bañado en crema de chocolate blanco y oreo', 600),
        P('Beso de ángel vainilla', 550),
        P('Beso de ángel pistacho', 550),
        P('White caramel cortado', 600),
    ],
    'Bañitos': [
        P('Blondies de guayaba (unidad)', 65),
        P('Blondies de guayaba (8 unidades)', 500),
        P('Cuadritos de Brownies (unidad)', 65),
        P('Cuadritos de Brownies (8 unidades)', 500),
        P('Matagallegos (unidad)', 100),
        P('Matagallegos (6 unidades)', 600),
        P('Mármol Brownie', 200),
    ],
    'Salados': [
        P('Sándwich de pierna', 650),
        P('Sándwich pesto', 350),
        P('Sándwich Americano', 350),
        P('Chimi', 325),
        P('Chimi full', 500),
        P('Wrap caesar', 600),
        P('Wrap chipotle', 600),
        P('Burrito pollo, queso y bacon', 550),
        P('Burrito pierna, queso y bacon', 550),
        P('Burrito mixto', 550),
        P('Dr. Club', 625),
        P('Sándwich pastrami', 550),
        P('Sándwich de Olga', 575),
        P('Quesadilla de Olga', 550),
        P('Tres golpes', 400),
        P('Egg & Avocado toast', 465),
        P('Dr Cake toast', 475),
        P('Chicken pesto sándwich', 550),
        P('Chicken pesto wrap', 600),
    ],
    'Picadera': [
        P('Pastelitos de Queso', 70),
        P('Pastelitos de Pollo', 70),
        P('Pastelitos de Ricotta y espinaca', 70),
        P('Quipes de Res', 100),
        P('Quipes de Pollo', 100),
        P('Quipes de Queso', 100),
        P('Croquetas Pulled Pork', 360),
        P('Croquetas de pollo', 317.80,
          duda='$317.80 es el único precio con centavos: ¿es $318 o $320?'),
        P('Pizzitas', 70),
        P('Pizza ball', 90),
        P('Flauta de pollo', 250),
        P('Muffins de pollo', 200),
        P('Empanada Pollo y crema de queso', 165),
        P('Empanada Pizza', 165),
        P('Empanada Dr Burger', 250),
        P('Empanada Pizza Pepperoni', 165),
        P('Empanada Tres Quesos', 155),
        P('Empanada Ricotta y Espinaca', 160),
    ],
    'Mexican': [
        P('Flauta mexicana', 450),
        P('Quesadilla con pollo y queso', 450),
        P('Chimichanga', 500),
        P('Nachos', 600, grupos=['Proteína de los nachos'],
          impreso='Nachos (pollo o pierna)'),
        P('Nachos mixtos', 650),
    ],
    'Cafés': [
        P('Americano', 100),
        P('Cortado', 125),
        P('Dominicano', 100),
        P('Espresso', 90),
        P('Doble Espresso', 180),
        P('Café de greca', 250),
        P('Cappuccino en taza', 225),
        P('Cappuccino americano', 325),
        P('Cappuccino italiano', 300),
        P('Frappe caramelo', 325),
        P('Frappe chocolate', 350),
        P('Iced Latte', 300),
        P('Matcha Latte', 325, grupos=['Frío o caliente'],
          impreso='Matcha Latte (Frío o Caliente)'),
    ],
    'Bebidas': [
        P('Agua Fontina', 60),
        P('Agua Perrier', 150),
        P('Coca Cola', 100),
        P('Coca Cola zero', 100),
        P('Morisoñando de chinola', 250),
        P('Malteada', 400, grupos=['Sabor de la malteada'],
          impreso='Malteadas (Oreo, Dulce de leche y Pistacho)'),
        P('Mojito de Limón', 300, impreso='Mojitos de Limón'),
        P('Mojito de Coco', 350, impreso='Mojitos de Coco'),
        P('Mojito de Chinola', 325, impreso='Mojitos de Chinola'),
        P('Mojito de Coco passion', 350, impreso='Mojitos de Coco passion'),
    ],
}
