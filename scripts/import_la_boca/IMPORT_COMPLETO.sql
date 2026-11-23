-- ============================================================================
-- CARGA COMPLETA DEL MENÚ NUEVO — LA BOCA LICOR STORE
-- Business 45f7b538-b511-4a43-a7f8-0a965e81e0c1
--
-- ⚠ ARCHIVO GENERADO por build_import.py desde _tpl_import.sql, a partir de
--   revision_cajas.csv y menu_actual_sin_par.csv (18-11-2026).
--   No lo edites a mano: corrige las planillas (o el .py) y regenera.
-- ============================================================================
--
-- QUÉ HACE
--   357 productos sueltos con código de barras (las botellas del
--     archivo del sistema anterior): 352 con código de barras, todos con
--     su código viejo como sku.
--   212 cajas o paquetes. Cada una descuenta N botellas de su insumo
--     (receta).
--   8 entran SIN inventario: cajas del menú actual sin botella asignada
--     y servicios como el delivery.
--   107 productos que el menú actual tenía y el archivo no (snacks,
--     tequilas…). Entran sin código de barras, con sku MA-xxxxxx.
--   Todo lo demás que esté activo en el negocio SE APAGA (is_active = false).
--     Ese es el menú viejo sin códigos. No se borra nada: el historial y los
--     reportes quedan intactos, y 99_rollback.sql lo vuelve a encender.
--
-- PRECIOS E IMPUESTO
--   ITBIS 18% INCLUIDO en el precio (tax_mode = 'inclusive'), sin Ley 10%:
--   el cliente paga el precio de la planilla. menu_item_taxes es la ÚNICA
--   fuente del impuesto: sin la fila, la factura sale con ITBIS 0.00.
--
-- INVENTARIO (decisión del dueño, 18-nov)
--   Existencia en 0: después se hace un conteo físico en la app.
--   Botella y producto suelto = un insumo 1:1 (vendes 1, descuenta 1), con su
--   unidad de compra (Caja de N) para que las compras conviertan solas.
--   allow_negative_sale = true: con existencia en 0 la caja no debe esconder
--   ni trabar productos hasta que se haga el conteo.
--   inventory_mode pasa de 'none' a 'basic'.
--
-- ÁREA DE PRODUCCIÓN
--   Solo Barra (code `bar`). Se crea si no existe y TODO se rutea ahí, por los
--   DOS mecanismos (menu_item_print_areas y el legacy print_area_code).
--   Impresora de Barra: NINGUNA (el área existe para que «Enviar» no falle; las comandas no se imprimen).
--
-- CÓMO CORRERLO
--   1. 00_diagnostico.sql (solo lee).
--   2. Este archivo, ENTERO, en el SQL Editor. Va en UNA transacción: si algo
--      no cuadra, aborta y no escribe nada. La tabla del final debe decir ✓ en
--      todas las filas.
--   3. En cada caja: volver a bajar el catálogo.
--
-- SE PUEDE RE-CORRER: empareja por sku (o código de barras). Lo que ya existe
--   se actualiza; lo que falta se inserta.
-- ============================================================================

begin;

create temp table _lb (
  sku           text primary key,
  tipo          text not null check (tipo in ('botella', 'suelto', 'caja', 'sin_inventario')),
  name          text not null,
  categoria     text not null,
  price         numeric(12,2) not null check (price > 0),
  cost          numeric,
  barcode       text,
  is_bev        boolean not null,
  posicion      int not null,
  botella_sku   text,     -- caja: la botella que descuenta
  unidades      numeric,  -- caja: botellas que descuenta · botella: unidades de la caja de compra
  purchase_unit text      -- botella: 'Caja' o 'Paquete' si se compra por caja
) on commit drop;

