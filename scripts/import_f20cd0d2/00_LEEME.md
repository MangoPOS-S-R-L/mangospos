# Carga de Pizza Fornaretto (f20cd0d2): productos, insumos, clientes y combos

| Business | Fuente (sistema anterior, 10/11/2026) | Estado |
|---|---|---|
| `f20cd0d2-d8ba-49fc-aa8c-d7ca6cbe5971` | `articulos de venta.PDF` (89 artículos) | **CORRIDOS en prod 10/11: 63 productos (19/19 ✓) y 24 insumos (8 gastables, 24 en el principal).** |
| | `CLIENTES.PDF` (1,012 páginas, 11,453 filas) | 11,437 clientes listos y ensayados, en 5 partes; **sin correr** (0 en prod el 10/11) |
| | `combos.PDF` (18 ofertas tipo «Pack») | **NO se puede cargar**: el PDF no trae precio ni contenido |

## Diagnóstico de prod (10/11/2026)

Pizza Fornaretto · Sucursal Principal (Restaurante), creado el 10/11.

- **Impuestos:** solo ITBIS 18%, sin Ley, `service_fee_enabled = false` → `con_ley=False`.
- **Áreas:** una sola, «Cocina» (`cocina`), sin impresora, y `printerless_kitchen = true` (comandas por KDS). Todo
  va a la Cocina. La fila 12 del reporte («Impresoras en el área de la cocina») dice «no aplica» con
  `printerless_kitchen`: antes marcaba ✗ aunque el negocio no use impresora de cocina.
- **Menú:** «Principal», activo: se reusa.
- **Catálogo hecho a mano:** categorías «Familiar» (1) y «Bebidas» (2); productos «Coca Cola 1.25» ($80, con una
  venta) y «Familiar Pepperonni» ($600, con el grupo «Ingredietes» de 4 opciones). Se emparejan (no se duplican),
  se renombran y el rollback no los borra. El grupo no se toca.
- **Clientes:** 0. Sin reglas de unicidad. Triggers: `updated_at` (solo UPDATE) e historial de cambios.
- **Insumos:** 1 (producto terminado, no choca con la lista). Almacén principal «Almacen Principal». La regla de
  clases ya acepta `supply`. Inventario en modo `advanced`.
- Columnas de foto `image_url` / `image_path` y tablas de combos: existen.

## Orden para correr (SQL Editor de Supabase)

1. **`00_diagnostico.sql`**: solo lee. Sale el negocio, impuestos, áreas de comanda, catálogo, clientes (columnas,
   reglas y triggers de la tabla), combos e insumos (almacenes, regla de clases, triggers). **Pasar el resultado
   antes de seguir.**
2. **`IMPORT_F20CD0D2.sql`**: los 63 productos de venta. Reporte de 19 filas, todas ✓. Todo o nada.
3. **`IMPORT_INSUMOS_F20CD0D2.sql`**: los 24 insumos. Reporte con una fila por insumo. Todo o nada.
4. **`IMPORT_CLIENTES_1_de_5.sql` … `IMPORT_CLIENTES_5_de_5.sql`**: en orden, una por una. Cada parte es todo o
   nada.
5. Todos se pueden volver a correr sin duplicar. Rollbacks: `99_rollback.sql` (productos; aborta si algo se
   vendió), `99_rollback_insumos.sql` (aborta si un insumo ya tiene compras, movimientos, recetas o existencia) y
   `99_rollback_clientes.sql` (aborta si algún cliente ya se usó en cualquier tabla con `customer_id`).

## Cómo se arma

