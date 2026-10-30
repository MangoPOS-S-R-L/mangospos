# Carga del catálogo: BOSS LIQUOR (5e5b2fb6)

- **Negocio:** `5e5b2fb6-04cf-482c-adbf-4fa6418977c6`, BOSS LIQUOR.
- **Fuente:** `Reporte de Productos boss.pdf` (28/10/2026), copiado tal cual en `_fuente.pdf`.
  Es el reporte "INVENTARIO DE PRODUCTOS" del sistema anterior: 371 productos con código, nombre,
  existencia, costo, precio y mínimo. No trae categorías ni impuestos. El "Costo del Inventario"
  del pie es RD$1,716,116.00, y el generador comprueba que la suma cuadra al centavo.

## Diagnóstico de prod (28/10/2026)

- Un solo impuesto, ITBIS 18%, sin Ley: se confirma que va solo con ITBIS. Hay un menú, PRINCIPAL, y la
  bodega es Almacen Principal. `inventory_mode = basic` y `service_fee_enabled = false`.
- **Cocina ENCENDIDA y sin ninguna área de comanda: así la carga aborta** (ensayo S14).
  Antes de correrla hay que **apagar Cocina** en Ajustes de la app, que es lo que corresponde a una
  licorería (ensayo S15: 16/16 ✓). La otra opción es crear el área "Barra" con su impresora (S16).
- Ya existía **PALICHIP** (barcode `7462810126043`, con ventas) en la categoría **PICADERA**, en la
  posición 1. Es la PALI CHIPS del reporte, así que se actualiza y conserva su nombre. Los snacks van
  a PICADERA en lugar de a una categoría nueva. Su sku está en `EXISTENTES`, y por eso el rollback no
  la borra.

## Cómo se corre

1. **`00_diagnostico.sql`**: solo lee. Pégalo en el SQL Editor y pásame el resultado.
2. **`IMPORT_COMPLETO.sql`**: pégalo entero y dale Run. Al final sale un reporte de 16 filas y
   todas deben decir ✓. Si algo no cuadra, aborta y no escribe nada.
3. (`99_rollback.sql`): la deshace. Aborta si algo ya se vendió o ya tuvo movimientos.
4. Después de la carga, cada caja tiene que volver a bajar el catálogo antes de escanear sin internet.

Los `.sql` y `catalogo_revision.csv` se generan con `python3 build_import_5e5b2fb6.py`, a partir
de `_fuente.pdf` y las plantillas `_tpl_*.sql`. **Para cambiar un nombre, una categoría o un
código, edita el `.py` y vuelve a correr el build.**

## Qué carga

| | |
|---|---|
| Productos | 371, todos activos, en 14 categorías: 13 nuevas (Cervezas, Ron, Whisky, Vodka, Tequila, Ginebra, coñac y licores, Vinos y espumantes, Premezclados, Refrescos y energizantes, Jugos y mezcladores, Aguas, Hielo y desechables, Otros) y PICADERA, la que ya existía, para los snacks. Las categorías se asignan por palabra clave |
| Impuesto | ITBIS 18% **incluido** (`inclusive`), sin Ley: el cliente paga lo mismo que antes |
| Códigos | 352 con código de barras; los 371 llevan `sku`, que la pistola también lee |
| Inventario | Link directo 1:1 para los 371. 350 con existencia inicial: 5,292 u y RD$1,716,116.00 a costo, en la bodega de la que descuenta la venta. `allow_negative_sale = true`. `inventory_mode` pasa de `none` a `basic` |
| Mínimo | 244 insumos con el "Mín:" del reporte en `min_stock`, para la alerta de stock bajo |
| Área | Cocina apagada: ninguna. Cocina encendida: `bar`/`barra`, o la única área activa. Si no, aborta |

## Decisiones (defaults míos, por confirmar)

- **ITBIS 18% incluido, sin Ley 10%.** El diagnóstico lo confirma: el negocio solo tiene ITBIS.
- **9 códigos compartidos por dos productos.** El código de barras se queda con la botella suelta
  o con el producto que tiene existencia. El otro producto entra con un sku propio y sin código de barras:

  | Con código de barras | Con sku propio |
  |---|---|
  | ONE PEQUEÑA `74601325` | CUBETAZO ONE `74601325-CUBETAZO` |
  | PRESIDENTE LIGHT PEQUEÑA `74621774` | CUBETAZO PRESIDENTE LIGHT Y NORMAL `74621774-CUBETAZO` |
  | BRUGAL DOBLE RESERVA 700 ML `7460855233498` | OFERTA +MOTTS 32 ONZA `…-OFERTA` |
  | TEQUILA EL JIMADOR REPOSADO `744607002295` | SHOT DE TEQUILA EL JIMADOR `…-SHOT` |
  | BARCELO BLANCO AÑEJADO 1000 ML `7461323129565` | RON BARCELO BLANCO AÑEJO `…-B`: su costo es 3,900 = 6 × 650, ¿una caja de 6? |
  | RON BARCELO GRAN AÑEJO `7461323129541` | RON BARCELO `…-B` |
  | MAMAJUANA BACANAL PREMIUM `658325189155` | BACANAL 700ML `…-B`: ¿está repetido? |
  | VASO FOAM 12 ONZA `7468572211201` | VASO FON CON HIELO `…-B` |
  | VINO CARLOS RED `085000006986` | VINO CARLOS ROSSI RED `…-B` |