insert into _lb (sku, tipo, name, categoria, price, cost, barcode, is_bev, posicion, botella_sku, unidades, purchase_unit) values
  ('370', 'botella', 'BOHEMIA ESPECIAL 355 ML', 'CERVEZAS', 110.0, 91.65, '74618903', true, 1, null, 24, 'Caja'),
  ('79', 'botella', 'BOHEMIA ESPECIAL GRANDE 22 OZ', 'CERVEZAS', 150.0, 132.31, '74628711', true, 2, null, 16, 'Caja'),
  ('MA-5F5AD7', 'suelto', 'CERVAZA MILLER 22 ONZ', 'CERVEZAS', 200.0, null, null, true, 3, null, null, null),
  ('42', 'botella', 'CERVEZA 1906 RESERVA ESPECIAL 33CL', 'CERVEZAS', 150.0, 122.5, '8412598004964', true, 4, null, null, null),
  ('350', 'botella', 'CERVEZA BENEDITA 12OZ', 'CERVEZAS', 125.0, 106.25, '7467303621494', true, 5, null, null, null),
  ('2', 'botella', 'CERVEZA BLUE MOON 12OZ', 'CERVEZAS', 170.0, 138.0, '08787337', true, 6, null, 24, 'Caja'),
  ('96', 'botella', 'CERVEZA BRAHMA LIGHT 12OZ', 'CERVEZAS', 100.0, 83.61, '7468973200194', true, 7, null, 24, 'Caja'),
  ('97', 'botella', 'CERVEZA BRAHMA LIGHT 22OZ', 'CERVEZAS', 150.0, 125.65, '7468973200200', true, 8, null, 16, 'Caja'),
  ('37', 'botella', 'CERVEZA CON TEQUILA DESPERADOS 330ML', 'CERVEZAS', 170.0, 137.5, '3155930006015', true, 9, null, null, null),
  ('358', 'botella', 'CERVEZA CORONA CERO 0.0% 355ML', 'CERVEZAS', 120.0, 104.29, '7503044233180', true, 10, null, 24, 'Caja'),
  ('309', 'botella', 'CERVEZA CORONA EXTRA 210ML', 'CERVEZAS', 100.0, 72.88, '7503034941217', true, 11, null, 24, 'Caja'),
  ('109', 'botella', 'CERVEZA CORONA EXTRA 330ML', 'CERVEZAS', 150.0, 114.59, '7503034941200', true, 12, null, 24, 'Caja'),
  ('MA-7A5C91', 'suelto', 'CERVEZA DESPERADO RED', 'CERVEZAS', 170.0, null, null, true, 13, null, null, null),
  ('49', 'botella', 'CERVEZA GALLO 350ML', 'CERVEZAS', 120.0, 4.25, '7401000702056', true, 14, null, 24, 'Caja'),
  ('50', 'botella', 'CERVEZA HEINEKEN 700ML', 'CERVEZAS', 200.0, 164.58, '8712000030582', true, 15, null, 12, 'Caja'),
  ('41', 'botella', 'CERVEZA MILLER LATA 10OZ', 'CERVEZAS', 120.0, 97.5, '034100005610', true, 16, null, null, null),
  ('356', 'botella', 'CERVEZA ONE LATA 16OZ', 'CERVEZAS', 110.0, 85.0, '7463172803689', true, 17, null, 6, 'Paquete'),
  ('355', 'botella', 'CERVEZA ONE LATA 355ML', 'CERVEZAS', 90.0, 76.5, '7463172803221', true, 18, null, 6, 'Paquete'),
  ('20', 'botella', 'CERVEZA PAULANER DE TRIGO DUNKEL 500ML', 'CERVEZAS', 240.0, 195.0, '4066600303336', true, 19, null, null, null),
  ('77', 'botella', 'CERVEZA PRESIDENTE DURA 22OZ', 'CERVEZAS', 175.0, 140.58, '74601554', true, 20, null, 16, 'Caja'),
  ('82', 'botella', 'CERVEZA PRESIDENTE LIGHT 33.8OZ', 'CERVEZAS', 200.0, 156.45, '74600076', true, 21, null, 12, 'Caja'),
  ('94', 'botella', 'CERVEZA PRESIDENTE LIGHT 8OZ', 'CERVEZAS', 80.0, 68.48, '7463172802132', true, 22, null, 6, 'Paquete'),
  ('101', 'botella', 'CERVEZA PRESIDENTE LIGHT LATA 12OZ', 'CERVEZAS', 95.0, 84.0, '74604104', true, 23, null, 6, 'Paquete'),
  ('80', 'botella', 'CERVEZA PRESIDENTE MEDIANA LIGHT 22OZ', 'CERVEZAS', 175.0, 140.58, '74601561', true, 24, null, 16, 'Caja'),
  ('MA-625006', 'suelto', 'CERVEZA PRESIDENTE NORMAL 33.8OZ', 'CERVEZAS', 200.0, null, null, true, 25, null, null, null),
  ('81', 'botella', 'CERVEZA PRESIDENTE PEQUENA LIGHT 12OZ', 'CERVEZAS', 130.0, 84.94, '74621774', true, 26, null, 24, 'Caja'),
  ('78', 'botella', 'CERVEZA PRESIDENTE PEQUENA NORMAL12OZ', 'CERVEZAS', 130.0, 84.39, '74621767', true, 27, null, 24, 'Caja'),
  ('48', 'botella', 'CERVEZA REPUBLICA LATA 500ML', 'CERVEZAS', 120.0, 97.5, '8423453915011', true, 28, null, null, null),
  ('MA-C748E9', 'suelto', 'CERVEZA SMIRNOFF BLUE RASPBERRY', 'CERVEZAS', 170.0, null, null, true, 29, null, null, null),
  ('3', 'botella', 'CERVEZA SMIRNOFF ICE GREEN APPLE 330 ML', 'CERVEZAS', 180.0, 136.46, '082000727477', true, 30, null, 24, 'Caja'),
  ('4', 'botella', 'CERVEZA SMIRNOFF ICE RASPBERRY 330 ML', 'CERVEZAS', 180.0, 142.0, '082000789727', true, 31, null, 24, 'Caja'),
  ('5', 'botella', 'CERVEZA SMIRNOFF ICE ROJA 330 ML', 'CERVEZAS', 180.0, 127.92, '082000723844', true, 32, null, 24, 'Caja'),
  ('84', 'botella', 'CERVEZA THE ONE 12OZ', 'CERVEZAS', 110.0, 70.4, '74601325', true, 33, null, 24, 'Caja'),
  ('83', 'botella', 'CERVEZA THE ONE 22OZ', 'CERVEZAS', 150.0, 104.02, '74601127', true, 34, null, 16, 'Caja'),
  ('46', 'botella', 'CERVEZAS 5.0 LAGER BEER ROJA 500ML', 'CERVEZAS', 120.0, 4.26, '4014086096334', true, 35, null, 24, 'Paquete'),
  ('45', 'botella', 'CERVEZAS 5.0 PILS BEER NEGRA 500ML', 'CERVEZAS', 120.0, 4.26, '4014086096365', true, 36, null, 24, 'Paquete'),
  ('22', 'botella', 'CERVEZAS 5.0 TRICOLOR 500ML', 'CERVEZAS', 120.0, 97.5, '4014086096518', true, 37, null, 24, 'Caja'),
  ('44', 'botella', 'CERVEZAS 5.0 WISS BEER AMARILLA 500ML', 'CERVEZAS', 120.0, 4.26, '4014086096303', true, 38, null, 24, 'Paquete'),
  ('23', 'botella', 'CERVEZAS 9.0 MORADA 500ML', 'CERVEZAS', 185.0, 150.0, '4014086090370', true, 39, null, 24, 'Caja'),
  ('36', 'botella', 'CERVEZAS ESTRELLA GALICIA ESPECIAL 0.0 25CL', 'CERVEZAS', 90.0, 75.0, '8412598001659', true, 40, null, null, null),
  ('21', 'botella', 'CERVEZAS ESTRELLA GALICIA ESPECIAL 33CL', 'CERVEZAS', 140.0, 75.0, '8412598005831', true, 41, null, 24, 'Caja'),
  ('19', 'botella', 'CERVEZAS PAULANER DE TRIGO RUBIA 500ML', 'CERVEZAS', 240.0, 195.0, '4066600060741', true, 42, null, null, null),
  ('306', 'botella', 'COORS LIGHT LATA 8OZ', 'CERVEZAS', 80.0, 53.75, '08780538', true, 43, null, 24, 'Caja'),
  ('MA-042790', 'suelto', 'ESTRELLA GALICIA SIN GLUTEN 33CL', 'CERVEZAS', 140.0, null, null, true, 44, null, null, null),
  ('194', 'botella', 'FOUR LOKO BLUE 473ML 12%A', 'CERVEZAS', 250.0, 223.31, '849806002319', true, 45, null, 6, 'Paquete'),
  ('222', 'botella', 'FOUR LOKO GOLD 355ML', 'CERVEZAS', 180.0, 164.39, '849806005334', true, 46, null, null, null),
  ('221', 'botella', 'FOUR LOKO GOLD 473ML 12%A', 'CERVEZAS', 250.0, 223.31, '849806001756', true, 47, null, 6, 'Paquete'),
  ('195', 'botella', 'FOUR LOKO GREEN 473ML 12%A', 'CERVEZAS', 250.0, 223.31, '849806001855', true, 48, null, 6, 'Paquete'),
  ('198', 'botella', 'FOUR LOKO MARACUYA 473ML 12%A', 'CERVEZAS', 250.0, 223.31, '849806004962', true, 49, null, 6, 'Paquete'),
  ('193', 'botella', 'FOUR LOKO PONCHE DE FRUTAS 473ML 12%A', 'CERVEZAS', 250.0, 38.61, '849806001220', true, 50, null, 6, 'Paquete'),
  ('197', 'botella', 'FOUR LOKO SANDIA 473ML 12%A', 'CERVEZAS', 250.0, 223.31, '849806001206', true, 51, null, 6, 'Paquete'),
  ('91', 'botella', 'FRANZISKANER HWH 355ML', 'CERVEZAS', 140.0, 127.99, '088394000325', true, 52, null, 24, 'Caja'),
  ('MA-967DEC', 'suelto', 'HEINEK DE LATA 250 ML', 'CERVEZAS', 100.0, null, null, true, 53, null, null, null),
  ('305', 'botella', 'HEINEKEN BOTELLA 330ML', 'CERVEZAS', 150.0, 120.83, '8712000030575', true, 54, null, 24, 'Caja'),
  ('89', 'botella', 'LEFFE BLONDE 330ML', 'CERVEZAS', 145.0, 128.52, '5410228142089', true, 55, null, 24, 'Caja'),
  ('90', 'botella', 'LEFFE BRUNE 330ML', 'CERVEZAS', 145.0, 128.52, '5410228146162', true, 56, null, 24, 'Caja'),
  ('357', 'botella', 'MICHELOB ULTRA', 'CERVEZAS', 120.0, 97.21, '01833225', true, 57, null, 24, 'Caja'),
  ('102', 'botella', 'MODELO ESPECIAL BOTELLA 355ML', 'CERVEZAS', 130.0, 86.17, '7463172802996', true, 58, null, 24, 'Caja'),
  ('103', 'botella', 'MODELO ESPECIAL DE LATA 12OZ', 'CERVEZAS', 100.0, 105.36, '7463172802682', true, 59, null, 24, 'Caja'),
  ('MA-16C5C6', 'suelto', 'MODELO ESPECIAL LATA 8OZ', 'CERVEZAS', 80.0, null, null, true, 60, null, null, null),
  ('92', 'botella', 'MODELO ESPECIAL NEGRA 355ML', 'CERVEZAS', 200.0, 120.37, '75031589', true, 61, null, 24, 'Caja'),
  ('98', 'botella', 'MODELO LATA SIX PACK 8OZ', 'CERVEZAS', 90.0, 75.48, '7463172802545', true, 62, null, 6, 'Paquete'),
  ('106', 'botella', 'PRESIDENTE BLACK 355ML', 'CERVEZAS', 125.0, 85.14, '7463172803764', true, 63, null, 24, 'Caja'),
  ('88', 'botella', 'STELLA ARTOIS 330ML', 'CERVEZAS', 140.0, 120.37, '7501064199141', true, 64, null, 24, 'Caja'),
  ('MA-06CCAD', 'suelto', 'THE ONE 33OZ', 'CERVEZAS', 175.0, null, null, true, 65, null, null, null),
  ('70', 'botella', 'BACARDI OAKHEART SPICED 750 ML', 'RON', 570.0, 475.0, '080480001520', true, 1, null, null, null),
  ('259', 'botella', 'BARCELO BLAN 1750ML', 'RON', 1450.0, null, '7461323129824', true, 2, null, null, null),
  ('MA-481C62', 'suelto', 'BARCELO BLANCO ANEJADO 700ML', 'RON', 650.0, null, null, true, 3, null, null, null),
  ('MA-63CB9E', 'suelto', 'BARCELÓ NOW', 'RON', 950.0, null, null, true, 4, null, null, null),
  ('252', 'botella', 'BRUGAL 188 700ML', 'RON', 1130.0, 980.34, '7460855230206', true, 5, null, 12, 'Caja'),
  ('MA-B10E1C', 'suelto', 'BRUGAL 1888 RON DOBLEMENTE AÑEJADO 700 ML', 'RON', 2250.0, null, null, true, 6, null, null, null),
  ('257', 'botella', 'BRUGAL DOBLE RESERVA 700ML', 'RON', 1000.0, 816.67, '7460855233498', true, 7, null, 12, 'Caja'),
  ('255', 'botella', 'BRUGAL LEYENDA 700ML', 'RON', 1400.0, 1092.22, '7460855208694', true, 8, null, 6, 'Caja'),
  ('256', 'botella', 'BRUGAL LEYENDA GOLD COGNA 700ML', 'RON', 1750.0, 1525.0, '7460855237991', true, 9, null, 6, 'Caja'),
  ('258', 'botella', 'BRUGAL TRIPLE RESERVA 700ML', 'RON', 1200.0, 888.46, '7460855238066', true, 10, null, 12, 'Caja'),
  ('254', 'botella', 'BRUGAL XV 1750ML', 'RON', 1800.0, 1333.97, '7460855235256', true, 11, null, 6, 'Caja'),
  ('253', 'botella', 'BRUGAL XV 350ML', 'RON', 400.0, 320.03, '7460855235263', true, 12, null, 24, 'Caja'),
  ('251', 'botella', 'BRUGAL XV 700ML', 'RON', 700.0, 593.85, '7460855235270', true, 13, null, 12, 'Caja'),
  ('211', 'botella', 'CARTA BLANCA 2 175ML', 'RON', 135.0, 119.9, '742832855549', true, 14, null, null, null),
  ('209', 'botella', 'CARTA BLANCA 2 700ML', 'RON', 445.0, 404.91, '742832855525', true, 15, null, 6, 'Caja'),
  ('MA-05A513', 'suelto', 'CERVICIO DOBLE RESERVA', 'RON', 1500.0, null, null, true, 16, null, null, null),
  ('MA-79EA62', 'suelto', 'COMBO DOBLE RESERVA Y JUGO DE MANZANA', 'RON', 1100.0, null, null, true, 17, null, null, null),
  ('MA-C05D72', 'suelto', 'DOBLE RESERVA 350ML', 'RON', 550.0, null, null, true, 18, null, null, null),
  ('325', 'botella', 'DON MIGUEL HOUSE BLEND', 'RON', 1450.0, 1225.0, '7467303626260', true, 19, null, null, null),
  ('326', 'botella', 'DON MIGUEL SPECIAL BLEND', 'RON', 1600.0, 1250.0, '7467303626277', true, 20, null, null, null),
  ('248', 'botella', 'EXTRA VIEJO 1750ML GALON', 'RON', 1600.0, 1316.67, '74683826', true, 21, null, 6, 'Caja'),
  ('250', 'botella', 'EXTRA VIEJO 350ML', 'RON', 420.0, 296.88, '7460855234983', true, 22, null, 24, 'Caja'),
  ('249', 'botella', 'EXTRA VIEJO 700ML', 'RON', 700.0, 591.67, '7460855234990', true, 23, null, 12, 'Caja'),
  ('313', 'botella', 'EXTRA VIEJO FULL', 'RON', 900.0, 754.17, '7460855234976', true, 24, null, 12, 'Caja'),
  ('349', 'botella', 'MORIR SONANDO', 'RON', 1150.0, 975.0, '7461592130453', true, 25, null, null, null),
  ('344', 'botella', 'PONCHE CUBA', 'RON', 1100.0, 900.0, '9501007301509', true, 26, null, null, null),
  ('215', 'botella', 'PUNTACANA CLUB RON MUY VIEJO 700ML', 'RON', 890.0, 809.86, '7466871107485', true, 27, null, null, null),
  ('216', 'botella', 'PUNTACANA CLUB RON SILVER DRY 700ML', 'RON', 750.0, 679.92, '7466871107508', true, 28, null, null, null),
  ('53', 'botella', 'RON BARCELO GRAN AÑEJO 1750ML', 'RON', 1350.0, 1233.33, '7461323129800', true, 29, null, null, null),
  ('51', 'botella', 'RON BARCELO GRAN AÑEJO 350ML', 'RON', 350.0, 279.17, '7461323129411', true, 30, null, 24, 'Caja'),
  ('52', 'botella', 'RON BARCELO GRAN AÑEJO 700ML', 'RON', 700.0, 526.67, '7461323129350', true, 31, null, 12, 'Caja'),
  ('261', 'botella', 'RON BARCELO IMPERIAL 700ML', 'RON', 1400.0, 1115.0, '7461323129138', true, 32, null, null, null),
  ('MA-7D90A6', 'suelto', 'RON BARCELÓ BLANCO AÑEJADO 1750ML', 'RON', 1450.0, null, null, true, 33, null, null, null),
  ('260', 'botella', 'RON BARCELÓ BLANCO AÑEJADO 350ML', 'RON', 330.0, 280.0, '7461323129619', true, 34, null, null, null),
  ('262', 'botella', 'RON BARCELÓ IMPERIAL RARE BLENDS 700ML', 'RON', 1600.0, null, '7461281118533', true, 35, null, null, null),
  ('183', 'botella', 'RON BERMUDE ANEJO SELECTO 350ML', 'RON', 350.0, 314.96, '7460522300171', true, 36, null, null, null),
  ('182', 'botella', 'RON BERMUDE BLANCO 350ML', 'RON', 295.0, 265.96, '7460522300034', true, 37, null, null, null),
  ('181', 'botella', 'RON BERMUDE DON ARMANDO 700ML', 'RON', 2824.57, 2567.79, '7460522300447', true, 38, null, null, null),
  ('180', 'botella', 'RON BERMUDEZ BLANCO 700ML', 'RON', 525.0, 474.51, '7460522300041', true, 39, null, 12, 'Caja'),
  ('212', 'botella', 'RON BERMUDEZ PALO VIEJO 175ML', 'RON', 135.0, 120.95, '74641536', true, 40, null, null, null),
  ('247', 'botella', 'RON BRUGAL AÑEJO 1750ML', 'RON', 1390.0, 1206.48, '7460855200407', true, 41, null, 6, 'Caja'),
  ('246', 'botella', 'RON BRUGAL AÑEJO 350 ML', 'RON', 350.0, 283.33, '74624201', true, 42, null, 24, 'Caja'),
  ('245', 'botella', 'RON BRUGAL AÑEJO 700ML', 'RON', 650.0, 514.95, '74620708', true, 43, null, 12, 'Caja'),
  ('69', 'botella', 'RON COLUMBUS ANEJO 750 ML', 'RON', 390.0, 325.0, '796020600008', true, 44, null, null, null),
  ('MA-A25E5E', 'suelto', 'RON CONTRA BANDO', 'RON', 700.0, null, null, true, 45, null, null, null),
  ('230', 'botella', 'RON E. LEON JIMENES PREMIUM 750ML', 'RON', 5500.0, 4992.88, '7465603173477', true, 46, null, null, null),
  ('MA-E8AA24', 'suelto', 'BALLANTINES 10 BOT', 'WHISKY', 1500.0, null, null, true, 1, null, null, null),
  ('MA-8E204C', 'suelto', 'BALLANTINES FINEST 1000ML', 'WHISKY', 1400.0, null, null, true, 2, null, null, null),
  ('MA-2094E6', 'suelto', 'BALLANTINES FINEST BOT', 'WHISKY', 1100.0, null, null, true, 3, null, null, null),
  ('MA-FF4E48', 'suelto', 'BALLANTINES FINEST BOT 200ML', 'WHISKY', 350.0, null, null, true, 4, null, null, null),
  ('MA-529504', 'suelto', 'BLACK LEVEL 350ML', 'WHISKY', 1500.0, null, null, true, 5, null, null, null),
  ('327', 'botella', 'BUCHANAS 18 ESPECIAL RESERVER 750ML', 'WHISKY', 6200.0, 5200.0, '50196913', true, 6, null, null, null),
  ('MA-49DC32', 'suelto', 'CIMAMON BACIMG', 'WHISKY', 200.0, null, null, true, 7, null, null, null),
  ('MA-D525A9', 'suelto', 'DEWAR WHITE LABEL 700ML', 'WHISKY', 1100.0, null, null, true, 8, null, null, null),
  ('203', 'botella', 'DEWARS 12 ANOS 750ML', 'WHISKY', 2350.0, 2139.83, '5000277002542', true, 9, null, 6, 'Caja'),
  ('163', 'botella', 'DEWARS WHITE LABEL 1/750ML', 'WHISKY', 900.0, 764.94, '5000277001101', true, 10, null, 6, 'Caja'),
  ('186', 'botella', 'FIREBALL CANELILLA 200ML', 'WHISKY', 500.0, 421.96, '088004144739', true, 11, null, null, null),
  ('185', 'botella', 'FIREBALL CANELILLA 375ML', 'WHISKY', 1000.0, 629.94, '088004144722', true, 12, null, 24, 'Caja'),
  ('192', 'botella', 'FIREBALL WHISKY 50ML', 'WHISKY', 110.0, 95.5, '088004144708', true, 13, null, 10, 'Paquete'),
  ('348', 'botella', 'JACK DANIELS APPLE', 'WHISKY', 2100.0, 1750.0, '082184004371', true, 14, null, null, null),
  ('346', 'botella', 'JACK DANIELS FIRE', 'WHISKY', 2100.0, 1750.0, '082184001172', true, 15, null, null, null),
  ('347', 'botella', 'JACK DANIELS HONEY', 'WHISKY', 2100.0, 1750.0, '082184000335', true, 16, null, null, null),
  ('MA-2C1324', 'suelto', 'JACK DANIELS NEGRO', 'WHISKY', 2100.0, null, null, true, 17, null, null, null),
  ('360', 'botella', 'JONNIE WALKER GOLD LABER FULL', 'WHISKY', 5900.0, 3980.0, '5000267197753', true, 18, null, null, null),
  ('199', 'botella', 'KING LABEL CUADRADO 350ML', 'WHISKY', 350.0, 264.95, '7460522300553', true, 19, null, 24, 'Caja'),
  ('MA-66729B', 'suelto', 'KING PRIDE DE CANELA', 'WHISKY', 170.0, null, null, true, 20, null, null, null),
  ('169', 'botella', 'KINGS BLACK 350ML', 'WHISKY', 390.0, 329.94, '7460522300782', true, 21, null, null, null),
  ('214', 'botella', 'KINGS FIRE 350ML', 'WHISKY', 550.0, 501.48, '7460522300195', true, 22, null, null, null),
  ('162', 'botella', 'KINGS LABEL 175ML', 'WHISKY', 170.0, 139.94, '74698813', true, 23, null, 24, 'Caja'),
  ('170', 'botella', 'KINGS LABEL BLACK 700ML', 'WHISKY', 700.0, 594.93, '7460522300829', true, 24, null, null, null),
  ('164', 'botella', 'KINGS LABER 700ML', 'WHISKY', 550.0, 499.93, '7460522300539', true, 25, null, 12, 'Caja'),
  ('173', 'botella', 'KINGS PRIDE 1/175ML', 'WHISKY', 170.0, 135.0, '7460736910258', true, 26, null, null, null),
  ('174', 'botella', 'KINGS PRIDE 125ML', 'WHISKY', 120.0, 100.0, '7460736910296', true, 27, null, null, null),
  ('171', 'botella', 'KINGS PRIDE 350ML', 'WHISKY', 285.0, 256.89, '7460736910241', true, 28, null, null, null),
  ('323', 'botella', 'KINKGS LABEL 350ML CHATA', 'WHISKY', 350.0, 259.95, '7460522300546', true, 29, null, null, null),
  ('219', 'botella', 'MCARTHURS BLENDED SCOTCH WHISKY 200ML', 'WHISKY', 260.0, 234.91, '5010509003124', true, 30, null, 12, 'Caja'),
  ('218', 'botella', 'MCARTHURS BLENDED SCOTCH WHISKY 750ML', 'WHISKY', 615.0, 559.87, '5010509003001', true, 31, null, 6, 'Caja'),
  ('328', 'botella', 'OLD PARR 18 AÑOS 750ML', 'WHISKY', 4550.0, 3860.0, '5000281055084', true, 32, null, null, null),
  ('361', 'botella', 'OLD PARR SILVE 750ML', 'WHISKY', 1900.0, 1600.0, '5000281033280', true, 33, null, null, null),
  ('MA-979FD6', 'suelto', 'OLD PARR TROPICAL', 'WHISKY', 1950.0, null, null, true, 34, null, null, null),
  ('MA-CC0AF9', 'suelto', 'ROYAL HONEY', 'WHISKY', 350.0, null, null, true, 35, null, null, null),
  ('316', 'botella', 'ROYAL STAG WHISKY 180ML', 'WHISKY', 170.0, 143.75, '8901522002096', true, 36, null, null, null),
  ('57', 'botella', 'WHISKY BLACK AND WHITE 700CL', 'WHISKY', 1050.0, 758.33, '50196135', true, 37, null, 12, 'Caja'),
  ('58', 'botella', 'WHISKY BUCHANAN 12 AÑOS 700ML', 'WHISKY', 2700.0, 2125.0, '50196388', true, 38, null, 12, 'Caja'),
  ('59', 'botella', 'WHISKY BUCHANAN PINAPPLE 12 AÑOS 700ML', 'WHISKY', 2900.0, 2320.0, '5000196007246', true, 39, null, 12, 'Caja'),
  ('61', 'botella', 'WHISKY CHIVAS REGAL 18 AÑOS 750ML', 'WHISKY', 5500.0, 4150.0, '5000299225028', true, 40, null, null, null),
  ('60', 'botella', 'WHISKY CHIVAS REGAL 750ML', 'WHISKY', 2100.0, 1879.17, '080432400395', true, 41, null, 12, 'Caja'),
  ('28', 'botella', 'WHISKY CHIVAS ROYAL SALUTE 21 AÑOS', 'WHISKY', 17000.0, 11300.0, '5000299211243', true, 42, null, null, null),
  ('63', 'botella', 'WHISKY FIREBALL 750ML', 'WHISKY', 1650.0, 1322.92, '088004146689', true, 43, null, 12, 'Caja'),
  ('38', 'botella', 'WHISKY GRAN OLD PARR 12 AÑOS FULL', 'WHISKY', 3200.0, 2500.0, '5000281004020', true, 44, null, null, null),
  ('32', 'botella', 'WHISKY HENNESSY PURE WHITE 70CL', 'WHISKY', 4950.0, 3950.0, '3245991460205', true, 45, null, null, null),
  ('33', 'botella', 'WHISKY HENNESSY V.S.O.P. PRIVILEGE 750ML', 'WHISKY', 4550.0, 3650.0, '088110151058', true, 46, null, null, null),
  ('161', 'botella', 'WHISKY JOHNNE WALKER GOLD FULL 6/1000LT', 'WHISKY', 6200.0, 5000.0, '5000267117584', true, 47, null, null, null),
  ('17', 'botella', 'WHISKY JOHNNIE WALKER BLACK LABEL 1L', 'WHISKY', 3200.0, 2600.0, '5000267023601', true, 48, null, null, null),
  ('64', 'botella', 'WHISKY JOHNNIE WALKER BLACK LABEL 750ML', 'WHISKY', 2800.0, 2200.0, '5000267190150', true, 49, null, 12, 'Caja'),
  ('25', 'botella', 'WHISKY JOHNNIE WALKER BLUE LABEL 1000ML', 'WHISKY', 21200.0, 18000.0, '5000267114293', true, 50, null, null, null),
  ('24', 'botella', 'WHISKY JOHNNIE WALKER BLUE LABEL 750ML', 'WHISKY', 19125.0, 18000.0, '5000267114279', true, 51, null, null, null),
  ('62', 'botella', 'WHISKY JOHNNIE WALKER DOUBLE BLACK LABEL 750ML', 'WHISKY', 3300.0, 2700.0, '5000267116419', true, 52, null, 6, 'Caja'),
  ('MA-968958', 'suelto', 'WHISKY JOHNNIE WALKER DOUBLE BLACK LABEL FULL', 'WHISKY', 5000.0, null, null, true, 53, null, null, null),
  ('18', 'botella', 'WHISKY JOHNNIE WALKER GOLD LABEL 18 AÑOS 750ML', 'WHISKY', 8000.0, 6000.0, '5000267165806', true, 54, null, null, null),
  ('13', 'botella', 'WHISKY JOHNNIE WALKER GOLD LABEL 750ML', 'WHISKY', 4500.0, 3405.83, '5000267107776', true, 55, null, 6, 'Caja'),
  ('16', 'botella', 'WHISKY JOHNNIE WALKER GREEN LABEL 750ML', 'WHISKY', 4880.0, 3975.0, '5000267134338', true, 56, null, null, null),
  ('65', 'botella', 'WHISKY JOHNNIE WALKER RED LABEL 700ML', 'WHISKY', 1200.0, 911.67, '5000267014203', true, 57, null, 12, 'Caja'),
  ('MA-1F1155', 'suelto', 'WHISKY KINGS PRIDE 750 ML', 'WHISKY', 600.0, null, null, true, 58, null, null, null),
  ('226', 'botella', 'WHISKY LEGEND GOLD 175ML CHATA', 'WHISKY', 145.0, 128.9, '7462324282044', true, 59, null, 12, 'Caja'),
  ('225', 'botella', 'WHISKY LEGEND GOLD 350ML CHATA', 'WHISKY', 260.0, 234.95, '7462324282051', true, 60, null, 12, 'Caja'),
  ('224', 'botella', 'WHISKY LEGEND GOLD 350ML REDONDA', 'WHISKY', 265.0, 239.89, '7462324282037', true, 61, null, 12, 'Caja'),
  ('223', 'botella', 'WHISKY LEGEND GOLD 700ML', 'WHISKY', 515.0, 466.95, '7462324282020', true, 62, null, 12, 'Caja'),
  ('178', 'botella', 'WHISKY MC ALBERT 175ML', 'WHISKY', 170.0, 149.0, '7460736910036', true, 63, null, 24, 'Caja'),
  ('177', 'botella', 'WHISKY MC ALBERT 350ML', 'WHISKY', 300.0, 134.99, '7460736910029', true, 64, null, 24, 'Caja'),
  ('176', 'botella', 'WHISKY MC ALBERT 700ML', 'WHISKY', 600.0, 538.94, '7460736910012', true, 65, null, 6, 'Caja'),
  ('14', 'botella', 'WHISKY OLD PAR 12 AÑOS 750ML', 'WHISKY', 2200.0, 1775.0, '5000281003160', true, 66, null, 12, 'Caja'),
  ('187', 'botella', 'WHISKY SOMETHING SPECIAL 360ML CHATA', 'WHISKY', 600.0, 494.91, '5000299280140', true, 67, null, 12, 'Caja'),
  ('66', 'botella', 'WHISKY SOMETHING SPECIAL 750ML', 'WHISKY', 1100.0, 735.42, '080432402795', true, 68, null, 12, 'Caja'),
  ('67', 'botella', 'WHISKY VAT 69', 'WHISKY', 800.0, 666.67, '5000292261115', true, 69, null, 12, 'Caja'),
  ('56', 'botella', 'VODKA ABSLUT 750ML', 'VODKA', 1150.0, 950.0, '7312040017010', true, 1, null, 12, 'Caja'),
  ('40', 'botella', 'VODKA ABSOLUT EDICION LIMITADA', 'VODKA', 1350.0, 1080.0, '7312040553082', true, 2, null, null, null),
  ('35', 'botella', 'VODKA ABSOLUT GRAPEFRUIT 75CL', 'VODKA', 1450.0, 1150.0, '835229010437', true, 3, null, null, null),
  ('43', 'botella', 'VODKA ABSOLUT WATERMELONT 75CL', 'VODKA', 1500.0, 1225.0, '7312040552733', true, 4, null, null, null),
  ('210', 'botella', 'VODKA CAYMAN BLUE 700ML', 'VODKA', 900.0, 682.98, '7462324240211', true, 5, null, 6, 'Caja'),
  ('12', 'botella', 'VODKA STOLICHNAYA 750ML', 'VODKA', 1060.0, 143.0, '4750021000157', true, 6, null, 12, 'Caja'),
  ('345', 'botella', 'DON JULIO 70', 'TEQUILAS', 6250.0, 5300.0, '674545000827', true, 1, null, null, null),
  ('330', 'botella', 'DON JULIO PRIMAVERA 750 ML', 'TEQUILAS', 16300.0, 7100.0, '088076185500', true, 2, null, null, null),
  ('MA-9B152D', 'suelto', 'DON JULIO REPOSADO 1.75LT', 'TEQUILAS', 14200.0, null, null, true, 3, null, null, null),
  ('MA-351B04', 'suelto', 'TEQUILA 1800 CRISTALINO 700ML', 'TEQUILAS', 4000.0, null, null, true, 4, null, null, null),
  ('MA-55F9BC', 'suelto', 'TEQUILA ALTOS ANEJO 750ML', 'TEQUILAS', 3600.0, null, null, true, 5, null, null, null),
  ('MA-D50072', 'suelto', 'TEQUILA ALTOS PLATA 750ML', 'TEQUILAS', 2950.0, null, null, true, 6, null, null, null),
  ('MA-9D5C76', 'suelto', 'TEQUILA ALTOS REPOSADO 750ML', 'TEQUILAS', 3100.0, null, null, true, 7, null, null, null),
  ('263', 'botella', 'TEQUILA CLASE AZUL REPOSADO 750ML', 'TEQUILAS', 16500.0, 14300.0, '850014275099', true, 8, null, null, null),
  ('15', 'botella', 'TEQUILA DON JULIO REPOSADO 700ML', 'TEQUILAS', 5600.0, 4300.0, '5000281056241', true, 9, null, null, null),
  ('304', 'botella', 'TEQUILA JOSE CUERVO CLASSICO BLANCO 750ML', 'TEQUILAS', 1450.0, 1275.0, '7501035042322', true, 10, null, null, null),
  ('303', 'botella', 'TEQUILA JOSE CUERVO ESPECIAL DORADO 750ML', 'TEQUILAS', 1450.0, 1275.0, '7501035010109', true, 11, null, null, null),
  ('54', 'botella', 'TEQUILA PATRON SILVER 750ML', 'TEQUILAS', 4500.0, 3541.67, '721733000029', true, 12, null, null, null),
  ('26', 'botella', 'TEQUILA PATRON XO CAFE 750ML', 'TEQUILAS', 4500.0, 3650.0, '721733000036', true, 13, null, null, null),
  ('MA-B20B8E', 'suelto', 'TEQUILA REPOSADO PATRON FULL', 'TEQUILAS', 5500.0, null, null, true, 14, null, null, null),
  ('7', 'botella', 'GINEBRA BEEFEATER BLOOD ORANGE 750ML', 'GINEBRA', 1800.0, 1467.0, '5000299618264', true, 1, null, 6, 'Caja'),
  ('8', 'botella', 'GINEBRA BEEFEATER PINK 750ML', 'GINEBRA', 1800.0, 1467.0, '5000299618073', true, 2, null, 6, 'Caja'),
  ('184', 'botella', 'GINEBRA BERMUDEZ LONDON 350ML', 'GINEBRA', 320.0, 290.96, '7460522300478', true, 3, null, null, null),
  ('9', 'botella', 'GINEBRA BERMUDEZ LONDON DRY GIN 750ML', 'GINEBRA', 735.0, 595.83, '7460522300461', true, 4, null, 12, 'Caja'),
  ('47', 'botella', 'BAILEYS STRAWBERRIES & CREAM 700ML', 'LICORES', 1700.0, 1232.5, '5011013933457', true, 1, null, null, null),
  ('MA-6BCD05', 'suelto', 'BAILEYS THE ORIGINAL ESPRESSO CREME 750ML', 'LICORES', 1700.0, null, null, true, 2, null, null, null),
  ('30', 'botella', 'BAILEYS THE ORIGINAL IRISH CREAM 375ML', 'LICORES', 900.0, 670.0, '5011013100194', true, 3, null, null, null),
  ('29', 'botella', 'BAILEYS THE ORIGINAL IRISH CREAM 750ML', 'LICORES', 1400.0, 1175.0, '5011013100132', true, 4, null, null, null),
  ('MA-84C74B', 'suelto', 'PONCHE CREMA DE ORO', 'LICORES', 350.0, null, null, true, 5, null, null, null),
  ('MA-39A245', 'suelto', 'PONCHE CREMA DE ORO 700ML', 'LICORES', 500.0, null, null, true, 6, null, null, null),
  ('204', 'botella', 'ANTIOQUEÑO AGUARDIENTE SIN AZÚCAR 750 ML', 'AGUARDIENTE', 1595.0, 1449.97, '7702049000531', true, 1, null, 6, 'Caja'),
  ('329', 'botella', 'ANIS CONFITE 750ML', 'ANIS', 500.0, 365.0, '7468026600100', true, 1, null, null, null),
  ('190', 'botella', 'BERINGER CAL. WHITE ZINFANDEL 750ML', 'VINOS', 750.0, 679.92, '089819006526', true, 1, null, 6, 'Caja'),
  ('158', 'botella', 'CARLO ROSIS VINO ROSADO 750ML', 'VINOS', 550.0, 339.98, '085000001875', true, 2, null, 12, 'Caja'),
  ('205', 'botella', 'CARLO ROSSI DARK 750ML', 'VINOS', 550.0, 339.23, '085000029879', true, 3, null, 12, 'Caja'),
  ('206', 'botella', 'CARLO ROSSI FRUITI RED 750ML', 'VINOS', 550.0, 324.99, '085000022030', true, 4, null, 12, 'Caja'),
  ('160', 'botella', 'CARLO ROSSI VINO TINTO 750ML', 'VINOS', 550.0, 339.99, '085000001882', true, 5, null, 12, 'Caja'),
  ('213', 'botella', 'CRIMENS RED BLEND 750ML', 'VINOS', 1410.0, 1279.89, '012354009127', true, 6, null, 6, 'Caja'),
  ('189', 'botella', 'FRONTERA AFTER MIDNIGHT 750ML', 'VINOS', 540.0, 490.83, '7804320628165', true, 7, null, null, null),
  ('MA-E291BC', 'suelto', 'FRONTERA ROSADO', 'VINOS', 540.0, null, null, true, 8, null, null, null),
  ('191', 'botella', 'FRONTERA SWEET RED 750ML', 'VINOS', 540.0, 490.94, '7804320626994', true, 9, null, null, null),
  ('172', 'botella', 'FRONTERA TINTO CABERNET 750ML', 'VINOS', 540.03, 490.94, '7804320559001', true, 10, null, null, null),
  ('200', 'botella', 'GITANO 18 700ML', 'VINOS', 240.0, 199.24, '7462324252528', true, 11, null, 6, 'Caja'),
  ('MA-BCBA5B', 'suelto', 'JP CHENET ROSADO', 'VINOS', 900.0, null, null, true, 12, null, null, null),
  ('157', 'botella', 'LA FUERZA VINOTINTO 350ML', 'VINOS', 150.0, 93.23, '7460736980114', true, 13, null, 24, 'Caja'),
  ('188', 'botella', 'SANTA RITA 120 CABERNET SAUVIGNON 750ML', 'VINOS', 685.0, 623.47, '7804330311101', true, 14, null, null, null),
  ('175', 'botella', 'TISLADE CABERNERT SAUVIGNON 750ML', 'VINOS', 420.0, 379.0, '085000011423', true, 15, null, null, null),
  ('228', 'botella', 'TRABUCO VINO TINTO 750ML', 'VINOS', 350.0, 254.94, '8436559524094', true, 16, null, 12, 'Caja'),
  ('320', 'botella', 'VINO 19 CRIMEN CALI RED', 'VINOS', 1750.0, 1364.91, '012354004290', true, 17, null, null, null),
  ('55', 'botella', 'VINO 19 CRIMES RED WINE 750ML', 'VINOS', 1600.0, 1279.89, '012354000995', true, 18, null, null, null),
  ('227', 'botella', 'VINO CASTILLO DE ROSSI TINTO 750ML', 'VINOS', 340.0, 304.94, '8420209032510', true, 19, null, 12, 'Caja'),
  ('MA-61FCE6', 'suelto', 'VINO CASTRO REGIO', 'VINOS', 450.0, null, null, true, 20, null, null, null),
  ('342', 'botella', 'VINO CHARDONNAY', 'VINOS', 1600.0, 1024.0, '5603238473865', true, 21, null, null, null),
  ('39', 'botella', 'VINO CULITOS CABERNET SAUVIGÑON 720ML', 'VINOS', 1000.0, 625.0, '607054112019', true, 22, null, null, null),
  ('31', 'botella', 'VINO CULITOS MERLOT 720ML', 'VINOS', 1000.0, 625.0, '607054110176', true, 23, null, null, null),
  ('MA-C70C50', 'suelto', 'VINO CULITOS ROSADO', 'VINOS', 1000.0, null, null, true, 24, null, null, null),
  ('165', 'botella', 'VINO LA FUERZA 1 GALON', 'VINOS', 650.0, 552.18, '7460736980480', true, 25, null, 6, 'Caja'),
  ('292', 'botella', 'VINO LA FUERZA 1/2 GALON', 'VINOS', 420.0, 351.62, '7460736980206', true, 26, null, 8, 'Caja'),
  ('156', 'botella', 'VINO LA FUERZA 700ML', 'VINOS', 220.0, 211.66, '7460736980107', true, 27, null, 12, 'Caja'),
  ('341', 'botella', 'VINO MONTE PENEDO GORDO', 'VINOS', 1600.0, 1024.0, '5603238473919', true, 28, null, null, null),
  ('MA-B11E85', 'suelto', 'VINO PRIMAL ROOTS', 'VINOS', 950.0, null, null, true, 29, null, null, null),
  ('27', 'botella', 'VINO SIX EIGHT NINE RED WINE 750ML', 'VINOS', 1550.0, 1250.0, '051497322618', true, 30, null, null, null),
  ('340', 'botella', 'VINO SYRAH PORTUGAL', 'VINOS', 1600.0, 1024.0, '5603238473858', true, 31, null, null, null),
  ('202', 'botella', 'VINO TINTO CAMPEON 350ML', 'VINOS', 110.0, 91.94, '7462324252238', true, 32, null, 12, 'Caja'),
  ('201', 'botella', 'VINO TINTO CAMPEON 700ML', 'VINOS', 200.0, 175.95, '7462324252221', true, 33, null, 12, 'Caja'),
  ('243', 'botella', 'VINO VALIENTE 350ML', 'VINOS', 95.0, 84.95, '7462324252290', true, 34, null, 12, 'Caja'),
  ('244', 'botella', 'VINO VALIENTE 700ML', 'VINOS', 180.0, 165.94, '7462324252283', true, 35, null, 6, 'Caja'),
  ('168', 'botella', 'VINO VALINTE 1/0.5 GALON', 'VINOS', 335.0, 300.96, '7462324252047', true, 36, null, 6, 'Caja'),
  ('11', 'botella', 'VINO VIÑA MAIPO MERLOT 750ML', 'VINOS', 445.0, 429.17, '7804320169699', true, 37, null, 12, 'Caja'),
  ('MA-187381', 'suelto', 'CARTA NEVADA CAVA FREIXENET 750ML', 'ESPUMANTES', 950.0, null, null, true, 1, null, null, null),
  ('343', 'botella', 'CAVA SEMI SECO FRIXINET', 'ESPUMANTES', 950.0, 427.67, '8410036002091', true, 2, null, null, null),
  ('6', 'botella', 'ESPUMANTE JP CHENET ICE EDITION 750ML', 'ESPUMANTES', 900.0, 695.5, '3500610085338', true, 3, null, null, null),
  ('MA-240361', 'suelto', 'FREIXENET CARTA NEVADA SEMI SEC 750 ML', 'ESPUMANTES', 950.0, null, null, true, 4, null, null, null),
  ('302', 'botella', 'MOET CHANDON ICE IMPERIAL 75OML', 'ESPUMANTES', 5500.0, 4700.0, '3185370457054', true, 5, null, null, null),
  ('265', 'botella', 'NECTAR DEL AMOR', 'ESPUMANTES', 100.0, 25.0, null, true, 6, null, null, null),
  ('MA-FC156B', 'suelto', 'SIDRA EL MAYU', 'ESPUMANTES', 350.0, null, null, true, 7, null, null, null),
  ('MA-05FF11', 'suelto', 'SIDRA EL MAYU VERDE', 'ESPUMANTES', 350.0, null, null, true, 8, null, null, null),
  ('229', 'botella', 'SANGRIA PERQUEZ 250ML', 'SANGRIA', 95.0, 68.33, '7443034740178', true, 1, null, 6, 'Paquete'),
  ('331', 'botella', 'BAMBOO DAIQUIRI FRESA 350 ML', 'COCTELES LISTOS', 120.0, 96.16, '764009024497', true, 1, null, 24, 'Caja'),
  ('333', 'botella', 'BAMBOO MOJITO 350ML', 'COCTELES LISTOS', 120.0, 54.49, '764009011671', true, 2, null, 24, 'Caja'),
  ('332', 'botella', 'BAMBOO PIÑA COLADA 350 ML', 'COCTELES LISTOS', 120.0, 96.16, '764009047984', true, 3, null, 24, 'Caja'),
  ('362', 'botella', 'BUZZBALLZ CHOCOLATE', 'COCTELES LISTOS', 250.0, 177.5, '850035474037', true, 4, null, null, null),
  ('354', 'botella', 'BUZZBALLZ COCKTAIL CHILI MANGO 200ML', 'COCTELES LISTOS', 250.01, 177.5, '850035474082', true, 5, null, null, null),
  ('351', 'botella', 'BUZZBALLZ ESPRESSO MARTINI', 'COCTELES LISTOS', 250.0, 195.0, '850035474068', true, 6, null, null, null),
  ('363', 'botella', 'BUZZBALLZ LOTTA COLADA', 'COCTELES LISTOS', 250.0, 177.5, '850035474051', true, 7, null, null, null),
  ('352', 'botella', 'BUZZBALLZ STRAWBERRY RITA 200ML', 'COCTELES LISTOS', 250.0, 195.0, '850035474105', true, 8, null, null, null),
  ('353', 'botella', 'BUZZBALLZ TEQUILA RITA 200ML', 'COCTELES LISTOS', 250.0, 177.5, '850035474006', true, 9, null, null, null),
  ('217', 'botella', 'COCTEL CUBA LIBRE MOJITO 350ML', 'COCTELES LISTOS', 120.0, 114.98, '7500462981051', true, 10, null, 24, 'Caja'),
  ('207', 'botella', 'MOTIV VODKA CRANBERRY COOLER 300ML', 'COCTELES LISTOS', 110.0, 99.9, '7462324270232', true, 11, null, null, null),
  ('208', 'botella', 'MOTIV VODKA GREEN APPLE COOLER 300ML', 'COCTELES LISTOS', 110.0, 99.9, '7462324270249', true, 12, null, null, null),
  ('105', 'botella', 'MALTA LOWENBRAU 12OZ', 'MALTA', 70.0, 51.5, '7463172802613', true, 1, null, 24, 'Caja'),
  ('85', 'botella', 'MALTA MORENA 12OZ', 'MALTA', 45.0, 32.11, '74650309', true, 2, null, 24, 'Caja'),
  ('86', 'botella', 'MALTA MORENA 22OZ', 'MALTA', 100.0, 6.68, '74686315', true, 3, null, 12, 'Caja'),
  ('87', 'botella', 'MALTA MORENA 8OZ', 'MALTA', 30.0, 22.5, '74601769', true, 4, null, 6, 'Caja'),
  ('99', 'botella', 'MALTA MORENA LATA 12OZ', 'MALTA', 45.0, 40.12, '7463172802644', true, 5, null, 24, 'Paquete'),
  ('95', 'botella', 'MALTA MORENA LATA 8OZ', 'MALTA', 40.0, 32.1, '74604272', true, 6, null, 6, 'Paquete'),
  ('113', 'botella', '911 ENERGY DRINK 16.9OZ', 'REFRESCO', 50.0, 36.0, '7467003480551', true, 1, null, 12, 'Caja'),
  ('75', 'botella', 'COCACOLA 2LT', 'REFRESCO', 80.0, 72.0, '049000081428', true, 2, null, null, null),
  ('73', 'botella', 'COCACOLA SABOR ORIGINAL 400ML', 'REFRESCO', 25.0, 22.0, '049000057638', true, 3, null, null, null),
  ('122', 'botella', 'COCO RICO 400ML', 'REFRESCO', 35.0, 26.2, '7463172803818', true, 4, null, 12, 'Paquete'),
  ('117', 'botella', 'PEPSI BLACK 1LT', 'REFRESCO', 50.0, 33.33, '7463172803306', true, 5, null, 12, 'Paquete'),
  ('116', 'botella', 'PEPSI BLACK 2LT', 'REFRESCO', 75.0, 58.34, '7463172803313', true, 6, null, 6, 'Paquete'),
  ('118', 'botella', 'PEPSI BLACK 400ML', 'REFRESCO', 20.0, 12.25, '7463172803290', true, 7, null, 12, 'Paquete'),
  ('131', 'botella', 'RED ROCK FRAMBUESA 1LT', 'REFRESCO', 50.0, 33.33, '7463172803474', true, 8, null, 12, 'Paquete'),
  ('108', 'botella', 'RED ROCK FRAMBUESA 2LT', 'REFRESCO', 75.0, 62.5, '7468973201160', true, 9, null, 6, 'Paquete'),
  ('125', 'botella', 'RED ROCK FRMBUESA 400ML', 'REFRESCO', 25.0, 14.83, '7463172803467', true, 10, null, 12, 'Paquete'),
  ('133', 'botella', 'RED ROCK MANZANA VERDE 1LT', 'REFRESCO', 50.0, 33.33, '7463172803504', true, 11, null, 12, 'Paquete'),
  ('110', 'botella', 'RED ROCK MANZANA VERDE 2LT', 'REFRESCO', 75.0, 62.5, '7468973202761', true, 12, null, 6, 'Paquete'),
  ('127', 'botella', 'RED ROCK MANZANA VERDE 400ML', 'REFRESCO', 25.0, 14.83, '7463172803498', true, 13, null, 12, 'Paquete'),
  ('130', 'botella', 'RED ROCK MERENGUE 1LT', 'REFRESCO', 50.0, 33.33, '7463172803535', true, 14, null, 12, 'Paquete'),
  ('MA-4D3B56', 'suelto', 'RED ROCK MERENGUE 2LTS', 'REFRESCO', 75.0, null, null, true, 15, null, null, null),
  ('126', 'botella', 'RED ROCK MERENGUE 400ML', 'REFRESCO', 25.0, 16.37, '7463172803528', true, 16, null, 12, 'Paquete'),
  ('132', 'botella', 'RED ROCK NARANJA 1LT', 'REFRESCO', 50.0, 33.33, '7463172803566', true, 17, null, 12, 'Paquete'),
  ('111', 'botella', 'RED ROCK NARANJA 2LTS', 'REFRESCO', 75.0, 62.5, '7468973200293', true, 18, null, 6, 'Paquete'),
  ('128', 'botella', 'RED ROCK NARANJA 400ML', 'REFRESCO', 25.0, 14.83, '7463172803559', true, 19, null, 12, 'Paquete'),
  ('112', 'botella', 'RED ROCK UVA 2LT', 'REFRESCO', 75.0, 62.5, '7468973201177', true, 20, null, 6, 'Paquete'),
  ('129', 'botella', 'RED ROCK UVA 400ML', 'REFRESCO', 25.0, 14.83, '7463172803580', true, 21, null, 12, 'Paquete'),
  ('107', 'botella', 'REFRESCO MERENROCK PET6/2LTS', 'REFRESCO', 75.0, 62.5, '7468973201184', true, 22, null, 6, 'Paquete'),
  ('119', 'botella', 'SEVEN UP 1LT', 'REFRESCO', 25.0, 16.67, '7463172803337', true, 23, null, 24, 'Paquete'),
  ('120', 'botella', 'SEVEN UP 2 LT', 'REFRESCO', 75.0, 58.34, '7463172803344', true, 24, null, 6, 'Paquete'),
  ('121', 'botella', 'SEVEN UP 400ML', 'REFRESCO', 25.0, 14.83, '7463172803320', true, 25, null, 12, 'Paquete'),
  ('72', 'botella', 'SPRITE 400ML', 'REFRESCO', 20.0, 17.0, '049000057690', true, 26, null, null, null),
  ('286', 'botella', 'CICLÓN ENERGY DRINK LATA 500ML', 'ENERGIZANTE', 130.0, 4.17, '830207000707', true, 1, null, 24, 'Paquete'),
  ('287', 'botella', 'CICLÓN ENERGY DRINK LATA ORIGINAL 296ML', 'ENERGIZANTE', 100.0, 70.21, '830207010706', true, 2, null, 24, 'Caja'),
  ('76', 'botella', 'ENERGIZANTE MONSTER JUICE', 'ENERGIZANTE', 120.0, 100.0, '070847893110', true, 3, null, null, null),
  ('234', 'botella', 'GATORADE COOL BLUE 591ML', 'ENERGIZANTE', 50.0, 43.33, '7460548000130', true, 4, null, 24, 'Caja'),
  ('289', 'botella', 'GATORADE FIERCE MELON 600ML', 'ENERGIZANTE', 60.0, 43.31, '7460548000147', true, 5, null, 24, 'Caja'),
  ('231', 'botella', 'GATORADE FRUIT PUNCH 591ML', 'ENERGIZANTE', 60.0, 43.31, '036731001832', true, 6, null, 24, 'Caja'),
  ('288', 'botella', 'GATORADE LIMON LIME 600ML', 'ENERGIZANTE', 50.0, 43.31, '7460548000178', true, 7, null, 24, 'Caja'),
  ('232', 'botella', 'GATORADE NARANJA 591ML', 'ENERGIZANTE', 50.0, 43.31, '7460548000185', true, 8, null, 24, 'Caja'),
  ('MA-BB6B3B', 'suelto', 'GATORADE PEQUENO MORADO', 'ENERGIZANTE', 40.0, null, null, true, 9, null, null, null),
  ('MA-2CA7B1', 'suelto', 'GATORADE PEQUENO NARANJA', 'ENERGIZANTE', 40.0, null, null, true, 10, null, null, null),
  ('MA-364E7D', 'suelto', 'GATORADE PEQUEÑO', 'ENERGIZANTE', 40.0, null, null, true, 11, null, null, null),
  ('MA-61529D', 'suelto', 'GATORADE PEQUEÑO ROJO', 'ENERGIZANTE', 40.0, null, null, true, 12, null, null, null),
  ('233', 'botella', 'GATORADE UVA 591ML', 'ENERGIZANTE', 50.0, 43.33, '7460548000161', true, 13, null, 24, 'Caja'),
  ('301', 'botella', 'RED BULL 250ML', 'ENERGIZANTE', 125.0, 84.13, '9002490204006', true, 14, null, 24, 'Caja'),
  ('115', 'botella', 'RED BULL 473ML', 'ENERGIZANTE', 200.0, 150.07, '9002490267544', true, 15, null, 12, 'Caja'),
  ('114', 'botella', 'RED BULL RED 250ML', 'ENERGIZANTE', 100.0, 84.13, '9002490266288', true, 16, null, 24, 'Caja'),
  ('315', 'botella', 'VIVE100', 'ENERGIZANTE', 50.0, 33.75, '7702354936464', true, 17, null, 24, 'Caja'),
  ('365', 'botella', 'VIVE100 BLUBERRY', 'ENERGIZANTE', 60.0, 39.27, '7702354254070', true, 18, null, null, null),
  ('366', 'botella', 'VIVE100 MANZANA MIX', 'ENERGIZANTE', 60.0, 46.17, '7702354253783', true, 19, null, null, null),
  ('367', 'botella', 'VIVE100 ZERO', 'ENERGIZANTE', 60.0, 39.27, '7702354253714', true, 20, null, null, null),
  ('368', 'botella', 'VIVE100CHERRYFRESA', 'ENERGIZANTE', 60.0, 39.27, '7702354253776', true, 21, null, null, null),
  ('241', 'botella', 'SUEROX ADULTO FRUTOS ROJOS TROP 630ML', 'SUERO', 175.0, 79.97, '650240069192', true, 1, null, 12, 'Caja'),
  ('242', 'botella', 'SUEROX ADULTO LIMA LIMON 630ML', 'SUERO', 175.0, 159.9, '650240069208', true, 2, null, 6, 'Caja'),
  ('238', 'botella', 'SUEROX ADULTO MANZANA 630ML', 'SUERO', 175.0, 159.9, '650240063220', true, 3, null, 12, 'Caja'),
  ('240', 'botella', 'SUEROX ADULTO NARAJAN MANDARINA 630ML', 'SUERO', 175.0, 159.9, '650240063237', true, 4, null, 12, 'Caja'),
  ('239', 'botella', 'SUEROX ADULTO UVA 630ML', 'SUERO', 175.0, 159.9, '650240061325', true, 5, null, 6, 'Caja'),
  ('237', 'botella', 'SUEROX ADURTO FRESA KIWI 630ML', 'SUERO', 175.0, 159.9, '650240063213', true, 6, null, 12, 'Caja'),
  ('236', 'botella', 'ALOE PURE PLUS SABILA 1.5L', 'JUGO', 235.0, 214.9, '8809125063035', true, 1, null, 12, 'Caja'),
  ('235', 'botella', 'ALOE PURE PLUS SABILA 500ML', 'JUGO', 110.0, 58.2, '8809125063011', true, 2, null, 20, 'Caja'),
  ('154', 'botella', 'CLAMATO COCTEL TOMATE 7.5OZ', 'JUGO', 50.0, 42.5, '01484035', true, 3, null, 24, 'Caja'),
  ('311', 'botella', 'CRANBERRY CLASSIC 15.2OZ 450ML', 'JUGO', 100.0, null, '031200008091', true, 4, null, null, null),
  ('MA-583252', 'suelto', 'CRANBERRY COCKTAIL 946ML', 'JUGO', 250.0, null, null, true, 5, null, null, null),
  ('155', 'botella', 'JMX MINI BEBIDA DE MELOCOTON 200ML', 'JUGO', 25.0, 16.62, '7501013103144', true, 6, null, 24, 'Caja'),
  ('337', 'botella', 'JUGO 100 RICA FRUITPONCHS', 'JUGO', 70.0, 59.71, '790330021140', true, 7, null, null, null),
  ('MA-2A4E84', 'suelto', 'JUGO DE MANZANA JUVER', 'JUGO', 200.0, null, null, true, 8, null, null, null),
  ('MA-D57EB6', 'suelto', 'JUGO DEL MONTE (PERA)', 'JUGO', 25.0, null, null, true, 9, null, null, null),
  ('71', 'botella', 'JUGO DEL VALLE 355ML', 'JUGO', 20.0, 13.0, '025000132933', true, 10, null, null, null),
  ('141', 'botella', 'JUGO MOTS MANZANA 10 OZ', 'JUGO', 100.0, 57.79, '01489438', true, 11, null, 24, 'Caja'),
  ('68', 'botella', 'JUGO MOTTS MANZANA 32OZ', 'JUGO', 230.0, 196.18, '014800000320', true, 12, null, 8, 'Caja'),
  ('148', 'botella', 'JUGO PETIT DURAZNO 200ML', 'JUGO', 25.0, 19.16, '7501013103823', true, 13, null, 24, 'Caja'),
  ('336', 'botella', 'JUGO RICA 100% 1LT S/AZUCAR', 'JUGO', 140.0, 115.42, '790330021126', true, 14, null, null, null),
  ('339', 'botella', 'JUGO RICA 100% 2LT C/AZUCAR', 'JUGO', 70.0, 50.71, '790330021089', true, 15, null, null, null),
  ('MA-E3D869', 'suelto', 'JUGO RICA 100% 2LT SIN AZUCAR', 'JUGO', 70.0, null, null, true, 16, null, null, null),
  ('338', 'botella', 'JUGO RICA 100% 32OZ C/AZUCAR', 'JUGO', 140.0, 96.42, '790330021072', true, 17, null, null, null),
  ('153', 'botella', 'SAN PELLEGRINO ARANCIA Y FICO D INDIA 330ML', 'JUGO', 140.0, 117.39, '055000201353', true, 18, null, 4, 'Paquete'),
  ('151', 'botella', 'SAN PELLEGRINO ARANCIATA ROSSA 330ML', 'JUGO', 140.0, 117.39, '8002270696831', true, 19, null, 4, 'Paquete'),
  ('152', 'botella', 'SAN PELLEGRINO LIMONADA Y MENTA 330ML', 'JUGO', 140.0, 117.39, '8002270086892', true, 20, null, 4, 'Paquete'),
  ('149', 'botella', 'SAN PELLEGRINO MELOGRAMO 330ML', 'JUGO', 140.0, 117.39, '8002270726828', true, 21, null, 4, 'Paquete'),
  ('150', 'botella', 'SAN PELLERINO ARANCIATA 330ML', 'JUGO', 140.0, 117.39, '8002270676819', true, 22, null, 4, 'Paquete'),
  ('145', 'botella', 'SPARKLING ICE COCO PINA 170OZ', 'JUGO', 95.0, 71.66, '016571940331', true, 23, null, 12, 'Paquete'),
  ('MA-20F221', 'suelto', 'SPARKLING ICE COCO PINA 17OZ', 'JUGO', 185.0, null, null, true, 24, null, null, null),
  ('146', 'botella', 'SPARKLING ICE FRUIT PUNCH 17OZ', 'JUGO', 185.0, 71.66, '016571954369', true, 25, null, 12, 'Paquete'),
  ('144', 'botella', 'SPARKLING ICE UVA FRAMBUESA 16OZ', 'JUGO', 165.0, 71.66, '016571952679', true, 26, null, 12, 'Paquete'),
  ('147', 'botella', 'SPARKLING STRAWBERRY MELON 17OZ', 'JUGO', 185.0, 71.66, '016571950859', true, 27, null, 12, 'Paquete'),
  ('MA-19B459', 'suelto', 'YOGURT LOS HIDALGOS', 'JUGO', 30.0, null, null, true, 28, null, null, null),
  ('278', 'botella', 'AGUA DE COCO GOYA 17.6 ONZ / COMP', 'AGUA', 125.0, 92.62, null, true, 1, null, 24, 'Caja'),
  ('266', 'botella', 'AGUA DE COCO GOYA 17.6OZ', 'AGUA', 140.0, 118.71, '041331027878', true, 2, null, 24, 'Caja'),
  ('277', 'botella', 'AGUA DE COCO GOYA 350ML', 'AGUA', 100.0, 89.17, '041331027854', true, 3, null, 24, 'Caja'),
  ('307', 'botella', 'AGUA DESANI', 'AGUA', 20.0, 11.67, '049000551808', true, 4, null, null, null),
  ('267', 'botella', 'AGUA MINERAL PERRIER CON GAS 330ML', 'AGUA', 100.0, 74.17, '07478341', true, 5, null, 24, 'Caja'),
  ('268', 'botella', 'AGUA MINERAL PERRIER CON GAS 750ML', 'AGUA', 180.0, 165.0, '7613032913342', true, 6, null, 12, 'Caja'),
  ('136', 'botella', 'AGUA PLANETA AZUL 1.5L', 'AGUA', 40.0, 31.32, '701891100038', true, 7, null, 12, 'Paquete'),
  ('140', 'botella', 'AGUA PLANETA AZUL 16OZ', 'AGUA', 15.0, 9.49, '701891100014', true, 8, null, 20, 'Paquete'),
  ('MA-842634', 'suelto', 'AGUA PLANETA AZUL LIMON', 'AGUA', 30.0, null, null, true, 9, null, null, null),
  ('MA-609584', 'suelto', 'AGUA PLANETA AZUL MANDARINA', 'AGUA', 30.0, null, null, true, 10, null, null, null),
  ('MA-00FC62', 'suelto', 'AGUA PLANETA AZUL TORONJA', 'AGUA', 30.0, null, null, true, 11, null, null, null),
  ('137', 'botella', 'AGUA SABORIZADA DE LIMON', 'AGUA', 25.0, 18.74, '701891103022', true, 12, null, 12, 'Paquete'),
  ('139', 'botella', 'AGUA SABORIZADA DE TORNJA', 'AGUA', 25.0, 18.74, '701891103015', true, 13, null, 12, 'Paquete'),
  ('138', 'botella', 'AGUA SABORIZADA MANDARINA', 'AGUA', 25.0, 18.74, '701891103039', true, 14, null, 12, 'Paquete'),
  ('334', 'botella', 'AGUA XTRA', 'AGUA', 25.0, 4.83, '7462826108040', true, 15, null, null, null),
  ('142', 'botella', 'JUGO PETIT MANZANA 200ML', 'AGUA', 25.0, 19.16, '024474007020', true, 16, null, 24, 'Caja'),
  ('143', 'botella', 'SPARKLING ICE KIWI FRESA 17OZ', 'AGUA', 95.0, 71.66, '016571910327', true, 17, null, 12, 'Paquete'),
  ('1', 'botella', 'AGUA CANADA DRY TÓNICA 400 ML', 'AGUA CARBONATADA', 40.0, 31.86, '7465383000321', true, 1, null, 12, 'Caja'),
  ('124', 'botella', 'AGUA TONICA ENRIQUILLO 400ML', 'AGUA CARBONATADA', 40.0, 24.39, '7463172803733', true, 2, null, 12, 'Paquete'),
  ('74', 'botella', 'CANADA DRY', 'AGUA CARBONATADA', 30.0, 20.0, '07811403', true, 3, null, 24, 'Caja'),
  ('MA-73AB2C', 'suelto', 'CANADA DRY GINGER ALE SODA 12OZ', 'AGUA CARBONATADA', 60.0, null, null, true, 4, null, null, null),
  ('123', 'botella', 'ENRIQUILLO SODA 400ML', 'AGUA CARBONATADA', 40.0, 20.32, '7463172803726', true, 5, null, 12, 'Paquete'),
  ('134', 'botella', 'SODA ENRIQUILLA 1LT', 'AGUA CARBONATADA', 80.0, 184.42, '7463172803795', true, 6, null, 4, 'Paquete'),
  ('135', 'botella', 'TONICA ENRIQUILLO 1LT', 'AGUA CARBONATADA', 80.0, 61.47, '7463172803801', true, 7, null, 12, 'Paquete'),
  ('MA-1FF55D', 'suelto', 'HIELO XDRA', 'HIELO', 60.0, null, null, false, 1, null, null, null),
  ('264', 'botella', 'HIELO XTRA', 'HIELO', 70.0, 20.0, '7462826108071', false, 2, null, null, null),
  ('MA-96CD28', 'suelto', 'MEDIA FUNDA DE HIELO', 'HIELO', 35.0, null, null, false, 3, null, null, null),
  ('274', 'botella', 'VASO FON', 'VASO', 10.0, null, '7460234530026', false, 1, null, null, null),
  ('321', 'botella', 'VASO NUMERO 7', 'VASO', 75.0, 45.0, '7468572200014', false, 2, null, null, null),
  ('MA-3A3B09', 'suelto', 'CHETOS JUMBOS', 'PAPITA', 280.0, null, null, false, 1, null, null, null),
  ('MA-439CC0', 'suelto', 'CHETOS ROJOS', 'PAPITA', 125.0, null, null, false, 2, null, null, null),
  ('MA-65FA9C', 'suelto', 'CHICHARRON DE LIMON', 'PAPITA', 35.0, null, null, false, 3, null, null, null),
  ('MA-D2C71B', 'suelto', 'DORITOS', 'PAPITA', 30.0, null, null, false, 4, null, null, null),
  ('MA-959335', 'suelto', 'DORITOS DINAMITA', 'PAPITA', 20.0, null, null, false, 5, null, null, null),
  ('MA-7D7B5F', 'suelto', 'DORITOS GRANDE', 'PAPITA', 200.0, null, null, false, 6, null, null, null),
  ('MA-2F98BD', 'suelto', 'DORITOS NEGROS', 'PAPITA', 30.0, null, null, false, 7, null, null, null),
  ('MA-541BE5', 'suelto', 'DORITOS PIZZA', 'PAPITA', 30.0, null, null, false, 8, null, null, null),
  ('MA-A64A60', 'suelto', 'HOJUELITAS BBQ GRANDE', 'PAPITA', 125.0, null, null, false, 9, null, null, null),
  ('MA-5D2B56', 'suelto', 'HOJUELITAS DE QUESO GRANDE', 'PAPITA', 125.0, null, null, false, 10, null, null, null),
  ('MA-48AFD0', 'suelto', 'PAPITA DE TODITO', 'PAPITA', 40.0, null, null, false, 11, null, null, null),
  ('MA-E0D372', 'suelto', 'PAPITA LAYS LIMON', 'PAPITA', 35.0, null, null, false, 12, null, null, null),
  ('MA-21E5B3', 'suelto', 'PAPITA LAYS LIMON GRANDE', 'PAPITA', 125.0, null, null, false, 13, null, null, null),
  ('MA-7B330B', 'suelto', 'PAPITA LAYS NATURAL', 'PAPITA', 35.0, null, null, false, 14, null, null, null),
  ('MA-F13D51', 'suelto', 'PAPITA LAYS NATURAL GRANDE', 'PAPITA', 125.0, null, null, false, 15, null, null, null),
  ('MA-5D553D', 'suelto', 'PAPITA LAYS QUESO BLANCO', 'PAPITA', 125.0, null, null, false, 16, null, null, null),
  ('MA-B96ADD', 'suelto', 'PAPITA LAYS QUESO BLANCO', 'PAPITA', 35.0, null, null, false, 17, null, null, null),
  ('MA-D4E4B2', 'suelto', 'PAPITA NATUCHIPS ORIGINAL', 'PAPITA', 35.0, null, null, false, 18, null, null, null),
  ('MA-09A2AD', 'suelto', 'PAPITA NATUCHIPS PLATANO MADURO', 'PAPITA', 30.0, null, null, false, 19, null, null, null),
  ('299', 'botella', 'RANCHITA NACHO DE QUESO', 'PAPITA', 20.0, 16.67, '750894612734', false, 20, null, null, null),
  ('300', 'botella', 'RANCHITAS PIZZA', 'PAPITA', 20.0, 16.67, '750894612765', false, 21, null, null, null),
  ('MA-B9DD9A', 'suelto', 'RUFLES CARNE ASADA', 'PAPITA', 30.0, null, null, false, 22, null, null, null),
  ('MA-E66D31', 'suelto', 'RUFLES DE QUESO', 'PAPITA', 30.0, null, null, false, 23, null, null, null),
  ('MA-520A3E', 'suelto', 'RUFLES QUESO GRANDE', 'PAPITA', 125.0, null, null, false, 24, null, null, null),
  ('MA-128C22', 'suelto', 'TAQUERITOS', 'PAPITA', 20.0, null, null, false, 25, null, null, null),
  ('MA-754306', 'suelto', 'TAQUERITOS CHILE TOREADO', 'PAPITA', 25.0, null, null, false, 26, null, null, null),
  ('293', 'botella', 'TEQUIRITOS', 'PAPITA', 25.83, 20.83, '750894612550', false, 27, null, null, null),
  ('MA-EF9C4D', 'suelto', 'TOSTICO PEQUEÑO', 'PAPITA', 30.0, null, null, false, 28, null, null, null),
  ('298', 'botella', 'ZAMBO PLATANITO CEVICHE', 'PAPITA', 25.0, 20.83, '750894611843', false, 29, null, null, null),
  ('314', 'botella', 'ZAMBO PLATANITO ORIGINALES', 'PAPITA', 25.0, 20.83, '750894611829', false, 30, null, null, null),
  ('369', 'botella', 'ZAMBO TAJIN', 'PAPITA', 25.0, 20.83, '750894613489', false, 31, null, null, null),
  ('296', 'botella', 'ZAMBO YUQUITA', 'PAPITA', 25.0, 20.83, '750894611867', false, 32, null, null, null),
  ('297', 'botella', 'ZAMBOS PLATANITO', 'PAPITA', 25.0, 25.0, '750894611850', false, 33, null, null, null),
  ('MA-1960E6', 'suelto', 'ZAMBOS PLATANO MADURO', 'PAPITA', 25.0, null, null, false, 34, null, null, null),
  ('324', 'botella', 'ZIBA CLASICA', 'PAPITA', 25.0, 20.83, '750894606719', false, 35, null, null, null),
  ('295', 'botella', 'ZIBA MIEL MOTAZA', 'PAPITA', 25.0, 20.83, '750894611812', false, 36, null, null, null),
  ('310', 'botella', 'ZIBAN PAPA QUESO', 'PAPITA', 25.0, 20.83, '750894611799', false, 37, null, null, null),
  ('294', 'botella', 'ZIBAS PAPITAS', 'PAPITA', 25.0, 20.83, '750894611805', false, 38, null, null, null),
  ('317', 'botella', 'ALMENDRA', 'MANI', 60.0, 41.67, null, false, 1, null, null, null),
  ('318', 'botella', 'CEMILLA DE CAJUIL', 'MANI', 60.0, 41.67, null, false, 2, null, null, null),
  ('319', 'botella', 'CEMILLA MIXTA', 'MANI', 60.0, 41.67, null, false, 3, null, null, null),
  ('283', 'botella', 'MANI AZUL YUMI', 'MANI', 10.0, 8.33, '750894671199', false, 4, null, null, null),
  ('282', 'botella', 'MANI MORADO C/FRUTA', 'MANI', 20.0, 8.33, '750894671229', false, 5, null, null, null),
  ('284', 'botella', 'MANI VERDE CON LIMON', 'MANI', 15.0, 8.33, '750894671205', false, 6, null, null, null),
  ('MA-3724C1', 'suelto', 'VASO DE MANI', 'MANI', 100.0, null, null, false, 7, null, null, null),
  ('276', 'botella', 'ACEITUNAS GOYA RELLENAS DE PIMIENTOS', 'ACEITUNA', 120.0, 97.85, '041331013338', false, 1, null, null, null),
  ('275', 'botella', 'ACEITUNAS MANZANILLA RELLENAS DE PIMIENTO', 'ACEITUNA', 120.0, 97.83, '041331013277', false, 2, null, null, null),
  ('359', 'botella', 'CLORETS', 'CHICLE', 5.0, 2.7, '7501056913755', false, 1, null, null, null),
  ('279', 'botella', 'TRIDENT FRESA PEQ', 'CHICLE', 25.0, 15.56, '7622201776602', false, 2, null, null, null),
  ('MA-8F648A', 'suelto', 'TRIDENT FRESHMINT', 'CHICLE', 60.0, null, null, false, 3, null, null, null),
  ('280', 'botella', 'TRIDENT MENTA', 'CHICLE', 25.0, 15.56, '7622201776664', false, 4, null, null, null),
  ('281', 'botella', 'TRIDENT SPLASH FRESA LIMON', 'CHICLE', 50.0, 34.0, '7622202394799', false, 5, null, null, null),
  ('MA-166548', 'suelto', 'TRIDENT SPLASH YERBA BUENA', 'CHICLE', 50.0, null, null, false, 6, null, null, null),
  ('MA-788DB6', 'suelto', 'TRIDENT VALUPACK MENTA', 'CHICLE', 60.0, null, null, false, 7, null, null, null),
  ('MA-5D990D', 'suelto', 'TRIDENT VALUPAK SANDIA', 'CHICLE', 60.0, null, null, false, 8, null, null, null),
  ('MA-259153', 'suelto', 'TRIDENT YERBABUENA', 'CHICLE', 25.0, null, null, false, 9, null, null, null),
  ('364', 'botella', 'BOLONES BON BON BUM', 'MENTAS', 5.0, 3.85, '7406234007601', false, 1, null, null, null),
  ('285', 'botella', 'MENTAS HALLS', 'MENTAS', 5.0, 1.35, '7702133445132', false, 2, null, null, null),
  ('269', 'botella', 'CIGARRILLO CONSTAZA MEDIA CAJA', 'CIGARRILLO', 115.0, 210.0, '74600472', false, 1, null, 10, 'Paquete'),
  ('270', 'botella', 'CIGARRILLO HILTON', 'CIGARRILLO', 100.0, 155.0, '74600014', false, 2, null, 10, 'Paquete'),
  ('271', 'botella', 'CIGARRILLO HILTON MENTOLADO', 'CIGARRILLO', 100.0, 155.0, '74600298', false, 3, null, 10, 'Paquete'),
  ('272', 'botella', 'CIGARRILLO MARLBORO ROJO', 'CIGARRILLO', 130.0, 6300.0, '74600465', false, 4, null, 10, 'Paquete'),
  ('290', 'botella', 'CIGARRILLO PRINCIPE CHOCOLATE', 'CIGARRILLO', 30.0, 18.45, '7465603183834', false, 5, null, null, null),
  ('273', 'botella', 'CIGARRILLOS MARLBORO GOLD', 'CIGARRILLO', 130.0, 210.0, '7460985108420', false, 6, null, 10, 'Paquete'),
  ('312', 'botella', 'ALKA SELTZER', 'PASTILLA', 40.0, 28.4, '011418462823', false, 1, null, null, null),
  ('MA-005D53', 'suelto', 'CONDONES DEL AMOR', 'ESTIMULANTE', 100.0, null, null, false, 1, null, null, null),
  ('335', 'botella', 'MIEL DEL AMOR', 'ESTIMULANTE', 200.0, 150.0, '546513215642', false, 2, null, null, null),
  ('MA-847CAC', 'suelto', 'MIEL DEL AMOR MUJERES', 'ESTIMULANTE', 200.0, null, null, false, 3, null, null, null),
  ('MA-F5D5B2', 'suelto', 'TROYANO', 'ESTIMULANTE', 100.0, null, null, false, 4, null, null, null),
  ('291', 'sin_inventario', 'DELIBERY', 'VIAJE', 50.0, 10.0, null, false, 1, null, null, null),
  ('MA-1B4B6F', 'suelto', 'WACAL BASIO', 'OTROS', 300.0, null, null, false, 1, null, null, null),
  ('34', 'botella', 'COGÑAC REMY MARTI V.S.O.P. 750ML', 'COGNAC', 4500.0, 3600.0, '3024482270109', true, 1, null, null, null),
  ('113-C12', 'caja', 'CAJA 12 911 ENERGY DRINK 16.9OZ', 'CAJAS Y PAQUETES', 560.0, 432.0, null, true, 1, '113', 12, null),
  ('1-C12', 'caja', 'CAJA 12 AGUA CANADA DRY TÓNICA 400 ML', 'CAJAS Y PAQUETES', 460.0, 382.32, null, true, 2, '1', 12, null),
  ('268-C12', 'caja', 'CAJA 12 AGUA MINERAL PERRIER CON GAS 750ML', 'CAJAS Y PAQUETES', 2200.0, 1980.0, null, true, 3, '268', 12, null),
  ('236-C12', 'caja', 'CAJA 12 ALOE PURE PLUS SABILA 1.5L', 'CAJAS Y PAQUETES', 2835.0, 2578.8, null, true, 4, '236', 12, null),
  ('252-C12', 'caja', 'CAJA 12 BRUGAL 188 700ML', 'CAJAS Y PAQUETES', 13528.67, 11764.08, null, true, 5, '252', 12, null),
  ('257-C12', 'caja', 'CAJA 12 BRUGAL DOBLE RESERVA 700ML', 'CAJAS Y PAQUETES', 10300.0, 9800.04, null, true, 6, '257', 12, null),
  ('258-C12', 'caja', 'CAJA 12 BRUGAL TRIPLE RESERVA 700ML', 'CAJAS Y PAQUETES', 12050.0, 10661.52, null, true, 7, '258', 12, null),
  ('251-C12', 'caja', 'CAJA 12 BRUGAL XV 700ML', 'CAJAS Y PAQUETES', 8195.08, 7126.2, null, true, 8, '251', 12, null),
  ('158-C12', 'caja', 'CAJA 12 CARLO ROSIS VINO ROSADO 750ML', 'CAJAS Y PAQUETES', 5000.0, 4079.76, null, true, 9, '158', 12, null),
  ('205-C12', 'caja', 'CAJA 12 CARLO ROSSI DARK 750ML', 'CAJAS Y PAQUETES', 5000.0, 4070.76, null, true, 10, '205', 12, null),
  ('206-C12', 'caja', 'CAJA 12 CARLO ROSSI FRUITI RED 750ML', 'CAJAS Y PAQUETES', 5000.0, 3899.88, null, true, 11, '206', 12, null),
  ('160-C12', 'caja', 'CAJA 12 CARLO ROSSI VINO TINTO 750ML', 'CAJAS Y PAQUETES', 5000.0, 4079.88, null, true, 12, '160', 12, null),
  ('50-C12', 'caja', 'CAJA 12 CERVEZA HEINEKEN 700ML', 'CAJAS Y PAQUETES', 2330.0, 1974.96, null, true, 13, '50', 12, null),
  ('82-C12', 'caja', 'CAJA 12 CERVEZA PRESIDENTE LIGHT 33.8OZ', 'CAJAS Y PAQUETES', 2185.0, 1877.4, null, true, 14, '82', 12, null),
  ('249-C12', 'caja', 'CAJA 12 EXTRA VIEJO 700ML', 'CAJAS Y PAQUETES', 8200.0, 7100.04, null, true, 15, '249', 12, null),
  ('313-C12', 'caja', 'CAJA 12 EXTRA VIEJO FULL', 'CAJAS Y PAQUETES', 10300.0, 9050.04, null, true, 16, '313', 12, null),
  ('9-C12', 'caja', 'CAJA 12 GINEBRA BERMUDEZ LONDON DRY GIN 750ML', 'CAJAS Y PAQUETES', 8080.0, 7149.96, null, true, 17, '9', 12, null),
  ('164-C12', 'caja', 'CAJA 12 KINGS LABER 700ML', 'CAJAS Y PAQUETES', 6590.0, 5999.16, null, true, 18, '164', 12, null),
  ('86-C12', 'caja', 'CAJA 12 MALTA MORENA 22OZ', 'CAJAS Y PAQUETES', 1135.0, 80.16, null, true, 19, '86', 12, null),
  ('115-C12', 'caja', 'CAJA 12 RED BULL 473ML', 'CAJAS Y PAQUETES', 2340.0, 1800.84, null, true, 20, '115', 12, null),
  ('52-C12', 'caja', 'CAJA 12 RON BARCELO GRAN AÑEJO 700ML', 'CAJAS Y PAQUETES', 7100.0, 6320.04, null, true, 21, '52', 12, null),
  ('180-C12', 'caja', 'CAJA 12 RON BERMUDEZ BLANCO 700ML', 'CAJAS Y PAQUETES', 6265.0, 5694.12, null, true, 22, '180', 12, null),
  ('245-C12', 'caja', 'CAJA 12 RON BRUGAL AÑEJO 700ML', 'CAJAS Y PAQUETES', 6800.0, 6179.4, null, true, 23, '245', 12, null),
  ('238-C12', 'caja', 'CAJA 12 SUEROX ADULTO MANZANA 630ML', 'CAJAS Y PAQUETES', 2110.0, 1918.8, null, true, 24, '238', 12, null),
  ('240-C12', 'caja', 'CAJA 12 SUEROX ADULTO NARAJAN MANDARINA 630ML', 'CAJAS Y PAQUETES', 2110.0, 1918.8, null, true, 25, '240', 12, null),
  ('237-C12', 'caja', 'CAJA 12 SUEROX ADURTO FRESA KIWI 630ML', 'CAJAS Y PAQUETES', 2110.0, 1918.8, null, true, 26, '237', 12, null),
  ('228-C12', 'caja', 'CAJA 12 TRABUCO VINO TINTO 750ML', 'CAJAS Y PAQUETES', 3365.0, 3059.28, null, true, 27, '228', 12, null),
  ('227-C12', 'caja', 'CAJA 12 VINO CASTILLO DE ROSSI TINTO 750ML', 'CAJAS Y PAQUETES', 4025.0, 3659.28, null, true, 28, '227', 12, null),
  ('156-C12', 'caja', 'CAJA 12 VINO LA FUERZA 700ML', 'CAJAS Y PAQUETES', 2885.0, 2539.92, null, true, 29, '156', 12, null),
  ('201-C12', 'caja', 'CAJA 12 VINO TINTO CAMPEON 700ML', 'CAJAS Y PAQUETES', 2325.0, 2111.4, null, true, 30, '201', 12, null),
  ('11-C12', 'caja', 'CAJA 12 VINO VIÑA MAIPO MERLOT 750ML', 'CAJAS Y PAQUETES', 5350.0, 5150.04, null, true, 31, '11', 12, null),
  ('56-C12', 'caja', 'CAJA 12 VODKA ABSLUT 750ML', 'CAJAS Y PAQUETES', 12900.0, 11400.0, null, true, 32, '56', 12, null),
  ('12-C12', 'caja', 'CAJA 12 VODKA STOLICHNAYA 750ML', 'CAJAS Y PAQUETES', 11635.0, 1716.0, null, true, 33, '12', 12, null),
  ('57-C12', 'caja', 'CAJA 12 WHISKY BLACK AND WHITE 700CL', 'CAJAS Y PAQUETES', 10250.0, 9099.96, null, true, 34, '57', 12, null),
  ('58-C12', 'caja', 'CAJA 12 WHISKY BUCHANAN 12 AÑOS 700ML', 'CAJAS Y PAQUETES', 28800.0, 25500.0, null, true, 35, '58', 12, null),
  ('59-C12', 'caja', 'CAJA 12 WHISKY BUCHANAN PINAPPLE 12 AÑOS 700ML', 'CAJAS Y PAQUETES', 31450.0, 27840.0, null, true, 36, '59', 12, null),
  ('60-C12', 'caja', 'CAJA 12 WHISKY CHIVAS REGAL 750ML', 'CAJAS Y PAQUETES', 25450.0, 22550.04, null, true, 37, '60', 12, null),
  ('63-C12', 'caja', 'CAJA 12 WHISKY FIREBALL 750ML', 'CAJAS Y PAQUETES', 17500.0, 15875.04, null, true, 38, '63', 12, null),
  ('64-C12', 'caja', 'CAJA 12 WHISKY JOHNNIE WALKER BLACK LABEL 750ML', 'CAJAS Y PAQUETES', 26674.56, 26400.0, null, true, 39, '64', 12, null),
  ('65-C12', 'caja', 'CAJA 12 WHISKY JOHNNIE WALKER RED LABEL 700ML', 'CAJAS Y PAQUETES', 12350.0, 10940.04, null, true, 40, '65', 12, null),
  ('223-C12', 'caja', 'CAJA 12 WHISKY LEGEND GOLD 700ML', 'CAJAS Y PAQUETES', 6170.0, 5603.4, null, true, 41, '223', 12, null),
  ('14-C12', 'caja', 'CAJA 12 WHISKY OLD PAR 12 AÑOS 750ML', 'CAJAS Y PAQUETES', 22495.0, 21300.0, null, true, 42, '14', 12, null),
  ('187-C12', 'caja', 'CAJA 12 WHISKY SOMETHING SPECIAL 360ML CHATA', 'CAJAS Y PAQUETES', 6540.0, 5938.92, null, true, 43, '187', 12, null),
  ('66-C12', 'caja', 'CAJA 12 WHISKY SOMETHING SPECIAL 750ML', 'CAJAS Y PAQUETES', 9900.0, 8825.04, null, true, 44, '66', 12, null),
  ('67-C12', 'caja', 'CAJA 12 WHISKY VAT 69', 'CAJAS Y PAQUETES', 8960.0, 8000.04, null, true, 45, '67', 12, null),
  ('79-C16', 'caja', 'CAJA 16 BOHEMIA ESPECIAL GRANDE 22 OZ', 'CAJAS Y PAQUETES', 2300.0, 2116.96, null, true, 46, '79', 16, null),
  ('97-C16', 'caja', 'CAJA 16 CERVEZA BRAHMA LIGHT 22OZ', 'CAJAS Y PAQUETES', 2150.0, 2010.4, null, true, 47, '97', 16, null),
  ('77-C16', 'caja', 'CAJA 16 CERVEZA PRESIDENTE DURA 22OZ', 'CAJAS Y PAQUETES', 2500.0, 2249.28, null, true, 48, '77', 16, null),
  ('80-C16', 'caja', 'CAJA 16 CERVEZA PRESIDENTE MEDIANA LIGHT 22OZ', 'CAJAS Y PAQUETES', 2500.0, 2249.28, null, true, 49, '80', 16, null),
  ('83-C16', 'caja', 'CAJA 16 CERVEZA THE ONE 22OZ', 'CAJAS Y PAQUETES', 1830.0, 1664.32, null, true, 50, '83', 16, null),
  ('235-C20', 'caja', 'CAJA 20 ALOE PURE PLUS SABILA 500ML', 'CAJAS Y PAQUETES', 25605.0, 1164.0, null, true, 51, '235', 20, null),
  ('278-C24', 'caja', 'CAJA 24 AGUA DE COCO GOYA 17.6 ONZ / COMP', 'CAJAS Y PAQUETES', 2899.9, 2222.88, null, true, 52, '278', 24, null),
  ('266-C24', 'caja', 'CAJA 24 AGUA DE COCO GOYA 17.6OZ', 'CAJAS Y PAQUETES', 3400.0, 2849.04, null, true, 53, '266', 24, null),
  ('277-C24', 'caja', 'CAJA 24 AGUA DE COCO GOYA 350ML', 'CAJAS Y PAQUETES', 2400.0, 2140.08, null, true, 54, '277', 24, null),
  ('267-C24', 'caja', 'CAJA 24 AGUA MINERAL PERRIER CON GAS 330ML', 'CAJAS Y PAQUETES', 2200.0, 1780.08, null, true, 55, '267', 24, null),
  ('331-C24', 'caja', 'CAJA 24 BAMBOO DAIQUIRI FRESA 350 ML', 'CAJAS Y PAQUETES', 2700.0, 2307.84, null, true, 56, '331', 24, null),
  ('333-C24', 'caja', 'CAJA 24 BAMBOO MOJITO 350ML', 'CAJAS Y PAQUETES', 2700.0, 1307.76, null, true, 57, '333', 24, null),
  ('332-C24', 'caja', 'CAJA 24 BAMBOO PIÑA COLADA 350 ML', 'CAJAS Y PAQUETES', 2700.0, 2307.84, null, true, 58, '332', 24, null),
  ('370-C24', 'caja', 'CAJA 24 BOHEMIA ESPECIAL 355 ML', 'CAJAS Y PAQUETES', 2500.0, 2199.6, null, true, 59, '370', 24, null),
  ('253-C24', 'caja', 'CAJA 24 BRUGAL XV 350ML', 'CAJAS Y PAQUETES', 8600.0, 7680.72, null, true, 60, '253', 24, null),
  ('74-C24', 'caja', 'CAJA 24 CANADA DRY', 'CAJAS Y PAQUETES', 620.0, 480.0, null, true, 61, '74', 24, null),
  ('2-C24', 'caja', 'CAJA 24 CERVEZA BLUE MOON 12OZ', 'CAJAS Y PAQUETES', 3745.0, 3312.0, null, true, 62, '2', 24, null),
  ('96-C24', 'caja', 'CAJA 24 CERVEZA BRAHMA LIGHT 12OZ', 'CAJAS Y PAQUETES', 2125.0, 2006.64, null, true, 63, '96', 24, null),
  ('358-C24', 'caja', 'CAJA 24 CERVEZA CORONA CERO 0.0% 355ML', 'CAJAS Y PAQUETES', 3300.0, 2502.96, null, true, 64, '358', 24, null),
  ('309-C24', 'caja', 'CAJA 24 CERVEZA CORONA EXTRA 210ML', 'CAJAS Y PAQUETES', 2100.0, 1749.12, null, true, 65, '309', 24, null),
  ('109-C24', 'caja', 'CAJA 24 CERVEZA CORONA EXTRA 330ML', 'CAJAS Y PAQUETES', 2800.0, 2750.16, null, true, 66, '109', 24, null),
  ('49-C24', 'caja', 'CAJA 24 CERVEZA GALLO 350ML', 'CAJAS Y PAQUETES', 2820.0, 102.0, null, true, 67, '49', 24, null),
  ('81-C24', 'caja', 'CAJA 24 CERVEZA PRESIDENTE PEQUENA LIGHT 12OZ', 'CAJAS Y PAQUETES', 2650.0, 2038.56, null, true, 68, '81', 24, null),
  ('78-C24', 'caja', 'CAJA 24 CERVEZA PRESIDENTE PEQUENA NORMAL12OZ', 'CAJAS Y PAQUETES', 2650.0, 2025.36, null, true, 69, '78', 24, null),
  ('3-C24', 'caja', 'CAJA 24 CERVEZA SMIRNOFF ICE GREEN APPLE 330 ML', 'CAJAS Y PAQUETES', 3470.0, 3275.04, null, true, 70, '3', 24, null),
  ('4-C24', 'caja', 'CAJA 24 CERVEZA SMIRNOFF ICE RASPBERRY 330 ML', 'CAJAS Y PAQUETES', 3855.0, 3408.0, null, true, 71, '4', 24, null),
  ('5-C24', 'caja', 'CAJA 24 CERVEZA SMIRNOFF ICE ROJA 330 ML', 'CAJAS Y PAQUETES', 3470.0, 3070.08, null, true, 72, '5', 24, null),
  ('84-C24', 'caja', 'CAJA 24 CERVEZA THE ONE 12OZ', 'CAJAS Y PAQUETES', 2100.0, 1689.6, null, true, 73, '84', 24, null),
  ('46-C24', 'caja', 'CAJA 24 CERVEZAS 5.0 LAGER BEER ROJA 500ML', 'CAJAS Y PAQUETES', 2650.0, 102.24, null, true, 74, '46', 24, null),
  ('45-C24', 'caja', 'CAJA 24 CERVEZAS 5.0 PILS BEER NEGRA 500ML', 'CAJAS Y PAQUETES', 2650.0, 102.24, null, true, 75, '45', 24, null),
  ('22-C24', 'caja', 'CAJA 24 CERVEZAS 5.0 TRICOLOR 500ML', 'CAJAS Y PAQUETES', 2650.0, 2340.0, null, true, 76, '22', 24, null),
  ('44-C24', 'caja', 'CAJA 24 CERVEZAS 5.0 WISS BEER AMARILLA 500ML', 'CAJAS Y PAQUETES', 2650.0, 102.24, null, true, 77, '44', 24, null),
  ('23-C24', 'caja', 'CAJA 24 CERVEZAS 9.0 MORADA 500ML', 'CAJAS Y PAQUETES', 4050.0, 3600.0, null, true, 78, '23', 24, null),
  ('21-C24', 'caja', 'CAJA 24 CERVEZAS ESTRELLA GALICIA ESPECIAL 33CL', 'CAJAS Y PAQUETES', 2100.0, 1800.0, null, true, 79, '21', 24, null),
  ('286-C24', 'caja', 'CAJA 24 CICLÓN ENERGY DRINK LATA 500ML', 'CAJAS Y PAQUETES', 2400.0, 100.08, null, true, 80, '286', 24, null),
  ('287-C24', 'caja', 'CAJA 24 CICLÓN ENERGY DRINK LATA ORIGINAL 296ML', 'CAJAS Y PAQUETES', 2100.0, 1685.04, null, true, 81, '287', 24, null),
  ('154-C24', 'caja', 'CAJA 24 CLAMATO COCTEL TOMATE 7.5OZ', 'CAJAS Y PAQUETES', 1200.0, 1020.0, null, true, 82, '154', 24, null),
  ('217-C24', 'caja', 'CAJA 24 COCTEL CUBA LIBRE MOJITO 350ML', 'CAJAS Y PAQUETES', 3035.0, 2759.52, null, true, 83, '217', 24, null),
  ('306-C24', 'caja', 'CAJA 24 COORS LIGHT LATA 8OZ', 'CAJAS Y PAQUETES', 1450.0, 1290.0, null, true, 84, '306', 24, null),
  ('250-C24', 'caja', 'CAJA 24 EXTRA VIEJO 350ML', 'CAJAS Y PAQUETES', 8370.0, 7125.12, null, true, 85, '250', 24, null),
  ('185-C24', 'caja', 'CAJA 24 FIREBALL CANELILLA 375ML', 'CAJAS Y PAQUETES', 19654.18, 15118.56, null, true, 86, '185', 24, null),
  ('91-C24', 'caja', 'CAJA 24 FRANZISKANER HWH 355ML', 'CAJAS Y PAQUETES', 3625.0, 3071.76, null, true, 87, '91', 24, null),
  ('234-C24', 'caja', 'CAJA 24 GATORADE COOL BLUE 591ML', 'CAJAS Y PAQUETES', 1200.0, 1039.92, null, true, 88, '234', 24, null),
  ('289-C24', 'caja', 'CAJA 24 GATORADE FIERCE MELON 600ML', 'CAJAS Y PAQUETES', 1200.13, 1039.44, null, true, 89, '289', 24, null),
  ('231-C24', 'caja', 'CAJA 24 GATORADE FRUIT PUNCH 591ML', 'CAJAS Y PAQUETES', 1200.0, 1039.44, null, true, 90, '231', 24, null),
  ('288-C24', 'caja', 'CAJA 24 GATORADE LIMON LIME 600ML', 'CAJAS Y PAQUETES', 1200.13, 1039.44, null, true, 91, '288', 24, null),
  ('232-C24', 'caja', 'CAJA 24 GATORADE NARANJA 591ML', 'CAJAS Y PAQUETES', 1200.0, 1039.44, null, true, 92, '232', 24, null),
  ('233-C24', 'caja', 'CAJA 24 GATORADE UVA 591ML', 'CAJAS Y PAQUETES', 1200.0, 1039.92, null, true, 93, '233', 24, null),
  ('305-C24', 'caja', 'CAJA 24 HEINEKEN BOTELLA 330ML', 'CAJAS Y PAQUETES', 3450.0, 2899.92, null, true, 94, '305', 24, null),
  ('155-C24', 'caja', 'CAJA 24 JMX MINI BEBIDA DE MELOCOTON 200ML', 'CAJAS Y PAQUETES', 470.0, 398.88, null, true, 95, '155', 24, null),
  ('141-C24', 'caja', 'CAJA 24 JUGO MOTS MANZANA 10 OZ', 'CAJAS Y PAQUETES', 1630.0, 1386.96, null, true, 96, '141', 24, null),
  ('148-C24', 'caja', 'CAJA 24 JUGO PETIT DURAZNO 200ML', 'CAJAS Y PAQUETES', 590.0, 459.84, null, true, 97, '148', 24, null),
  ('142-C24', 'caja', 'CAJA 24 JUGO PETIT MANZANA 200ML', 'CAJAS Y PAQUETES', 505.0, 459.84, null, true, 98, '142', 24, null),
  ('199-C24', 'caja', 'CAJA 24 KING LABEL CUADRADO 350ML', 'CAJAS Y PAQUETES', 7291.48, 6358.8, null, true, 99, '199', 24, null),
  ('162-C24', 'caja', 'CAJA 24 KINGS LABEL 175ML', 'CAJAS Y PAQUETES', 3695.0, 3358.56, null, true, 100, '162', 24, null),
  ('157-C24', 'caja', 'CAJA 24 LA FUERZA VINOTINTO 350ML', 'CAJAS Y PAQUETES', 3035.0, 2237.52, null, true, 101, '157', 24, null),
  ('89-C24', 'caja', 'CAJA 24 LEFFE BLONDE 330ML', 'CAJAS Y PAQUETES', 3640.0, 3084.48, null, true, 102, '89', 24, null),
  ('90-C24', 'caja', 'CAJA 24 LEFFE BRUNE 330ML', 'CAJAS Y PAQUETES', 3640.0, 3084.48, null, true, 103, '90', 24, null),
  ('105-C24', 'caja', 'CAJA 24 MALTA LOWENBRAU 12OZ', 'CAJAS Y PAQUETES', 1480.0, 1236.0, null, true, 104, '105', 24, null),
  ('85-C24', 'caja', 'CAJA 24 MALTA MORENA 12OZ', 'CAJAS Y PAQUETES', 900.0, 770.64, null, true, 105, '85', 24, null),
  ('357-C24', 'caja', 'CAJA 24 MICHELOB ULTRA', 'CAJAS Y PAQUETES', 2800.0, 2333.04, null, true, 106, '357', 24, null),
  ('102-C24', 'caja', 'CAJA 24 MODELO ESPECIAL BOTELLA 355ML', 'CAJAS Y PAQUETES', 2400.0, 2068.08, null, true, 107, '102', 24, null),
  ('103-C24', 'caja', 'CAJA 24 MODELO ESPECIAL DE LATA 12OZ', 'CAJAS Y PAQUETES', 3000.0, 2528.64, null, true, 108, '103', 24, null),
  ('92-C24', 'caja', 'CAJA 24 MODELO ESPECIAL NEGRA 355ML', 'CAJAS Y PAQUETES', 3400.0, 2888.88, null, true, 109, '92', 24, null),
  ('106-C24', 'caja', 'CAJA 24 PRESIDENTE BLACK 355ML', 'CAJAS Y PAQUETES', 2550.0, 2043.36, null, true, 110, '106', 24, null),
  ('301-C24', 'caja', 'CAJA 24 RED BULL 250ML', 'CAJAS Y PAQUETES', 2500.0, 2019.12, null, true, 111, '301', 24, null),
  ('114-C24', 'caja', 'CAJA 24 RED BULL RED 250ML', 'CAJAS Y PAQUETES', 2320.0, 2019.12, null, true, 112, '114', 24, null),
  ('51-C24', 'caja', 'CAJA 24 RON BARCELO GRAN AÑEJO 350ML', 'CAJAS Y PAQUETES', 7550.0, 6700.08, null, true, 113, '51', 24, null),
  ('246-C24', 'caja', 'CAJA 24 RON BRUGAL AÑEJO 350 ML', 'CAJAS Y PAQUETES', 7200.0, 6799.92, null, true, 114, '246', 24, null),
  ('88-C24', 'caja', 'CAJA 24 STELLA ARTOIS 330ML', 'CAJAS Y PAQUETES', 3400.0, 2888.88, null, true, 115, '88', 24, null),
  ('315-C24', 'caja', 'CAJA 24 VIVE100', 'CAJAS Y PAQUETES', 950.0, 810.0, null, true, 116, '315', 24, null),
  ('178-C24', 'caja', 'CAJA 24 WHISKY MC ALBERT 175ML', 'CAJAS Y PAQUETES', 3900.0, 3576.0, null, true, 117, '178', 24, null),
  ('177-C24', 'caja', 'CAJA 24 WHISKY MC ALBERT 350ML', 'CAJAS Y PAQUETES', 7121.26, 3239.76, null, true, 118, '177', 24, null),
  ('255-C6', 'caja', 'CAJA 6 BRUGAL LEYENDA 700ML', 'CAJAS Y PAQUETES', 7540.0, 6553.32, null, true, 119, '255', 6, null),
  ('256-C6', 'caja', 'CAJA 6 BRUGAL LEYENDA GOLD COGNA 700ML', 'CAJAS Y PAQUETES', 9610.21, 9150.0, null, true, 120, '256', 6, null),
  ('254-C6', 'caja', 'CAJA 6 BRUGAL XV 1750ML', 'CAJAS Y PAQUETES', 8644.1, 8003.82, null, true, 121, '254', 6, null),
  ('248-C6', 'caja', 'CAJA 6 EXTRA VIEJO 1750ML GALON', 'CAJAS Y PAQUETES', 8850.0, 7900.02, null, true, 122, '248', 6, null),
  ('7-C6', 'caja', 'CAJA 6 GINEBRA BEEFEATER BLOOD ORANGE 750ML', 'CAJAS Y PAQUETES', 9945.0, 8802.0, null, true, 123, '7', 6, null),
  ('8-C6', 'caja', 'CAJA 6 GINEBRA BEEFEATER PINK 750ML', 'CAJAS Y PAQUETES', 9945.0, 8802.0, null, true, 124, '8', 6, null),
  ('87-C6', 'caja', 'CAJA 6 MALTA MORENA 8OZ', 'CAJAS Y PAQUETES', 160.0, 135.0, null, true, 125, '87', 6, null),
  ('247-C6', 'caja', 'CAJA 6 RON BRUGAL AÑEJO 1750ML', 'CAJAS Y PAQUETES', 8330.0, 7238.88, null, true, 126, '247', 6, null),
  ('165-C6', 'caja', 'CAJA 6 VINO LA FUERZA 1 GALON', 'CAJAS Y PAQUETES', 4000.0, 3313.08, null, true, 127, '165', 6, null),
  ('62-C6', 'caja', 'CAJA 6 WHISKY JOHNNIE WALKER DOUBLE BLACK LABEL 750ML', 'CAJAS Y PAQUETES', 19764.0, 16200.0, null, true, 128, '62', 6, null),
  ('13-C6', 'caja', 'CAJA 6 WHISKY JOHNNIE WALKER GOLD LABEL 750ML', 'CAJAS Y PAQUETES', 25550.0, 20434.98, null, true, 129, '13', 6, null),
  ('68-C8', 'caja', 'CAJA 8 JUGO MOTTS MANZANA 32OZ', 'CAJAS Y PAQUETES', 2400.0, 1569.44, null, true, 130, '68', 8, null),
  ('292-C8', 'caja', 'CAJA 8 VINO LA FUERZA 1/2 GALON', 'CAJAS Y PAQUETES', 3350.0, 2812.96, null, true, 131, '292', 8, null),
  ('MA-61FBE2', 'sin_inventario', 'CAJA DE 16 PRESIDENTE 22OZ', 'CAJAS Y PAQUETES', 2600.0, null, null, true, 132, null, null, null),
  ('MA-A3BB95', 'sin_inventario', 'CAJA DE 16 PRESIDENTE NORMAL 22OZ', 'CAJAS Y PAQUETES', 2600.0, null, null, true, 133, null, null, null),
  ('MA-088449', 'sin_inventario', 'CAJA DE 24 BOHEMIA 12OZ', 'CAJAS Y PAQUETES', 2500.0, null, null, true, 134, null, null, null),
  ('MA-F2F381', 'sin_inventario', 'CAJA DE 24 SMIRNOFF DE LIMON', 'CAJAS Y PAQUETES', 3470.0, null, null, true, 135, null, null, null),
  ('MA-EBF3E5', 'sin_inventario', 'CAJA DE CERVEZA PARA NEGOCIO', 'CAJAS Y PAQUETES', 2400.0, null, null, true, 136, null, null, null),
  ('MA-48AD8E', 'sin_inventario', 'CAJA DE DOBLE RESERVA 350ML', 'CAJAS Y PAQUETES', 12000.0, null, null, true, 137, null, null, null),
  ('219-C12', 'caja', 'MEDIA CAJA 12 MCARTHURS BLENDED SCOTCH WHISKY 200ML', 'CAJAS Y PAQUETES', 3100.0, 2818.92, null, true, 138, '219', 12, null),
  ('241-C12', 'caja', 'MEDIA CAJA 12 SUEROX ADULTO FRUTOS ROJOS TROP 630ML', 'CAJAS Y PAQUETES', 2110.0, 959.64, null, true, 139, '241', 12, null),
  ('202-C12', 'caja', 'MEDIA CAJA 12 VINO TINTO CAMPEON 350ML', 'CAJAS Y PAQUETES', 1220.0, 1103.28, null, true, 140, '202', 12, null),
  ('243-C12', 'caja', 'MEDIA CAJA 12 VINO VALIENTE 350ML', 'CAJAS Y PAQUETES', 1120.0, 1019.4, null, true, 141, '243', 12, null),
  ('226-C12', 'caja', 'MEDIA CAJA 12 WHISKY LEGEND GOLD 175ML CHATA', 'CAJAS Y PAQUETES', 1710.0, 1546.8, null, true, 142, '226', 12, null),
  ('225-C12', 'caja', 'MEDIA CAJA 12 WHISKY LEGEND GOLD 350ML CHATA', 'CAJAS Y PAQUETES', 3100.0, 2819.4, null, true, 143, '225', 12, null),
  ('224-C12', 'caja', 'MEDIA CAJA 12 WHISKY LEGEND GOLD 350ML REDONDA', 'CAJAS Y PAQUETES', 3170.0, 2878.68, null, true, 144, '224', 12, null),
  ('204-C6', 'caja', 'MEDIA CAJA 6 ANTIOQUEÑO AGUARDIENTE SIN AZÚCAR 750 ML', 'CAJAS Y PAQUETES', 9570.0, 8699.82, null, true, 145, '204', 6, null),
  ('190-C6', 'caja', 'MEDIA CAJA 6 BERINGER CAL. WHITE ZINFANDEL 750ML', 'CAJAS Y PAQUETES', 4490.0, 4079.52, null, true, 146, '190', 6, null),
  ('209-C6', 'caja', 'MEDIA CAJA 6 CARTA BLANCA 2 700ML', 'CAJAS Y PAQUETES', 2675.0, 2429.46, null, true, 147, '209', 6, null),
  ('213-C6', 'caja', 'MEDIA CAJA 6 CRIMENS RED BLEND 750ML', 'CAJAS Y PAQUETES', 8450.0, 7679.34, null, true, 148, '213', 6, null),
  ('203-C6', 'caja', 'MEDIA CAJA 6 DEWARS 12 ANOS 750ML', 'CAJAS Y PAQUETES', 14120.0, 12838.98, null, true, 149, '203', 6, null),
  ('163-C6', 'caja', 'MEDIA CAJA 6 DEWARS WHITE LABEL 1/750ML', 'CAJAS Y PAQUETES', 5415.79, 4589.64, null, true, 150, '163', 6, null),
  ('200-C6', 'caja', 'MEDIA CAJA 6 GITANO 18 700ML', 'CAJAS Y PAQUETES', 1425.0, 1195.44, null, true, 151, '200', 6, null),
  ('218-C6', 'caja', 'MEDIA CAJA 6 MCARTHURS BLENDED SCOTCH WHISKY 750ML', 'CAJAS Y PAQUETES', 3695.0, 3359.22, null, true, 152, '218', 6, null),
  ('242-C6', 'caja', 'MEDIA CAJA 6 SUEROX ADULTO LIMA LIMON 630ML', 'CAJAS Y PAQUETES', 1055.0, 959.4, null, true, 153, '242', 6, null),
  ('239-C6', 'caja', 'MEDIA CAJA 6 SUEROX ADULTO UVA 630ML', 'CAJAS Y PAQUETES', 1055.0, 959.4, null, true, 154, '239', 6, null),
  ('244-C6', 'caja', 'MEDIA CAJA 6 VINO VALIENTE 700ML', 'CAJAS Y PAQUETES', 1095.0, 995.64, null, true, 155, '244', 6, null),
  ('168-C6', 'caja', 'MEDIA CAJA 6 VINO VALINTE 1/0.5 GALON', 'CAJAS Y PAQUETES', 1990.0, 1805.76, null, true, 156, '168', 6, null),
  ('210-C6', 'caja', 'MEDIA CAJA 6 VODKA CAYMAN BLUE 700ML', 'CAJAS Y PAQUETES', 4510.0, 4097.88, null, true, 157, '210', 6, null),
  ('176-C6', 'caja', 'MEDIA CAJA 6 WHISKY MC ALBERT 700ML', 'CAJAS Y PAQUETES', 3600.0, 3233.64, null, true, 158, '176', 6, null),
  ('269-C10', 'caja', 'PAQUETE 10 CIGARRILLO CONSTAZA MEDIA CAJA', 'CAJAS Y PAQUETES', 2310.0, 2100.0, null, false, 159, '269', 10, null),
  ('270-C10', 'caja', 'PAQUETE 10 CIGARRILLO HILTON', 'CAJAS Y PAQUETES', 1600.0, 1550.0, null, false, 160, '270', 10, null),
  ('271-C10', 'caja', 'PAQUETE 10 CIGARRILLO HILTON MENTOLADO', 'CAJAS Y PAQUETES', 1630.0, 1550.0, null, false, 161, '271', 10, null),
  ('272-C10', 'caja', 'PAQUETE 10 CIGARRILLO MARLBORO ROJO', 'CAJAS Y PAQUETES', 78750.0, 63000.0, null, false, 162, '272', 10, null),
  ('273-C10', 'caja', 'PAQUETE 10 CIGARRILLOS MARLBORO GOLD', 'CAJAS Y PAQUETES', 2625.0, 2100.0, null, false, 163, '273', 10, null),
  ('192-C10', 'caja', 'PAQUETE 10 FIREBALL WHISKY 50ML', 'CAJAS Y PAQUETES', 5255.0, 955.0, null, true, 164, '192', 10, null),
  ('136-C12', 'caja', 'PAQUETE 12 AGUA PLANETA AZUL 1.5L', 'CAJAS Y PAQUETES', 480.0, 375.84, null, true, 165, '136', 12, null),
  ('137-C12', 'caja', 'PAQUETE 12 AGUA SABORIZADA DE LIMON', 'CAJAS Y PAQUETES', 290.0, 224.88, null, true, 166, '137', 12, null),
  ('139-C12', 'caja', 'PAQUETE 12 AGUA SABORIZADA DE TORNJA', 'CAJAS Y PAQUETES', 290.0, 224.88, null, true, 167, '139', 12, null),
  ('138-C12', 'caja', 'PAQUETE 12 AGUA SABORIZADA MANDARINA', 'CAJAS Y PAQUETES', 290.0, 224.88, null, true, 168, '138', 12, null),
  ('124-C12', 'caja', 'PAQUETE 12 AGUA TONICA ENRIQUILLO 400ML', 'CAJAS Y PAQUETES', 380.0, 292.68, null, true, 169, '124', 12, null),
  ('122-C12', 'caja', 'PAQUETE 12 COCO RICO 400ML', 'CAJAS Y PAQUETES', 400.0, 314.4, null, true, 170, '122', 12, null),
  ('123-C12', 'caja', 'PAQUETE 12 ENRIQUILLO SODA 400ML', 'CAJAS Y PAQUETES', 380.0, 243.84, null, true, 171, '123', 12, null),
  ('117-C12', 'caja', 'PAQUETE 12 PEPSI BLACK 1LT', 'CAJAS Y PAQUETES', 520.0, 399.96, null, true, 172, '117', 12, null),
  ('118-C12', 'caja', 'PAQUETE 12 PEPSI BLACK 400ML', 'CAJAS Y PAQUETES', 220.0, 147.0, null, true, 173, '118', 12, null),
  ('131-C12', 'caja', 'PAQUETE 12 RED ROCK FRAMBUESA 1LT', 'CAJAS Y PAQUETES', 520.0, 399.96, null, true, 174, '131', 12, null),
  ('125-C12', 'caja', 'PAQUETE 12 RED ROCK FRMBUESA 400ML', 'CAJAS Y PAQUETES', 250.0, 177.96, null, true, 175, '125', 12, null),
  ('133-C12', 'caja', 'PAQUETE 12 RED ROCK MANZANA VERDE 1LT', 'CAJAS Y PAQUETES', 520.0, 399.96, null, true, 176, '133', 12, null),
  ('127-C12', 'caja', 'PAQUETE 12 RED ROCK MANZANA VERDE 400ML', 'CAJAS Y PAQUETES', 250.0, 177.96, null, true, 177, '127', 12, null),
  ('130-C12', 'caja', 'PAQUETE 12 RED ROCK MERENGUE 1LT', 'CAJAS Y PAQUETES', 520.0, 399.96, null, true, 178, '130', 12, null),
  ('126-C12', 'caja', 'PAQUETE 12 RED ROCK MERENGUE 400ML', 'CAJAS Y PAQUETES', 250.0, 196.44, null, true, 179, '126', 12, null),
  ('132-C12', 'caja', 'PAQUETE 12 RED ROCK NARANJA 1LT', 'CAJAS Y PAQUETES', 520.0, 399.96, null, true, 180, '132', 12, null),
  ('128-C12', 'caja', 'PAQUETE 12 RED ROCK NARANJA 400ML', 'CAJAS Y PAQUETES', 250.0, 177.96, null, true, 181, '128', 12, null),
  ('129-C12', 'caja', 'PAQUETE 12 RED ROCK UVA 400ML', 'CAJAS Y PAQUETES', 250.0, 177.96, null, true, 182, '129', 12, null),
  ('121-C12', 'caja', 'PAQUETE 12 SEVEN UP 400ML', 'CAJAS Y PAQUETES', 250.0, 177.96, null, true, 183, '121', 12, null),
  ('145-C12', 'caja', 'PAQUETE 12 SPARKLING ICE COCO PINA 170OZ', 'CAJAS Y PAQUETES', 1100.0, 859.92, null, true, 184, '145', 12, null),
  ('146-C12', 'caja', 'PAQUETE 12 SPARKLING ICE FRUIT PUNCH 17OZ', 'CAJAS Y PAQUETES', 1100.0, 859.92, null, true, 185, '146', 12, null),
  ('143-C12', 'caja', 'PAQUETE 12 SPARKLING ICE KIWI FRESA 17OZ', 'CAJAS Y PAQUETES', 1030.0, 859.92, null, true, 186, '143', 12, null),
  ('144-C12', 'caja', 'PAQUETE 12 SPARKLING ICE UVA FRAMBUESA 16OZ', 'CAJAS Y PAQUETES', 1100.0, 859.92, null, true, 187, '144', 12, null),
  ('147-C12', 'caja', 'PAQUETE 12 SPARKLING STRAWBERRY MELON 17OZ', 'CAJAS Y PAQUETES', 1100.0, 859.92, null, true, 188, '147', 12, null),
  ('135-C12', 'caja', 'PAQUETE 12 TONICA ENRIQUILLO 1LT', 'CAJAS Y PAQUETES', 950.0, 737.64, null, true, 189, '135', 12, null),
  ('140-C20', 'caja', 'PAQUETE 20 AGUA PLANETA AZUL 16OZ', 'CAJAS Y PAQUETES', 240.0, 189.8, null, true, 190, '140', 20, null),
  ('99-C24', 'caja', 'PAQUETE 24 MALTA MORENA LATA 12OZ', 'CAJAS Y PAQUETES', 1059.25, 962.88, null, true, 191, '99', 24, null),
  ('119-C24', 'caja', 'PAQUETE 24 SEVEN UP 1LT', 'CAJAS Y PAQUETES', 520.0, 400.08, null, true, 192, '119', 24, null),
  ('153-C4', 'caja', 'PAQUETE 4 SAN PELLEGRINO ARANCIA Y FICO D INDIA 330ML', 'CAJAS Y PAQUETES', 560.0, 469.56, null, true, 193, '153', 4, null),
  ('151-C4', 'caja', 'PAQUETE 4 SAN PELLEGRINO ARANCIATA ROSSA 330ML', 'CAJAS Y PAQUETES', 560.0, 469.56, null, true, 194, '151', 4, null),
  ('152-C4', 'caja', 'PAQUETE 4 SAN PELLEGRINO LIMONADA Y MENTA 330ML', 'CAJAS Y PAQUETES', 560.0, 469.56, null, true, 195, '152', 4, null),
  ('149-C4', 'caja', 'PAQUETE 4 SAN PELLEGRINO MELOGRAMO 330ML', 'CAJAS Y PAQUETES', 560.0, 469.56, null, true, 196, '149', 4, null),
  ('150-C4', 'caja', 'PAQUETE 4 SAN PELLERINO ARANCIATA 330ML', 'CAJAS Y PAQUETES', 560.0, 469.56, null, true, 197, '150', 4, null),
  ('134-C4', 'caja', 'PAQUETE 4 SODA ENRIQUILLA 1LT', 'CAJAS Y PAQUETES', 185.0, 737.68, null, true, 198, '134', 4, null),
  ('MA-83077E', 'sin_inventario', 'SIX PACK 355ML', 'CAJAS Y PAQUETES', 600.0, null, null, true, 199, null, null, null),
  ('356-C6', 'caja', 'SIX PACK 6 CERVEZA ONE LATA 16OZ', 'CAJAS Y PAQUETES', 600.0, 510.0, null, true, 200, '356', 6, null),
  ('355-C6', 'caja', 'SIX PACK 6 CERVEZA ONE LATA 355ML', 'CAJAS Y PAQUETES', 540.0, 459.0, null, true, 201, '355', 6, null),
  ('94-C6', 'caja', 'SIX PACK 6 CERVEZA PRESIDENTE LIGHT 8OZ', 'CAJAS Y PAQUETES', 480.0, 410.88, null, true, 202, '94', 6, null),
  ('101-C6', 'caja', 'SIX PACK 6 CERVEZA PRESIDENTE LIGHT LATA 12OZ', 'CAJAS Y PAQUETES', 599.0, 504.0, null, true, 203, '101', 6, null),
  ('194-C6', 'caja', 'SIX PACK 6 FOUR LOKO BLUE 473ML 12%A', 'CAJAS Y PAQUETES', 1473.86, 1339.86, null, true, 204, '194', 6, null),
  ('221-C6', 'caja', 'SIX PACK 6 FOUR LOKO GOLD 473ML 12%A', 'CAJAS Y PAQUETES', 8840.0, 1339.86, null, true, 205, '221', 6, null),
  ('195-C6', 'caja', 'SIX PACK 6 FOUR LOKO GREEN 473ML 12%A', 'CAJAS Y PAQUETES', 1475.0, 1339.86, null, true, 206, '195', 6, null),
  ('198-C6', 'caja', 'SIX PACK 6 FOUR LOKO MARACUYA 473ML 12%A', 'CAJAS Y PAQUETES', 1470.0, 1339.86, null, true, 207, '198', 6, null),
  ('193-C6', 'caja', 'SIX PACK 6 FOUR LOKO PONCHE DE FRUTAS 473ML 12%A', 'CAJAS Y PAQUETES', 1470.0, 231.66, null, true, 208, '193', 6, null),
  ('197-C6', 'caja', 'SIX PACK 6 FOUR LOKO SANDIA 473ML 12%A', 'CAJAS Y PAQUETES', 1470.0, 1339.86, null, true, 209, '197', 6, null),
  ('95-C6', 'caja', 'SIX PACK 6 MALTA MORENA LATA 8OZ', 'CAJAS Y PAQUETES', 230.0, 192.6, null, true, 210, '95', 6, null),
  ('98-C6', 'caja', 'SIX PACK 6 MODELO LATA SIX PACK 8OZ', 'CAJAS Y PAQUETES', 530.0, 452.88, null, true, 211, '98', 6, null),
  ('116-C6', 'caja', 'SIX PACK 6 PEPSI BLACK 2LT', 'CAJAS Y PAQUETES', 450.0, 350.04, null, true, 212, '116', 6, null),
  ('108-C6', 'caja', 'SIX PACK 6 RED ROCK FRAMBUESA 2LT', 'CAJAS Y PAQUETES', 440.0, 375.0, null, true, 213, '108', 6, null),
  ('110-C6', 'caja', 'SIX PACK 6 RED ROCK MANZANA VERDE 2LT', 'CAJAS Y PAQUETES', 480.0, 375.0, null, true, 214, '110', 6, null),
  ('111-C6', 'caja', 'SIX PACK 6 RED ROCK NARANJA 2LTS', 'CAJAS Y PAQUETES', 480.0, 375.0, null, true, 215, '111', 6, null),
  ('112-C6', 'caja', 'SIX PACK 6 RED ROCK UVA 2LT', 'CAJAS Y PAQUETES', 480.0, 375.0, null, true, 216, '112', 6, null),
  ('107-C6', 'caja', 'SIX PACK 6 REFRESCO MERENROCK PET6/2LTS', 'CAJAS Y PAQUETES', 440.0, 375.0, null, true, 217, '107', 6, null),
  ('229-C6', 'caja', 'SIX PACK 6 SANGRIA PERQUEZ 250ML', 'CAJAS Y PAQUETES', 550.0, 409.98, null, true, 218, '229', 6, null),
  ('120-C6', 'caja', 'SIX PACK 6 SEVEN UP 2 LT', 'CAJAS Y PAQUETES', 487.49, 350.04, null, true, 219, '120', 6, null);

