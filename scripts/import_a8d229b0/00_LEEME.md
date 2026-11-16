# Carga de menú: Edgar's (a8d229b0)

| Business | Fuente | Se carga |
|---|---|---|
| `a8d229b0-5d7d-441a-8869-a41fbd98b394` | `menu_edgars.csv` (04/11/2026): categoría, producto y precio | 64 productos en 9 categorías, todos a la COCINA; sin modificadores |

La plantilla es la de Dr. Burger (`import_dr_burger_cake`), que viene de EL RINCÓN DE ADDA (`import_8cb85c65`,
corrida en prod el 16-oct con 19/19 ✓). Cambio: los modificadores son opcionales. Sin grupos, las listas vacías
van como `select … where false` y la fila 19 del reporte dice «no aplica».

## Diagnóstico de prod (04/11/2026)

EDGAR'S · Sucursal Principal (Restaurante), creado el 04/11. Es igual al escenario S10 del ensayo.

- **Impuestos:** solo **ITBIS 18%**, sin Ley, y `service_fee_enabled = false`. La carga va **solo con ITBIS
  incluido** (`con_ley=False`).
- **Áreas de comanda:** ninguna, ni siquiera las de sistema. La Cocina está encendida. La carga crea «Cocina»
  (`cocina`) sin impresora. El reporte sale con ✗ en «Impresoras en el área de la cocina» hasta que se vincule en la
  app (Ajustes → Impresoras). Después, volver a correr el import da 19/19.
- **Menú y catálogo:** ninguno. La carga crea «Menú Principal», no hay nada que emparejar y `existente` queda en
  False.

## Cómo se corre

1. **`00_diagnostico.sql`**: solo lee. Pásame el resultado.
2. **`IMPORT_A8D229B0.sql`**: se pega entero y se corre con Run. Al final sale un reporte de 19 filas y todas deben
   decir ✓. Si algo no cuadra, aborta sin escribir nada.
3. (`99_rollback.sql`): deshace la carga y aborta si algo ya se vendió.

Los `.sql` y `revision.csv` salen de `python3 build.py`, a partir de `catalogo.py` y las plantillas `_tpl_*.sql`.
**Para cambiar un precio, un nombre, una categoría o la Ley, edita el catálogo y vuelve a correr el build.**

## Decisiones por confirmar

- **Impuestos:** **ITBIS 18% incluido, sin Ley** (`con_ley=False`), porque el negocio no tiene Ley. Si cobran Ley:
  crearla en la app, `con_ley=True`, build y volver a correr el import. Con Ley, el import aborta si no hay una Ley
  10% activa o si la Ley por orden está encendida.
- **Nombres con la categoría delante.** La carta repite «Pechuga Queso», «Res Queso Tocineta»… en Riki, Sandwich,
  Hot Dog, Frances, Burrito y Quesadilla. En la caja y en la comanda van como «Riki Pechuga Queso», «Hot Dog
  Regular», «Quesadilla Queso». Hamburguer, Taco y Adicionales van como en la carta. «Bacon burguer» va como
  «Bacon Burguer».
- **Adicionales como productos sueltos**, igual que en la carta (8, con «Vaso con Hielo»). La otra opción es un grupo
  de extras opcional («Adicionales») dentro de cada plato. Así la comanda dice a qué plato va cada adicional.
- **Bebidas sin precio, que NO se cargan** porque un producto a $0 se vendería gratis: Refrescos, Jugos y Agua.
- **Todo va a la COCINA.** La carga no crea un Bar porque ninguna categoría lo necesita.

## Dudas para el dueño (no frenan la carga)

- «Bacon Full **26**»: ¿qué es el 26? Va tal cual.
- Ortografía de la carta: «Hamburguer», «Burguer», «Frances» (¿Francés?). Va tal cual.

## Ensayo local (04/11/2026)

`ensayo/run_tests.sh` corre contra Postgres 15 por TCP (puerto 5462) con `ensayo/stub.sql`, la copia del stub de
Dr. Burger.

| Escenario | Resultado |
|---|---|
| S0 Diagnóstico | Una sola tabla |
| S1 Negocio vacío con Cocina y Barra con impresora | 64 productos, solo ITBIS, 9 categorías a cocina. **19/19 ✓**. No usa el bar |
| S2 Re-corrida / S3 rollback y re-import | No duplica nada. 19/19 ✓ |
| S4 Con una venta | El rollback aborta |
| S5 «HAMBURGUER» a mano (vendida, $200, con otro impuesto) y «bacon burguer» | Los dos se actualizan, no se duplican y quedan solo con el ITBIS. 19/19 ✓ |
| S6 Con Ley pero sin Ley en el negocio · S8 Con Ley y la Ley por orden encendida · S11 Sin ITBIS | **Aborta sin escribir nada** |
| S7 Cocina apagada | Sin áreas. 19/19 ✓ |
| S9 Variante CON Ley | ITBIS+Ley, 19/19 ✓. La carga sin Ley corrida encima quita la Ley, 19/19 ✓ |
| S10 Solo ITBIS, sin ninguna área | Crea «Cocina» sin impresora: 18/19, solo ✗ en impresoras. Con la impresora vinculada, 19/19 |
