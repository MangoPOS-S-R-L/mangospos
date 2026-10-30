-- ============================================================================
-- RIQA FOOD — CARGA DEL CATÁLOGO, FASE 2 (comida, bebidas y botellas)
-- Business 24babbc7-5d00-4c99-85d5-203825f8e33c
--
-- Fuentes: productos.csv (183) y riqa_alimentos_botellas.csv (77) del sistema
-- anterior, 22-oct-2026. La fase 1 (IMPORT_COMPLETO.sql) cargó 41 tragos.
-- Este archivo lo arma build_fase2_24babbc7.py. No lo edites a mano.
-- ============================================================================
--
-- QUÉ CARGA
--   259 productos en 24 categorías: 91 de comida (van a la COCINA) y 168 bebidas (van al BAR).
--     ENTRADAS                12  → cocina
--     SHAWARMAS Y GYROS       25  → cocina
--     AREPAS                  13  → cocina
--     CACHAPAS                 6  → cocina
--     PATACONES                4  → cocina
--     HAMBURGUESAS             6  → cocina
--     ALITAS                   5  → cocina
--     PLATOS Y BOWLS           4  → cocina
--     PARRILLA                10  → cocina
--     ACOMPAÑANTES             6  → cocina
--     BEBIDAS                  4  → bar
--     CERVEZAS                26  → bar
--     GIN TONIC               10  → bar
--     TRAGOS DE RON            9  → bar
--     TRAGOS DE WHISKY        10  → bar
--     TRAGOS DE VODKA          5  → bar
--     LICORES Y DIGESTIVOS     5  → bar
--     SHOTS                   12  → bar
--     BOTELLAS                39  → bar
--     VINOS Y ESPUMANTES      12  → bar
--     REFRESCOS Y AGUAS       15  → bar
--     JUGOS Y FROZEN          12  → bar
--     CAFÉ                     8  → bar
--     CIGARROS                 1  → bar
--   El código del sistema viejo (ART00001...) queda como SKU. Los 9 costos
--   que vienen en el CSV se cargan; el resto viene en 0 y no se toca.
--
-- PRECIOS (ITBIS 18% + LEY 10% INCLUIDOS)
--   tax_mode = 'inclusive': lo que dice la lista es lo que paga el cliente
--   (SHAWARMA CLASICO POLLO 537.60 = base 420 + ITBIS 75.60 + Ley 42).
--   48 precios con centavos de redondeo del sistema viejo van al entero:
--   499.99 → 500, 2300.01 → 2300, 50.05 → 50, 75.14 → 75...
--
-- NO SE CARGAN / CAMBIAN
--   * ART00200 PLATO PABELLON (riqa_alimentos_botellas.csv): repetido de
--     ART00036, al mismo precio.
--   * KIDS BURGER 2 UND traía ART00168, el código de GYRO MIXTO: va con
--     ART00168B.
--   * CERVEZA HEINEKEN (ART00074) es la HEINEKEN que el dueño ya creó: se
--     actualiza, conserva su nombre y toma el SKU. No se duplica.
--   * 57 nombres corregidos (CASAMIGOS, AÑEJO, AÑOS, TEQUEÑOS, CRANBERRY,
--     BACON CHEESEBURGER, 16 ONZ...). Ver catalogo_fase2_revision.csv.
--
-- CÓMO CORRERLO
--   Pega este archivo entero en el SQL Editor de Supabase y dale Run. Da
--   igual si la fase 1 ya corrió o no. La tabla que sale al final es el
--   reporte: todas las filas deben decir ✓.
--
-- TODO O NADA
--   Va en UNA transacción. Primero comprueba todo (negocio, ITBIS, Ley, menú,
--   áreas, choques con el catálogo actual) y después, antes del commit,
--   verifica los productos uno por uno. Si algo no cuadra lanza excepción y
--   REVIERTE ENTERO.
--
-- SE PUEDE RE-CORRER
--   Empareja por SKU (el código) o por nombre (el corregido, el del CSV o el
--   alias), sin mayúsculas ni tildes. El que ya existe se ACTUALIZA (precio,
--   categoría, impuestos, área y costo si el CSV lo trae) y el que falta se
--   INSERTA.
--
-- IMPUESTOS
--   menu_item_taxes es la ÚNICA fuente del impuesto por producto. Cada
--   producto queda con ITBIS 18% + Ley 10% y nada más. Aborta si la Ley tiene
--   is_service_fee = true o si la Ley por orden (service_fee_enabled) está
--   encendida: se cobraría DOBLE.
--
-- ÁREAS DE COMANDA (cómo las escoge)
--   * cocina apagada en Ajustes (kitchen_enabled = false): ninguna;
--   * COCINA: un área activa con code cocina / kitchen / kitchen_hot / comida
--     (o que se llame así); si no, reactiva una apagada, o CREA "Cocina"
--     (code `cocina`) SIN impresora;
--   * BAR: un área activa con code bar / barra (o que se llame así); si no,
--     reactiva una apagada, o CREA "Bar" (code `bar`) SIN impresora;
--   * nunca usa las áreas de sistema (cashier, fiscal, cash_close).
--   Escribe LOS DOS mecanismos: menu_item_print_areas (N:M) y el legacy
--   menu_items.print_area_code, que fn_add_item_from_menu copia al
--   order_item.
--
-- MENÚ
--   Se reusa el menú activo que hay; si no hay ninguno se crea "Menú
--   Principal"; si hay más de uno, ABORTA.
-- ============================================================================

begin;

-- Nombre normalizado: sin mayúsculas, sin tildes, sin espacios repetidos.
create or replace function pg_temp.norm(t text) returns text
language sql immutable as $f$
  select translate(lower(regexp_replace(btrim(t), '\s+', ' ', 'g')),
                   'áéíóúüñÁÉÍÓÚÜÑ', 'aeiouunaeiouun')
$f$;

-- ---------------------------------------------------------------------------
-- 0) La lista. Tablas temporales de la sesión: el reporte de abajo las usa.
-- ---------------------------------------------------------------------------

drop table if exists _rf_categorias;
create temp table _rf_categorias (
  name     text not null,
  posicion int  not null,
  area     text not null check (area in ('cocina', 'bar'))
);

insert into _rf_categorias (name, posicion, area) values
  ('ENTRADAS', 10, 'cocina'),
  ('SHAWARMAS Y GYROS', 11, 'cocina'),
  ('AREPAS', 12, 'cocina'),
  ('CACHAPAS', 13, 'cocina'),
  ('PATACONES', 14, 'cocina'),
  ('HAMBURGUESAS', 15, 'cocina'),
  ('ALITAS', 16, 'cocina'),
  ('PLATOS Y BOWLS', 17, 'cocina'),
  ('PARRILLA', 18, 'cocina'),
  ('ACOMPAÑANTES', 19, 'cocina'),
  ('BEBIDAS', 30, 'bar'),
  ('CERVEZAS', 31, 'bar'),
  ('GIN TONIC', 32, 'bar'),
  ('TRAGOS DE RON', 33, 'bar'),
  ('TRAGOS DE WHISKY', 34, 'bar'),
  ('TRAGOS DE VODKA', 35, 'bar'),
  ('LICORES Y DIGESTIVOS', 36, 'bar'),
  ('SHOTS', 37, 'bar'),
  ('BOTELLAS', 38, 'bar'),
  ('VINOS Y ESPUMANTES', 39, 'bar'),
  ('REFRESCOS Y AGUAS', 40, 'bar'),
  ('JUGOS Y FROZEN', 41, 'bar'),
  ('CAFÉ', 42, 'bar'),
  ('CIGARROS', 43, 'bar')
;

drop table if exists _rf_productos;
create temp table _rf_productos (
  code        text not null,
  name        text not null,
  nombre_csv  text not null,
  alias       text not null,
  categoria   text not null,
  price       numeric(12,2) not null,
  cost        numeric,
  posicion    int not null
);