create temp table _lb_categorias (
  name     text primary key,
  posicion int  not null
) on commit drop;

insert into _lb_categorias (name, posicion) values
  ('CERVEZAS', 1),
  ('RON', 2),
  ('WHISKY', 3),
  ('VODKA', 4),
  ('TEQUILAS', 5),
  ('GINEBRA', 6),
  ('LICORES', 7),
  ('AGUARDIENTE', 8),
  ('ANIS', 9),
  ('VINOS', 10),
  ('ESPUMANTES', 11),
  ('SANGRIA', 12),
  ('COCTELES LISTOS', 13),
  ('MALTA', 14),
  ('REFRESCO', 15),
  ('ENERGIZANTE', 16),
  ('SUERO', 17),
  ('JUGO', 18),
  ('AGUA', 19),
  ('AGUA CARBONATADA', 20),
  ('HIELO', 21),
  ('VASO', 22),
  ('PAPITA', 23),
  ('MANI', 24),
  ('ACEITUNA', 25),
  ('CHICLE', 26),
  ('MENTAS', 27),
  ('CIGARRILLO', 28),
  ('PASTILLA', 29),
  ('ESTIMULANTE', 30),
  ('VIAJE', 31),
  ('OTROS', 32),
  ('COGNAC', 33),
  ('CAJAS Y PAQUETES', 34);

