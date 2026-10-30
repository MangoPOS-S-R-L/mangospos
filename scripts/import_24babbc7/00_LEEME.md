# Carga de bebidas: RIQA

Negocio: `24babbc7-5d00-4c99-85d5-203825f8e33c`
Fuente: `~/Downloads/riqa_bebidas.csv` del sistema anterior (2026-10-22), copiado tal cual en `_fuente.csv`. Trae 42 renglones con código, costo y precio, todos en la categoría BEBIDAS.

## Cómo se corre

1. **`00_diagnostico.sql`**: solo lee y devuelve una tabla. Lo importante: que haya **un ITBIS 18% y una Ley 10%** activos (sección 2), el área del bar con su impresora (sección 3) y si el catálogo ya tiene alguno de estos tragos (sección 6, y la 7 para ver los que tengan otro nombre).
2. **`IMPORT_COMPLETO.sql`**: pégalo entero en el SQL Editor y dale Run. Al final sale un reporte de 13 filas.
3. (`99_rollback.sql`): borra los tragos de la carga y la categoría si queda vacía. Aborta si alguno ya se vendió.

Los tres `.sql` y `catalogo_revision.csv` se generan con `python3 build_import_24babbc7.py` a partir de `catalogo.py` y de las plantillas `_tpl_*.sql`. **Para cambiar un precio o un nombre, edita `catalogo.py` y vuelve a correr el build.**

## Qué carga

41 tragos en **BEBIDAS**, todos al **bar**, con **ITBIS 18% + Ley 10% incluidos** (`inclusive`). El código del sistema viejo (ART00141…) queda como SKU.

- **Precios:** 34 de los 41 son base × 1.28 exacto (APEROL 350 × 1.28 = 448.00), así que el CSV ya trae el precio final con los dos impuestos. Cargados `inclusive`, el cliente paga lo mismo que antes: APEROL $448 = base 350 + ITBIS 63 + Ley 35.
- **Costos:** vienen todos en 0, así que no se cargan. Si un producto ya existía, su costo no se toca.
- Si un producto ya existe (por SKU o por nombre), se actualizan su precio, su categoría, sus impuestos y su área. Su nombre solo cambia si es el nombre mal escrito del CSV.

## Decisiones

**Usuario (2026-10-22):** los impuestos están incluidos en el precio del CSV. Por eso va `inclusive` con ITBIS + Ley.

Defaults míos, por confirmar:

- **ART00338 TEQUILA SUNRISE MIMOSA no se carga.** Está repetido, con el 448 en la columna del costo y sin precio. Se carga ART00340, que tiene el mismo nombre y precio 448.
- **500.01 → 500.00** (EL INDIO RIQA, ORGASMO RIQA) y **379.99 → 380.00** (TEQUI MULE, TEQUILA SUNRISE). El sistema viejo guardaba la base y redondeaba al centavo.
- **10 nombres corregidos:**
  - CAIPIRINA → CAIPIRINHA
  - LOND ISLANG → LONG ISLAND
  - MANHATAN → MANHATTAN
  - MARGARITA FROZZEN → FROZEN (×3)
  - OLD FASHION → OLD FASHIONED
  - PINA COLADA → PIÑA COLADA (×2)
  - SPICY WATERMELOM → SPICY WATERMELON
- Se quedan como vienen: TEQUI MULE, SANTO LIBRE, SANGRIA TINTA y los tragos de la casa (RIQA, RIQA SOUR, EL INDIO RIQA…).

## Diagnóstico de prod (2026-10-22)

- **RIQA FOOD** (Restaurante): `service_fee_enabled=false` y la cocina encendida.
- ITBIS 18% e impuesto «Ley» 10.0%, los dos sin `is_service_fee`. La Ley está apagada para llevar y para delivery: es configuración del dueño y se respeta.
- BAR (`bar`) y COCINA con 1 impresora cada una, y un solo menú, PRINCIPAL.
- El catálogo solo tiene CERVEZAS (posición 0) con HEINEKEN $250 inclusive. Ninguno de los 41 tragos existía, así que `EXISTENTES` queda vacío.
- **S15** del ensayo replica este estado: 13/13 ✓. BEBIDAS se crea en la posición 30, después de CERVEZAS, y el rollback deja intacta la HEINEKEN.

## Cómo escoge el área

- **Bar:** usa un área activa con code `bar`/`barra` (o con ese nombre). Si no hay, reactiva una apagada o crea "Bar" (`bar`) sin impresora. Esa última sale ✗ en la fila 10 del reporte hasta que le vincules la impresora en la app.
- Si la cocina está apagada en Ajustes, los tragos quedan sin área.