insert into _rf_productos (code, name, nombre_csv, alias, categoria, price, cost, posicion) values
  ('ART00006', 'AROS DE CEBOLLA', 'AROS DE CEBOLLA', '', 'ENTRADAS', 294.40, null, 1),
  ('ART00001', 'CHICKEN NUGGETS', 'CHICKEN NUGGETS', '', 'ENTRADAS', 352.00, null, 2),
  ('ART00002', 'FALAFEL', 'FALAFEL', '', 'ENTRADAS', 243.20, null, 3),
  ('ART00003', 'HUMMUS', 'HUMMUS', '', 'ENTRADAS', 243.20, null, 4),
  ('ART00216', 'HUMMUS Y CARNE', 'HUMMUS Y CARNE', '', 'ENTRADAS', 384.00, null, 5),
  ('ART00145', 'MINI PATACON MIXTO', 'MINI PATACON MIXTO', '', 'ENTRADAS', 320.00, null, 6),
  ('ART00099', 'MINI PATACON POLLO', 'MINI PATACON POLLO', '', 'ENTRADAS', 320.00, null, 7),
  ('ART00280', 'MONTADITOS', 'MONTADITOS', '', 'ENTRADAS', 320.00, null, 8),
  ('ART00057', 'QUIPES POLLO', 'QUIPES POLLO', '', 'ENTRADAS', 243.20, null, 9),
  ('ART00279', 'QUIPES POLLO Y RES', 'QUIPES POLLO Y RES', '', 'ENTRADAS', 243.20, null, 10),
  ('ART00005', 'QUIPES RES', 'QUIPES RES', '', 'ENTRADAS', 243.20, null, 11),
  ('ART00004', 'TEQUEÑOS', 'TEQUENOS', '', 'ENTRADAS', 320.00, null, 12),
  ('ART00168', 'GYRO MIXTO', 'GYRO MIXTO', '', 'SHAWARMAS Y GYROS', 608.00, null, 1),
  ('ART00016', 'GYRO POLLO', 'GYRO POLLO', '', 'SHAWARMAS Y GYROS', 608.00, null, 2),
  ('ART00166', 'GYRO RES', 'GYRO RES', '', 'SHAWARMAS Y GYROS', 608.00, null, 3),
  ('ART00010', 'SHAWARMA CARNIVORO', 'SHAWARMA CARNIVORO', '', 'SHAWARMAS Y GYROS', 665.60, null, 4),
  ('ART00009', 'SHAWARMA DE LA CASA', 'SHAWARMA DE LA CASA', '', 'SHAWARMAS Y GYROS', 627.20, null, 5),
  ('ART00304', 'SHAWARMA DE LA CASA MIXTO', 'SHAWARMA DE LA CASA MIXTO', '', 'SHAWARMAS Y GYROS', 627.20, null, 6),
  ('ART00013', 'SHAWARMA FALAFEL/CARNE MIXTO', 'SHAWARMA FALAFEL/CARNE MIXTO', '', 'SHAWARMAS Y GYROS', 633.60, null, 7),
  ('ART00164', 'SHAWARMA FALAFEL/CARNE POLLO', 'SHAWARMA FALAFEL/CARNE POLLO', '', 'SHAWARMAS Y GYROS', 633.60, null, 8),
  ('ART00156', 'SHAWARMA FALAFEL/CARNE RES', 'SHAWARMA FALAFEL/CARNE RES', '', 'SHAWARMAS Y GYROS', 633.60, null, 9),
  ('ART00012', 'SHAWARMA FULL CRISPY', 'SHAWARMA FULL CRISPY', '', 'SHAWARMAS Y GYROS', 627.20, null, 10),
  ('ART00169', 'SHAWARMA HABIBI DE CERDO', 'SHAWARMA HABIBI DE CERDO', '', 'SHAWARMAS Y GYROS', 620.80, null, 11),
  ('ART00126', 'SHAWARMA HABIBI MIXTO', 'SHAWARMA HABIBI MIXTO', '', 'SHAWARMAS Y GYROS', 620.80, null, 12),
  ('ART00011', 'SHAWARMA HABIBI POLLO', 'SHAWARMA HABIBI POLLO', '', 'SHAWARMAS Y GYROS', 620.80, null, 13),
  ('ART00127', 'SHAWARMA HABIBI RES', 'SHAWARMA HABIBI RES', '', 'SHAWARMAS Y GYROS', 620.80, null, 14),
  ('ART00014', 'SHAWARMA ONION', 'SHAWARMA ONION', '', 'SHAWARMAS Y GYROS', 620.80, null, 15),
  ('ART00015', 'SHAWARMA VEGANO', 'SHAWARMA VEGANO', '', 'SHAWARMAS Y GYROS', 614.40, null, 16),
  ('ART00132', 'SHAWARMA CLASICO MIXTO', 'SHAWARMA CLASICO MIXTO', '', 'SHAWARMAS Y GYROS', 537.60, null, 17),
  ('ART00007', 'SHAWARMA CLASICO POLLO', 'SHAWARMA CLASICO POLLO', '', 'SHAWARMAS Y GYROS', 537.60, null, 18),
  ('ART00230', 'SHAWARMA CLASICO RES', 'SHAWARMA CLASICO RES', '', 'SHAWARMAS Y GYROS', 537.60, null, 19),
  ('ART00232', 'SHAWARMA OCCIDENTAL CERDO', 'SHAWARMA OCCIDENTAL CERDO', '', 'SHAWARMAS Y GYROS', 537.60, null, 20),
  ('ART00229', 'SHAWARMA OCCIDENTAL MIXTO', 'SHAWARMA OCCIDENTAL MIXTO', '', 'SHAWARMAS Y GYROS', 537.60, null, 21),
  ('ART00008', 'SHAWARMA OCCIDENTAL POLLO', 'SHAWARMA OCCIDENTAL POLLO', '', 'SHAWARMAS Y GYROS', 537.60, null, 22),
  ('ART00231', 'SHAWARMA OCCIDENTAL RES', 'SHAWARMA OCCIDENTAL RES', '', 'SHAWARMAS Y GYROS', 537.60, null, 23),
  ('ART00022', 'PITA CHEESE MIXTO', 'PITA CHEESE MIXTO', '', 'SHAWARMAS Y GYROS', 480.00, null, 24),
  ('ART00021', 'PITA CHEESE POLLO', 'PITA CHEESE POLLO', '', 'SHAWARMAS Y GYROS', 448.00, null, 25),
  ('ART00325', 'AREPA CHISPA', 'AREPA CHISPA', '', 'AREPAS', 448.00, null, 1),
  ('ART00032', 'AREPA CIBAEÑA', 'AREPA CIBAENA', '', 'AREPAS', 448.00, null, 2),
  ('ART00030', 'AREPA FULL', 'AREPA FULL', '', 'AREPAS', 448.00, null, 3),
  ('ART00196', 'AREPA PABELLON', 'AREPA PABELLON', '', 'AREPAS', 448.00, null, 4),
  ('ART00033', 'AREPA RIQA', 'AREPA RIQA', '', 'AREPAS', 384.00, null, 5),
  ('ART00028', 'LLANERA', 'LLANERA', '', 'AREPAS', 448.00, null, 6),
  ('ART00190', 'PARRILLERA POLLO', 'PARRILLERA POLLO', '', 'AREPAS', 448.00, null, 7),
  ('ART00031', 'PARRILLERA RES', 'PARRILLERA RES', '', 'AREPAS', 448.00, null, 8),
  ('ART00027', 'REINA PEPIADA', 'REINA PEPIADA', '', 'AREPAS', 448.00, null, 9),
  ('ART00024', 'AREPA CATIRA', 'AREPA CATIRA', '', 'AREPAS', 371.20, null, 10),
  ('ART00026', 'AREPA DE QUESO', 'AREPA DE QUESO', '', 'AREPAS', 332.80, null, 11),
  ('ART00025', 'AREPA MIXTA', 'AREPA MIXTA', '', 'AREPAS', 371.20, null, 12),
  ('ART00023', 'AREPA PELUA', 'AREPA PELUA', '', 'AREPAS', 371.20, null, 13),
  ('ART00042', 'BIG CACHAPA', 'BIG CACHAPA', '', 'CACHAPAS', 652.80, null, 1),
  ('ART00037', 'CACHAPA CLASICA', 'CACHAPA CLASICA', '', 'CACHAPAS', 499.20, null, 2),
  ('ART00040', 'CACHAPA DE POLLO', 'CACHAPA DE POLLO', '', 'CACHAPAS', 499.20, null, 3),
  ('ART00039', 'CACHAPA DE RES', 'CACHAPA DE RES', '', 'CACHAPAS', 608.00, null, 4),
  ('ART00038', 'CACHAPA ESPECIAL', 'CACHAPA ESPECIAL', '', 'CACHAPAS', 544.00, null, 5),
  ('ART00041', 'CACHAPA MIXTA', 'CACHAPA MIXTA', '', 'CACHAPAS', 608.00, null, 6),
  ('ART00017', 'PATACON DE POLLO', 'PATACON DE POLLO', '', 'PATACONES', 480.00, null, 1),
  ('ART00018', 'PATACON DE RES', 'PATACON DE RES', '', 'PATACONES', 512.00, null, 2),
  ('ART00020', 'PATACON FULL', 'PATACON FULL', '', 'PATACONES', 512.00, null, 3),
  ('ART00019', 'PATACON MIXTO', 'PATACON MIXTO', '', 'PATACONES', 512.00, null, 4),
  ('ART00263', 'BACON CHEESEBURGER', 'BACONCHESSEBURGER', '', 'HAMBURGUESAS', 512.00, null, 1),
  ('ART00168B', 'KIDS BURGER 2 UND', 'KIDS BURGER 2 UND', '', 'HAMBURGUESAS', 384.00, null, 2),
  ('ART00162', 'LA EXPLOSIVA', 'LA EXPLOSIVA', '', 'HAMBURGUESAS', 704.00, null, 3),
  ('ART00159', 'LA RIQA DOBLE', 'LA RIQA DOBLE', '', 'HAMBURGUESAS', 627.20, null, 4),
  ('ART00167', 'LA VERDOLAGA', 'LA VERDOLAGA', '', 'HAMBURGUESAS', 800.00, null, 5),
  ('ART00278', 'VERDOLAGA', 'VERDOLAGA', '', 'HAMBURGUESAS', 800.00, null, 6),
  ('ART00269', 'ALITAS BBQ', 'ALITAS BBQ', '', 'ALITAS', 500.00, null, 1),
  ('ART00271', 'ALITAS BUFFALO', 'ALITAS BUFFALO', '', 'ALITAS', 500.00, null, 2),
  ('ART00272', 'ALITAS COREAN BBQ', 'ALITAS COREAN BBQ', '', 'ALITAS', 500.00, null, 3),
  ('ART00268', 'ALITAS HONEY MUSTARD', 'ALITAS HONEY MUSTARD', '', 'ALITAS', 500.00, null, 4),
  ('ART00273', 'ALITAS PARMESAN GARLIC', 'ALITAS PARMESAN GARLIC', '', 'ALITAS', 500.00, null, 5),
  ('ART00036', 'PLATO PABELLON', 'PLATO PABELLON', '', 'PLATOS Y BOWLS', 499.20, null, 1),
  ('ART00034', 'BOWLS ARABE', 'BOWLS ARABE', '', 'PLATOS Y BOWLS', 627.20, null, 2),
  ('ART00035', 'BOWLS VENEZOLANO', 'BOWLS VENEZOLANO', '', 'PLATOS Y BOWLS', 627.20, null, 3),
  ('ART00267', 'ENSALADA CESAR', 'ENSALADA CESAR', '', 'PLATOS Y BOWLS', 460.80, null, 4),
  ('ART00291', 'CARNE SALADA MEDIA LIBRA', 'CARNE SALADA MEDIA LIBRA', '', 'PARRILLA', 224.00, null, 1),
  ('ART00181', 'CHURRASCO 16 ONZ', 'CHURRASCO 16ONZ', '', 'PARRILLA', 1920.00, null, 2),
  ('ART00180', 'CHURRASCO 8 ONZ', 'CHURRASCO 8OZ', '', 'PARRILLA', 1280.00, null, 3),
  ('ART00194', 'FLAP MEAT 16 ONZ', 'FLAP MEAT 16ONZ', '', 'PARRILLA', 2304.00, null, 4),
  ('ART00195', 'FLAP MEAT 8 ONZ', 'FLAP MEAT 8ONZ', '', 'PARRILLA', 1152.00, null, 5),
  ('ART00187', 'PECHUGA 16 ONZ', 'PECHUGA 16ONZ', '', 'PARRILLA', 704.00, null, 6),
  ('ART00186', 'PECHUGA AL GRILL 8 ONZ', 'PECHUGA AL GRILL 8ONZ', '', 'PARRILLA', 352.00, null, 7),
  ('ART00300', 'PECHUGA RIQA', 'PECHUGA RIQA', '', 'PARRILLA', 524.80, null, 8),
  ('ART00185', 'PICANA 16 ONZ', 'PICANA 16ONZ', '', 'PARRILLA', 2048.00, null, 9),
  ('ART00184', 'PICANA 8 ONZ', 'PICANA 8ONZ', '', 'PARRILLA', 1088.00, null, 10),
  ('ART00157', 'ARROZ BLANCO', 'ARROZ BLANCO', '', 'ACOMPAÑANTES', 160.00, null, 1),
  ('ART00298', 'CASABE', 'CASABE', '', 'ACOMPAÑANTES', 160.00, null, 2),
  ('ART00292', 'ENSALADA', 'ENSALADA', '', 'ACOMPAÑANTES', 160.00, null, 3),
  ('ART00183', 'PAPAS FRITAS', 'PAPAS FRITAS', '', 'ACOMPAÑANTES', 160.00, null, 4),
  ('ART00182', 'SERVICIO DE TOSTONES', 'SERVICIO DE TOSTONES', '', 'ACOMPAÑANTES', 160.00, null, 5),
  ('ART00274', 'YUCA FRITA', 'YUCA FRITA', '', 'ACOMPAÑANTES', 160.00, null, 6),
  ('ART00050', 'MOJITO CHINOLA', 'MOJITO CHINOLA', '', 'BEBIDAS', 360.00, null, 1),
  ('ART00051', 'MOJITO COCO', 'MOJITO COCO', '', 'BEBIDAS', 360.00, null, 2),
  ('ART00049', 'MOJITO FRESA', 'MOJITO FRESA', '', 'BEBIDAS', 360.00, null, 3),
  ('ART00048', 'MOJITO LIMON', 'MOJITO LIMON', '', 'BEBIDAS', 360.00, null, 4),
  ('ART00197', 'CERVEZA 5.0', 'CERVEZA 5.0', '', 'CERVEZAS', 270.00, null, 1),
  ('ART00198', 'CERVEZA 9.0', 'CERVEZA 9.0', '', 'CERVEZAS', 300.00, null, 2),
  ('ART00071', 'CERVEZA ALHAMBRA', 'CERVEZA ALHAMBRA', '', 'CERVEZAS', 300.80, null, 3),
  ('ART00066', 'CERVEZA BLUE MOON', 'CERVEZA BLUE MOON', '', 'CERVEZAS', 275.20, null, 4),
  ('ART00076', 'CERVEZA COORS LIGHT', 'CERVEZA COORS LIGHT', '', 'CERVEZAS', 250.00, null, 5),
  ('ART00072', 'CERVEZA COORS ORIGINAL', 'CERVEZA COORS ORIGINAL', '', 'CERVEZAS', 250.00, null, 6),
  ('ART00044', 'CERVEZA CORONA', 'CERVEZA CORONA', '', 'CERVEZAS', 250.00, null, 7),
  ('ART00074', 'CERVEZA HEINEKEN', 'CERVEZA HEINEKEN', 'HEINEKEN', 'CERVEZAS', 250.00, null, 8),
  ('ART00073', 'CERVEZA HEINEKEN 0.0', 'CERVEZA HEINEKEN 0.0', '', 'CERVEZAS', 250.00, null, 9),
  ('ART00070', 'CERVEZA MAESTRA', 'CERVEZA MAESTRA', '', 'CERVEZAS', 250.00, null, 10),
  ('ART00075', 'CERVEZA MILLER', 'CERVEZA MILLER', '', 'CERVEZAS', 250.00, null, 11),
  ('ART00068', 'CERVEZA SOL', 'CERVEZA SOL', '', 'CERVEZAS', 200.00, null, 12),
  ('ART00133', 'CERVEZA STELLA', 'CERVEZA STELLA', '', 'CERVEZAS', 250.00, null, 13),
  ('ART00282', 'CERVEZA THE ONE', 'CERVEZA THE ONE', '', 'CERVEZAS', 200.00, 85.00, 14),
  ('ART00045', 'CERVEZA MICHELOB ULTRA', 'CERVEZA ULTRA MICHELO', '', 'CERVEZAS', 260.00, null, 15),
  ('ART00283', 'CORONA CERO', 'CORONA CERO', '', 'CERVEZAS', 250.00, 125.00, 16),
  ('ART00227', 'MICHELADA', 'MICHELADA', '', 'CERVEZAS', 416.00, null, 17),
  ('ART00337', 'MILLER GRANDE', 'MILLER GRANDE', '', 'CERVEZAS', 400.00, null, 18),
  ('ART00061', 'MODELO NEGRA', 'MODELO NEGRA', '', 'CERVEZAS', 250.00, null, 19),
  ('ART00060', 'MODELO RUBIA', 'MODELO RUBIA', '', 'CERVEZAS', 250.00, null, 20),
  ('ART00064', 'PAULANER NEGRA', 'PAULANER NEGRA', '', 'CERVEZAS', 403.20, null, 21),
  ('ART00063', 'PAULANER RUBIA', 'PAULANET RUBIA', '', 'CERVEZAS', 403.20, null, 22),
  ('ART00056', 'PRESIDENTE LIGHT', 'PRESIDENTE LIGHT', '', 'CERVEZAS', 200.00, null, 23),
  ('ART00059', 'PRESIDENTE NORMAL', 'PRESIDENTE NORMAL', '', 'CERVEZAS', 200.00, null, 24),
  ('ART00065', 'SMIRNOFF ICE APPLE', 'SMIRNOFF ICE APPLE', '', 'CERVEZAS', 250.00, null, 25),
  ('ART00067', 'SMIRNOFF ORIGINAL', 'SMIRNOFF ORIGINAL', '', 'CERVEZAS', 250.00, null, 26),
  ('ART00078', 'BEEFEATER AFRUTADO', 'BEEFEATER AFRUTADO', '', 'GIN TONIC', 468.48, null, 1),
  ('ART00079', 'BEEFEATER ESPECIADO', 'BEEFEATER ESPECIADO', '', 'GIN TONIC', 468.48, null, 2),
  ('ART00118', 'GIBSONS ORANGE', 'GIBSONS ORANGE', '', 'GIN TONIC', 537.60, null, 3),
  ('ART00119', 'GIBSONS PINK', 'GIBSONS PINK', '', 'GIN TONIC', 537.60, null, 4),
  ('ART00077', 'GIN TONIC BEEFEATER', 'GIN TONIC BEEFEATER', '', 'GIN TONIC', 468.48, null, 5),
  ('ART00124', 'GIN TONIC BOMBAY', 'GIN TONIC BOMBAY', '', 'GIN TONIC', 480.00, null, 6),
  ('ART00080', 'GIN TONIC HENDRICKS', 'GIN TONIC HENDRICKS', '', 'GIN TONIC', 588.80, null, 7),
  ('ART00125', 'GIN TONIC TANQUERAY', 'GIN TONIC TANQUERAY', '', 'GIN TONIC', 512.00, null, 8),
  ('ART00082', 'HENDRICKS AFRUTADO', 'HENDRICKS AFRUTADO', '', 'GIN TONIC', 588.80, null, 9),
  ('ART00081', 'HENDRICKS ESPECIADO', 'HENDRICKS ESPECIADO', '', 'GIN TONIC', 588.80, null, 10),
  ('ART00112', 'TRAGO BARCELO AÑEJO', 'TRAGO BARCELO ANEJO', '', 'TRAGOS DE RON', 299.52, null, 1),
  ('ART00215', 'TRAGO BARCELO IMPERIAL', 'TRAGO BARCELO IMPERIAL', '', 'TRAGOS DE RON', 468.48, null, 2),
  ('ART00095', 'TRAGO BRUGAL 1888', 'TRAGO BRUGAL 1888', '', 'TRAGOS DE RON', 512.00, null, 3),
  ('ART00098', 'TRAGO BRUGAL TRIPLE RESERVA', 'TRAGO BRUGAL TRIPLE RESERVA', '', 'TRAGOS DE RON', 360.96, null, 4),
  ('ART00096', 'TRAGO BRUGAL XV', 'TRAGO BRUGAL XV', '', 'TRAGOS DE RON', 299.52, null, 5),
  ('ART00144', 'TRAGO DOBLE RESERVA', 'TRAGO DOBLE RERSERVA', '', 'TRAGOS DE RON', 345.60, null, 6),
  ('ART00103', 'TRAGO EXTRA VIEJO', 'TRAGO EXTRAVIEJO', '', 'TRAGOS DE RON', 299.52, null, 7),
  ('ART00093', 'TRAGO LEYENDA', 'TRAGO LEYENDA', '', 'TRAGOS DE RON', 352.00, null, 8),
  ('ART00094', 'TRAGO SIBONEY 1920', 'TRAGO SIBONEY 1920', '', 'TRAGOS DE RON', 448.00, null, 9),
  ('ART00107', 'TRAGO BUCHANAN''S', 'TRAGO BUCHANNAS', '', 'TRAGOS DE WHISKY', 537.60, null, 1),
  ('ART00309', 'TRAGO CHIVAS 18 AÑOS', 'TRAGO CHIVA 18', '', 'TRAGOS DE WHISKY', 768.00, null, 2),
  ('ART00174', 'TRAGO CHIVAS 12 AÑOS', 'TRAGO CHIVAS 12 ANOS', '', 'TRAGOS DE WHISKY', 512.00, null, 3),
  ('ART00111', 'TRAGO JOHNNIE 18 AÑOS', 'TRAGO DE JHONNIE 18 ANOS', '', 'TRAGOS DE WHISKY', 1024.00, null, 4),
  ('ART00171', 'TRAGO DOUBLE BLACK', 'TRAGO DOUBLE BLACK', '', 'TRAGOS DE WHISKY', 601.60, null, 5),
  ('ART00176', 'TRAGO JACK DANIELS', 'TRAGO JACK DANIELS', '', 'TRAGOS DE WHISKY', 480.00, null, 6),
  ('ART00151', 'TRAGO JOHNNIE BLACK', 'TRAGO JOHNNIE BLACK', '', 'TRAGOS DE WHISKY', 512.00, null, 7),
  ('ART00109', 'TRAGO JOHNNIE GOLD', 'TRAGO JOHNNIE GOLD', '', 'TRAGOS DE WHISKY', 704.00, null, 8),
  ('ART00116', 'TRAGO MACALLAN 12 AÑOS', 'TRAGO MACALLAN 12 ANOS', '', 'TRAGOS DE WHISKY', 768.00, null, 9),
  ('ART00106', 'TRAGO OLD PAR 12 AÑOS', 'TRAGO OLD PAR 12 ANOS', '', 'TRAGOS DE WHISKY', 576.00, null, 10),
  ('ART00287', 'TRAGO GREY GOOSE', 'TRAGO GREY GOOSE', '', 'TRAGOS DE VODKA', 450.00, null, 1),
  ('ART00135', 'TRAGO STOLI', 'TRAGO STOLI', '', 'TRAGOS DE VODKA', 371.20, null, 2),
  ('ART00288', 'TRAGO VODKA ABSOLUT', 'TRAGO VODKA ADSOLUT', '', 'TRAGOS DE VODKA', 326.40, null, 3),
  ('ART00137', 'TRAGO VODKA TITOS', 'TRAGO VODKA TITOS', '', 'TRAGOS DE VODKA', 403.20, null, 4),
  ('ART00296', 'VODKA DE LA CASA', 'VODKA DE LA CASA', '', 'TRAGOS DE VODKA', 256.00, null, 5),
  ('ART00270', 'DIGESTIVO FRANGELICO', 'DIGESTIVO FRANGELICO', '', 'LICORES Y DIGESTIVOS', 256.00, null, 1),
  ('ART00201', 'FERNET BRANCA', 'FERNET BRANCA', '', 'LICORES Y DIGESTIVOS', 360.96, null, 2),
  ('ART00316', 'TRAGO BAILEYS', 'TRAGO BAILEYS', '', 'LICORES Y DIGESTIVOS', 353.28, null, 3),
  ('ART00335', 'TRAGO DE SAMBUCA', 'TRAGO DE SAMBVCA', '', 'LICORES Y DIGESTIVOS', 512.00, null, 4),
  ('ART00277', 'TRAGO HENNESSY VSOP', 'TRAGO HENNESSY VSOP', '', 'LICORES Y DIGESTIVOS', 768.00, null, 5),
  ('ART00092', 'SHOT ALTOS AÑEJO', 'SHOT ALTOS ANEJOS', '', 'SHOTS', 600.00, null, 1),
  ('ART00090', 'SHOT ALTOS PLATA', 'SHOT ALTOS PLATA', '', 'SHOTS', 450.00, null, 2),
  ('ART00091', 'SHOT ALTOS REPOSADO', 'SHOT ALTOS REPOSADOS', '', 'SHOTS', 550.00, null, 3),
  ('ART00088', 'SHOT CASAMIGOS BLANCO', 'SHOT CASA AMIGO BLANCO', '', 'SHOTS', 700.00, null, 4),
  ('ART00087', 'SHOT CASAMIGOS REPOSADO', 'SHOT DE CASA AMIGO REPOSADO', '', 'SHOTS', 750.00, null, 5),
  ('ART00086', 'SHOT DON JULIO REPOSADO', 'SHOT DON JULIO REPOSADO', '', 'SHOTS', 825.00, null, 6),
  ('ART00089', 'SHOT HERRADURA AÑEJO', 'SHOT HERRADURA ANEJO', '', 'SHOTS', 700.00, null, 7),
  ('ART00085', 'SHOT JOSE CUERVO', 'SHOT JOSE CUERVO', '', 'SHOTS', 326.40, null, 8),
  ('ART00084', 'SHOT TEQUILA PATRON SILVER', 'SHOT TEQUILA PATRON SILVER', '', 'SHOTS', 750.00, null, 9),
  ('ART00142', 'SHOT SUMO LIMON', 'SHOT SUMO LIMON', '', 'SHOTS', 100.00, null, 10),
  ('ART00334', 'SHOT SAMBUCA', 'SHOT SAMBVUCA', '', 'SHOTS', 448.00, null, 11),
  ('ART00102', 'SHOT DE FIREBALL', 'SHOT DE FIREBALL', '', 'SHOTS', 360.96, null, 12),
  ('ART00234', 'BOTELLA ALTOS REPOSADO', 'BOTELLA ALTOS REPOSADOS', '', 'BOTELLAS', 6000.00, null, 1),
  ('ART00246', 'BOTELLA BARCELO GRAN AÑEJO', 'BOTELLA BARCELO GRAN ANEJO', '', 'BOTELLAS', 1300.00, null, 2),
  ('ART00245', 'BOTELLA BARCELO IMPERIAL', 'BOTELLA BARCELO IMPERIAL', '', 'BOTELLAS', 2300.00, null, 3),
  ('ART00097', 'BOTELLA BOMBAY', 'BOTELLA BOMBAY', '', 'BOTELLAS', 3100.00, null, 4),
  ('ART00191', 'BOTELLA BRUGAL 1888', 'BOTELLA BRUGAL 1888', '', 'BOTELLAS', 3600.00, null, 5),
  ('ART00205', 'BOTELLA BRUGAL EXTRA VIEJO', 'BOTELLA BRUGAL EXTRA VIEJO', '', 'BOTELLAS', 1400.00, null, 6),
  ('ART00244', 'BOTELLA BRUGAL LEYENDA', 'BOTELLA BRUGAL LEYENDA', '', 'BOTELLAS', 2300.00, null, 7),
  ('ART00192', 'BOTELLA BRUGAL XV', 'BOTELLA BRUGAL XV', '', 'BOTELLAS', 1400.00, null, 8),
  ('ART00236', 'BOTELLA CASAMIGOS BLANCO', 'BOTELLA CASA AMIGO BLANCO', '', 'BOTELLAS', 7400.00, null, 9),
  ('ART00237', 'BOTELLA CASAMIGOS REPOSADO', 'BOTELLA CASA AMIGOREPOSADO', '', 'BOTELLAS', 7900.00, null, 10),
  ('ART00110', 'BOTELLA CHIVAS 12 AÑOS', 'BOTELLA CHIVAS 12 ANOS', '', 'BOTELLAS', 4200.00, null, 11),
  ('ART00250', 'BOTELLA BUCHANAN''S', 'BOTELLA DE BUCHANANS', '', 'BOTELLAS', 6000.00, null, 12),
  ('ART00249', 'BOTELLA DE MACALLAN', 'BOTELLA DE MACALLAN', '', 'BOTELLAS', 7000.00, null, 13),
  ('ART00139', 'BOTELLA DOBLE RESERVA', 'BOTELLA DOBLE RESERVA', '', 'BOTELLAS', 1900.00, null, 14),
  ('ART00158', 'BOTELLA DOUBLE BLACK', 'BOTELLA DOUBLE BLACK', '', 'BOTELLAS', 4900.00, null, 15),
  ('ART00100', 'BOTELLA FIREBALL', 'BOTELLA FIREBALL', '', 'BOTELLAS', 3200.00, null, 16),
  ('ART00147', 'BOTELLA GOLD LABEL', 'BOTELLA GOLD LABEL', '', 'BOTELLAS', 7000.00, null, 17),
  ('ART00062', 'BOTELLA HENNESSY VSOP', 'BOTELLA HENNESSY VSOP', '', 'BOTELLAS', 6700.00, null, 18),
  ('ART00105', 'BOTELLA JACK DANIEL''S', 'BOTELLA JACK DANIEL''S', '', 'BOTELLAS', 3500.00, null, 19),
  ('ART00108', 'BOTELLA JOHNNIE 18 AÑOS', 'BOTELLA JOHNNIE 18 ANOS', '', 'BOTELLAS', 9000.00, null, 20),
  ('ART00248', 'BOTELLA JOHNNIE BLACK LABEL', 'BOTELLA JOHNNIE BLACK LABEL', '', 'BOTELLAS', 5500.00, null, 21),
  ('ART00247', 'BOTELLA JOHNNIE DOUBLE BLACK', 'BOTELLA JOHNNIE DOUBLE BLACK', '', 'BOTELLAS', 6000.00, null, 22),
  ('ART00204', 'BOTELLA JOSE CUERVO', 'BOTELLA JOSE CUERVO', '', 'BOTELLAS', 3200.00, null, 23),
  ('ART00117', 'BOTELLA LEYENDA', 'BOTELLA LEYENDA', '', 'BOTELLAS', 2300.00, null, 24),
  ('ART00189', 'BOTELLA OLD PAR', 'BOTELLA OLD PAR', '', 'BOTELLAS', 4500.00, null, 25),
  ('ART00122', 'BOTELLA PATRON SILVER', 'BOTELLA PATRON SILVER', '', 'BOTELLAS', 6900.00, null, 26),
  ('ART00243', 'BOTELLA SIBONEY 1920', 'BOTELLA SIBONEY 1920', '', 'BOTELLAS', 2200.00, null, 27),
  ('ART00241', 'BOTELLA SIBONEY AÑEJO', 'BOTELLA SIBONEY ANEJO', '', 'BOTELLAS', 1500.00, null, 28),
  ('ART00240', 'BOTELLA SIBONEY BLANCO', 'BOTELLA SIBONEY BLANCO', '', 'BOTELLAS', 1500.00, null, 29),
  ('ART00170', 'BOTELLA STOLI', 'BOTELLA STOLI', '', 'BOTELLAS', 2200.00, null, 30),
  ('ART00123', 'BOTELLA TANQUERAY', 'BOTELLA TANQUERAY', '', 'BOTELLAS', 3100.00, null, 31),
  ('ART00233', 'BOTELLA TEQUILA ALTOS AÑEJO', 'BOTELLA TEQUILA ALTO ANEJO', '', 'BOTELLAS', 6200.00, null, 32),
  ('ART00235', 'BOTELLA TEQUILA ALTOS PLATA', 'BOTELLA TEQUILA ALTO PLATA', '', 'BOTELLAS', 5000.00, null, 33),
  ('ART00238', 'BOTELLA TEQUILA HERRADURA REPOSADO', 'BOTELLA TEQUILA HERRADURA RE', '', 'BOTELLAS', 7500.00, null, 34),
  ('ART00113', 'BOTELLA TRIPLE RESERVA', 'BOTELLA TRIPLE RESERVA', '', 'BOTELLAS', 2400.00, null, 35),
  ('ART00289', 'BOTELLA VODKA ABSOLUT', 'BOTELLA VODKA ABSOLUT', '', 'BOTELLAS', 2900.00, 1345.00, 36),
  ('ART00290', 'BOTELLA VODKA GREY GOOSE', 'BOTELLA VODKA GREY GOOSE', '', 'BOTELLAS', 4000.00, 2160.00, 37),
  ('ART00177', 'BOTELLA VODKA TITOS', 'BOTELLA VODKA TITOS', '', 'BOTELLAS', 3100.00, null, 38),
  ('ART00203', 'TEQUILA DON JULIO REPOSADO', 'TEQUILA DON JULIO REPOSADO', '', 'BOTELLAS', 8000.00, null, 39),
  ('ART00155', 'BOTELLA VINO 689', 'BOTELLA VINO 689', '', 'VINOS Y ESPUMANTES', 2600.96, null, 1),
  ('ART00179', 'COPA VINO DE LA CASA', 'COPA VINO DE LA CASA', '', 'VINOS Y ESPUMANTES', 450.00, null, 2),
  ('ART00101', 'SEGURA VIUDA', 'SEGURA VIUDA', '', 'VINOS Y ESPUMANTES', 2816.00, null, 3),
  ('ART00253', 'BOTELLA 19 CRIMES CALI RED', 'BOTELLA 19 CRIMENES CALI RED', '', 'VINOS Y ESPUMANTES', 2500.00, null, 4),
  ('ART00254', 'BOTELLA DE ESPUMANTE PERLINO', 'BOTELLA DE ESPUMANTE PERLINO', '', 'VINOS Y ESPUMANTES', 1500.00, null, 5),
  ('ART00251', 'BOTELLA SCARLET', 'BOTELLA SCARLET', '', 'VINOS Y ESPUMANTES', 1600.00, null, 6),
  ('ART00255', 'BOTELLA SEGURA VIUDA', 'BOTELLA SEGURA VIUDA', '', 'VINOS Y ESPUMANTES', 2500.00, null, 7),
  ('ART00154', 'BOTELLA VINO 19 CRIMES', 'BOTELLA VINO 19 CRIMENES', '', 'VINOS Y ESPUMANTES', 2000.00, null, 8),
  ('ART00178', 'BOTELLA VINO SCARLET', 'BOTELLA VINO SCARLET', '', 'VINOS Y ESPUMANTES', 1500.00, null, 9),
  ('ART00252', 'BOTELLA VINO SIX EIGHT NINE', 'BOTELLA VINO SIX EIGHT NINE', '', 'VINOS Y ESPUMANTES', 2500.00, null, 10),
  ('ART00312', 'DESCORCHE DE VINO', 'DESCORCHE DE VINO', '', 'VINOS Y ESPUMANTES', 500.00, null, 11),
  ('ART00322', 'DESCORCHE HENNESSY', 'DESCORCHE HENNESSY', '', 'VINOS Y ESPUMANTES', 1000.00, null, 12),
  ('ART00069', 'AGUA DASANI', 'AGUA DASANI', '', 'REFRESCOS Y AGUAS', 50.00, null, 1),
  ('ART00209', 'AGUA PERRIER GRANDE', 'AGUA PERRIER GRANDE', '', 'REFRESCOS Y AGUAS', 320.00, 192.00, 2),
  ('ART00047', 'AGUA PERRIER PEQUEÑA', 'AGUA PERRIER PEQUENA', '', 'REFRESCOS Y AGUAS', 192.00, 95.00, 3),
  ('ART00152', 'CARIBIA GINGER', 'CARIBIA GINGER', '', 'REFRESCOS Y AGUAS', 100.48, null, 4),
  ('ART00150', 'CLAMATO', 'CLAMATO', '', 'REFRESCOS Y AGUAS', 125.00, null, 5),
  ('ART00193', 'COCA COLA', 'COCA COLA', '', 'REFRESCOS Y AGUAS', 75.00, null, 6),
  ('ART00367', 'COCA COLA 20 ONZAS', 'COCA COLA 20 ONZAS', '', 'REFRESCOS Y AGUAS', 100.00, null, 7),
  ('ART00149', 'GINGER CANADA DRY', 'GINGER CANADA DRY', '', 'REFRESCOS Y AGUAS', 150.00, null, 8),
  ('ART00172', 'RED BULL', 'RED BULL', '', 'REFRESCOS Y AGUAS', 140.80, null, 9),
  ('ART00332', 'SAN PELLEGRINO MEDIANA', 'SAN PEDEGRINO MEDIANA', '', 'REFRESCOS Y AGUAS', 256.00, null, 10),
  ('ART00265', 'SAN PELLEGRINO GRANDE', 'SAN PELLEGRINO GRANDE', '', 'REFRESCOS Y AGUAS', 332.80, 140.00, 11),
  ('ART00264', 'SAN PELLEGRINO PEQUEÑA', 'SAN PELLEGRINO PEQUENA', '', 'REFRESCOS Y AGUAS', 256.00, 108.00, 12),
  ('ART00276', 'SAN PELLEGRINO ARANCIATA', 'SANPELLEGRINO ARANCIATA', '', 'REFRESCOS Y AGUAS', 250.00, 129.00, 13),
  ('ART00138', 'SEVEN UP', 'SEVEN UP', '', 'REFRESCOS Y AGUAS', 75.00, null, 14),
  ('ART00148', 'SODA AMARGA', 'SODA AMARGA', '', 'REFRESCOS Y AGUAS', 75.00, null, 15),
  ('ART00256', 'FROZEN FRESA', 'FROZZEN FRESA', '', 'JUGOS Y FROZEN', 250.00, null, 1),
  ('ART00327', 'FROZEN CHINOLA', 'FROZZER CHINOLA', '', 'JUGOS Y FROZEN', 250.00, null, 2),
  ('ART00326', 'FROZEN LIMON', 'FROZZER LIMON', '', 'JUGOS Y FROZEN', 250.00, null, 3),
  ('ART00319', 'JARRA CRANBERRY 32 ONZ', 'JARRA CRAMBERRY 32ONZ', '', 'JUGOS Y FROZEN', 300.00, null, 4),
  ('ART00160', 'JARRA CRANBERRY 12 ONZ', 'JARRA CRAMBERRY 12ONZ', '', 'JUGOS Y FROZEN', 150.00, null, 5),
  ('ART00323', 'JARRA JUGO NARANJA 32 ONZ', 'JARRA DE JUGO NARANJA32ONZ', '', 'JUGOS Y FROZEN', 256.00, null, 6),
  ('ART00128', 'JARRA JUGO NARANJA 12 ONZ', 'JARRA JUGO NARANJA 12ONZ', '', 'JUGOS Y FROZEN', 150.00, null, 7),
  ('ART00153', 'JUGO MOTTS 10 ONZ', 'JUGO MOTTS 10ONZ', '', 'JUGOS Y FROZEN', 160.00, null, 8),
  ('ART00104', 'JUGO NATURAL CHINOLA', 'JUGO NATURAL CHINOLA', '', 'JUGOS Y FROZEN', 180.00, null, 9),
  ('ART00175', 'JUGO NATURAL FRESA', 'JUGO NATURAL FRESA', '', 'JUGOS Y FROZEN', 200.00, null, 10),
  ('ART00130', 'JUGO NATURAL LIMON', 'JUGO NATURAL LIMON', '', 'JUGOS Y FROZEN', 150.00, null, 11),
  ('ART00321', 'MORIR SOÑANDO CHINOLA', 'MORIR SONANDO CHINOLA', '', 'JUGOS Y FROZEN', 256.00, null, 12),
  ('ART00331', 'CAFE AMERICANO', 'CAFE AMERICANO', '', 'CAFÉ', 128.00, null, 1),
  ('ART00163', 'CAFE CAPPUCCINO', 'CAFE CAPPUCCHINO', '', 'CAFÉ', 166.40, null, 2),
  ('ART00199', 'CAFE CON LECHE', 'CAFE CON LECHE', '', 'CAFÉ', 224.00, null, 3),
  ('ART00328', 'CAFE CORTADITO', 'CAFE CORTADITO', '', 'CAFÉ', 121.60, null, 4),
  ('ART00330', 'CAFE DOMINICANO', 'CAFE DOMINICANO', '', 'CAFÉ', 160.00, null, 5),
  ('ART00165', 'CAFE ESPRESSO', 'CAFE ESPRESSO', '', 'CAFÉ', 96.00, null, 6),
  ('ART00329', 'CAFE LATTE', 'CAFE LATTE', '', 'CAFÉ', 217.60, null, 7),
  ('ART00366', 'TAZA LECHE', 'TAZA LECHE', '', 'CAFÉ', 50.00, null, 8),
  ('ART00336', 'CIGARRO REICKY', 'CIGARRO REICKY', '', 'CIGARROS', 320.00, null, 1)