do $$
declare
  v_business     uuid := '45f7b538-b511-4a43-a7f8-0a965e81e0c1';
  v_total        int  := 677;
  v_impresora    text := null;
  v_tax_id       uuid;
  v_menu_id      uuid;
  v_menus        int;
  v_mode         text;
  v_area_id      uuid;
  v_area_code    text;
  v_printer_id   uuid;
  v_wh_id        uuid;
  v_wh_name      text;
  v_wh_active    boolean;
  v_n            int;
  v_list         text;
  v_nuevos       int;
  v_actualizados int;
  v_insumos      int;
  v_apagados     int;
begin
  -- =========================================================================
  -- 1) GUARDAS — todo se comprueba ANTES de escribir.
  -- =========================================================================

  if not exists (select 1 from public.businesses where id = v_business) then
    raise exception 'El negocio % no existe.', v_business;
  end if;

  -- 1b) Un ITBIS 18%% activo, uno solo, y sin is_service_fee.
  select count(*) into v_n
  from public.taxes t
  where t.business_id = v_business and t.name ilike '%itbis%' and t.rate = 18
    and coalesce(t.is_active, true);
  if v_n <> 1 then
    select string_agg(format('%s %s%% (%s)', t.name, t.rate,
             case when coalesce(t.is_active, true) then 'activo' else 'INACTIVO' end), ', ')
      into v_list
    from public.taxes t where t.business_id = v_business;
    raise exception 'Hace falta exactamente UN ITBIS 18%% activo y hay % (impuestos: %).',
      v_n, coalesce(v_list, 'ninguno');
  end if;

  select t.id into v_tax_id
  from public.taxes t
  where t.business_id = v_business and t.name ilike '%itbis%' and t.rate = 18
    and coalesce(t.is_active, true);

  if exists (select 1 from public.taxes where id = v_tax_id and coalesce(is_service_fee, false)) then
    raise exception 'El ITBIS tiene is_service_fee = true: la factura lo cobraría DOS veces. Apágalo antes de cargar.';
  end if;

  -- 1c) Ajustes del negocio.
  select coalesce(bs.inventory_mode, 'none') into v_mode
  from public.business_settings bs where bs.business_id = v_business;
  if not found then
    raise exception 'El negocio no tiene fila en business_settings. Entra una vez a Ajustes en la app y vuelve a correr.';
  end if;
  if exists (select 1 from public.business_settings
             where business_id = v_business and coalesce(service_fee_enabled, false)) then
    raise exception 'service_fee_enabled está en true: cobraría un 10%% por orden. Esta carga va solo con ITBIS.';
  end if;

  -- 1d) Ningún renglón calza con VARIOS productos o insumos.
  select string_agg(format('%s (%s productos)', p.sku, x.n), ', ') into v_list
  from _lb p
  cross join lateral (
    select count(*) as n from public.menu_items mi
    where mi.business_id = v_business
      and (mi.sku = p.sku or (p.barcode is not null and (mi.barcode = p.barcode or mi.sku = p.barcode)))
  ) x
  where x.n > 1;
  if v_list is not null then
    raise exception 'Códigos que ya tienen VARIOS productos, no sé cuál actualizar: %', v_list;
  end if;

  select string_agg(format('%s (%s insumos)', p.sku, x.n), ', ') into v_list
  from _lb p
  cross join lateral (
    select count(*) as n from public.inventory_items ii
    where ii.business_id = v_business
      and (ii.sku = p.sku or (p.barcode is not null and (ii.barcode = p.barcode or ii.sku = p.barcode)))
  ) x
  where p.tipo in ('botella', 'suelto') and x.n > 1;
  if v_list is not null then
    raise exception 'Códigos que ya tienen VARIOS insumos, no sé cuál usar: %', v_list;
  end if;

  -- 1e) Cada caja apunta a una botella de esta carga.
  select string_agg(c.sku, ', ') into v_list
  from _lb c
  where c.tipo = 'caja'
    and not exists (select 1 from _lb b where b.sku = c.botella_sku and b.tipo in ('botella', 'suelto'));
  if v_list is not null then
    raise exception 'Cajas sin su botella en la carga: %', v_list;
  end if;

  -- 1f) Menú: 0 se crea, 1 se reusa, más de 1 aborta.
  select count(*) into v_menus
  from public.menus where business_id = v_business and coalesce(is_active, true);
  if v_menus > 1 then
    select string_agg(name, ', ' order by created_at) into v_list
    from public.menus where business_id = v_business and coalesce(is_active, true);
    raise exception 'El negocio tiene % menús activos (%). Dime a cuál van los productos.', v_menus, v_list;
  end if;

  -- 1g) Bodega: la MISMA que escoge consume_inventory_from_order (mismo ORDER BY).
  select w.id, w.name, coalesce(w.is_active, true) into v_wh_id, v_wh_name, v_wh_active
  from public.warehouses w
  where w.business_id = v_business
  order by w.is_main desc, w.created_at asc nulls first, w.id asc
  limit 1;
  if v_wh_id is null then
    raise exception 'El negocio no tiene bodega. Créala en Inventario → Bodegas, márcala como principal y vuelve a correr.';
  end if;
  if not v_wh_active or v_wh_name = '__IN_TRANSIT__' then
    raise exception 'La bodega de la que descuenta la venta es "%" (desactivada o de tránsito).', v_wh_name;
  end if;

  -- 1h) La impresora de Barra, si se pidió una.
  if v_impresora is not null then
    select count(*), min(p.id::text)::uuid into v_n, v_printer_id
    from public.printers p
    where p.business_id = v_business and lower(btrim(p.name)) = lower(btrim(v_impresora));
    if v_n <> 1 then
      select string_agg(p.name, ', ') into v_list from public.printers p where p.business_id = v_business;
      raise exception 'La impresora "%" para Barra no existe o está repetida (impresoras del negocio: %).',
        v_impresora, coalesce(v_list, 'ninguna');
    end if;
  end if;

  -- =========================================================================
  -- 2) MENÚ Y ÁREA BARRA
  -- =========================================================================

  select id into v_menu_id
  from public.menus where business_id = v_business and coalesce(is_active, true)
  order by created_at limit 1;
  if v_menu_id is null then
    v_menu_id := gen_random_uuid();
    insert into public.menus (id, business_id, name, is_active)
    values (v_menu_id, v_business, 'Menú Principal', true);
  end if;

  select id, code into v_area_id, v_area_code
  from public.print_areas
  where business_id = v_business and code in ('bar', 'barra')
  order by case code when 'bar' then 0 else 1 end
  limit 1;
  if v_area_id is null then
    insert into public.print_areas (business_id, name, code, is_active)
    values (v_business, 'Barra', 'bar', true)
    returning id, code into v_area_id, v_area_code;
  else
    update public.print_areas set is_active = true where id = v_area_id and not is_active;
  end if;

  if v_printer_id is not null then
    insert into public.print_area_printers (
      business_id, area_id, printer_id, priority, enabled, prints_orders, prints_prebills, prints_receipts)
    select v_business, v_area_id, v_printer_id, 1, true, true, false, false
    where not exists (select 1 from public.print_area_printers x
                      where x.area_id = v_area_id and x.printer_id = v_printer_id);
    update public.print_area_printers
    set enabled = true, prints_orders = true
    where area_id = v_area_id and printer_id = v_printer_id
      and not (enabled and prints_orders);
  end if;

  -- =========================================================================
  -- 3) CATEGORÍAS — crea las que falten; las que ya existen se respetan.
  -- =========================================================================

  insert into public.categories (id, business_id, name, position, is_active)
  select gen_random_uuid(), v_business, c.name, c.posicion, true
  from _lb_categorias c
  where not exists (select 1 from public.categories x
                    where x.business_id = v_business and lower(btrim(x.name)) = lower(c.name));

  -- =========================================================================
  -- 4) PRODUCTOS — por sku o código de barras: actualiza o inserta.
  -- =========================================================================

  create temp table _lb_ids (
    sku   text primary key,
    id    uuid not null,
    nuevo boolean not null
  ) on commit drop;

  insert into _lb_ids (sku, id, nuevo)
  select p.sku, mi.id, false
  from _lb p
  join public.menu_items mi
    on mi.business_id = v_business
   and (mi.sku = p.sku or (p.barcode is not null and (mi.barcode = p.barcode or mi.sku = p.barcode)));

  select string_agg(format('%s ← %s', mi.name, z.skus), '; ') into v_list
  from (select id, string_agg(sku, ', ') as skus from _lb_ids group by id having count(*) > 1) z
  join public.menu_items mi on mi.id = z.id;
  if v_list is not null then
    raise exception 'Productos que calzan con varios renglones a la vez: %', v_list;
  end if;

  update public.menu_items mi
  set name                = p.name,
      category_id         = cat.id,
      price               = p.price,
      cost                = coalesce(p.cost, mi.cost),
      tax_mode            = 'inclusive',
      sku                 = p.sku,
      barcode             = coalesce(p.barcode, mi.barcode),
      is_beverage         = p.is_bev,
      position            = p.posicion,
      print_area_code     = v_area_code,
      allow_negative_sale = true,
      is_active           = true,
      updated_at          = now()
  from _lb_ids i
  join _lb p on p.sku = i.sku
  cross join lateral (
    select c.id from public.categories c
    where c.business_id = v_business and lower(btrim(c.name)) = lower(p.categoria)
    order by c.created_at limit 1
  ) cat
  where mi.id = i.id;
  get diagnostics v_actualizados = row_count;

  insert into public.menu_items (
    id, business_id, category_id, name, price, cost, tax_mode, sku, barcode,
    is_active, is_beverage, position, print_area_code, allow_negative_sale)
  select gen_random_uuid(), v_business, cat.id, p.name, p.price, p.cost,
         'inclusive', p.sku, p.barcode, true, p.is_bev, p.posicion, v_area_code, true
  from _lb p
  cross join lateral (
    select c.id from public.categories c
    where c.business_id = v_business and lower(btrim(c.name)) = lower(p.categoria)
    order by c.created_at limit 1
  ) cat
  where not exists (select 1 from _lb_ids i where i.sku = p.sku);
  get diagnostics v_nuevos = row_count;

  insert into _lb_ids (sku, id, nuevo)
  select p.sku, mi.id, true
  from _lb p
  join public.menu_items mi on mi.business_id = v_business and mi.sku = p.sku
  where not exists (select 1 from _lb_ids i where i.sku = p.sku);

  -- =========================================================================
  -- 5) IMPUESTO — exactamente el ITBIS.
  -- =========================================================================

  delete from public.menu_item_taxes mit
  using _lb_ids i
  where mit.item_id = i.id and mit.tax_id <> v_tax_id;

  insert into public.menu_item_taxes (item_id, tax_id)
  select i.id, v_tax_id from _lb_ids i
  where not exists (select 1 from public.menu_item_taxes x where x.item_id = i.id and x.tax_id = v_tax_id);

  -- =========================================================================
  -- 6) ÁREA (N:M) — solo Barra. El legacy quedó escrito en el paso 4.
  -- =========================================================================

  delete from public.menu_item_print_areas x
  using _lb_ids i
  where x.menu_item_id = i.id and x.print_area_id <> v_area_id;

  insert into public.menu_item_print_areas (menu_item_id, print_area_id)
  select i.id, v_area_id from _lb_ids i
  where not exists (select 1 from public.menu_item_print_areas x
                    where x.menu_item_id = i.id and x.print_area_id = v_area_id);

  -- =========================================================================
  -- 7) ENLACE AL MENÚ — sin esto el producto no sale en la caja.
  -- =========================================================================

  insert into public.menu_item_links (menu_id, item_id, position)
  select v_menu_id, i.id, p.posicion
  from _lb_ids i join _lb p on p.sku = i.sku
  where not exists (select 1 from public.menu_item_links l where l.menu_id = v_menu_id and l.item_id = i.id);

  -- =========================================================================
  -- 8) INVENTARIO. DML directo y no fn_menu_item_set_inventory_tracked: esa
  --    función exige auth.uid() con rol, y desde el SQL Editor es null.
  -- =========================================================================

  -- 8a) Un insumo por botella y por producto suelto: el que ya tenga enlazado,
  --     o uno que calce por sku/código; si no hay, se crea.
  create temp table _lb_insumos (
    sku     text primary key,
    item_id uuid
  ) on commit drop;

  insert into _lb_insumos (sku, item_id)
  select p.sku,
         coalesce(
           (select mi.inventory_item_id from public.menu_items mi where mi.id = i.id),
           (select ii.id from public.inventory_items ii
             where ii.business_id = v_business
               and (ii.sku = p.sku or (p.barcode is not null and (ii.barcode = p.barcode or ii.sku = p.barcode)))
             limit 1))
  from _lb p join _lb_ids i on i.sku = p.sku
  where p.tipo in ('botella', 'suelto');

  insert into public.inventory_items (
    business_id, sku, barcode, name, unit, cost, purchase_unit, pack_size, is_active)
  select v_business, p.sku, p.barcode, p.name, 'unidad', coalesce(p.cost, 0),
         p.purchase_unit, coalesce(p.unidades, 1), true
  from _lb p join _lb_insumos s on s.sku = p.sku
  where s.item_id is null;
  get diagnostics v_insumos = row_count;

  update _lb_insumos s set item_id = ii.id
  from public.inventory_items ii
  where s.item_id is null and ii.business_id = v_business and ii.sku = s.sku;

  -- Insumo 1:1: lleva el nombre del producto (si se corrige, se corrige en los dos).
  update public.inventory_items ii
  set name = p.name
  from _lb_insumos s join _lb p on p.sku = s.sku
  where ii.id = s.item_id and ii.name is distinct from p.name;

  -- Empaque de compra: también en re-corridas, por si el dueño lo corrigió.
  update public.inventory_items ii
  set purchase_unit = p.purchase_unit,
      pack_size     = coalesce(p.unidades, 1)
  from _lb_insumos s join _lb p on p.sku = s.sku
  where ii.id = s.item_id
    and (ii.purchase_unit is distinct from p.purchase_unit
         or ii.pack_size is distinct from coalesce(p.unidades, 1));

  -- 8b) Fila de existencia en 0 en la bodega de venta, para que el insumo
  --     salga en la lista y en el conteo físico.
  insert into public.inventory_stock (warehouse_id, item_id, quantity)
  select v_wh_id, s.item_id, 0 from _lb_insumos s
  where not exists (select 1 from public.inventory_stock st
                    where st.warehouse_id = v_wh_id and st.item_id = s.item_id);

  -- 8c) Botella y suelto: link directo.
  update public.menu_items mi
  set inventory_item_id = s.item_id, is_inventory_tracked = true
  from _lb_ids i join _lb_insumos s on s.sku = i.sku
  where mi.id = i.id
    and (mi.inventory_item_id is distinct from s.item_id or not coalesce(mi.is_inventory_tracked, false));

  -- 8d) Caja: receta de N botellas. consume_inventory_from_order descuenta
  --     recipe_ingredients.quantity × unidades vendidas (ruta 1, producto con receta).
  update public.menu_items mi
  set inventory_item_id = null, is_inventory_tracked = true
  from _lb_ids i join _lb p on p.sku = i.sku
  where mi.id = i.id and p.tipo = 'caja'
    and (mi.inventory_item_id is not null or not coalesce(mi.is_inventory_tracked, false));

  insert into public.recipes (menu_item_id, yield_quantity)
  select i.id, 1
  from _lb_ids i join _lb p on p.sku = i.sku
  where p.tipo = 'caja'
    and not exists (select 1 from public.recipes r where r.menu_item_id = i.id);

  delete from public.recipe_ingredients ri
  using public.recipes r, _lb_ids i, _lb p, _lb_insumos b
  where ri.recipe_id = r.id and r.menu_item_id = i.id and p.sku = i.sku
    and p.tipo = 'caja' and b.sku = p.botella_sku
    and ri.inventory_item_id <> b.item_id;

  update public.recipe_ingredients ri
  set quantity = p.unidades, unit = 'unidad'
  from public.recipes r, _lb_ids i, _lb p, _lb_insumos b
  where ri.recipe_id = r.id and r.menu_item_id = i.id and p.sku = i.sku
    and p.tipo = 'caja' and b.sku = p.botella_sku
    and ri.inventory_item_id = b.item_id
    and (ri.quantity <> p.unidades or ri.unit <> 'unidad');

  insert into public.recipe_ingredients (recipe_id, inventory_item_id, quantity, unit)
  select r.id, b.item_id, p.unidades, 'unidad'
  from _lb p
  join _lb_ids i on i.sku = p.sku
  join public.recipes r on r.menu_item_id = i.id
  join _lb_insumos b on b.sku = p.botella_sku
  where p.tipo = 'caja'
    and not exists (select 1 from public.recipe_ingredients ri
                    where ri.recipe_id = r.id and ri.inventory_item_id = b.item_id);

  -- 8e) Sin inventario: caja vieja sin botella asignada, o un servicio.
  update public.menu_items mi
  set inventory_item_id = null, is_inventory_tracked = false
  from _lb_ids i join _lb p on p.sku = i.sku
  where mi.id = i.id and p.tipo = 'sin_inventario'
    and (mi.inventory_item_id is not null or coalesce(mi.is_inventory_tracked, false));

  -- 8f) Encender el motor: en 'none' la venta no descuenta nada.
  if v_mode = 'none' then
    update public.business_settings set inventory_mode = 'basic' where business_id = v_business;
  end if;

  -- =========================================================================
  -- 9) APAGAR EL MENÚ VIEJO — todo lo activo que no viene en esta carga.
  -- =========================================================================

  update public.menu_items mi
  set is_active = false, updated_at = now()
  where mi.business_id = v_business
    and mi.is_active
    and not exists (select 1 from _lb_ids i where i.id = mi.id);
  get diagnostics v_apagados = row_count;

  -- =========================================================================
  -- 10) VERIFICACIÓN — cualquier fallo revierte TODO.
  -- =========================================================================

  select count(*) into v_n
  from _lb p
  where (select count(*) from public.menu_items mi where mi.business_id = v_business and mi.sku = p.sku) <> 1;
  if v_n > 0 or (select count(*) from _lb_ids) <> v_total
     or (select count(distinct id) from _lb_ids) <> v_total then
    raise exception '% renglones sin producto o con más de uno. Revertido.', v_n;
  end if;

  select count(*) into v_n
  from _lb_ids i
  join public.menu_items mi on mi.id = i.id
  join _lb p on p.sku = i.sku
  left join public.categories c on c.id = mi.category_id
  where mi.price <> p.price or mi.tax_mode <> 'inclusive' or not mi.is_active
     or c.id is null or lower(btrim(c.name)) <> lower(p.categoria)
     or (p.barcode is not null and mi.barcode is distinct from p.barcode);
  if v_n > 0 then
    raise exception '% productos con precio, impuesto, categoría, código o estado incorrectos. Revertido.', v_n;
  end if;

  select count(*) into v_n
  from _lb_ids i
  where not exists (select 1 from public.menu_item_taxes x where x.item_id = i.id and x.tax_id = v_tax_id)
     or exists (select 1 from public.menu_item_taxes x where x.item_id = i.id and x.tax_id <> v_tax_id);
  if v_n > 0 then
    raise exception '% productos sin ITBIS o con otro impuesto. Revertido.', v_n;
  end if;

  select count(*) into v_n
  from _lb_ids i
  join public.menu_items mi on mi.id = i.id
  where mi.print_area_code is distinct from v_area_code
     or (select count(*) from public.menu_item_print_areas x where x.menu_item_id = i.id) <> 1
     or not exists (select 1 from public.menu_item_print_areas x
                    where x.menu_item_id = i.id and x.print_area_id = v_area_id);
  if v_n > 0 then
    raise exception '% productos sin Barra o con el área en desacuerdo. Revertido.', v_n;
  end if;

  select count(*) into v_n
  from _lb_ids i
  where not exists (select 1 from public.menu_item_links l where l.menu_id = v_menu_id and l.item_id = i.id);
  if v_n > 0 then
    raise exception '% productos fuera del menú: no saldrían en la caja. Revertido.', v_n;
  end if;

  select count(*) into v_n
  from _lb_ids i
  join _lb p on p.sku = i.sku
  join public.menu_items mi on mi.id = i.id
  left join public.inventory_items ii on ii.id = mi.inventory_item_id and ii.business_id = v_business
  where p.tipo in ('botella', 'suelto')
    and (not coalesce(mi.is_inventory_tracked, false) or ii.id is null);
  if v_n > 0 then
    raise exception '% productos sin insumo: se venderían sin descontar. Revertido.', v_n;
  end if;

  select count(*) into v_n
  from (select item_id from _lb_insumos group by item_id having count(*) > 1) z;
  if v_n > 0 then
    raise exception '% insumos compartidos por varios productos: descontarían cruzado. Revertido.', v_n;
  end if;

  -- Cada caja: inventariable, sin link directo, UNA receta con UNA línea =
  -- su botella × N.
  select count(*), string_agg(p.sku, ', ') into v_n, v_list
  from _lb p
  join _lb_ids i on i.sku = p.sku
  join public.menu_items mi on mi.id = i.id
  join _lb_insumos b on b.sku = p.botella_sku
  where p.tipo = 'caja'
    and (not coalesce(mi.is_inventory_tracked, false)
         or mi.inventory_item_id is not null
         or (select count(*) from public.recipes r where r.menu_item_id = i.id) <> 1
         or (select count(*) from public.recipes r join public.recipe_ingredients ri on ri.recipe_id = r.id
              where r.menu_item_id = i.id) <> 1
         or not exists (select 1 from public.recipes r join public.recipe_ingredients ri on ri.recipe_id = r.id
                         where r.menu_item_id = i.id and ri.inventory_item_id = b.item_id
                           and ri.quantity = p.unidades));
  if v_n > 0 then
    raise exception '% cajas sin su receta de N botellas (%). Revertido.', v_n, v_list;
  end if;

  select count(*), string_agg(mi.name, ', ') into v_n, v_list
  from public.menu_items mi
  where mi.business_id = v_business and mi.is_active
    and not exists (select 1 from _lb_ids i where i.id = mi.id);
  if v_n > 0 then
    raise exception 'Quedaron % productos activos fuera de la carga (%). Revertido.', v_n, v_list;
  end if;

  if (select inventory_mode from public.business_settings where business_id = v_business)
     not in ('basic', 'advanced') then
    raise exception 'inventory_mode no quedó en basic/advanced. Revertido.';
  end if;

  select count(*), string_agg(bc, ', ') into v_n, v_list
  from (select mi.barcode as bc from public.menu_items mi
        where mi.business_id = v_business and mi.is_active and nullif(btrim(mi.barcode), '') is not null
        group by mi.barcode having count(*) > 1) z;
  if v_n > 0 then
    raise exception 'Códigos de barras repetidos en productos activos (%). Revertido.', v_list;
  end if;

  if v_printer_id is not null and not exists (
       select 1 from public.print_area_printers x
       where x.area_id = v_area_id and x.printer_id = v_printer_id and x.enabled and x.prints_orders) then
    raise exception 'La impresora % no quedó imprimiendo comandas de Barra. Revertido.', v_impresora;
  end if;

  raise notice 'OK — % productos (% nuevos, % actualizados) · % insumos nuevos · % del menú viejo apagados · área % · bodega "%" · Commit.',
    v_total, v_nuevos, v_actualizados, v_insumos, v_apagados, v_area_code, v_wh_name;