## Aborta sin tocar nada si…

- no hay exactamente un ITBIS 18% activo, o exactamente una Ley 10% activa;
- la Ley tiene `is_service_fee = true`, o la Ley por orden (`service_fee_enabled`) está encendida, porque se cobraría doble;
- un renglón cae en dos productos del catálogo, o un producto cae en dos renglones;
- un producto tiene el SKU de la lista pero otro nombre;
- hay más de un menú activo.

## Ensayo local (2026-10-22)

`ensayo/run_tests.sh` corre en PG15 (puerto 5453) con `ensayo/stub.sql`. La cabecera del script explica cómo arrancar el servidor. Escenarios:

- **S1**, negocio vacío con ITBIS + Ley: 41 tragos y 12 ✓. El único ✗ es la impresora del Bar recién creado. ART00338 no entra.
- **S2**, re-corrida: no duplica nada.
- **S3**, rollback y re-import: funciona.
- **S4**, con una venta: el rollback aborta.
- **S5**, con catálogo previo (BARRA `barra` con impresora, "Bebidas" en posición 3, "Lond Islang" vendido en COCTELES con área de cocina, "Aperol" sin SKU con costo 120 y un impuesto extra, y un "Mojito" fuera de la lista): **13/13 ✓**.
  - "Lond Islang" se renombra a LONG ISLAND y pasa a Bebidas y al bar.
  - "Aperol" conserva su nombre y su costo de 120, y pierde el impuesto extra.
  - El Mojito no se toca.
- **S6** (sin Ley), **S7** (Ley con `is_service_fee`), **S8** (Ley por orden), **S9** (dos menús), **S10** (dos "Negroni"), **S12** (SKU usado por otro producto) y **S13** (dos ITBIS): aborta.
- **S11**, cocina apagada: sin áreas, 13/13.
- **S14**, Bar apagado con impresora: lo reactiva y lo usa, 13/13.

## Después de la carga

- Si el diagnóstico muestra tragos que ya existían (sección 6), pon sus códigos en `EXISTENTES` de `catalogo.py` y vuelve a correr el build, para que el rollback no los borre.
- Vincular la impresora al Bar si la carga lo creó.
- Venta de prueba: un APEROL. La comanda debe salir por el BAR y la factura debe cobrar $448 con ITBIS y Ley incluidos.

---

# Fase 2: comida, bebidas y botellas (todo lo que falta)

Fuentes del sistema anterior (2026-10-22), copiadas tal cual:
- `_fuente_productos.csv` (`~/Downloads/productos.csv`), 183 renglones;
- `_fuente_alimentos_botellas.csv` (`~/Downloads/riqa_alimentos_botellas.csv`), 77 renglones.

Las dos solo traen BEBIDAS o ALIMENTOS como categoría.

## Cómo se corre

1. (`00_diagnostico_fase2.sql`): es opcional, porque el diagnóstico del 22-oct ya está. Sirve para ver si cambió algo.
2. **`IMPORT_FASE2.sql`**: pégalo entero en el SQL Editor y dale Run. Da igual si la fase 1 ya corrió o no. Al final sale un reporte de 17 filas.
3. (`99_rollback_fase2.sql`): borra los productos de la fase 2 y las categorías que queden vacías. No toca los 41 tragos ni la HEINEKEN, y aborta si alguno ya se vendió.

Los `.sql` y `catalogo_fase2_revision.csv` se generan con `python3 build_fase2_24babbc7.py` a partir de `catalogo_fase2.py`. **Para cambiar un precio, un nombre o una categoría, edita `catalogo_fase2.py`.**

## Qué carga

259 productos con **ITBIS + Ley incluidos**: 91 de comida (a la COCINA) y 168 bebidas (al BAR). Los 9 costos que trae el CSV se cargan; en el resto el costo no se toca.

| Categoría | # | Área | | Categoría | # | Área |
|---|---|---|---|---|---|---|
| ENTRADAS | 12 | cocina | | CERVEZAS (ya existía) | 26 | bar |
| SHAWARMAS Y GYROS | 25 | cocina | | BEBIDAS (los 4 mojitos) | 4 | bar |
| AREPAS | 13 | cocina | | GIN TONIC | 10 | bar |
| CACHAPAS | 6 | cocina | | TRAGOS DE RON / WHISKY / VODKA | 9 / 10 / 5 | bar |
| PATACONES | 4 | cocina | | LICORES Y DIGESTIVOS | 5 | bar |
| HAMBURGUESAS | 6 | cocina | | SHOTS | 12 | bar |
| ALITAS | 5 | cocina | | BOTELLAS | 39 | bar |
| PLATOS Y BOWLS | 4 | cocina | | VINOS Y ESPUMANTES | 12 | bar |
| PARRILLA | 10 | cocina | | REFRESCOS Y AGUAS | 15 | bar |
| ACOMPAÑANTES | 6 | cocina | | JUGOS Y FROZEN / CAFÉ / CIGARROS | 12 / 8 / 1 | bar |