- Productos e insumos: `catalogo.py` (`CARTA` e `INSUMOS`) + `_tpl_*.sql` → `python3 build.py`. Las plantillas de
  productos vienen de `import_a8d229b0` (Edgar's). Las de insumos son nuevas: crean el insumo como la app
  (`InventoryRepository.createItem`).
- Clientes: el PDF es una tabla ancha partida en 3 bandas de columnas que corren seguidas (la 2.ª y la 3.ª empiezan a
  mitad de página). `parse_clientes.py` lee las coordenadas (`pdftotext -bbox`) y las une por número de fila: las 3
  bandas dan 11,453 filas exactas. Las líneas partidas (razón social o edificio largos) son continuación de la fila
  de arriba. Después `python3 clientes.py` arma las partes.
- **Datos personales:** `fuente/clientes.csv`, `IMPORT_CLIENTES_*.sql` y `revision_clientes.csv` están en
  `.gitignore`. No se suben al repo.

## Decisiones (productos)

- **Sin fotos.** El zip `PRODUCTOS` traía 14 fotos de empanadas «Fritufina»; el usuario confirmó (10/11) que no
  van. No se carga ninguna foto ni empanada.
- **Precio:** los 7 precios del archivo (Local, Domicilio, Mesa, Barra, Terraza, Online) son iguales en todas las
  filas. Se carga ese.
- **Impuestos:** ITBIS 18% incluido, sin Ley (`con_ley=False`).
- **Áreas:** todo a la Cocina (la única que hay).
- **Categorías** con el esquema que el negocio ya usa (por tamaño): Familiar y Bebidas (existen; se respetan su
  nombre y posición) + Personal (3), Grande (4), Pedazos (5), Helados (6), Delivery (7). El orden se cambia en la app.
- **«Familiar Pepperonni»** estaba a $600; el archivo dice $650 (como todas las familiares de 650). Queda a $650.
- **No se carga** «SUBSIDIO FECHA VIGENTE» (código FACTURA, RD$56,644.72): no es un producto.
- **Nombres corregidos:** Pepperony/Pepperonny → Pepperoni; FAMILAR → Familiar; Salchica → Salchicha; CERVILLETAS →
  Servilletas; «GRANDE SALCHICHA» → Grande Salchicha Italiana. Las paletas (PALSAB*) van como «Paleta Uva»… para no
  chocar con el refresco «Uva 400». El nombre del archivo sirve para emparejar con un producto que ya exista.

## Decisiones (insumos)

- El usuario (10/11): las familias TARTA e INGRED/DESECH «van a insumos», no a la venta.
- 24 insumos: 16 de cocina (`simple`: masas, embutidos, quesos, pollo, salsa, condimentos) y 8 gastables (`supply`:
  cajas, fundas, servilletas, platos). Si la base no acepta todavía la clase gastable (mig 20260930_0051), quedan
  como `simple` y el reporte lo marca.
- sku = código del sistema anterior. Unidad «unidad» (lo que pone la app); el nombre dice la presentación. El dueño
  ajusta la unidad o la equivalencia al armar recetas.
- **Costo = el precio del archivo**, como referencia; la primera compra lo reemplaza (costo = último precio).
- Existencia 0 en el almacén principal, como la app. No mueve stock.
- **Dos «SALCHICHA ITALIANA»**: el usuario (10/11) dijo «la más cara». Va solo SALITA (RD$1,200); SALCITAL (RD$1,100)
  no se carga.
- Un insumo que ya esté en el negocio con el mismo nombre no se toca (el reporte muestra su costo y clase).

## Decisiones (clientes)

- Una fila = un cliente. El mismo código con 2 personas y 2 teléfonos son 2 clientes.
- Teléfono solo si es RD de 10 dígitos. RNC/cédula solo con 9 u 11 dígitos: el PDF corta la columna y 60 cédulas
  salen con 10. Lo incompleto va a las notas, no al campo.
- Razón social → `legal_name`. «CALLE NO EXISTENTE» no es dirección.
- Notas: «Sistema anterior: cód. … · N pedidos · cliente desde … · última compra …». El rollback reconoce la carga
  por ese comienzo.
- No se cargan 10 filas sin ningún dato y 6 repetidas (mismo nombre, teléfono y RNC).
- Ya en el negocio = mismo nombre (sin acentos ni mayúsculas) y mismo teléfono (solo dígitos): no se duplica.
- **Historial de cambios:** cada parte hace `set local "request.path" = '/rpc/fn_seed_import_clientes_f20cd0d2'`.
  `fn_change_history_record` ignora lo que siembra el sistema (`/rpc/fn_seed_`); sin esto anotaría 11,437 «cliente
  creado» sin usuario. Solo vale dentro de la transacción de la parte.

## Pendiente del dueño

- **Combos:** precio y contenido de cada uno de los 18. El PDF de ofertas trae nombre y vigencia, con precio 0,00.

## Ensayo local (10/11/2026, Postgres 15, puerto 5462)

- `ensayo/run_tests.sh` (productos): S0–S11 como en Edgar's. 19/19 ✓ en negocio vacío, re-corrida, rollback y
  re-import, catálogo previo, Cocina apagada y variante con Ley. Aborta sin escribir con sin ITBIS, con Ley pedida y
  sin Ley, y con la Ley por orden encendida. Sin áreas: crea Cocina sin impresora (18/19 hasta vincularla).
  **S12 = copia de prod**: 19/19 ✓, 63 productos (2 ya existían), 7 categorías sin vacías, «Ingredietes» sigue en la
  pizza, menú «Principal». El rollback borra los 61 de la carga y deja los 2 hechos a mano (con su nombre nuevo).
- `ensayo/run_insumos.sh`: con un «POLLO» previo crea 23 y no toca ese; re-corrida crea 0; sin la clase gastable
  quedan `simple` (✗ en el reporte); sin almacenes los crea sin existencia (✗); dos «Pollo» previos → aborta;
  rollback aborta con un movimiento o existencia y si no, borra solo los de la carga.
- `ensayo/run_clientes.sh`: 5 partes, 11,436 cargados + 1 que ya existía (mismo tel. con guiones). Re-corrida carga
  0. Rollback aborta si un cliente está en `fiscal_documents`; sin uso borra solo los de la carga. C6: con un trigger
  igual al del historial, la carga deja 0 filas y un cliente creado aparte sí se anota.