end $$;

commit;

-- ============================================================================
-- REPORTE — todas las filas deben decir ✓
-- ============================================================================

with skus as (
  select unnest(string_to_array('370,79,MA-5F5AD7,42,350,2,96,97,37,358,309,109,MA-7A5C91,49,50,41,356,355,20,77,82,94,101,80,MA-625006,81,78,48,MA-C748E9,3,4,5,84,83,46,45,22,44,23,36,21,19,306,MA-042790,194,222,221,195,198,193,197,91,MA-967DEC,305,89,90,357,102,103,MA-16C5C6,92,98,106,88,MA-06CCAD,70,259,MA-481C62,MA-63CB9E,252,MA-B10E1C,257,255,256,258,254,253,251,211,209,MA-05A513,MA-79EA62,MA-C05D72,325,326,248,250,249,313,349,344,215,216,53,51,52,261,MA-7D90A6,260,262,183,182,181,180,212,247,246,245,69,MA-A25E5E,230,MA-E8AA24,MA-8E204C,MA-2094E6,MA-FF4E48,MA-529504,327,MA-49DC32,MA-D525A9,203,163,186,185,192,348,346,347,MA-2C1324,360,199,MA-66729B,169,214,162,170,164,173,174,171,323,219,218,328,361,MA-979FD6,MA-CC0AF9,316,57,58,59,61,60,28,63,38,32,33,161,17,64,25,24,62,MA-968958,18,13,16,65,MA-1F1155,226,225,224,223,178,177,176,14,187,66,67,56,40,35,43,210,12,345,330,MA-9B152D,MA-351B04,MA-55F9BC,MA-D50072,MA-9D5C76,263,15,304,303,54,26,MA-B20B8E,7,8,184,9,47,MA-6BCD05,30,29,MA-84C74B,MA-39A245,204,329,190,158,205,206,160,213,189,MA-E291BC,191,172,200,MA-BCBA5B,157,188,175,228,320,55,227,MA-61FCE6,342,39,31,MA-C70C50,165,292,156,341,MA-B11E85,27,340,202,201,243,244,168,11,MA-187381,343,6,MA-240361,302,265,MA-FC156B,MA-05FF11,229,331,333,332,362,354,351,363,352,353,217,207,208,105,85,86,87,99,95,113,75,73,122,117,116,118,131,108,125,133,110,127,130,MA-4D3B56,126,132,111,128,112,129,107,119,120,121,72,286,287,76,234,289,231,288,232,MA-BB6B3B,MA-2CA7B1,MA-364E7D,MA-61529D,233,301,115,114,315,365,366,367,368,241,242,238,240,239,237,236,235,154,311,MA-583252,155,337,MA-2A4E84,MA-D57EB6,71,141,68,148,336,339,MA-E3D869,338,153,151,152,149,150,145,MA-20F221,146,144,147,MA-19B459,278,266,277,307,267,268,136,140,MA-842634,MA-609584,MA-00FC62,137,139,138,334,142,143,1,124,74,MA-73AB2C,123,134,135,MA-1FF55D,264,MA-96CD28,274,321,MA-3A3B09,MA-439CC0,MA-65FA9C,MA-D2C71B,MA-959335,MA-7D7B5F,MA-2F98BD,MA-541BE5,MA-A64A60,MA-5D2B56,MA-48AFD0,MA-E0D372,MA-21E5B3,MA-7B330B,MA-F13D51,MA-5D553D,MA-B96ADD,MA-D4E4B2,MA-09A2AD,299,300,MA-B9DD9A,MA-E66D31,MA-520A3E,MA-128C22,MA-754306,293,MA-EF9C4D,298,314,369,296,297,MA-1960E6,324,295,310,294,317,318,319,283,282,284,MA-3724C1,276,275,359,279,MA-8F648A,280,281,MA-166548,MA-788DB6,MA-5D990D,MA-259153,364,285,269,270,271,272,290,273,312,MA-005D53,335,MA-847CAC,MA-F5D5B2,291,MA-1B4B6F,34,113-C12,1-C12,268-C12,236-C12,252-C12,257-C12,258-C12,251-C12,158-C12,205-C12,206-C12,160-C12,50-C12,82-C12,249-C12,313-C12,9-C12,164-C12,86-C12,115-C12,52-C12,180-C12,245-C12,238-C12,240-C12,237-C12,228-C12,227-C12,156-C12,201-C12,11-C12,56-C12,12-C12,57-C12,58-C12,59-C12,60-C12,63-C12,64-C12,65-C12,223-C12,14-C12,187-C12,66-C12,67-C12,79-C16,97-C16,77-C16,80-C16,83-C16,235-C20,278-C24,266-C24,277-C24,267-C24,331-C24,333-C24,332-C24,370-C24,253-C24,74-C24,2-C24,96-C24,358-C24,309-C24,109-C24,49-C24,81-C24,78-C24,3-C24,4-C24,5-C24,84-C24,46-C24,45-C24,22-C24,44-C24,23-C24,21-C24,286-C24,287-C24,154-C24,217-C24,306-C24,250-C24,185-C24,91-C24,234-C24,289-C24,231-C24,288-C24,232-C24,233-C24,305-C24,155-C24,141-C24,148-C24,142-C24,199-C24,162-C24,157-C24,89-C24,90-C24,105-C24,85-C24,357-C24,102-C24,103-C24,92-C24,106-C24,301-C24,114-C24,51-C24,246-C24,88-C24,315-C24,178-C24,177-C24,255-C6,256-C6,254-C6,248-C6,7-C6,8-C6,87-C6,247-C6,165-C6,62-C6,13-C6,68-C8,292-C8,MA-61FBE2,MA-A3BB95,MA-088449,MA-F2F381,MA-EBF3E5,MA-48AD8E,219-C12,241-C12,202-C12,243-C12,226-C12,225-C12,224-C12,204-C6,190-C6,209-C6,213-C6,203-C6,163-C6,200-C6,218-C6,242-C6,239-C6,244-C6,168-C6,210-C6,176-C6,269-C10,270-C10,271-C10,272-C10,273-C10,192-C10,136-C12,137-C12,139-C12,138-C12,124-C12,122-C12,123-C12,117-C12,118-C12,131-C12,125-C12,133-C12,127-C12,130-C12,126-C12,132-C12,128-C12,129-C12,121-C12,145-C12,146-C12,143-C12,144-C12,147-C12,135-C12,140-C20,99-C24,119-C24,153-C4,151-C4,152-C4,149-C4,150-C4,134-C4,MA-83077E,356-C6,355-C6,94-C6,101-C6,194-C6,221-C6,195-C6,198-C6,193-C6,197-C6,95-C6,98-C6,116-C6,108-C6,110-C6,111-C6,112-C6,107-C6,229-C6,120-C6', ',')) as sku
),
cajas as (
  select unnest(string_to_array('113-C12,1-C12,268-C12,236-C12,252-C12,257-C12,258-C12,251-C12,158-C12,205-C12,206-C12,160-C12,50-C12,82-C12,249-C12,313-C12,9-C12,164-C12,86-C12,115-C12,52-C12,180-C12,245-C12,238-C12,240-C12,237-C12,228-C12,227-C12,156-C12,201-C12,11-C12,56-C12,12-C12,57-C12,58-C12,59-C12,60-C12,63-C12,64-C12,65-C12,223-C12,14-C12,187-C12,66-C12,67-C12,79-C16,97-C16,77-C16,80-C16,83-C16,235-C20,278-C24,266-C24,277-C24,267-C24,331-C24,333-C24,332-C24,370-C24,253-C24,74-C24,2-C24,96-C24,358-C24,309-C24,109-C24,49-C24,81-C24,78-C24,3-C24,4-C24,5-C24,84-C24,46-C24,45-C24,22-C24,44-C24,23-C24,21-C24,286-C24,287-C24,154-C24,217-C24,306-C24,250-C24,185-C24,91-C24,234-C24,289-C24,231-C24,288-C24,232-C24,233-C24,305-C24,155-C24,141-C24,148-C24,142-C24,199-C24,162-C24,157-C24,89-C24,90-C24,105-C24,85-C24,357-C24,102-C24,103-C24,92-C24,106-C24,301-C24,114-C24,51-C24,246-C24,88-C24,315-C24,178-C24,177-C24,255-C6,256-C6,254-C6,248-C6,7-C6,8-C6,87-C6,247-C6,165-C6,62-C6,13-C6,68-C8,292-C8,219-C12,241-C12,202-C12,243-C12,226-C12,225-C12,224-C12,204-C6,190-C6,209-C6,213-C6,203-C6,163-C6,200-C6,218-C6,242-C6,239-C6,244-C6,168-C6,210-C6,176-C6,269-C10,270-C10,271-C10,272-C10,273-C10,192-C10,136-C12,137-C12,139-C12,138-C12,124-C12,122-C12,123-C12,117-C12,118-C12,131-C12,125-C12,133-C12,127-C12,130-C12,126-C12,132-C12,128-C12,129-C12,121-C12,145-C12,146-C12,143-C12,144-C12,147-C12,135-C12,140-C20,99-C24,119-C24,153-C4,151-C4,152-C4,149-C4,150-C4,134-C4,356-C6,355-C6,94-C6,101-C6,194-C6,221-C6,195-C6,198-C6,193-C6,197-C6,95-C6,98-C6,116-C6,108-C6,110-C6,111-C6,112-C6,107-C6,229-C6,120-C6', ',')) as sku
),
items as (
  select mi.* from public.menu_items mi
  join skus s on s.sku = mi.sku
  where mi.business_id = '45f7b538-b511-4a43-a7f8-0a965e81e0c1'::uuid
),
itbis as (
  select t.* from public.taxes t
  where t.business_id = '45f7b538-b511-4a43-a7f8-0a965e81e0c1'::uuid
    and t.name ilike '%itbis%' and t.rate = 18 and coalesce(t.is_active, true)
  limit 1
),
barra as (
  select a.* from public.print_areas a
  where a.business_id = '45f7b538-b511-4a43-a7f8-0a965e81e0c1'::uuid and a.code in ('bar', 'barra')
  order by case a.code when 'bar' then 0 else 1 end limit 1
),
r(orden, concepto, encontrado, esperado, ok) as (
  select 1, 'Productos de la carga', (select count(*) from items)::text, '677',
         (select count(*) from items) = 677
  union all
  select 2, 'Activos', (select count(*) filter (where is_active) from items)::text, '677',
         (select count(*) filter (where is_active) from items) = 677
  union all
  select 3, 'Otros productos activos del negocio (menú viejo)',
         (select count(*) from public.menu_items mi
           where mi.business_id = '45f7b538-b511-4a43-a7f8-0a965e81e0c1'::uuid and mi.is_active
             and mi.id not in (select id from items))::text, '0',
         (select count(*) from public.menu_items mi
           where mi.business_id = '45f7b538-b511-4a43-a7f8-0a965e81e0c1'::uuid and mi.is_active
             and mi.id not in (select id from items)) = 0
  union all
  select 4, 'Con ITBIS incluido y SOLO el ITBIS 18%',
         (select count(*) from items i
           where i.tax_mode = 'inclusive'
             and exists (select 1 from public.menu_item_taxes x join itbis t on t.id = x.tax_id where x.item_id = i.id)
             and not exists (select 1 from public.menu_item_taxes x
                             where x.item_id = i.id and x.tax_id not in (select id from itbis)))::text,
         '677',
         (select count(*) from items i
           where i.tax_mode = 'inclusive'
             and exists (select 1 from public.menu_item_taxes x join itbis t on t.id = x.tax_id where x.item_id = i.id)
             and not exists (select 1 from public.menu_item_taxes x
                             where x.item_id = i.id and x.tax_id not in (select id from itbis))) = 677
  union all
  select 5, 'Enlazados al menú de la caja',
         (select count(*) from items i where exists (select 1 from public.menu_item_links l where l.item_id = i.id))::text,
         '677',
         (select count(*) from items i where exists (select 1 from public.menu_item_links l where l.item_id = i.id)) = 677
  union all
  select 6, 'En el área Barra (N:M y legacy)',
         (select count(*) from items i
           where i.print_area_code = (select code from barra)
             and exists (select 1 from public.menu_item_print_areas x
                         where x.menu_item_id = i.id and x.print_area_id = (select id from barra)))::text,
         '677',
         (select count(*) from items i
           where i.print_area_code = (select code from barra)
             and exists (select 1 from public.menu_item_print_areas x
                         where x.menu_item_id = i.id and x.print_area_id = (select id from barra))) = 677
  union all
  select 7, 'Impresoras que imprimen comandas de Barra',
         coalesce((select string_agg(p.name, ', ') from public.print_area_printers x
                   join public.printers p on p.id = x.printer_id
                   where x.area_id = (select id from barra) and x.enabled and x.prints_orders), 'ninguna'),
         'no se pidió',
         true
  union all
  select 8, 'Botellas y sueltos con su insumo (1:1)',
         (select count(*) from items i
           where i.is_inventory_tracked and i.inventory_item_id is not null
             and i.sku not in (select sku from cajas))::text,
         '457',
         (select count(*) from items i
           where i.is_inventory_tracked and i.inventory_item_id is not null
             and i.sku not in (select sku from cajas)) = 457
  union all
  select 9, 'Cajas que descuentan sus botellas (receta)',
         (select count(*) from items i
           where i.sku in (select sku from cajas) and i.is_inventory_tracked
             and exists (select 1 from public.recipes r join public.recipe_ingredients ri on ri.recipe_id = r.id
                         where r.menu_item_id = i.id and ri.quantity > 1))::text,
         '212',
         (select count(*) from items i
           where i.sku in (select sku from cajas) and i.is_inventory_tracked
             and exists (select 1 from public.recipes r join public.recipe_ingredients ri on ri.recipe_id = r.id
                         where r.menu_item_id = i.id and ri.quantity > 1)) = 212
  union all
  select 10, 'Modo de inventario',
         (select inventory_mode from public.business_settings where business_id = '45f7b538-b511-4a43-a7f8-0a965e81e0c1'::uuid),
         'basic o advanced',
         (select inventory_mode from public.business_settings where business_id = '45f7b538-b511-4a43-a7f8-0a965e81e0c1'::uuid) in ('basic', 'advanced')
  union all
  select 11, 'Con código de barras',
         (select count(*) from items where nullif(btrim(barcode), '') is not null)::text, '352',
         (select count(*) from items where nullif(btrim(barcode), '') is not null) = 352
  union all
  select 12, 'Códigos de barras repetidos (activos)',
         (select count(*) from (select barcode from public.menu_items
            where business_id = '45f7b538-b511-4a43-a7f8-0a965e81e0c1'::uuid and is_active and nullif(btrim(barcode), '') is not null
            group by barcode having count(*) > 1) z)::text, '0',
         (select count(*) from (select barcode from public.menu_items
            where business_id = '45f7b538-b511-4a43-a7f8-0a965e81e0c1'::uuid and is_active and nullif(btrim(barcode), '') is not null
            group by barcode having count(*) > 1) z) = 0
  union all
  select 13, 'Se pueden vender con existencia en 0 (allow_negative_sale)',
         (select count(*) from items where allow_negative_sale)::text, '677',
         (select count(*) from items where allow_negative_sale) = 677
  union all
  select 14, 'ITBIS se cobra en venta rápida',
         coalesce((select case when apply_on_quick then 'sí' else 'NO' end from itbis), '—'), 'sí',
         coalesce((select apply_on_quick from itbis), false)
)
select concepto, encontrado, esperado,
       case when ok then '✓' else '✗ REVISAR' end as estado
from r
order by orden;