## Decisiones (defaults míos, por confirmar)

- **Categorías:** el CSV solo dice BEBIDAS o ALIMENTOS, así que las armé yo. Los mojitos van a BEBIDAS, junto a los cócteles de la fase 1. CERVEZAS conserva la posición 0 que le puso el dueño.
- **48 precios redondeados al entero:** 499.99 → 500, 2300.01 → 2300, 50.05 → 50, 75.14 → 75… Es la misma regla de la fase 1. Los exactos con centavos (360.96 = 282 × 1.28) se quedan.
- **ART00200 PLATO PABELLON no se carga:** repite a ART00036, al mismo precio.
- **KIDS BURGER pasa a ART00168B:** el sistema viejo le dio el mismo código que a GYRO MIXTO.
- **CERVEZA HEINEKEN (ART00074) es la HEINEKEN que ya existe:** se actualiza, conserva su nombre y toma el SKU.
- **57 nombres corregidos:** CASAMIGOS, AÑEJO, AÑOS, TEQUEÑOS, CIBAEÑA, SOÑANDO, CRANBERRY, ABSOLUT, SAMBUCA, BUCHANAN'S, MICHELOB ULTRA, PAULANER, BACON CHEESEBURGER, «16 ONZ»… La lista completa está en `catalogo_fase2_revision.csv`.
- **HERRADURA «RE»** venía cortado y se completó como REPOSADO.

## Dudas para el dueño (columna `duda`; se cargan todos, y si uno sobra se desactiva en la app)

- **¿Repetidos con distinto precio?**
  - SEGURA VIUDA 2816 / BOTELLA SEGURA VIUDA 2500
  - BOTELLA VINO 689 2600.96 / SIX EIGHT NINE 2500
  - BOTELLA VINO SCARLET 1500 / BOTELLA SCARLET 1600
  - BOTELLA DOUBLE BLACK 4900 / JOHNNIE DOUBLE BLACK 6000
- **¿Repetidos al mismo precio?**
  - LA VERDOLAGA / VERDOLAGA
  - TRAGO EXTRA VIEJO / TRAGO BRUGAL XV
  - BOTELLA BRUGAL EXTRA VIEJO / BOTELLA BRUGAL XV
  - BOTELLA LEYENDA / BOTELLA BRUGAL LEYENDA
  - SAN PELLEGRINO MEDIANA / PEQUEÑA
- LA EXPLOSIVA, LA RIQA DOBLE y LA VERDOLAGA van en HAMBURGUESAS por el orden del archivo.
- ¿Los FROZEN de $250 llevan alcohol?
- ¿«CIGARRO REICKY» está bien escrito?

## Ensayo local (2026-10-22)

`ensayo/run_tests_fase2.sh` usa el mismo servidor que `run_tests.sh` y parte de la réplica de prod:

- **F1**, con la fase 1 ya corrida: 259 productos, **17/17 ✓**, 24 categorías. La HEINEKEN no se duplica y BEBIDAS queda con 45.
- **F2**, re-corridas de la fase 2 y de la fase 1: no duplican nada.
- **F3**, rollback: quedan los 41 tragos y la HEINEKEN. El re-import funciona.
- **F4**, con una venta: el rollback aborta.
- **F5**, sin la fase 1: 17/17 ✓, y la fase 1 corrida después da 13/13 ✓.
- **F6**, «Coca Cola» creada a mano: se actualiza y conserva su costo.
- **F7** (dos Agua Dasani) y **F8** (dos Heineken): aborta.

## Después de la carga

- Venta de prueba: un SHAWARMA CLASICO POLLO y un AGUA DASANI. El shawarma debe salir por COCINA a $537.60 y el agua por BAR a $50, con ITBIS y Ley incluidos.
- Si sobra alguno de los repetidos, desactívalo en la app.
- Opcional: la categoría BEBIDAS quedó con los cócteles y los mojitos. Se puede renombrar a CÓCTELES en la app.