;

do $$
declare
  v_business  uuid := '24babbc7-5d00-4c99-85d5-203825f8e33c';
  v_esperados int;
  v_itbis_id  uuid;
  v_ley_id    uuid;
  v_kitchen   boolean;
  v_cocina_id   uuid;
  v_cocina_code text;
  v_bar_id      uuid;
  v_bar_code    text;
  v_menu_id   uuid;
  v_menus     int;
  v_n         int;
  v_list      text;
begin
  select count(*) into v_esperados from _rf_productos;

  -- =========================================================================
  -- 1) GUARDAS: se comprueba todo ANTES de escribir una sola fila.
  -- =========================================================================

  -- 1a) El negocio existe.
  if not exists (select 1 from public.businesses where id = v_business) then
    raise exception 'El negocio % no existe.', v_business;
  end if;

  -- 1b) La lista no trae un código ni un nombre dos veces, ni una categoría
  --     que no exista.
  select string_agg(n, ', ') into v_list
  from (select pg_temp.norm(name) as n from _rf_productos
        group by 1 having count(*) > 1
        union all
        select code from _rf_productos group by 1 having count(*) > 1) d;
  if v_list is not null then
    raise exception 'La lista trae códigos o nombres repetidos: %', v_list;
  end if;

  if exists (select 1 from _rf_productos p
             where not exists (select 1 from _rf_categorias c where c.name = p.categoria)) then
    raise exception 'Hay productos con una categoría que no está en _rf_categorias.';
  end if;

  -- 1c) Un ITBIS 18% activo, y uno solo, sin is_service_fee.
  select count(*) into v_n
  from public.taxes t
  where t.business_id = v_business
    and t.name ilike '%itbis%'
    and t.rate = 18
    and coalesce(t.is_active, true);

  if v_n <> 1 then
    select string_agg(format('%s %s%% (%s)', t.name, t.rate,
             case when coalesce(t.is_active, true) then 'activo' else 'INACTIVO' end),
           ', ')
      into v_list
    from public.taxes t
    where t.business_id = v_business;

    raise exception
      'Debe haber UN ITBIS 18%% activo y hay % (impuestos del negocio: %). '
      'Créalo o deja uno solo en la app (Ajustes → Impuestos) y vuelve a correr.',
      v_n, coalesce(v_list, 'ninguno');
  end if;

  select t.id into v_itbis_id
  from public.taxes t
  where t.business_id = v_business
    and t.name ilike '%itbis%'
    and t.rate = 18
    and coalesce(t.is_active, true);

  if exists (select 1 from public.taxes
             where id = v_itbis_id and coalesce(is_service_fee, false)) then
    raise exception
      'El ITBIS tiene is_service_fee = true: la factura lo cobraría DOS veces.';
  end if;

  -- 1d) Una Ley 10% activa (cualquier impuesto del 10% que no sea ITBIS).
  select count(*), string_agg(t.name, ', ')
    into v_n, v_list
  from public.taxes t
  where t.business_id = v_business
    and t.rate = 10
    and t.name not ilike '%itbis%'
    and coalesce(t.is_active, true);

  if v_n <> 1 then
    raise exception
      'Debe haber UNA Ley 10%% activa y hay % (%). '
      'Créala o deja una sola en la app (Ajustes → Impuestos) y vuelve a correr.',
      v_n, coalesce(v_list, 'ninguna');
  end if;

  select t.id into v_ley_id
  from public.taxes t
  where t.business_id = v_business
    and t.rate = 10
    and t.name not ilike '%itbis%'
    and coalesce(t.is_active, true);

  if exists (select 1 from public.taxes
             where id = v_ley_id and coalesce(is_service_fee, false)) then
    raise exception
      'La Ley tiene is_service_fee = true: vinculada al producto se factura DOBLE.';
  end if;

  if exists (select 1 from public.business_settings
             where business_id = v_business
               and coalesce(service_fee_enabled, false)) then
    raise exception
      'service_fee_enabled está en true: la Ley saldría por producto Y por orden.';
  end if;

  -- 1e) Emparejamiento con el catálogo actual: por SKU (código) o por nombre
  --     (el corregido, el del CSV o el alias). Cada renglón de la lista puede
  --     caer en UN producto como mucho, y cada producto en UN renglón.
  drop table if exists _rf_cand;
  create temp table _rf_cand on commit drop as
  select p.code, mi.id as item_id, mi.name as item_name,
         (btrim(coalesce(mi.sku, '')) = p.code) as por_sku,
         (pg_temp.norm(mi.name) in (pg_temp.norm(p.name), pg_temp.norm(p.nombre_csv))
          or (p.alias <> '' and pg_temp.norm(mi.name) = pg_temp.norm(p.alias))) as por_nombre
  from _rf_productos p
  join public.menu_items mi
    on mi.business_id = v_business
   and (btrim(coalesce(mi.sku, '')) = p.code
        or pg_temp.norm(mi.name) in (pg_temp.norm(p.name), pg_temp.norm(p.nombre_csv))
        or (p.alias <> '' and pg_temp.norm(mi.name) = pg_temp.norm(p.alias)));

  select string_agg(format('%s → %s', code, nombres), '; ') into v_list
  from (select code, string_agg(item_name, ' / ' order by item_name) as nombres
        from _rf_cand group by code having count(*) > 1) d;
  if v_list is not null then
    raise exception
      'Estos renglones caen en VARIOS productos del catálogo, no sé cuál actualizar: %', v_list;
  end if;

  select string_agg(format('%s ← %s', item_name, codes), '; ') into v_list
  from (select item_name, string_agg(code, ', ' order by code) as codes
        from _rf_cand group by item_id, item_name having count(*) > 1) d;
  if v_list is not null then
    raise exception
      'Estos productos del catálogo caen en VARIOS renglones de la lista: %', v_list;
  end if;

  -- Mismo SKU pero otro nombre: el código del sistema viejo ya se usó para
  -- otra cosa. No se pisa.
  select string_agg(format('%s (sku %s) vs lista "%s"', c.item_name, c.code, p.name), '; ')
    into v_list
  from _rf_cand c
  join _rf_productos p on p.code = c.code
  where c.por_sku and not c.por_nombre;
  if v_list is not null then
    raise exception
      'Estos productos tienen el SKU de la lista pero OTRO nombre, no los piso: %', v_list;
  end if;

  -- 1f) Menú: 0 se crea, 1 se reusa, más de 1 aborta.
  select count(*) into v_menus
  from public.menus
  where business_id = v_business and coalesce(is_active, true);

  if v_menus > 1 then
    select string_agg(name, ', ' order by created_at) into v_list
    from public.menus
    where business_id = v_business and coalesce(is_active, true);

    raise exception
      'El negocio tiene % menús activos (%). Dime a cuál van los productos.',
      v_menus, v_list;
  end if;

  -- 1g) Áreas de comanda (ver encabezado).
  select coalesce(bs.kitchen_enabled, true) into v_kitchen
  from public.business_settings bs
  where bs.business_id = v_business;
  v_kitchen := coalesce(v_kitchen, true);

  if v_kitchen then
    -- COCINA
    select a.id, a.code into v_cocina_id, v_cocina_code
    from public.print_areas a
    where a.business_id = v_business
      and a.is_active
      and (a.code in ('cocina', 'kitchen', 'kitchen_hot', 'comida')
           or pg_temp.norm(a.name) in ('cocina', 'kitchen', 'comida'))
    order by (a.code = 'cocina') desc, (a.code = 'kitchen') desc, a.created_at
    limit 1;

    if v_cocina_id is null then
      select a.id, a.code into v_cocina_id, v_cocina_code
      from public.print_areas a
      where a.business_id = v_business
        and (a.code in ('cocina', 'kitchen', 'kitchen_hot', 'comida')
             or pg_temp.norm(a.name) in ('cocina', 'kitchen', 'comida'))
      order by (a.code = 'cocina') desc, a.created_at
      limit 1;

      if v_cocina_id is not null then
        update public.print_areas set is_active = true where id = v_cocina_id;
      elsif exists (select 1 from public.print_areas
                    where business_id = v_business and code = 'cocina') then
        raise exception 'Ya hay un área con code "cocina" que no se reconoce. Revísala.';
      else
        v_cocina_id   := gen_random_uuid();
        v_cocina_code := 'cocina';
        insert into public.print_areas (id, business_id, name, code, is_active)
        values (v_cocina_id, v_business, 'Cocina', v_cocina_code, true);
      end if;
    end if;

    -- BAR
    select a.id, a.code into v_bar_id, v_bar_code
    from public.print_areas a
    where a.business_id = v_business
      and a.is_active
      and (a.code in ('bar', 'barra') or pg_temp.norm(a.name) in ('bar', 'barra'))
    order by (a.code = 'bar') desc, a.created_at
    limit 1;

    if v_bar_id is null then
      select a.id, a.code into v_bar_id, v_bar_code
      from public.print_areas a
      where a.business_id = v_business
        and (a.code in ('bar', 'barra') or pg_temp.norm(a.name) in ('bar', 'barra'))
      order by (a.code = 'bar') desc, a.created_at
      limit 1;

      if v_bar_id is not null then
        update public.print_areas set is_active = true where id = v_bar_id;
      elsif exists (select 1 from public.print_areas
                    where business_id = v_business and code = 'bar') then
        raise exception 'Ya hay un área con code "bar" que no se reconoce. Revísala.';
      else
        v_bar_id   := gen_random_uuid();
        v_bar_code := 'bar';
        insert into public.print_areas (id, business_id, name, code, is_active)
        values (v_bar_id, v_business, 'Bar', v_bar_code, true);
      end if;
    end if;

    if v_cocina_id = v_bar_id then
      raise exception 'La cocina y el bar cayeron en la MISMA área (%). Revísalas.', v_bar_code;
    end if;
  end if;

  -- =========================================================================
  -- 2) MENÚ
  -- =========================================================================

  select id into v_menu_id
  from public.menus
  where business_id = v_business and coalesce(is_active, true)
  order by created_at
  limit 1;

  if v_menu_id is null then
    v_menu_id := gen_random_uuid();
    insert into public.menus (id, business_id, name, is_active)
    values (v_menu_id, v_business, 'Menú Principal', true);
  end if;

  -- =========================================================================
  -- 3) CATEGORÍAS: crea las que falten; las que ya existen se respetan
  --    (nombre y posición), solo se reactivan.
  -- =========================================================================

  insert into public.categories (id, business_id, name, position, is_active)
  select gen_random_uuid(), v_business, c.name, c.posicion, true
  from _rf_categorias c
  where not exists (
    select 1 from public.categories x
    where x.business_id = v_business
      and pg_temp.norm(x.name) = pg_temp.norm(c.name)
  );

  update public.categories x
  set is_active = true
  from _rf_categorias c
  where x.business_id = v_business
    and pg_temp.norm(x.name) = pg_temp.norm(c.name)
    and not x.is_active;

  -- =========================================================================
  -- 4) PRODUCTOS: actualiza los que ya existen, inserta los que faltan.
  --    print_area_code se escribe aquí mismo. El nombre del que ya existe se
  --    respeta, salvo que sea el del CSV con el error de tipeo. El costo
  --    solo se escribe si el CSV lo trae.
  -- =========================================================================

  drop table if exists _rf_dest;
  create temp table _rf_dest on commit drop as
  select p.code, cat.id as category_id, c.area,
         case c.area when 'cocina' then v_cocina_code else v_bar_code end as area_code,
         case c.area when 'cocina' then v_cocina_id   else v_bar_id   end as area_id
  from _rf_productos p
  join _rf_categorias c on c.name = p.categoria
  cross join lateral (
    select x.id from public.categories x
    where x.business_id = v_business
      and pg_temp.norm(x.name) = pg_temp.norm(p.categoria)
    order by x.is_active desc, x.created_at
    limit 1
  ) cat;

  update public.menu_items mi
  set name            = case when pg_temp.norm(mi.name) = pg_temp.norm(p.nombre_csv)
                              and pg_temp.norm(p.nombre_csv) <> pg_temp.norm(p.name)
                             then p.name else mi.name end,
      sku             = p.code,
      price           = p.price,
      cost            = coalesce(p.cost, mi.cost),
      category_id     = d.category_id,
      tax_mode        = 'inclusive',
      is_active       = true,
      is_beverage     = (d.area = 'bar'),
      position        = p.posicion,
      print_area_code = d.area_code,
      updated_at      = now()
  from _rf_cand c
  join _rf_productos p on p.code = c.code
  join _rf_dest d on d.code = c.code
  where mi.id = c.item_id;

  insert into public.menu_items (
    id, business_id, category_id, name, sku, price, cost,
    tax_mode, is_active, is_beverage, position, print_area_code
  )
  select gen_random_uuid(), v_business, d.category_id, p.name, p.code, p.price, p.cost,
         'inclusive', true, (d.area = 'bar'), p.posicion, d.area_code
  from _rf_productos p
  join _rf_dest d on d.code = p.code
  where not exists (select 1 from _rf_cand c where c.code = p.code);

  drop table if exists _rf_ids;
  create temp table _rf_ids on commit drop as
  select mi.id, p.code
  from public.menu_items mi
  join _rf_productos p on p.code = btrim(mi.sku)
  where mi.business_id = v_business;

  -- =========================================================================
  -- 5) IMPUESTOS: ITBIS 18% + Ley 10%, nada más.
  -- =========================================================================

  delete from public.menu_item_taxes mit
  using _rf_ids i
  where mit.item_id = i.id
    and mit.tax_id not in (v_itbis_id, v_ley_id);

  insert into public.menu_item_taxes (item_id, tax_id)
  select i.id, t.id
  from _rf_ids i
  cross join (values (v_itbis_id), (v_ley_id)) t(id)
  where not exists (
    select 1 from public.menu_item_taxes x
    where x.item_id = i.id and x.tax_id = t.id
  );

  -- =========================================================================
  -- 6) ÁREA DE COMANDA (N:M). El legacy ya quedó escrito en el paso 4.
  --    Se borran asignaciones a otras áreas: si no, el producto saldría por
  --    DOS impresoras. Con cocina apagada no queda ninguna.
  -- =========================================================================

  delete from public.menu_item_print_areas x
  using _rf_ids i
  join _rf_dest d on d.code = i.code
  where x.menu_item_id = i.id
    and x.print_area_id is distinct from d.area_id;

  insert into public.menu_item_print_areas (menu_item_id, print_area_id)
  select i.id, d.area_id
  from _rf_ids i
  join _rf_dest d on d.code = i.code
  where d.area_id is not null
    and not exists (
      select 1 from public.menu_item_print_areas x
      where x.menu_item_id = i.id and x.print_area_id = d.area_id
    );

  -- =========================================================================
  -- 7) ENLACE AL MENÚ: sin esto el producto no aparece en la caja.
  -- =========================================================================

  insert into public.menu_item_links (menu_id, item_id, position)
  select v_menu_id, i.id, p.posicion
  from _rf_ids i
  join _rf_productos p on p.code = i.code
  where not exists (
    select 1 from public.menu_item_links l
    where l.menu_id = v_menu_id and l.item_id = i.id
  );

  -- =========================================================================
  -- 8) VERIFICACIÓN DENTRO DE LA TRANSACCIÓN: cualquier fallo revierte TODO.
  -- =========================================================================

  select count(*) into v_n
  from _rf_productos p
  where (select count(*) from _rf_ids i
         join public.menu_items mi on mi.id = i.id
         where i.code = p.code and mi.is_active) <> 1;
  if v_n > 0 or (select count(*) from _rf_ids) <> v_esperados then
    raise exception '% productos de la lista no quedaron (o quedaron repetidos). Revertido.', v_n;
  end if;

  select count(*) into v_n
  from _rf_ids i
  join public.menu_items mi on mi.id = i.id
  join _rf_productos p on p.code = i.code
  join _rf_dest d on d.code = i.code
  where mi.price <> p.price
     or (p.cost is not null and mi.cost is distinct from p.cost)
     or mi.tax_mode <> 'inclusive'
     or mi.category_id is distinct from d.category_id
     or mi.is_beverage <> (d.area = 'bar');
  if v_n > 0 then
    raise exception '% productos con precio, costo, impuesto o categoría incorrectos. Revertido.', v_n;
  end if;

  select count(*) into v_n
  from _rf_ids i
  where not exists (select 1 from public.menu_item_taxes x
                    where x.item_id = i.id and x.tax_id = v_itbis_id)
     or not exists (select 1 from public.menu_item_taxes x
                    where x.item_id = i.id and x.tax_id = v_ley_id)
     or exists (select 1 from public.menu_item_taxes x
                where x.item_id = i.id and x.tax_id not in (v_itbis_id, v_ley_id));
  if v_n > 0 then
    raise exception '% productos sin el juego ITBIS + Ley exacto. Revertido.', v_n;
  end if;

  select count(*) into v_n
  from _rf_ids i
  join public.menu_items mi on mi.id = i.id
  join _rf_dest d on d.code = i.code
  where mi.print_area_code is distinct from d.area_code
     or (select count(*) from public.menu_item_print_areas x
         where x.menu_item_id = i.id) <> case when d.area_id is null then 0 else 1 end
     or (d.area_id is not null
         and not exists (select 1 from public.menu_item_print_areas x
                         where x.menu_item_id = i.id and x.print_area_id = d.area_id));
  if v_n > 0 then
    raise exception '% productos sin área de comanda o con legacy y N:M en desacuerdo. Revertido.', v_n;
  end if;

  select count(*) into v_n
  from _rf_ids i
  where not exists (select 1 from public.menu_item_links l
                    where l.menu_id = v_menu_id and l.item_id = i.id);
  if v_n > 0 then
    raise exception '% productos fuera del menú: no saldrían en la caja. Revertido.', v_n;
  end if;

  raise notice 'OK: % productos (% ya existían), cocina=%, bar=%. Commit.',
    v_esperados, (select count(*) from _rf_cand),
    coalesce(v_cocina_code, 'ninguna (cocina apagada)'),
    coalesce(v_bar_code, 'ninguna (cocina apagada)');
