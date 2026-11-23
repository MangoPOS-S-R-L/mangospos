# Menú nuevo: LA BOCA LICOR STORE (45f7b538)

- **Negocio:** `45f7b538-b511-4a43-a7f8-0a965e81e0c1`, LA BOCA LICOR STORE, creado el 13-nov-2026.
- **Fuente:** `_fuente.csv`, el export «ARTICULOS - CODIGOS» del POS anterior: 359 productos con código de barras, costo y precio.
- **Menú actual:** `_diagnostico_20261118.csv`, la sección 5 de `scripts/diagnostics/la_boca_menu_y_areas_20261118.sql`. Son 515 productos sin código de barras, pero tienen los precios reales por botella.

## Diagnóstico de prod (18-nov)

- Cocina encendida y **ninguna área de producción**. La única impresora es «caja» (USB), y solo está en las áreas de sistema.
- `inventory_mode = none`. 514 de los 515 productos no tienen categoría.
- Ventas: solo 7 unidades del 911. Apagar el menú viejo no pierde historial.

## Decisiones del dueño

- **Botella y caja.** La botella se vende con su código de barras. La caja es un producto aparte que descuenta N botellas del mismo insumo, mediante una receta.
- **Existencia en 0.** Después se hace un conteo físico en la app.
- **Solo Barra.** Todo se rutea al área `bar`.
- **Limpieza mínima de categorías.** Las cajas van en «CAJAS Y PAQUETES».
- El menú viejo se **apaga**, no se borra.

## Flujo

1. `python3 -I build_revision.py` genera las dos planillas para el dueño:
   - `revision_cajas.csv`: una fila por botella. Los precios salen del menú actual cuando el producto tiene par. Las unidades por caja salen del menú actual, del nombre, de un estándar o deducidas de los precios. Lo dudoso queda marcado en `revisar`.
   - `menu_actual_sin_par.csv`: productos que el menú actual tiene y el archivo no (snacks, tequilas Altos…). Vienen con `que_hacer` = «agregar» o «quitar». Una caja de esta lista descuenta su botella si se llenan `es_caja_de` (código viejo de la botella) y `unidades_caja`.

   **No lo vuelvas a correr después de que el dueño corrija las planillas: las sobrescribe.**
2. Con las planillas corregidas, `python3 -I build_import.py` genera los tres `.sql`. Para que las comandas de Barra salgan por una impresora, agrega `--impresora caja` (o el nombre de la impresora).
3. En el SQL Editor:
   1. `00_diagnostico.sql`: solo lee. Revisa los impuestos, la bodega y la impresora.
   2. `IMPORT_COMPLETO.sql`: va en una sola transacción. La tabla final debe decir ✓ en las 14 filas.
   3. `02_borrar_menu_viejo.sql`: **borra** todo producto apagado que no esté en la carga (el menú viejo y los repetidos que una nueva corrida apague), junto con los insumos `MA-…` que queden sin uso. Antes de borrar guarda una copia en el esquema `respaldo`. No borra nada que tenga ventas o que otra tabla use: eso se queda apagado. Después de correrlo, `99_rollback.sql` ya no trae de vuelta el menú viejo.
   4. `99_rollback.sql`: deshace la carga. Aborta si algo de la carga ya se vendió o ya tuvo movimientos.
4. En cada caja, volver a bajar el catálogo.

## Qué carga (planillas sin corregir, 18-nov)

| | |
|---|---|
| Productos | 685: 357 botellas (352 con código de barras), 212 cajas con receta, 108 productos del menú actual y 8 sin inventario (DELIBERY y 7 cajas viejas sin botella) |
| Impuesto | ITBIS 18% **incluido** (`inclusive`), solo ITBIS |
| Inventario | Insumo 1:1 para botellas y productos sueltos, con unidad de compra «Caja × N». Existencia en 0, `allow_negative_sale = true`. `inventory_mode` pasa a `basic` |
| Área | `bar` («Barra»), creada si falta, por N:M y legacy |
| Menú viejo | Todo lo activo que no viene en la carga queda `is_active = false` |
| No entra | AGUA LEAL (sin precio en ninguno de los dos menús) |

## Ensayo

`ensayo/run_tests.sh` corre contra el Postgres 15 local (socket `/tmp`, puerto 5432). Tiene 7 escenarios:
- diagnóstico;
- carga (14 ✓, y 2 cajas descuentan 48 botellas);
- segunda corrida sin duplicados;
- rollback y nueva carga;
- dos ITBIS: aborta;
- rollback con una caja vendida: aborta;
- con `--impresora caja` funciona, y con una impresora que no existe aborta.

Al final regenera los `.sql` sin impresora.

## Historia en prod

- **18-nov, 1ª carga:** 685 productos, 14/14 ✓. El menú viejo quedó apagado pero no borrado, y en la lista de productos salían dobles.
- **Corregido después:**
  - Perrier: el emparejado había cruzado grande y pequeña. Ahora 267 es la de 330 ml a $100 y 268 la de 750 ml a $180.
  - 8 productos del menú actual eran la misma botella del archivo: pasaron a «quitar».
  - El insumo sigue el nombre del producto.
- La 2ª carga queda en 677 productos y se completa con `02_borrar_menu_viejo.sql`.