- **Combos con existencia propia.** Los cubetazos, la OFERTA y el SHOT conservan su existencia,
  igual que en el sistema anterior. Venderlos **no** descuenta las cervezas ni la botella. Más
  adelante se pueden convertir en combos con receta.
- **6 Barceló con el QR de la botella** como código (`HTTPÑ--WWW.RONBARCELO.COM`: la pistola leyó el QR
  con el teclado en español). Entran sin código de barras, como `BARCELO-QR-1` a `-6`.
- **4 códigos internos** (`ENIQUILLO`, `WCR08`, `6L280007`, `2SSB1902`) entran solo como sku.
- **11 códigos UPC-E** de 8 dígitos que empiezan en 0 (Perrier, Canada Dry ×3, Blue Moon, Coors ×2,
  Clamato, Motts, Michelob y Miller) entran tal cual. Todos validan como UPC-E. Si una pistola nueva
  los expande a 12 dígitos, no se van a encontrar.
- **61 nombres corregidos**: CHIVA → CHIVAS, ABSOLUDT → ABSOLUT, MICHELOD → MICHELOB, GRANBERRY → CRANBERRY,
  "37.5 ML" → "375 ML", BUCHANAN'S, JACK DANIEL'S… La lista completa está en `catalogo_revision.csv`
  (columna `nombre_reporte`). SOMETHING ESPECIAL y VINO CARLOS ROSI RED se quedan como vienen: corregidos,
  quedarían con el mismo nombre que otro producto de otro precio.
- **9 precios al peso entero**: 500.50 → 500 (como sus hermanos CARLOS ROSSI a 500), 600.30 → 600,
  75.02 → 75, 25.05 → 25, 200.20 → 200, 1150.32 → 1150 y 61.60 → 62.

## Para revisar con el dueño (no frenan la carga)

- **`031200342430` se llama "607766167246"** en el reporte. ¿Qué producto es? El prefijo es Ocean Spray.
  Cuesta $400.
- **Nombres repetidos con otro precio** (la caja muestra el precio en el botón): DEWARS ×3, VODKA ERISTOFF ×3,
  VODKA GREY GOOSE ×3, JP CHENET ×2, PONCHE CREMA DE ORO ×2, CERVEZA COORS LIGHT ×2, RON BARCELO ×2.
  Conviene ponerles el tamaño.
- **Categorías adivinadas**: 911, CHERRY, PETIT GRANDE, KINGS PRIDE, y VALE y LUXUS como cervezas.
- **MANI CON PASA** viene con costo 0 y entra sin costo.

## Ensayo local (28/10/2026)

`ensayo/run_tests.sh` corre contra Postgres 15 por TCP (puerto 5461 por defecto) con `ensayo/stub.sql`,
la copia del stub de 007 con este negocio. La cabecera del script explica cómo arrancar el servidor.

| Escenario | Resultado |
|---|---|
| S0 Diagnóstico | Una tabla, no escribe |
| S1 Tienda vacía, cocina apagada | 371 productos, 14 categorías, 371 insumos, 350 existencias (5,292 u), 244 mínimos, 371 con ITBIS. **16/16 ✓** |
| S2 Re-corrida | 0 nuevos y 371 actualizados; no duplica ni vuelve a sumar existencia. 16/16 ✓ |
| S3 Rollback y re-import | Queda en 0 y vuelve a 371. 16/16 ✓ |
| S5 Cocina encendida con `bar` y `cocina` | Todo a `bar`. Solo sale ✗ en "impresoras", que es lo esperado |
| S10 Catálogo previo: Presidente a mano (con barcode, Ley, insumo con 50 u y una venta) y Dasani (con sku y sin movimientos) | Los dos se actualizan sin renombrarse y pierden la Ley. Presidente **conserva su stock** (sale un aviso y ✗ en las filas 8 a 10, que es lo esperado). Dasani recibe sus 25 u. El rollback aborta por la venta |
| S12 Venta después de la carga | El rollback aborta. La re-corrida no avisa ni suma: 16/16 ✓ |
| S13 `inventory_mode = 'advanced'` | Se respeta |
| S4, S6–S9, S11: cocina encendida sin área, sin ITBIS, `service_fee_enabled`, dos menús, sin bodega, barcode repetido en dos productos | **Aborta sin escribir nada** |
| S14 Réplica de prod tal cual: Cocina encendida y sin áreas | Aborta sin escribir nada |
| S15 Réplica de prod con Cocina apagada | 370 nuevos y PALICHIP actualizado (queda en PICADERA con su nombre). 16/16 ✓. El rollback borra los 370 y deja PALICHIP y PICADERA |
| S16 Réplica de prod con el área Barra | Todo a `bar`. Solo sale ✗ en impresoras |

## Lo que la carga NO hace

- No crea bodega ni áreas de comanda, y no vincula impresoras.
- No renombra productos que ya existían ni reactiva los que se apagaron.
- El rollback no regresa `inventory_mode` a `none`, no borra el menú y no deshace el `min_stock`
  puesto a insumos que ya existían.
- Si el diagnóstico muestra productos que ya existían (sección 3), pon sus sku en `EXISTENTES` del `.py`
  y regenera, para que el rollback no los borre.