end $$;

commit;

-- ============================================================================
-- REPORTE: todas las filas deben decir ✓
-- ============================================================================

with
biz as (
  select '24babbc7-5d00-4c99-85d5-203825f8e33c'::uuid as id
),
esperados as (
  select count(*)::int as n,
         count(*) filter (where cost is not null)::int as con_costo
  from _rf_productos
),
items as (
  select mi.*, p.price as precio_lista, p.cost as costo_lista, c.area
  from public.menu_items mi
  join biz on mi.business_id = biz.id
  join _rf_productos p on p.code = btrim(mi.sku)
  join _rf_categorias c on c.name = p.categoria
  where mi.is_active
),
itbis as (
  select t.* from public.taxes t, biz
  where t.business_id = biz.id
    and t.name ilike '%itbis%' and t.rate = 18 and coalesce(t.is_active, true)
  limit 1
),
ley as (
  select t.* from public.taxes t, biz
  where t.business_id = biz.id
    and t.rate = 10 and t.name not ilike '%itbis%' and coalesce(t.is_active, true)
  limit 1
),
juegos as (
  select i.id,
         coalesce((select string_agg(format('%s %s%%', t.name, t.rate), ' + '
                                     order by t.rate desc, t.name)
                   from public.menu_item_taxes x
                   join public.taxes t on t.id = x.tax_id
                   where x.item_id = i.id), 'SIN IMPUESTO') as juego
  from items i
),
ajustes as (
  select coalesce((s.j->>'kitchen_enabled')::boolean, true) as cocina_encendida,
         coalesce((s.j->>'service_fee_enabled')::boolean, false) as ley_por_orden
  from (select to_jsonb(bs) as j from public.business_settings bs, biz
        where bs.business_id = biz.id
        union all
        select '{}'::jsonb
        where not exists (select 1 from public.business_settings bs, biz
                          where bs.business_id = biz.id)) s
),
ruta as (
  select i.area, a.id as area_id, a.name, a.code
  from items i
  join public.menu_item_print_areas x on x.menu_item_id = i.id
  join public.print_areas a on a.id = x.print_area_id
),
r(orden, concepto, encontrado, esperado, ok) as (
  select 1, 'Productos de la lista (activos)',
         (select count(*) from items)::text, (select n from esperados)::text,
         (select count(*) from items) = (select n from esperados)
  union all
  select 2, 'Con precio distinto a la lista',
         (select count(*) from items where price <> precio_lista)::text, '0',
         (select count(*) from items where price <> precio_lista) = 0
  union all
  select 3, 'Con el costo del CSV',
         (select count(*) from items
          where costo_lista is not null and cost = costo_lista)::text,
         (select con_costo from esperados)::text,
         (select count(*) from items where costo_lista is not null and cost = costo_lista)
         = (select con_costo from esperados)
  union all
  select 4, 'Con impuestos incluidos (inclusive)',
         (select count(*) from items where tax_mode = 'inclusive')::text,
         (select n from esperados)::text,
         (select count(*) from items where tax_mode = 'inclusive') = (select n from esperados)
  union all
  select 5, 'Juego de impuestos',
         (select string_agg(format('%s (%s)', juego, n), ' · ')
          from (select juego, count(*) as n from juegos group by juego) g),
         'ITBIS 18% + Ley 10% en todos',
         (select count(*) from juegos j
          where exists (select 1 from public.menu_item_taxes x join itbis t on t.id = x.tax_id
                        where x.item_id = j.id)
            and exists (select 1 from public.menu_item_taxes x join ley t on t.id = x.tax_id
                        where x.item_id = j.id)
            and (select count(*) from public.menu_item_taxes x where x.item_id = j.id) = 2)
         = (select n from esperados)
  union all
  select 6, 'Ley 10% por orden (service_fee_enabled)',
         case when (select ley_por_orden from ajustes) then 'ENCENDIDA' else 'apagada' end,
         'apagada',
         not (select ley_por_orden from ajustes)
  union all
  select 7, 'Ejemplo: SHAWARMA CLASICO POLLO $537.60',
         (select format('base %s + ITBIS %s + Ley %s = %s',
                        round(i.price / 1.28, 2), round(i.price / 1.28 * 0.18, 2),
                        round(i.price / 1.28 * 0.10, 2), i.price)
          from items i where i.sku = 'ART00007'),
         'base 420.00 + ITBIS 75.60 + Ley 42.00 = 537.60',
         (select i.price = 537.60 from items i where i.sku = 'ART00007')
  union all
  select 8, 'Comida → área: ' || case
            when not (select cocina_encendida from ajustes) then 'ninguna (cocina apagada)'
            else coalesce((select string_agg(distinct name || ' (' || code || ')', ', ')
                           from ruta where area = 'cocina'), '—') end,
         (select count(distinct x.menu_item_id) from public.menu_item_print_areas x
          join items i on i.id = x.menu_item_id where i.area = 'cocina')::text,
         case when (select cocina_encendida from ajustes)
              then (select count(*) from items where area = 'cocina')::text else '0' end,
         case when (select cocina_encendida from ajustes)
              then (select count(distinct x.menu_item_id) from public.menu_item_print_areas x
                    join items i on i.id = x.menu_item_id where i.area = 'cocina')
                   = (select count(*) from items where area = 'cocina')
                   and (select count(distinct area_id) from ruta where area = 'cocina') = 1
              else not exists (select 1 from ruta) end
  union all
  select 9, 'Bebidas → área: ' || case
            when not (select cocina_encendida from ajustes) then 'ninguna (cocina apagada)'
            else coalesce((select string_agg(distinct name || ' (' || code || ')', ', ')
                           from ruta where area = 'bar'), '—') end,
         (select count(distinct x.menu_item_id) from public.menu_item_print_areas x
          join items i on i.id = x.menu_item_id where i.area = 'bar')::text,
         case when (select cocina_encendida from ajustes)
              then (select count(*) from items where area = 'bar')::text else '0' end,
         case when (select cocina_encendida from ajustes)
              then (select count(distinct x.menu_item_id) from public.menu_item_print_areas x
                    join items i on i.id = x.menu_item_id where i.area = 'bar')
                   = (select count(*) from items where area = 'bar')
                   and (select count(distinct area_id) from ruta where area = 'bar') = 1
              else not exists (select 1 from ruta) end
  union all
  select 10, 'Legacy print_area_code igual a la N:M',
         (select count(*) from items i
          where i.print_area_code is not distinct from (
            select a.code from public.menu_item_print_areas x
            join public.print_areas a on a.id = x.print_area_id
            where x.menu_item_id = i.id limit 1))::text, (select n from esperados)::text,
         (select count(*) from items i
          where i.print_area_code is not distinct from (
            select a.code from public.menu_item_print_areas x
            join public.print_areas a on a.id = x.print_area_id
            where x.menu_item_id = i.id limit 1)) = (select n from esperados)
  union all
  select 11, 'Enlazados al menú de la caja',
         (select count(*) from items i where exists (
            select 1 from public.menu_item_links l where l.item_id = i.id))::text,
         (select n from esperados)::text,
         (select count(*) from items i where exists (
            select 1 from public.menu_item_links l where l.item_id = i.id))
         = (select n from esperados)
  union all
  select 12, 'Impresoras en el área de la cocina',
         case when not (select cocina_encendida from ajustes) then 'no aplica'
              else (select count(*) from public.print_area_printers p
                    where p.area_id in (select area_id from ruta where area = 'cocina'))::text end,
         '1 o más',
         not (select cocina_encendida from ajustes)
         or (select count(*) from public.print_area_printers p
             where p.area_id in (select area_id from ruta where area = 'cocina')) > 0
  union all
  select 13, 'Impresoras en el área del bar',
         case when not (select cocina_encendida from ajustes) then 'no aplica'
              else (select count(*) from public.print_area_printers p
                    where p.area_id in (select area_id from ruta where area = 'bar'))::text end,
         '1 o más',
         not (select cocina_encendida from ajustes)
         or (select count(*) from public.print_area_printers p
             where p.area_id in (select area_id from ruta where area = 'bar')) > 0
  union all
  select 14, 'ITBIS en mesa / rápida / llevar / delivery',
         coalesce((select concat_ws(' / ',
                     case when apply_on_zone     then 'sí' else 'NO' end,
                     case when apply_on_quick    then 'sí' else 'NO' end,
                     case when apply_on_takeout  then 'sí' else 'NO' end,
                     case when apply_on_delivery then 'sí' else 'NO' end) from itbis), '—'),
         'sí / sí / sí / sí',
         coalesce((select apply_on_zone and apply_on_quick
                          and apply_on_takeout and apply_on_delivery from itbis), false)
  union all
  select 15, 'Ley en mesa / rápida / llevar / delivery',
         coalesce((select concat_ws(' / ',
                     case when apply_on_zone     then 'sí' else 'NO' end,
                     case when apply_on_quick    then 'sí' else 'NO' end,
                     case when apply_on_takeout  then 'sí' else 'NO' end,
                     case when apply_on_delivery then 'sí' else 'NO' end) from ley), '—'),
         'sí en mesa (lo demás lo decide el dueño)',
         coalesce((select apply_on_zone from ley), false)
  union all
  select 16, 'Categorías con productos de la lista',
         (select count(distinct category_id) from items)::text,
         (select count(*) from _rf_categorias)::text,
         (select count(distinct category_id) from items) = (select count(*) from _rf_categorias)
  union all
  select 17, 'HEINEKEN en el catálogo (sin duplicar)',
         (select count(*) from public.menu_items mi, biz
          where mi.business_id = biz.id
            and pg_temp.norm(mi.name) in ('heineken', 'cerveza heineken'))::text,
         '1',
         (select count(*) from public.menu_items mi, biz
          where mi.business_id = biz.id
            and pg_temp.norm(mi.name) in ('heineken', 'cerveza heineken')) = 1
)
select concepto, encontrado, esperado,
       case when ok then '✓' else '✗ REVISAR' end as estado
from r
order by orden;
