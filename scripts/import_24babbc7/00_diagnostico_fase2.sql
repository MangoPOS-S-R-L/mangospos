-- ============================================================================
-- RIQA FOOD — DIAGNÓSTICO PREVIO A LA CARGA, FASE 2 (comida, bebidas y botellas)
-- Business 24babbc7-5d00-4c99-85d5-203825f8e33c
--
-- OPCIONAL: el diagnóstico del 22-oct ya está. Sirve para ver qué hay ahora
-- (si la fase 1 corrió o si alguien creó productos a mano). No escribe nada.
-- Es UNA sola consulta: el SQL Editor de Supabase solo muestra la última.
--    1) el negocio y sus ajustes (Ley por orden, cocina, inventario)
--    2) impuestos (¿ITBIS 18% y Ley 10%?) con sus canales  ← lo importante
--    3) áreas de comanda y cuántas impresoras tiene cada una  ← lo importante
--    4) menús
--    5) catálogo actual y categorías
--    6) productos que YA existen con un nombre o código de la lista
--    7) el resto del catálogo actual (hasta 150), para ver tragos con otro nombre
--
-- Este archivo lo arma build_fase2_24babbc7.py. No lo edites a mano.
-- ============================================================================

with
biz as (
  select '24babbc7-5d00-4c99-85d5-203825f8e33c'::uuid as id
),
lista(code, name, nombre_csv, alias) as (
  values
    ('ART00006', 'AROS DE CEBOLLA', 'AROS DE CEBOLLA', ''),
    ('ART00001', 'CHICKEN NUGGETS', 'CHICKEN NUGGETS', ''),
    ('ART00002', 'FALAFEL', 'FALAFEL', ''),
    ('ART00003', 'HUMMUS', 'HUMMUS', ''),
    ('ART00216', 'HUMMUS Y CARNE', 'HUMMUS Y CARNE', ''),
    ('ART00145', 'MINI PATACON MIXTO', 'MINI PATACON MIXTO', ''),
    ('ART00099', 'MINI PATACON POLLO', 'MINI PATACON POLLO', ''),
    ('ART00280', 'MONTADITOS', 'MONTADITOS', ''),
    ('ART00057', 'QUIPES POLLO', 'QUIPES POLLO', ''),
    ('ART00279', 'QUIPES POLLO Y RES', 'QUIPES POLLO Y RES', ''),
    ('ART00005', 'QUIPES RES', 'QUIPES RES', ''),
    ('ART00004', 'TEQUEÑOS', 'TEQUENOS', ''),
    ('ART00168', 'GYRO MIXTO', 'GYRO MIXTO', ''),
    ('ART00016', 'GYRO POLLO', 'GYRO POLLO', ''),
    ('ART00166', 'GYRO RES', 'GYRO RES', ''),
    ('ART00010', 'SHAWARMA CARNIVORO', 'SHAWARMA CARNIVORO', ''),
    ('ART00009', 'SHAWARMA DE LA CASA', 'SHAWARMA DE LA CASA', ''),
    ('ART00304', 'SHAWARMA DE LA CASA MIXTO', 'SHAWARMA DE LA CASA MIXTO', ''),
    ('ART00013', 'SHAWARMA FALAFEL/CARNE MIXTO', 'SHAWARMA FALAFEL/CARNE MIXTO', ''),
    ('ART00164', 'SHAWARMA FALAFEL/CARNE POLLO', 'SHAWARMA FALAFEL/CARNE POLLO', ''),
    ('ART00156', 'SHAWARMA FALAFEL/CARNE RES', 'SHAWARMA FALAFEL/CARNE RES', ''),
    ('ART00012', 'SHAWARMA FULL CRISPY', 'SHAWARMA FULL CRISPY', ''),
    ('ART00169', 'SHAWARMA HABIBI DE CERDO', 'SHAWARMA HABIBI DE CERDO', ''),
    ('ART00126', 'SHAWARMA HABIBI MIXTO', 'SHAWARMA HABIBI MIXTO', ''),
    ('ART00011', 'SHAWARMA HABIBI POLLO', 'SHAWARMA HABIBI POLLO', ''),
    ('ART00127', 'SHAWARMA HABIBI RES', 'SHAWARMA HABIBI RES', ''),
    ('ART00014', 'SHAWARMA ONION', 'SHAWARMA ONION', ''),
    ('ART00015', 'SHAWARMA VEGANO', 'SHAWARMA VEGANO', ''),
    ('ART00132', 'SHAWARMA CLASICO MIXTO', 'SHAWARMA CLASICO MIXTO', ''),
    ('ART00007', 'SHAWARMA CLASICO POLLO', 'SHAWARMA CLASICO POLLO', ''),
    ('ART00230', 'SHAWARMA CLASICO RES', 'SHAWARMA CLASICO RES', ''),
    ('ART00232', 'SHAWARMA OCCIDENTAL CERDO', 'SHAWARMA OCCIDENTAL CERDO', ''),
    ('ART00229', 'SHAWARMA OCCIDENTAL MIXTO', 'SHAWARMA OCCIDENTAL MIXTO', ''),
    ('ART00008', 'SHAWARMA OCCIDENTAL POLLO', 'SHAWARMA OCCIDENTAL POLLO', ''),
    ('ART00231', 'SHAWARMA OCCIDENTAL RES', 'SHAWARMA OCCIDENTAL RES', ''),
    ('ART00022', 'PITA CHEESE MIXTO', 'PITA CHEESE MIXTO', ''),
    ('ART00021', 'PITA CHEESE POLLO', 'PITA CHEESE POLLO', ''),
    ('ART00325', 'AREPA CHISPA', 'AREPA CHISPA', ''),
    ('ART00032', 'AREPA CIBAEÑA', 'AREPA CIBAENA', ''),
    ('ART00030', 'AREPA FULL', 'AREPA FULL', ''),
    ('ART00196', 'AREPA PABELLON', 'AREPA PABELLON', ''),
    ('ART00033', 'AREPA RIQA', 'AREPA RIQA', ''),
    ('ART00028', 'LLANERA', 'LLANERA', ''),
    ('ART00190', 'PARRILLERA POLLO', 'PARRILLERA POLLO', ''),
    ('ART00031', 'PARRILLERA RES', 'PARRILLERA RES', ''),
    ('ART00027', 'REINA PEPIADA', 'REINA PEPIADA', ''),
    ('ART00024', 'AREPA CATIRA', 'AREPA CATIRA', ''),
    ('ART00026', 'AREPA DE QUESO', 'AREPA DE QUESO', ''),
    ('ART00025', 'AREPA MIXTA', 'AREPA MIXTA', ''),
    ('ART00023', 'AREPA PELUA', 'AREPA PELUA', ''),
    ('ART00042', 'BIG CACHAPA', 'BIG CACHAPA', ''),
    ('ART00037', 'CACHAPA CLASICA', 'CACHAPA CLASICA', ''),
    ('ART00040', 'CACHAPA DE POLLO', 'CACHAPA DE POLLO', ''),
    ('ART00039', 'CACHAPA DE RES', 'CACHAPA DE RES', ''),
    ('ART00038', 'CACHAPA ESPECIAL', 'CACHAPA ESPECIAL', ''),
    ('ART00041', 'CACHAPA MIXTA', 'CACHAPA MIXTA', ''),
    ('ART00017', 'PATACON DE POLLO', 'PATACON DE POLLO', ''),
    ('ART00018', 'PATACON DE RES', 'PATACON DE RES', ''),
    ('ART00020', 'PATACON FULL', 'PATACON FULL', ''),
    ('ART00019', 'PATACON MIXTO', 'PATACON MIXTO', ''),
    ('ART00263', 'BACON CHEESEBURGER', 'BACONCHESSEBURGER', ''),
    ('ART00168B', 'KIDS BURGER 2 UND', 'KIDS BURGER 2 UND', ''),
    ('ART00162', 'LA EXPLOSIVA', 'LA EXPLOSIVA', ''),
    ('ART00159', 'LA RIQA DOBLE', 'LA RIQA DOBLE', ''),
    ('ART00167', 'LA VERDOLAGA', 'LA VERDOLAGA', ''),
    ('ART00278', 'VERDOLAGA', 'VERDOLAGA', ''),
    ('ART00269', 'ALITAS BBQ', 'ALITAS BBQ', ''),
    ('ART00271', 'ALITAS BUFFALO', 'ALITAS BUFFALO', ''),
    ('ART00272', 'ALITAS COREAN BBQ', 'ALITAS COREAN BBQ', ''),
    ('ART00268', 'ALITAS HONEY MUSTARD', 'ALITAS HONEY MUSTARD', ''),
    ('ART00273', 'ALITAS PARMESAN GARLIC', 'ALITAS PARMESAN GARLIC', ''),
    ('ART00036', 'PLATO PABELLON', 'PLATO PABELLON', ''),
    ('ART00034', 'BOWLS ARABE', 'BOWLS ARABE', ''),
    ('ART00035', 'BOWLS VENEZOLANO', 'BOWLS VENEZOLANO', ''),
    ('ART00267', 'ENSALADA CESAR', 'ENSALADA CESAR', ''),
    ('ART00291', 'CARNE SALADA MEDIA LIBRA', 'CARNE SALADA MEDIA LIBRA', ''),
    ('ART00181', 'CHURRASCO 16 ONZ', 'CHURRASCO 16ONZ', ''),
    ('ART00180', 'CHURRASCO 8 ONZ', 'CHURRASCO 8OZ', ''),
    ('ART00194', 'FLAP MEAT 16 ONZ', 'FLAP MEAT 16ONZ', ''),
    ('ART00195', 'FLAP MEAT 8 ONZ', 'FLAP MEAT 8ONZ', ''),
    ('ART00187', 'PECHUGA 16 ONZ', 'PECHUGA 16ONZ', ''),
    ('ART00186', 'PECHUGA AL GRILL 8 ONZ', 'PECHUGA AL GRILL 8ONZ', ''),
    ('ART00300', 'PECHUGA RIQA', 'PECHUGA RIQA', ''),
    ('ART00185', 'PICANA 16 ONZ', 'PICANA 16ONZ', ''),
    ('ART00184', 'PICANA 8 ONZ', 'PICANA 8ONZ', ''),
    ('ART00157', 'ARROZ BLANCO', 'ARROZ BLANCO', ''),
    ('ART00298', 'CASABE', 'CASABE', ''),
    ('ART00292', 'ENSALADA', 'ENSALADA', ''),
    ('ART00183', 'PAPAS FRITAS', 'PAPAS FRITAS', ''),
    ('ART00182', 'SERVICIO DE TOSTONES', 'SERVICIO DE TOSTONES', ''),
    ('ART00274', 'YUCA FRITA', 'YUCA FRITA', ''),
    ('ART00050', 'MOJITO CHINOLA', 'MOJITO CHINOLA', ''),
    ('ART00051', 'MOJITO COCO', 'MOJITO COCO', ''),
    ('ART00049', 'MOJITO FRESA', 'MOJITO FRESA', ''),
    ('ART00048', 'MOJITO LIMON', 'MOJITO LIMON', ''),
    ('ART00197', 'CERVEZA 5.0', 'CERVEZA 5.0', ''),
    ('ART00198', 'CERVEZA 9.0', 'CERVEZA 9.0', ''),
    ('ART00071', 'CERVEZA ALHAMBRA', 'CERVEZA ALHAMBRA', ''),
    ('ART00066', 'CERVEZA BLUE MOON', 'CERVEZA BLUE MOON', ''),
    ('ART00076', 'CERVEZA COORS LIGHT', 'CERVEZA COORS LIGHT', ''),
    ('ART00072', 'CERVEZA COORS ORIGINAL', 'CERVEZA COORS ORIGINAL', ''),
    ('ART00044', 'CERVEZA CORONA', 'CERVEZA CORONA', ''),
    ('ART00074', 'CERVEZA HEINEKEN', 'CERVEZA HEINEKEN', 'HEINEKEN'),
    ('ART00073', 'CERVEZA HEINEKEN 0.0', 'CERVEZA HEINEKEN 0.0', ''),
    ('ART00070', 'CERVEZA MAESTRA', 'CERVEZA MAESTRA', ''),
    ('ART00075', 'CERVEZA MILLER', 'CERVEZA MILLER', ''),
    ('ART00068', 'CERVEZA SOL', 'CERVEZA SOL', ''),
    ('ART00133', 'CERVEZA STELLA', 'CERVEZA STELLA', ''),
    ('ART00282', 'CERVEZA THE ONE', 'CERVEZA THE ONE', ''),
    ('ART00045', 'CERVEZA MICHELOB ULTRA', 'CERVEZA ULTRA MICHELO', ''),
    ('ART00283', 'CORONA CERO', 'CORONA CERO', ''),
    ('ART00227', 'MICHELADA', 'MICHELADA', ''),
    ('ART00337', 'MILLER GRANDE', 'MILLER GRANDE', ''),
    ('ART00061', 'MODELO NEGRA', 'MODELO NEGRA', ''),
    ('ART00060', 'MODELO RUBIA', 'MODELO RUBIA', ''),
    ('ART00064', 'PAULANER NEGRA', 'PAULANER NEGRA', ''),
    ('ART00063', 'PAULANER RUBIA', 'PAULANET RUBIA', ''),
    ('ART00056', 'PRESIDENTE LIGHT', 'PRESIDENTE LIGHT', ''),
    ('ART00059', 'PRESIDENTE NORMAL', 'PRESIDENTE NORMAL', ''),
    ('ART00065', 'SMIRNOFF ICE APPLE', 'SMIRNOFF ICE APPLE', ''),
    ('ART00067', 'SMIRNOFF ORIGINAL', 'SMIRNOFF ORIGINAL', ''),
    ('ART00078', 'BEEFEATER AFRUTADO', 'BEEFEATER AFRUTADO', ''),
    ('ART00079', 'BEEFEATER ESPECIADO', 'BEEFEATER ESPECIADO', ''),
    ('ART00118', 'GIBSONS ORANGE', 'GIBSONS ORANGE', ''),
    ('ART00119', 'GIBSONS PINK', 'GIBSONS PINK', ''),
    ('ART00077', 'GIN TONIC BEEFEATER', 'GIN TONIC BEEFEATER', ''),
    ('ART00124', 'GIN TONIC BOMBAY', 'GIN TONIC BOMBAY', ''),
    ('ART00080', 'GIN TONIC HENDRICKS', 'GIN TONIC HENDRICKS', ''),
    ('ART00125', 'GIN TONIC TANQUERAY', 'GIN TONIC TANQUERAY', ''),
    ('ART00082', 'HENDRICKS AFRUTADO', 'HENDRICKS AFRUTADO', ''),
    ('ART00081', 'HENDRICKS ESPECIADO', 'HENDRICKS ESPECIADO', ''),
    ('ART00112', 'TRAGO BARCELO AÑEJO', 'TRAGO BARCELO ANEJO', ''),
    ('ART00215', 'TRAGO BARCELO IMPERIAL', 'TRAGO BARCELO IMPERIAL', ''),
    ('ART00095', 'TRAGO BRUGAL 1888', 'TRAGO BRUGAL 1888', ''),
    ('ART00098', 'TRAGO BRUGAL TRIPLE RESERVA', 'TRAGO BRUGAL TRIPLE RESERVA', ''),
    ('ART00096', 'TRAGO BRUGAL XV', 'TRAGO BRUGAL XV', ''),
    ('ART00144', 'TRAGO DOBLE RESERVA', 'TRAGO DOBLE RERSERVA', ''),
    ('ART00103', 'TRAGO EXTRA VIEJO', 'TRAGO EXTRAVIEJO', ''),
    ('ART00093', 'TRAGO LEYENDA', 'TRAGO LEYENDA', ''),
    ('ART00094', 'TRAGO SIBONEY 1920', 'TRAGO SIBONEY 1920', ''),
    ('ART00107', 'TRAGO BUCHANAN''S', 'TRAGO BUCHANNAS', ''),
    ('ART00309', 'TRAGO CHIVAS 18 AÑOS', 'TRAGO CHIVA 18', ''),
    ('ART00174', 'TRAGO CHIVAS 12 AÑOS', 'TRAGO CHIVAS 12 ANOS', ''),
    ('ART00111', 'TRAGO JOHNNIE 18 AÑOS', 'TRAGO DE JHONNIE 18 ANOS', ''),
    ('ART00171', 'TRAGO DOUBLE BLACK', 'TRAGO DOUBLE BLACK', ''),
    ('ART00176', 'TRAGO JACK DANIELS', 'TRAGO JACK DANIELS', ''),
    ('ART00151', 'TRAGO JOHNNIE BLACK', 'TRAGO JOHNNIE BLACK', ''),
    ('ART00109', 'TRAGO JOHNNIE GOLD', 'TRAGO JOHNNIE GOLD', ''),
    ('ART00116', 'TRAGO MACALLAN 12 AÑOS', 'TRAGO MACALLAN 12 ANOS', ''),
    ('ART00106', 'TRAGO OLD PAR 12 AÑOS', 'TRAGO OLD PAR 12 ANOS', ''),
    ('ART00287', 'TRAGO GREY GOOSE', 'TRAGO GREY GOOSE', ''),
    ('ART00135', 'TRAGO STOLI', 'TRAGO STOLI', ''),
    ('ART00288', 'TRAGO VODKA ABSOLUT', 'TRAGO VODKA ADSOLUT', ''),
    ('ART00137', 'TRAGO VODKA TITOS', 'TRAGO VODKA TITOS', ''),
    ('ART00296', 'VODKA DE LA CASA', 'VODKA DE LA CASA', ''),
    ('ART00270', 'DIGESTIVO FRANGELICO', 'DIGESTIVO FRANGELICO', ''),
    ('ART00201', 'FERNET BRANCA', 'FERNET BRANCA', ''),
    ('ART00316', 'TRAGO BAILEYS', 'TRAGO BAILEYS', ''),
    ('ART00335', 'TRAGO DE SAMBUCA', 'TRAGO DE SAMBVCA', ''),
    ('ART00277', 'TRAGO HENNESSY VSOP', 'TRAGO HENNESSY VSOP', ''),
    ('ART00092', 'SHOT ALTOS AÑEJO', 'SHOT ALTOS ANEJOS', ''),
    ('ART00090', 'SHOT ALTOS PLATA', 'SHOT ALTOS PLATA', ''),
    ('ART00091', 'SHOT ALTOS REPOSADO', 'SHOT ALTOS REPOSADOS', ''),
    ('ART00088', 'SHOT CASAMIGOS BLANCO', 'SHOT CASA AMIGO BLANCO', ''),
    ('ART00087', 'SHOT CASAMIGOS REPOSADO', 'SHOT DE CASA AMIGO REPOSADO', ''),
    ('ART00086', 'SHOT DON JULIO REPOSADO', 'SHOT DON JULIO REPOSADO', ''),
    ('ART00089', 'SHOT HERRADURA AÑEJO', 'SHOT HERRADURA ANEJO', ''),
    ('ART00085', 'SHOT JOSE CUERVO', 'SHOT JOSE CUERVO', ''),
    ('ART00084', 'SHOT TEQUILA PATRON SILVER', 'SHOT TEQUILA PATRON SILVER', ''),
    ('ART00142', 'SHOT SUMO LIMON', 'SHOT SUMO LIMON', ''),
    ('ART00334', 'SHOT SAMBUCA', 'SHOT SAMBVUCA', ''),
    ('ART00102', 'SHOT DE FIREBALL', 'SHOT DE FIREBALL', ''),
    ('ART00234', 'BOTELLA ALTOS REPOSADO', 'BOTELLA ALTOS REPOSADOS', ''),
    ('ART00246', 'BOTELLA BARCELO GRAN AÑEJO', 'BOTELLA BARCELO GRAN ANEJO', ''),
    ('ART00245', 'BOTELLA BARCELO IMPERIAL', 'BOTELLA BARCELO IMPERIAL', ''),
    ('ART00097', 'BOTELLA BOMBAY', 'BOTELLA BOMBAY', ''),
    ('ART00191', 'BOTELLA BRUGAL 1888', 'BOTELLA BRUGAL 1888', ''),
    ('ART00205', 'BOTELLA BRUGAL EXTRA VIEJO', 'BOTELLA BRUGAL EXTRA VIEJO', ''),
    ('ART00244', 'BOTELLA BRUGAL LEYENDA', 'BOTELLA BRUGAL LEYENDA', ''),
    ('ART00192', 'BOTELLA BRUGAL XV', 'BOTELLA BRUGAL XV', ''),
    ('ART00236', 'BOTELLA CASAMIGOS BLANCO', 'BOTELLA CASA AMIGO BLANCO', ''),
    ('ART00237', 'BOTELLA CASAMIGOS REPOSADO', 'BOTELLA CASA AMIGOREPOSADO', ''),
    ('ART00110', 'BOTELLA CHIVAS 12 AÑOS', 'BOTELLA CHIVAS 12 ANOS', ''),
    ('ART00250', 'BOTELLA BUCHANAN''S', 'BOTELLA DE BUCHANANS', ''),
    ('ART00249', 'BOTELLA DE MACALLAN', 'BOTELLA DE MACALLAN', ''),
    ('ART00139', 'BOTELLA DOBLE RESERVA', 'BOTELLA DOBLE RESERVA', ''),
    ('ART00158', 'BOTELLA DOUBLE BLACK', 'BOTELLA DOUBLE BLACK', ''),
    ('ART00100', 'BOTELLA FIREBALL', 'BOTELLA FIREBALL', ''),
    ('ART00147', 'BOTELLA GOLD LABEL', 'BOTELLA GOLD LABEL', ''),
    ('ART00062', 'BOTELLA HENNESSY VSOP', 'BOTELLA HENNESSY VSOP', ''),
    ('ART00105', 'BOTELLA JACK DANIEL''S', 'BOTELLA JACK DANIEL''S', ''),
    ('ART00108', 'BOTELLA JOHNNIE 18 AÑOS', 'BOTELLA JOHNNIE 18 ANOS', ''),
    ('ART00248', 'BOTELLA JOHNNIE BLACK LABEL', 'BOTELLA JOHNNIE BLACK LABEL', ''),
    ('ART00247', 'BOTELLA JOHNNIE DOUBLE BLACK', 'BOTELLA JOHNNIE DOUBLE BLACK', ''),
    ('ART00204', 'BOTELLA JOSE CUERVO', 'BOTELLA JOSE CUERVO', ''),
    ('ART00117', 'BOTELLA LEYENDA', 'BOTELLA LEYENDA', ''),
    ('ART00189', 'BOTELLA OLD PAR', 'BOTELLA OLD PAR', ''),
    ('ART00122', 'BOTELLA PATRON SILVER', 'BOTELLA PATRON SILVER', ''),
    ('ART00243', 'BOTELLA SIBONEY 1920', 'BOTELLA SIBONEY 1920', ''),
    ('ART00241', 'BOTELLA SIBONEY AÑEJO', 'BOTELLA SIBONEY ANEJO', ''),
    ('ART00240', 'BOTELLA SIBONEY BLANCO', 'BOTELLA SIBONEY BLANCO', ''),
    ('ART00170', 'BOTELLA STOLI', 'BOTELLA STOLI', ''),
    ('ART00123', 'BOTELLA TANQUERAY', 'BOTELLA TANQUERAY', ''),
    ('ART00233', 'BOTELLA TEQUILA ALTOS AÑEJO', 'BOTELLA TEQUILA ALTO ANEJO', ''),
    ('ART00235', 'BOTELLA TEQUILA ALTOS PLATA', 'BOTELLA TEQUILA ALTO PLATA', ''),
    ('ART00238', 'BOTELLA TEQUILA HERRADURA REPOSADO', 'BOTELLA TEQUILA HERRADURA RE', ''),
    ('ART00113', 'BOTELLA TRIPLE RESERVA', 'BOTELLA TRIPLE RESERVA', ''),
    ('ART00289', 'BOTELLA VODKA ABSOLUT', 'BOTELLA VODKA ABSOLUT', ''),
    ('ART00290', 'BOTELLA VODKA GREY GOOSE', 'BOTELLA VODKA GREY GOOSE', ''),
    ('ART00177', 'BOTELLA VODKA TITOS', 'BOTELLA VODKA TITOS', ''),
    ('ART00203', 'TEQUILA DON JULIO REPOSADO', 'TEQUILA DON JULIO REPOSADO', ''),
    ('ART00155', 'BOTELLA VINO 689', 'BOTELLA VINO 689', ''),
    ('ART00179', 'COPA VINO DE LA CASA', 'COPA VINO DE LA CASA', ''),
    ('ART00101', 'SEGURA VIUDA', 'SEGURA VIUDA', ''),
    ('ART00253', 'BOTELLA 19 CRIMES CALI RED', 'BOTELLA 19 CRIMENES CALI RED', ''),
    ('ART00254', 'BOTELLA DE ESPUMANTE PERLINO', 'BOTELLA DE ESPUMANTE PERLINO', ''),
    ('ART00251', 'BOTELLA SCARLET', 'BOTELLA SCARLET', ''),
    ('ART00255', 'BOTELLA SEGURA VIUDA', 'BOTELLA SEGURA VIUDA', ''),
    ('ART00154', 'BOTELLA VINO 19 CRIMES', 'BOTELLA VINO 19 CRIMENES', ''),
    ('ART00178', 'BOTELLA VINO SCARLET', 'BOTELLA VINO SCARLET', ''),
    ('ART00252', 'BOTELLA VINO SIX EIGHT NINE', 'BOTELLA VINO SIX EIGHT NINE', ''),
    ('ART00312', 'DESCORCHE DE VINO', 'DESCORCHE DE VINO', ''),
    ('ART00322', 'DESCORCHE HENNESSY', 'DESCORCHE HENNESSY', ''),
    ('ART00069', 'AGUA DASANI', 'AGUA DASANI', ''),
    ('ART00209', 'AGUA PERRIER GRANDE', 'AGUA PERRIER GRANDE', ''),
    ('ART00047', 'AGUA PERRIER PEQUEÑA', 'AGUA PERRIER PEQUENA', ''),
    ('ART00152', 'CARIBIA GINGER', 'CARIBIA GINGER', ''),
    ('ART00150', 'CLAMATO', 'CLAMATO', ''),
    ('ART00193', 'COCA COLA', 'COCA COLA', ''),
    ('ART00367', 'COCA COLA 20 ONZAS', 'COCA COLA 20 ONZAS', ''),
    ('ART00149', 'GINGER CANADA DRY', 'GINGER CANADA DRY', ''),
    ('ART00172', 'RED BULL', 'RED BULL', ''),
    ('ART00332', 'SAN PELLEGRINO MEDIANA', 'SAN PEDEGRINO MEDIANA', ''),
    ('ART00265', 'SAN PELLEGRINO GRANDE', 'SAN PELLEGRINO GRANDE', ''),
    ('ART00264', 'SAN PELLEGRINO PEQUEÑA', 'SAN PELLEGRINO PEQUENA', ''),
    ('ART00276', 'SAN PELLEGRINO ARANCIATA', 'SANPELLEGRINO ARANCIATA', ''),
    ('ART00138', 'SEVEN UP', 'SEVEN UP', ''),
    ('ART00148', 'SODA AMARGA', 'SODA AMARGA', ''),
    ('ART00256', 'FROZEN FRESA', 'FROZZEN FRESA', ''),
    ('ART00327', 'FROZEN CHINOLA', 'FROZZER CHINOLA', ''),
    ('ART00326', 'FROZEN LIMON', 'FROZZER LIMON', ''),
    ('ART00319', 'JARRA CRANBERRY 32 ONZ', 'JARRA CRAMBERRY 32ONZ', ''),
    ('ART00160', 'JARRA CRANBERRY 12 ONZ', 'JARRA CRAMBERRY 12ONZ', ''),
    ('ART00323', 'JARRA JUGO NARANJA 32 ONZ', 'JARRA DE JUGO NARANJA32ONZ', ''),
    ('ART00128', 'JARRA JUGO NARANJA 12 ONZ', 'JARRA JUGO NARANJA 12ONZ', ''),
    ('ART00153', 'JUGO MOTTS 10 ONZ', 'JUGO MOTTS 10ONZ', ''),
    ('ART00104', 'JUGO NATURAL CHINOLA', 'JUGO NATURAL CHINOLA', ''),
    ('ART00175', 'JUGO NATURAL FRESA', 'JUGO NATURAL FRESA', ''),
    ('ART00130', 'JUGO NATURAL LIMON', 'JUGO NATURAL LIMON', ''),
    ('ART00321', 'MORIR SOÑANDO CHINOLA', 'MORIR SONANDO CHINOLA', ''),
    ('ART00331', 'CAFE AMERICANO', 'CAFE AMERICANO', ''),
    ('ART00163', 'CAFE CAPPUCCINO', 'CAFE CAPPUCCHINO', ''),
    ('ART00199', 'CAFE CON LECHE', 'CAFE CON LECHE', ''),
    ('ART00328', 'CAFE CORTADITO', 'CAFE CORTADITO', ''),
    ('ART00330', 'CAFE DOMINICANO', 'CAFE DOMINICANO', ''),
    ('ART00165', 'CAFE ESPRESSO', 'CAFE ESPRESSO', ''),
    ('ART00329', 'CAFE LATTE', 'CAFE LATTE', ''),
    ('ART00366', 'TAZA LECHE', 'TAZA LECHE', ''),
    ('ART00336', 'CIGARRO REICKY', 'CIGARRO REICKY', '')
),
nk as (
  select code,
         translate(lower(regexp_replace(btrim(name), '\s+', ' ', 'g')),
                   'áéíóúüñÁÉÍÓÚÜÑ', 'aeiouunaeiouun') as k1,
         translate(lower(regexp_replace(btrim(nombre_csv), '\s+', ' ', 'g')),
                   'áéíóúüñÁÉÍÓÚÜÑ', 'aeiouunaeiouun') as k2,
         nullif(translate(lower(regexp_replace(btrim(alias), '\s+', ' ', 'g')),
                          'áéíóúüñÁÉÍÓÚÜÑ', 'aeiouunaeiouun'), '') as k3
  from lista
),
prods as (
  select mi.*,
         translate(lower(regexp_replace(btrim(mi.name), '\s+', ' ', 'g')),
                   'áéíóúüñÁÉÍÓÚÜÑ', 'aeiouunaeiouun') as k,
         exists (select 1 from public.order_items oi
                 where oi.product_id = mi.id) as vendido
  from public.menu_items mi, biz
  where mi.business_id = biz.id
),
choca as (
  select p.id
  from prods p
  where p.k in (select k1 from nk) or p.k in (select k2 from nk)
     or p.k in (select k3 from nk where k3 is not null)
     or btrim(coalesce(p.sku, '')) in (select code from nk)
     or btrim(coalesce(p.barcode, '')) in (select code from nk)
),
tx as (
  select t.*, to_jsonb(t) as j
  from public.taxes t, biz
  where t.business_id = biz.id
),
r(orden, sub, seccion, detalle) as (
  select 1, 0, '1 Negocio',
         format('%s · tipo=%s',
                coalesce(b.j->>'business_name', b.j->>'name', '—'),
                coalesce(b.j->>'business_type', '—'))
  from (select to_jsonb(x) as j from public.businesses x, biz where x.id = biz.id) b
  union all
  select 1, 0, '1 Negocio', 'NO EXISTE'
  where not exists (select 1 from public.businesses x, biz where x.id = biz.id)

  union all
  select 1, 1, '1 Ajustes',
         format('service_fee_enabled=%s · kitchen_enabled=%s · printerless_kitchen=%s · '
                'auto_print_order=%s · inventory_mode=%s · moneda=%s · bodegas=%s',
                coalesce(s.j->>'service_fee_enabled', '—'),
                coalesce(s.j->>'kitchen_enabled', '—'),
                coalesce(s.j->>'printerless_kitchen', '—'),
                coalesce(s.j->>'auto_print_order', '—'),
                coalesce(s.j->>'inventory_mode', '—'),
                coalesce(s.j->>'currency_code', '—'),
                (select count(*) from public.warehouses w, biz where w.business_id = biz.id))
  from (select to_jsonb(bs) as j
        from public.business_settings bs, biz
        where bs.business_id = biz.id) s
  union all
  select 1, 1, '1 Ajustes', 'sin fila en business_settings'
  where not exists (select 1 from public.business_settings bs, biz where bs.business_id = biz.id)

  union all
  select 2, 0, '2 Impuesto',
         format('%s %s%% · activo=%s · is_service_fee=%s · '
                'zona=%s rápida=%s llevar=%s delivery=%s · productos vinculados=%s',
                t.name, t.rate,
                coalesce(t.j->>'is_active', '—'), coalesce(t.j->>'is_service_fee', '—'),
                coalesce(t.j->>'apply_on_zone', '—'), coalesce(t.j->>'apply_on_quick', '—'),
                coalesce(t.j->>'apply_on_takeout', '—'),
                coalesce(t.j->>'apply_on_delivery', '—'),
                (select count(*) from public.menu_item_taxes x where x.tax_id = t.id))
  from tx t
  union all
  select 2, 0, '2 Impuesto', 'ninguno'
  where not exists (select 1 from tx)

  union all
  select 3, 0, '3 Área de comanda',
         format('%s (code %s) · activa=%s · impresoras=%s · productos=%s',
                a.name, a.code, a.is_active,
                (select count(*) from public.print_area_printers p where p.area_id = a.id),
                (select count(*) from public.menu_item_print_areas x
                 where x.print_area_id = a.id))
  from public.print_areas a, biz
  where a.business_id = biz.id
  union all
  select 3, 0, '3 Área de comanda', 'ninguna'
  where not exists (select 1 from public.print_areas a, biz where a.business_id = biz.id)

  union all
  select 4, 0, '4 Menú',
         format('%s · activo=%s · productos enlazados=%s',
                m.name, m.is_active,
                (select count(*) from public.menu_item_links l where l.menu_id = m.id))
  from public.menus m, biz
  where m.business_id = biz.id
  union all
  select 4, 0, '4 Menú', 'ninguno'
  where not exists (select 1 from public.menus m, biz where m.business_id = biz.id)

  union all
  select 5, 0, '5 Catálogo',
         format('categorías=%s · productos=%s (activos %s) · con ventas=%s · '
                'modificadores=%s · tax_mode: inclusive %s / exclusive %s',
                (select count(*) from public.categories c, biz where c.business_id = biz.id),
                (select count(*) from prods),
                (select count(*) from prods where is_active),
                (select count(*) from prods where vendido),
                (select count(*) from public.modifier_groups g, biz where g.business_id = biz.id),
                (select count(*) from prods where tax_mode = 'inclusive'),
                (select count(*) from prods where tax_mode = 'exclusive'))
  union all
  select 5, 1, '5 Categoría',
         format('%s · posición %s · activa=%s · productos activos=%s',
                c.name, c.position, c.is_active,
                (select count(*) from prods p where p.category_id = c.id and p.is_active))
  from public.categories c, biz
  where c.business_id = biz.id

  union all
  select 6, 0, '6 Ya existe (nombre o código)',
         format('%s · sku %s · $%s %s · activo=%s · categoría %s · área %s · ventas=%s',
                p.name, coalesce(p.sku, '—'), p.price, p.tax_mode, p.is_active,
                coalesce((select c.name from public.categories c
                          where c.id = p.category_id), '—'),
                coalesce(p.print_area_code, '—'),
                case when p.vendido then 'sí' else 'no' end)
  from prods p
  where p.id in (select id from choca)
  union all
  select 6, 0, '6 Ya existe (nombre o código)', 'ninguno'
  where not exists (select 1 from choca)

  union all
  select 7, 0, '7 Otro producto del catálogo',
         format('%s · sku %s · $%s %s · activo=%s · categoría %s · área %s · ventas=%s',
                p.name, coalesce(p.sku, '—'), p.price, p.tax_mode, p.is_active,
                coalesce((select c.name from public.categories c
                          where c.id = p.category_id), '—'),
                coalesce(p.print_area_code, '—'),
                case when p.vendido then 'sí' else 'no' end)
  from (select * from prods
        where id not in (select id from choca)
        order by name
        limit 150) p
)
select seccion, detalle
from r
order by orden, sub, detalle;
