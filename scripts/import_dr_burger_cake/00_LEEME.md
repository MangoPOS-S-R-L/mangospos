# Carga de menús: Dr. Burger y Dr. Cake

| Negocio | Business | Fuente | Se carga |
|---|---|---|---|
| **Dr. Burger** | `f620f590-2f8d-455d-9365-618fab569bea` | `menu_dr_burger.csv` (31/10/2026), con descripciones | 28 productos en 4 categorías, todos a la COCINA; 2 grupos de modificadores |
| **Dr. Cake** | `f74d2f75-ae8f-4f63-bdd0-d9b5e287b626` | `menu_dr_cake.csv` (31/10/2026), sin descripciones | 116 productos en 8 categorías: 42 a la COCINA y 74 al BAR; 4 grupos |

La plantilla es la de EL RINCÓN DE ADDA (`import_8cb85c65`, corrida en prod el 16-oct con 19/19 ✓). Se hicieron
genéricos cuatro puntos: el negocio, la Ley (opcional), el bar (opcional) y las filas de ejemplo del reporte.
Además, `is_beverage` sale de una marca por categoría y no del área, para que los postres no queden como bebida.

## Diagnóstico de prod (31/10/2026)

Los dos son negocios **nuevos** (creados el 30/10): DR. BURGER (Restaurante) y DR. CAKE (sin tipo).

- **Impuestos:** solo **ITBIS 18%**, sin Ley, y `service_fee_enabled = false`. La carga va **solo con ITBIS
  incluido** (`con_ley=False`).
- **Áreas de comanda:** ninguna, ni siquiera las de sistema. La Cocina está encendida.
  - La carga crea «Cocina» (`cocina`) en los dos negocios, y «Bar» (`bar`) solo en Dr. Cake. Las dos van sin
    impresora.
  - El reporte sale con ✗ en «Impresoras en el área…» hasta que se vinculen en la app (Ajustes → Impresoras).
    Después, volver a correr el import da 19/19 (ensayo S12).
- **Menú y catálogo:** ninguno. La carga crea «Menú Principal», no hay nada que emparejar y `existente`
  queda en False.

## Cómo se corre

1. **`00_diagnostico.sql`**: solo lee y muestra **los dos negocios en una sola tabla**. Pásame el resultado.
2. **`IMPORT_DR_BURGER.sql`** e **`IMPORT_DR_CAKE.sql`**: cada uno se pega entero y se corre con Run. Al final sale
   un reporte de 19 filas y todas deben decir ✓. Si algo no cuadra, aborta sin escribir nada.
3. (`99_rollback_dr_burger.sql` / `99_rollback_dr_cake.sql`): deshacen la carga y abortan si algo ya se vendió.

Los `.sql` y los `revision_*.csv` salen de `python3 build.py`, a partir de `catalogo_dr_burger.py`,
`catalogo_dr_cake.py` y las plantillas `_tpl_*.sql`. **Para cambiar un precio, un nombre, una categoría o la Ley,
edita el catálogo y vuelve a correr el build.**

## Decisiones por confirmar

- **Impuestos:** los dos van con **ITBIS 18% incluido, sin Ley** (`con_ley=False`), porque el negocio no tiene Ley.
  Si cobran Ley: crearla en la app, poner `con_ley=True`, correr el build y volver a correr el import, que
  actualiza los impuestos de los mismos productos (ensayo S11). Con Ley, el import aborta si no hay una Ley
  10% activa o si la Ley por orden está encendida.
- **Bebidas sin precio, que NO se cargan** porque un producto a $0 se vendería gratis:
  - Dr. Burger: Agua, Coca Cola / CC Zero / Sprite, Jugos Naturales y Cervezas (Varias).
  - Dr. Cake: Jugos naturales y Cervezas Variadas.
- **Dr. Cake: los postres, los bizcochos y los bañitos van al BAR** (la barra o la vitrina, junto con el café), no a la
  cocina. Lo salado, la picadera y lo mexicano van a la COCINA.
- **Modificadores**, todos obligatorios (se escoge 1) y sin recargo:
  - Dr. Burger: *Chicken Sandwich* → «Pollo crispy o a la plancha». *Burritos* → «Proteína del burrito» (Pechuga de
    pollo o Pulled pork).
  - Dr. Cake: *Topping adicional* $75 → «Sabor del topping» (Nutella, Dulce de leche, Guayaba o Fresa). *Nachos* →
    «Proteína de los nachos» (Pollo o Pierna). *Matcha Latte* → «Frío o caliente». *Malteada* → «Sabor de la
    malteada» (Oreo, Dulce de leche o Pistacho).
- **Nombres que cambian en Dr. Cake** (el nombre de la carta también sirve para emparejar):
  - «Mojitos de …» → «Mojito de …» (×4);
  - «Malteadas (Oreo, …)» → «Malteada»;
  - «Nachos (pollo o pierna)» → «Nachos»;
  - «Matcha Latte (Frío o Caliente)» → «Matcha Latte»;
  - «Toppings adicionales (…)» → «Topping adicional».

  Todo lo demás va como viene en la carta.

## Dudas para el dueño (no frenan la carga)

- Dr. Burger:
  - «**Etandal** Burger»: ¿es «Estándar»?
  - **Empanada Dr. Burger a $296**: ¿es $295 o $300?
- Dr. Cake: **Croquetas de pollo a $317.80**: ¿es $318 o $320?

## Ensayo local (31/10/2026)

`ensayo/run_tests.sh` corre contra Postgres 15 por TCP (puerto 5462) con `ensayo/stub.sql`, la copia del stub de Adda.
Los dos negocios viven en la misma base.

| Escenario | Resultado |
|---|---|
| S0 Diagnóstico | Una sola tabla, con los dos negocios |
| S1 Dr. Burger con Cocina y Barra con impresora | 28 productos, solo ITBIS. **19/19 ✓**. No usa el bar |
| S2 Re-corrida / S3 rollback y re-import | No duplica nada. 19/19 ✓ |
| S4 Con una venta | El rollback aborta |
| S5 Dr. Cake en la misma base | 116 productos y **19/19 ✓**. Su rollback no toca Dr. Burger |
| S6 Dr. Cake con «Coca Cola» a mano (vendida, $90, con otro impuesto) y «MOJITOS DE COCO» | Los dos se actualizan, no se duplican y quedan solo con el ITBIS. 19/19 ✓ |
| S8 Cocina apagada | Sin áreas. 19/19 ✓ |
| S9 Dr. Burger sin áreas | Crea «Cocina» sin impresora y no crea «Bar». Solo sale ✗ en impresoras, que es lo esperado |
| S11 Variante CON Ley (`con_ley=True`) | ITBIS+Ley, 19/19 ✓. La carga sin Ley corrida encima quita la Ley, 19/19 ✓ |
| S7 Con Ley pero sin Ley en el negocio · S10 Con Ley y la Ley por orden encendida | **Aborta sin escribir nada** |
| **S12 Réplica de prod** (solo ITBIS, sin ninguna área, sin menú) | Diagnóstico de 14 filas, igual al de prod. Burger 18/19 y Cake 17/19: solo ✗ en impresoras. Con las impresoras vinculadas, 19/19 los dos |
