-- ============================================================================
-- Sophisticated Management — IGUALAR PRODUCTOS ENTRE NEGOCIOS (CAMBIA DATOS)
--   FOOD SHOP  f054fbc2-3fb7-4e34-a020-11341ff11d84
--   GASTROBAR  af2ec2e7-2cdd-4583-bf5a-7e7476173b72
--
-- GENERADO por build_12_igualar.py desde revision_pares.csv (decisiones del
-- 08-nov-2026). No editar a mano: cambiar el CSV y volver a generar.
--
-- Qué hace, por id de producto:
--   - 226 productos toman el nombre acordado (el mismo producto se llama
--     igual en los dos negocios);
--   - 38 productos pasan a la categoría acordada.
-- NO toca precios, impuestos, áreas, inventario ni el nombre de los insumos.
--
-- Mejor correrlo DESPUÉS de 10_aplicar_limpieza.sql (sirve también antes:
-- reconoce las categorías por su nombre viejo o nuevo).
-- Se detiene sin cambiar nada si: falta un producto o ya no es de su negocio;
-- alguien le cambió el nombre desde el comparador; el nombre nuevo ya lo usa
-- OTRO producto activo del mismo negocio; o la categoría destino no existe o
-- está repetida.
-- Respaldo: public.zz_backup_igualar_sophisticated_20261108 (RLS encendido,
-- sin políticas). Deshacer: 13_deshacer_igualar.sql. Re-ejecutarlo no hace daño.
-- Pegar TODO el archivo en el SQL Editor y ejecutar. Sale UNA tabla.
-- ============================================================================

create table if not exists public.zz_backup_igualar_sophisticated_20261108 (
  id       bigserial primary key,
  corrida  timestamptz not null,
  tipo     text not null,   -- corrida | menu_item (+ _deshecho)
  negocio  text not null,
  ref_id   uuid not null,
  datos    jsonb not null   -- la fila ANTES del cambio
);
alter table public.zz_backup_igualar_sophisticated_20261108 enable row level security;

do $igualar$
declare
  v_corrida constant timestamptz := clock_timestamp();
  v_txt text;
begin
  create or replace function pg_temp.clave(t text) returns text
  language sql immutable as $f$
    select regexp_replace(
             translate(lower(coalesce(t, '')), 'áéíóúüñàèìòùÁÉÍÓÚÜÑÀÈÌÒÙ',
                                               'aeiouunaeiouaeiouunaeiou'),
             '[^a-z0-9]+', '', 'g')
  $f$;
  -- Categoría: nombre viejo y nombre corregido por 10 cuentan como la misma.
  create or replace function pg_temp.cat_k(t text) returns text
  language sql immutable as $f$
    select case pg_temp.clave(t)
             when 'bebidasalcoholica'    then 'bebidasalcoholicas'
             when 'bebidashidratanteses' then 'bebidashidratantes'
             when 'cigarilloselectr'     then 'cigarrilloselectronicos'
             when 'cervezasartesan'      then 'cervezasartesanales'
             when 'cervezasnacional'     then 'cervezasnacionales'
             when 'cockteles'            then 'cocteles'
             when 'productoslacte'       then 'productoslacteos'
             when 'aguas'                then 'aguasyhielo'
             else pg_temp.clave(t) end
  $f$;

  create temp table t_biz on commit drop as
  select * from (values
    ('FOOD SHOP', 'f054fbc2-3fb7-4e34-a020-11341ff11d84'::uuid),
    ('GASTROBAR', 'af2ec2e7-2cdd-4583-bf5a-7e7476173b72'::uuid)
  ) v(negocio, id);

  create temp table t_dec on commit drop as
  select v.*, b.id as business_id
  from (values
    (1, 'FOOD SHOP', 'cd07ce07-4f3c-550d-a21a-dabe03bda417'::uuid, 'BRUGAL XV 700ML', 'BRUGAL XV 700ML', null),
    (1, 'GASTROBAR', 'c1c4f0d9-061d-56e6-a6e5-26b854868c50'::uuid, 'BRUGAL XV 700', 'BRUGAL XV 700ML', null),
    (2, 'FOOD SHOP', '50b50679-bce1-524f-9be9-fb8be11063fc'::uuid, 'FOUR LOKO PONCHE DE FRUTAS 473 ML', 'FOUR LOKO PONCHE DE FRUTAS 473 ML', null),
    (2, 'GASTROBAR', '277ac003-8304-5e9c-9ab1-00a3244e6cd3'::uuid, 'FOUR LOKO PONCHE DE FRUTAS ML473', 'FOUR LOKO PONCHE DE FRUTAS 473 ML', null),
    (3, 'FOOD SHOP', 'bd2decf4-fb9a-5131-b7b6-57d21089c87a'::uuid, 'MARGARITA SPICY', 'SPICY MARGARITA', null),
    (3, 'GASTROBAR', 'c5af53ef-e48a-505b-8dfb-7680ffa80c9b'::uuid, 'SPICY MARGARITA', 'SPICY MARGARITA', null),
    (4, 'FOOD SHOP', 'db74d3c7-e8be-58ce-b329-6fa7775f4f30'::uuid, 'PAULANER SALVATOR PEQUEÑO', 'PAULANER SALVATOR PEQUEÑO', null),
    (4, 'GASTROBAR', '9a767291-32e8-5847-91f4-baa9ee417e89'::uuid, 'PAULANER SALVATOR PQ', 'PAULANER SALVATOR PEQUEÑO', null),
    (5, 'FOOD SHOP', 'dff0c0f6-5427-583f-b4a0-8907ee6f86af'::uuid, 'PRESIDENTE LIGHT PEQUEÑA', 'PRESIDENTE LIGHT PEQUEÑA', null),
    (5, 'GASTROBAR', 'b518a25c-668c-578d-946e-4a77e029e7d1'::uuid, 'PRESIDENTE LIGHT PQ', 'PRESIDENTE LIGHT PEQUEÑA', null),
    (6, 'FOOD SHOP', 'd7bead7f-bed6-5202-b4a1-3f6ea7dbcd27'::uuid, 'PRESIDENTE REGULAR PEQUEÑA', 'PRESIDENTE REGULAR PEQUEÑA', null),
    (6, 'GASTROBAR', 'd7d1e63a-95bc-53e9-8e03-b51a40d1f446'::uuid, 'PRESIDENTE REGULAR PQ', 'PRESIDENTE REGULAR PEQUEÑA', null),
    (7, 'FOOD SHOP', '895fe9e4-608b-51a4-9a00-9ff9b3c0cb0f'::uuid, 'RED BULL TROPICAL EDITION 250ML', 'RED BULL TROPICAL EDITION 250ML', null),
    (7, 'GASTROBAR', 'f53899a1-68c5-579d-b6e6-6b093220a654'::uuid, 'RED BULL TROPICAL EDITION  RED 250ML', 'RED BULL TROPICAL EDITION 250ML', null),
    (8, 'FOOD SHOP', '9b064885-3bc4-564b-a94a-190f0be91ea0'::uuid, 'BRUGAL LEYENDA EDICIÓN 5 ANIVERSARIO 700M', 'BRUGAL LEYENDA EDICIÓN 5 ANIVERSARIO 700ML', null),
    (8, 'GASTROBAR', '174456af-78fa-5d1c-aaea-dc019e5fe221'::uuid, 'LEYENDA EDICIÓN 5 ANIVERSARIO 700M', 'BRUGAL LEYENDA EDICIÓN 5 ANIVERSARIO 700ML', null),
    (9, 'FOOD SHOP', 'dc087a11-3ea5-5564-b951-f6a211f7dc1a'::uuid, 'BLACK TEARS BY TAPIZ MALBEC 2021', 'BLACK TEARS BY TAPIZ MALBEC', null),
    (9, 'GASTROBAR', '75167d8a-a632-57e8-81f4-e322b99e7767'::uuid, 'BLACK TEARS BY TAPIZ MALBEC', 'BLACK TEARS BY TAPIZ MALBEC', null),
    (10, 'FOOD SHOP', 'c8079e77-79fe-50b4-8aae-2e10ba3b5a5a'::uuid, 'BUZZ BALLZ CHOC TEASE 200ML', 'BUZZ BALLZ CHOC TEASE 200ML', null),
    (10, 'GASTROBAR', 'faa03759-790d-583d-a9d1-5d66d8dc388b'::uuid, 'BUZZ BALLZ CHOC TEASE', 'BUZZ BALLZ CHOC TEASE 200ML', null),
    (11, 'FOOD SHOP', '40570887-0f22-56d9-999c-eaf99c22479c'::uuid, 'E. LEON JIMENES 1903 70CL', 'E. LEON JIMENES 1903 70CL', null),
    (11, 'GASTROBAR', 'f4a65404-136a-57db-afe4-b40a90cc3e41'::uuid, 'E. LEON JIMENES 1903', 'E. LEON JIMENES 1903 70CL', null),
    (12, 'FOOD SHOP', '7b37c4e4-0a3b-550e-8678-4c29165f20c3'::uuid, 'JACK DANIELS TENNESSEE WHISKEY 75CL', 'JACK DANIELS TENNESSEE WHISKEY 75CL', null),
    (12, 'GASTROBAR', '3ec0bdf1-ad7e-56d6-a10b-3164da27a6fc'::uuid, 'JACK DANIELS WHISKEY 75CL', 'JACK DANIELS TENNESSEE WHISKEY 75CL', null),
    (13, 'FOOD SHOP', '4a9cdb76-1920-52a7-a180-a24dbcb449ed'::uuid, 'LA FIOLE CHATEAUNEUF DU PAPE', 'LA FIOLE CHATEAUNEUF DU PAPE 750ML', null),
    (13, 'GASTROBAR', '48358f32-4d83-5b71-8772-1d470dd1e459'::uuid, 'LA FIOLE CHATEAUNEUF DU PAPE 750ML', 'LA FIOLE CHATEAUNEUF DU PAPE 750ML', null),
    (14, 'FOOD SHOP', '55f4a3d6-6162-5023-9b9e-3181f52b943e'::uuid, 'MARQUES DE RISCAL BLANCO VERDEJO 750 ML', 'MARQUES DE RISCAL BLANCO VERDEJO 750 ML', null),
    (14, 'GASTROBAR', '6d5f9362-6324-5325-8439-8a17fbc214ec'::uuid, 'MARQUES DE RISCAL BLANCO VERDEJO', 'MARQUES DE RISCAL BLANCO VERDEJO 750 ML', null),
    (15, 'FOOD SHOP', '66566cc5-7e83-5327-b730-6f1977d54da2'::uuid, 'OLD PARR 12 YEARS 1L', 'OLD PARR 12 YEARS 1L', null),
    (15, 'GASTROBAR', 'd0fc2562-384a-51a5-b11d-8ae4cf2dd690'::uuid, 'OLD PARR 12 1L', 'OLD PARR 12 YEARS 1L', null),
    (16, 'FOOD SHOP', '355cfc13-ead0-5a80-ba2c-7611fe9e7e8e'::uuid, 'RON BRUGAL DOBLE RESERVA 700ML', 'BRUGAL DOBLE RESERVA 700ML', null),
    (16, 'GASTROBAR', '207bdc04-f9d4-5458-aa44-7809b28c2258'::uuid, 'BRUGAL DOBLE RESERVA 700ML', 'BRUGAL DOBLE RESERVA 700ML', null),
    (17, 'FOOD SHOP', 'd51df7b1-f4cc-55e7-94cb-19a326384201'::uuid, 'RON BRUGAL EXTRA VIEJO 700 ML', 'BRUGAL EXTRA VIEJO 700 ML', null),
    (17, 'GASTROBAR', '490f038d-9f86-52f8-806e-cd4131d3582e'::uuid, 'BRUGAL EXTRA VIEJO 700 ML', 'BRUGAL EXTRA VIEJO 700 ML', null),
    (18, 'FOOD SHOP', 'b600b5e3-d804-59d5-985d-9d8204b40ac7'::uuid, 'RON SANTA TERESA 1796 750ML', 'RON SANTA TERESA 1796 750ML', null),
    (18, 'GASTROBAR', 'cbacf132-ed8a-52ea-9e94-785cb4144e44'::uuid, 'RON SANTA TERESA 1796', 'RON SANTA TERESA 1796 750ML', null),
    (19, 'FOOD SHOP', '04fbd96d-e782-509b-a847-bef76a9eb969'::uuid, 'TAPIZ CAFE ESTATE BLEND', 'TAPIZ CAFE ESTATE BLEND', null),
    (19, 'GASTROBAR', '2428fa42-c06a-57ae-a0c0-11c1d95500c3'::uuid, 'TAPIZ CAFÉ ESTATE BLEND 2020', 'TAPIZ CAFE ESTATE BLEND', null),
    (20, 'FOOD SHOP', '9df58d5c-bd66-573a-85d9-b11091af6353'::uuid, 'Whisky Black & White Scotch 750ml', 'WHISKY BLACK & WHITE SCOTCH 750ML', null),
    (20, 'GASTROBAR', '2513643d-dd30-5c88-8ccf-535d4b9e7ad7'::uuid, 'Whisky Black & White Scotch', 'WHISKY BLACK & WHITE SCOTCH 750ML', null),
    (21, 'FOOD SHOP', 'e974a6fe-ed4a-59b7-bd2e-d95496a646e8'::uuid, '689 RED WINE 750ML', '689 RED WINE 750ML', null),
    (21, 'GASTROBAR', '8029004e-6414-5e2b-b305-8c8d5080d60a'::uuid, '689 RED WINE', '689 RED WINE 750ML', null),
    (22, 'FOOD SHOP', 'fd6dd84c-af79-5003-9025-6c0cd6935c20'::uuid, 'ABUELO 7 AÑOS 750ML', 'ABUELO 7 AÑOS 750ML', null),
    (22, 'GASTROBAR', '0a97842a-6f45-57b1-9bbb-f01d4789b235'::uuid, 'ABUELO 7 AÑOS', 'ABUELO 7 AÑOS 750ML', null),
    (23, 'FOOD SHOP', 'b20b7f65-7272-51a8-8c0f-7fffaa422311'::uuid, 'BACARDI GOLD 1862 750 ML', 'BACARDI GOLD 1862 750 ML', null),
    (23, 'GASTROBAR', 'afba0ef2-dd7a-5948-9b13-129f9511c0d6'::uuid, 'BACARDI GOLD 1862', 'BACARDI GOLD 1862 750 ML', null),
    (24, 'FOOD SHOP', '3e532b81-f700-5c58-a1f4-83c5cd5f8c98'::uuid, 'BACARDI SUPERIOR 1862 750 ML', 'BACARDI SUPERIOR 1862 750 ML', null),
    (24, 'GASTROBAR', 'b76966d2-a8da-54b4-9822-06fb46968730'::uuid, 'BACARDI SUPERIOR 1862', 'BACARDI SUPERIOR 1862 750 ML', null),
    (25, 'FOOD SHOP', '0f67afd7-57c7-5519-829c-89294f1c8067'::uuid, 'BOGLE ESSENTIAL RED 750 ML', 'BOGLE ESSENTIAL RED 750 ML', null),
    (25, 'GASTROBAR', 'ecc04907-e38f-522d-9dc2-9e48ec12bfa7'::uuid, 'BOGLE ESSENTIAL RED', 'BOGLE ESSENTIAL RED 750 ML', null),
    (26, 'FOOD SHOP', '2bc4df23-1b6f-5c79-9cf9-bde833dca97c'::uuid, 'CEMI RESERVA ESPECIAL', 'RON CEMI RESERVA ESPECIAL', null),
    (26, 'GASTROBAR', '2c6cbe16-b6eb-522a-83ca-e21930eb5f41'::uuid, 'RON CEMI RESERVA ESPECIAL', 'RON CEMI RESERVA ESPECIAL', null),
    (27, 'FOOD SHOP', '76b23f55-6c22-50f9-a38b-93a28ac70dd2'::uuid, 'COURVOISIER V.S 700ML', 'COURVOISIER V.S 700ML', null),
    (27, 'GASTROBAR', 'a3945427-32c2-52f1-afb1-aa137465a340'::uuid, 'COURVOISIER V.S', 'COURVOISIER V.S 700ML', null),
    (28, 'FOOD SHOP', '9744d1c1-f5d6-40da-957a-3a4021ab81c6'::uuid, 'DEAD GUY ALE', 'DEAD GUY ALE 12 OZ', null),
    (28, 'GASTROBAR', 'e6905020-b843-59bb-ba1b-e139a484b72a'::uuid, 'DEAD GUY ALE 12 OZ', 'DEAD GUY ALE 12 OZ', null),
    (29, 'FOOD SHOP', '41035352-9a00-5f84-a110-04403033cea0'::uuid, 'DEWARS 12 AÑOS 750 ML', 'DEWARS 12 AÑOS 750 ML', null),
    (29, 'GASTROBAR', '734c36ee-2b86-59a0-805f-e0c4f626af21'::uuid, 'DEWARS 12 AÑOS', 'DEWARS 12 AÑOS 750 ML', null),
    (30, 'FOOD SHOP', 'ee5c297a-725b-5fa6-8303-7e3646c3da0b'::uuid, 'DEWARS 18 AÑOS 75CL', 'DEWARS 18 AÑOS 75CL', null),
    (30, 'GASTROBAR', 'b1c1b62f-5d1b-56ff-930b-bfd1cd1616ba'::uuid, 'DEWARS 18 AÑOS', 'DEWARS 18 AÑOS 75CL', null),
    (31, 'FOOD SHOP', '086065ae-42d0-546d-85bd-cb5e5ba11448'::uuid, 'DON JULIO 70 750ML', 'DON JULIO 70 750ML', null),
    (31, 'GASTROBAR', 'cce79ea9-3b3b-5224-adea-955f8224c0ce'::uuid, 'DON JULIO 70', 'DON JULIO 70 750ML', null),
    (32, 'FOOD SHOP', 'a97bdbc7-4c92-58dc-8c32-cea351f33321'::uuid, 'DON JULIO REPOSADO 750ML', 'DON JULIO REPOSADO 750ML', null),
    (32, 'GASTROBAR', '35898941-0ad1-5e08-8363-db0c49bfa73d'::uuid, 'DON JULIO REPOSADO', 'DON JULIO REPOSADO 750ML', null),
    (33, 'FOOD SHOP', '578fb8cc-002b-5634-b1a2-b34c49e797e1'::uuid, 'ELOYS CAJUIL CON PASAS 5 OZ', 'ELOYS CAJUIL CON PASAS 5 OZ', null),
    (33, 'GASTROBAR', '0453a739-2f33-4010-90e6-d28e5889d6f8'::uuid, 'ELOYS CAJUIL Y PASAS', 'ELOYS CAJUIL CON PASAS 5 OZ', null),
    (34, 'FOOD SHOP', '5aba1a62-1683-5ead-b886-eb84df89119c'::uuid, 'EVAN WILLIAMS FIRE 750ML', 'EVAN WILLIAMS FIRE 750ML', null),
    (34, 'GASTROBAR', '75b03c83-9331-5b98-9868-2ea10df20331'::uuid, 'EVAN WILLIAMS FIRE', 'EVAN WILLIAMS FIRE 750ML', null),
    (36, 'FOOD SHOP', '828ffca9-5457-5f1a-a274-c1abcb3f233d'::uuid, 'JABALI CHICHARRON PICANTE 40G', 'JABALI CHICHARRON PICANTE 40G', null),
    (36, 'GASTROBAR', 'fa8130fb-4b97-4764-8909-ba1d4ddfb677'::uuid, 'JABALI DE CHICHARRON PICANTE', 'JABALI CHICHARRON PICANTE 40G', null),
    (37, 'FOOD SHOP', 'd720dec9-ccb4-54ab-bbd4-68fe5d6b7d3e'::uuid, 'JW DOUBLE BLACK 1L', 'JW DOUBLE BLACK 1L', null),
    (37, 'GASTROBAR', 'ed4940c4-016b-50d0-8c36-da2eab326ba1'::uuid, 'DOUBLE BLACK 1L', 'JW DOUBLE BLACK 1L', null),
    (38, 'FOOD SHOP', '5dd371d1-b98a-5392-bef1-93b8652c997e'::uuid, 'RON BRUGAL LEYENDA 700ML', 'BRUGAL LEYENDA 700ML', null),
    (38, 'GASTROBAR', '04ac315b-3d07-557a-a032-4ff499f65d98'::uuid, 'BRUGAL LEYENDA 700ML', 'BRUGAL LEYENDA 700ML', null),
    (39, 'FOOD SHOP', '3d62984d-1eee-5997-8be5-3a28bdc66234'::uuid, 'RON OZAMA ANEJO 700ML', 'RON OZAMA AÑEJO 700ML', null),
    (39, 'GASTROBAR', '661731ee-0b9e-5f40-b387-c573101136d4'::uuid, 'RON OZAMA AÑEJO', 'RON OZAMA AÑEJO 700ML', null),
    (40, 'FOOD SHOP', '79186f63-da2c-5253-a569-da97e442f8ae'::uuid, 'RON OZAMA BLANCO 700ML', 'RON OZAMA BLANCO 700ML', null),
    (40, 'GASTROBAR', 'ae702806-a36d-567e-876b-a0347d81162b'::uuid, 'RON OZAMA BLANCO', 'RON OZAMA BLANCO 700ML', null),
    (41, 'FOOD SHOP', 'c7c8d501-be9c-5e20-9011-3ae4d0249014'::uuid, 'SANPELLEGRINO ARANCIATA ROSSA 330ML', 'SANPELLEGRINO ARANCIATA ROSSA 330ML', null),
    (41, 'GASTROBAR', 'c4b550e4-0ee9-59d0-9498-bc3f6425fce2'::uuid, 'SANPELLEGRINO ARANCIATA ROSSA', 'SANPELLEGRINO ARANCIATA ROSSA 330ML', null),
    (42, 'FOOD SHOP', '0ac80933-6d2a-5a36-9a64-7460d1b82b78'::uuid, 'SEGURA VIUDA ROSE', 'SEGURA VIUDAS BRUT ROSE', null),
    (42, 'GASTROBAR', 'e0b9b3cc-4f6b-5240-8680-012c807e6c87'::uuid, 'SEGURA VIUDA BRUT ROSE', 'SEGURA VIUDAS BRUT ROSE', null),
    (43, 'FOOD SHOP', '9ad2a34e-932b-5095-a626-52b2874e64e4'::uuid, 'SEGURA VIUDAS BRUT', 'SEGURA VIUDAS BRUT RESERVA', null),
    (43, 'GASTROBAR', 'a2944f85-2ca1-5f5b-a7e7-110c6c4425a7'::uuid, 'SEGURA VIUDAS BRUT RESERVA', 'SEGURA VIUDAS BRUT RESERVA', null),
    (44, 'FOOD SHOP', '11d18eaf-9278-5e34-a010-15a30e4df188'::uuid, 'SMIRNOFF ICE ORIGINAL', 'SMIRNOFF ICE ORIGINAL 330ML', null),
    (44, 'GASTROBAR', '48cb2c3b-c963-5a89-b6c8-6f71ce7d75c9'::uuid, 'SMIRNOFF ICE ORIGINAL 330ML', 'SMIRNOFF ICE ORIGINAL 330ML', null),
    (45, 'FOOD SHOP', 'e31093d8-7ebd-52ed-bd28-e4f9feb185d4'::uuid, 'TEQUILA ALTOS REPOSADO 750ML', 'TEQUILA ALTOS REPOSADO 750ML', null),
    (45, 'GASTROBAR', 'b61e1ddf-76c3-5303-a2a2-c23af6a2a810'::uuid, 'TEQUILA ALTOS REPOSADO', 'TEQUILA ALTOS REPOSADO 750ML', null),
    (46, 'FOOD SHOP', '32b9555b-ad18-5ac5-8604-eeef1ce4784c'::uuid, 'TEQUILA HERRADURA SILVER 750ML', 'TEQUILA HERRADURA SILVER 750ML', null),
    (46, 'GASTROBAR', 'ce73f119-221e-5bcb-ba6e-0ff89840d907'::uuid, 'TEQUILA HERRADURA SILVER', 'TEQUILA HERRADURA SILVER 750ML', null),
    (48, 'FOOD SHOP', 'f7017462-05e1-573e-84fa-5f4f7303426c'::uuid, '19 CRIMES RED BLEND 750 ML', '19 CRIMES RED WINE 750 ML', null),
    (48, 'GASTROBAR', '4949d5a4-43bb-5e81-abfe-a9df43e12d11'::uuid, '19 CRIMES RED WINE 750 ML', '19 CRIMES RED WINE 750 ML', null),
    (49, 'FOOD SHOP', '1ff24452-1985-58a7-9411-a5206543f5f8'::uuid, 'BERINGER BROS RED WINE BLEND 750 ML', 'BERINGER BROS RED WINE BLEND 750 ML', null),
    (49, 'GASTROBAR', 'f930fc26-09f5-5ebd-aaf3-8289aff2be76'::uuid, 'BERINGER BROS RED BLEND', 'BERINGER BROS RED WINE BLEND 750 ML', null),
    (50, 'FOOD SHOP', 'fd52f425-1bc2-40e6-a5ba-2783c47fc2c1'::uuid, 'BLUE LABEL 750ML', 'BLUE LABEL 750ML', null),
    (50, 'GASTROBAR', 'd4bfd4bd-c1be-4640-8add-cc4cf79f969a'::uuid, 'BLUE LABEL', 'BLUE LABEL 750ML', null),
    (51, 'FOOD SHOP', '326b0745-61bf-4e97-82ad-e8b8cee38527'::uuid, 'CHIVAS 21 AÑOS', 'CHIVAS 21 AÑOS', null),
    (51, 'GASTROBAR', '23282b43-fdb9-4395-b2a0-8af7cbc3aa14'::uuid, 'CHIVAS 21', 'CHIVAS 21 AÑOS', null),
    (52, 'FOOD SHOP', '5d4a0c33-f92e-46a0-8977-31ee93be5077'::uuid, 'DON REY CIGAR', 'DON REY CIGAR', 'CIGARROS'),
    (52, 'GASTROBAR', 'dd658e9a-f097-484a-8789-65e61382815a'::uuid, 'DON REY', 'DON REY CIGAR', 'CIGARROS'),
    (53, 'FOOD SHOP', '839e6834-321d-5f04-adfe-6b9d68f9ac20'::uuid, 'ERDINGER ALKOHOLFREI', 'ERDINGER ALKOHOLFREI 500ML', null),
    (53, 'GASTROBAR', '18ca7dc2-fc54-5d6b-93e3-ca53def896d2'::uuid, 'ERDINGER ALKOHOLFREI 500ML', 'ERDINGER ALKOHOLFREI 500ML', null),
    (54, 'FOOD SHOP', 'a182d72c-c459-571b-bef9-1df8e4a02463'::uuid, 'ERDINGER PIKANTUS', 'ERDINGER PIKANTUS 500ML', null),
    (54, 'GASTROBAR', '343b19f1-5817-5a39-aab1-6214a85dfe4f'::uuid, 'ERDINGER PIKANTUS 500ML', 'ERDINGER PIKANTUS 500ML', null),
    (56, 'FOOD SHOP', 'a39aa56c-0ac4-57c8-81a5-5501b80f1273'::uuid, 'HEINEKEN 00 BOTELLA', 'HEINEKEN 00 BOTELLA', null),
    (56, 'GASTROBAR', 'f550a7d4-e15b-56a5-942f-5d068688b997'::uuid, 'HEINEKEN 00', 'HEINEKEN 00 BOTELLA', null),
    (57, 'FOOD SHOP', '1df0495e-039c-4977-889d-a4875e4054d4'::uuid, 'LAMBERTI ROSE 750ML', 'LAMBERTI ROSE 750ML', null),
    (57, 'GASTROBAR', '8e4f797b-0c2d-4cb0-8cb1-9721c2828ea5'::uuid, 'LAMBERTI ROSE', 'LAMBERTI ROSE 750ML', null),
    (58, 'FOOD SHOP', '2eb0d524-5166-55a6-9430-15f237aab063'::uuid, 'MICHELOB ULTRA', 'MICHELOB ULTRA PEQUEÑA', null),
    (58, 'GASTROBAR', '71a37a7c-526b-54e0-94fd-eaa514c77be7'::uuid, 'MICHELOB ULTRA PQ', 'MICHELOB ULTRA PEQUEÑA', null),
    (61, 'FOOD SHOP', 'd0815830-6534-526c-8b7a-118ec7c60d4d'::uuid, 'MODELO NEGRA 355ML', 'MODELO NEGRA 355ML', null),
    (61, 'GASTROBAR', 'b922db0d-a92b-5dcf-b42f-03c4337c7899'::uuid, 'MODELO NEGRA', 'MODELO NEGRA 355ML', null),
    (62, 'FOOD SHOP', 'db2829d6-67d5-5219-ab18-5a94d320de29'::uuid, 'PAULANER DUNKEL GRANDE', 'PAULANER DUNKEL GRANDE', null),
    (62, 'GASTROBAR', 'dff986d5-b0f8-4a0b-bc19-1a7c94454876'::uuid, 'PAULANER DUNKEL', 'PAULANER DUNKEL GRANDE', null),
    (63, 'FOOD SHOP', '3217b0e6-ba59-5035-9b7b-6972af8e5e84'::uuid, 'PRESIDENTE REGULAR GRANDE', 'PRESIDENTE REGULAR GRANDE', null),
    (63, 'GASTROBAR', '4d009b5b-80d8-4da5-9125-52e81c275581'::uuid, 'PRESIDENTE GDE', 'PRESIDENTE REGULAR GRANDE', null),
    (64, 'FOOD SHOP', '57ac1636-2b0f-53ec-a190-46b81def8bb5'::uuid, 'PRINGLES PIZZA 71G', 'PRINGLES PIZZA 71G', null),
    (64, 'GASTROBAR', '94a8549e-fc95-4d74-8743-bd4db288e051'::uuid, 'PRINGLES PIZZA', 'PRINGLES PIZZA 71G', null),
    (66, 'FOOD SHOP', '21e9fa08-4045-5bec-92d2-3dcc9e93cdaa'::uuid, 'PROTOS CRIANZA 750ML', 'PROTOS CRIANZA 750ML', null),
    (66, 'GASTROBAR', 'dec5f587-bcf4-5399-b922-d1339a1ee0e7'::uuid, 'PROTOS CRIANZA', 'PROTOS CRIANZA 750ML', null),
    (67, 'FOOD SHOP', '554727e2-ba3c-5d62-ad3f-c64e480e3b05'::uuid, 'SANTAL UVA 330ML', 'SANTAL UVA 330ML', null),
    (67, 'GASTROBAR', '60e82c19-1768-4ba4-973e-3d211d81328b'::uuid, 'santal uva', 'SANTAL UVA 330ML', null),
    (68, 'FOOD SHOP', '1cdbdf8b-c559-4b8e-bac6-2d328e41a31a'::uuid, 'SHOT RON BLANCO', 'SHOT RON BLANCO', null),
    (68, 'GASTROBAR', 'be28ad61-5541-4035-9c71-d81c7162b2ea'::uuid, 'SHOT DE RON', 'SHOT RON BLANCO', null),
    (70, 'FOOD SHOP', '8f240415-5a5f-5d51-9a34-09813d40e14d'::uuid, 'ABUELO 12 AÑOS 750ML', 'ABUELO 12 AÑOS 750ML', null),
    (70, 'GASTROBAR', 'd8276353-e7c7-5597-a15e-5ce163917479'::uuid, 'RON ABUELO 12 AÑOS', 'ABUELO 12 AÑOS 750ML', null),
    (71, 'FOOD SHOP', 'ee46c3b9-7b2c-5fcb-b9c0-0cf1e0060834'::uuid, 'AGUA VICHY CATALAN BOTELLA 1000ML', 'AGUA VICHY CATALAN BOTELLA 1000ML', null),
    (71, 'GASTROBAR', '8ff3095f-7132-4eef-b1c0-458169110a2f'::uuid, 'VICHY CATALAN 1000 ML', 'AGUA VICHY CATALAN BOTELLA 1000ML', null),
    (72, 'FOOD SHOP', 'b2c8564d-526d-5705-b51d-a64dc89ba3b5'::uuid, 'AGUA VICHY CATALAN BOTELLA 500ML', 'AGUA VICHY CATALAN BOTELLA 500ML', null),
    (72, 'GASTROBAR', '98138efb-0e03-4032-a66d-7969b06adfdf'::uuid, 'VICHY CATALAN 500ML', 'AGUA VICHY CATALAN BOTELLA 500ML', null),
    (73, 'FOOD SHOP', '2f4e1427-dbb8-525f-bd5b-0bceddba5f6a'::uuid, 'BERNARD DARK LAGER', 'BERNARD DARK LAGER 1597 500ML', null),
    (73, 'GASTROBAR', 'f46c7509-bd32-5e33-aacd-883acbf7c133'::uuid, 'BERNARD DARK LAGER 1597 500ML', 'BERNARD DARK LAGER 1597 500ML', null),
    (74, 'FOOD SHOP', '5315180d-f997-56e1-a211-e854b319362c'::uuid, 'BRUGAL 1888 DOBLEMENTE AÑEJADO 700ML', 'BRUGAL 1888 DOBLEMENTE AÑEJADO 700ML', null),
    (74, 'GASTROBAR', 'c495efd7-ed0c-58b3-82e3-58377dcbe766'::uuid, 'BRUGAL 1888 700ML', 'BRUGAL 1888 DOBLEMENTE AÑEJADO 700ML', null),
    (75, 'FOOD SHOP', '27d81dd9-6171-5891-b58c-ae6ab1d7bfc9'::uuid, 'BUZZ BALLZ STRAWBERRY RITA 200ML', 'BUZZ BALLZ STRAWBERRY RITA 200ML', null),
    (75, 'GASTROBAR', '63e9ed00-fe8e-5b9f-ae4f-2611fe4c51f4'::uuid, 'BUZZ BALLZ STRAWBERRY', 'BUZZ BALLZ STRAWBERRY RITA 200ML', null),
    (76, 'FOOD SHOP', '6d3e55eb-b1d5-5c44-b319-d46b5ef4574b'::uuid, 'COORS LIGHT BOTELLA PQ', 'COORS LIGHT BOTELLA 355ML', null),
    (76, 'GASTROBAR', '26648f38-2cb0-56db-8f81-9f39da9e3a17'::uuid, 'COORS LIGHT BOTELLA 355ML', 'COORS LIGHT BOTELLA 355ML', null),
    (77, 'FOOD SHOP', '491e173a-bb0e-591c-b459-120fc6983d95'::uuid, 'FOUR LOKO GREEN 473 ML', 'FOUR LOKO GREEN 473 ML', null),
    (77, 'GASTROBAR', 'a2344935-619f-5c3b-92f0-e5497e7eac2c'::uuid, 'FOUR LOKO GREEN 433 ML', 'FOUR LOKO GREEN 473 ML', null),
    (78, 'FOOD SHOP', '3e6c2bd6-0c06-53de-ae30-df844084078d'::uuid, 'JACK DANIELS TENNESSEE FIRE 750ML', 'JACK DANIELS TENNESSEE FIRE 750ML', null),
    (78, 'GASTROBAR', 'ca4d0655-1a54-5a36-a0ee-893d691eee4f'::uuid, 'JACK DANIELS FIRE', 'JACK DANIELS TENNESSEE FIRE 750ML', null),
    (79, 'FOOD SHOP', '9d09c08b-543d-5fa6-9b3c-184ada543289'::uuid, 'JACK DANIELS TENNESSEE HONEY 75CL', 'JACK DANIELS TENNESSEE HONEY 75CL', null),
    (79, 'GASTROBAR', 'e43e1439-48c6-5940-b3d7-7922fbe63629'::uuid, 'JACK DANIELS HONEY', 'JACK DANIELS TENNESSEE HONEY 75CL', null),
    (80, 'FOOD SHOP', '84d21767-7719-5f24-8e0c-0f6429cc4110'::uuid, 'JP CHENET PINOT NOIR ROSE', 'JP CHENET PINOT NOIR ROSE', null),
    (80, 'GASTROBAR', 'a5e0f1ec-4d11-58fc-b3c4-d01d7e845638'::uuid, 'JP CHENET ROSE', 'JP CHENET PINOT NOIR ROSE', null),
    (81, 'FOOD SHOP', 'a05cfc9d-738c-5717-9f60-7c3647f83f04'::uuid, 'JW BLACK LABEL 1 LT', 'JW BLACK LABEL 1 LT', null),
    (81, 'GASTROBAR', '9c821684-f156-5b31-9091-95a189cb3987'::uuid, 'BLACK LABEL 1 LITRO', 'JW BLACK LABEL 1 LT', null),
    (82, 'FOOD SHOP', '6bdcec31-d50f-58b4-a08c-7858725a1c44'::uuid, 'JW GOLD LABEL 1L', 'JW GOLD LABEL 1L', null),
    (82, 'GASTROBAR', '066eead5-5eef-5448-86f3-5efdf4a26d9b'::uuid, 'GOLD LABEL 1 LITRO', 'JW GOLD LABEL 1L', null),
    (83, 'FOOD SHOP', '3d38e4c7-a502-5e51-942e-b61232880457'::uuid, 'JW RED LABEL 700ML', 'JW RED LABEL 700ML', null),
    (83, 'GASTROBAR', 'ca31f637-92c4-5122-8feb-c5f56a1b9b8a'::uuid, 'Jhonny RED LABEL 700ML', 'JW RED LABEL 700ML', null),
    (84, 'FOOD SHOP', 'dc91e6d9-96c4-531f-b351-25d19b65b069'::uuid, 'PAULANER AMARILLA HELL PEQUEÑA', 'PAULANER MUNCHNER HELL PEQUEÑA', null),
    (84, 'GASTROBAR', '6a73cbe6-9f5e-5bcc-9ca1-23ccd84c7da6'::uuid, 'PAULANER MUNCHNER HELL PQ', 'PAULANER MUNCHNER HELL PEQUEÑA', null),
    (85, 'FOOD SHOP', 'cfeed431-1c9e-500c-b5d9-8a793e7b24d5'::uuid, 'RON DOMINICANO BARCELÓ IMPERIAL 750 ML', 'BARCELÓ IMPERIAL 750 ML', null),
    (85, 'GASTROBAR', 'c504cd56-0ae9-580c-8b5a-7fa832969fb1'::uuid, 'BARCELÓ IMPERIAL 750 ML', 'BARCELÓ IMPERIAL 750 ML', null),
    (86, 'FOOD SHOP', '988a083a-40a8-5deb-8e44-4de707765a4d'::uuid, 'TAPIZ RESERVE MALBEC 2023', 'TAPIZ RESERVE MALBEC 2023', null),
    (86, 'GASTROBAR', '3c63d2b4-d846-5770-9b28-7d0960144201'::uuid, 'TAPIZ RESERVA MALBEC 2023', 'TAPIZ RESERVE MALBEC 2023', null),
    (87, 'FOOD SHOP', '7d5ccf18-5488-4e1a-8b6e-b9cfb4a2a436'::uuid, 'UNIDAD CIGARROS PRINCIPE BLOND', 'UNIDAD CIGARRO PRINCIPE BLOND', null),
    (87, 'GASTROBAR', 'd1816b4c-ec41-5bdc-adfa-2bc0bf2a9c5d'::uuid, 'UNIDAD CIGARRO PRINCIPE BLOND', 'UNIDAD CIGARRO PRINCIPE BLOND', null),
    (88, 'FOOD SHOP', '478dd73f-4475-520c-9ce3-ef6b86d79944'::uuid, 'VODKA TITO,S HANDMADE 750ML', 'VODKA TITO,S HANDMADE 750ML', null),
    (88, 'GASTROBAR', 'ba009812-fe33-5cc6-91c3-2f59e37e388c'::uuid, 'VODKA TITO,S', 'VODKA TITO,S HANDMADE 750ML', null),
    (89, 'FOOD SHOP', '23b9ef91-28bd-55ee-b83a-d732468b7cb9'::uuid, '1906 RED VINTAGE 330ML', '1906 RED VINTAGE 330ML', null),
    (89, 'GASTROBAR', '26bd0d80-b92f-401e-9983-aac1477d4b94'::uuid, '1906 RED', '1906 RED VINTAGE 330ML', null),
    (90, 'FOOD SHOP', '3f676d55-8e1a-5e8f-bfbb-f4acb3ed6e57'::uuid, '9,0 ORIGINAL STRONG BEER 500ML', '9,0 ORIGINAL STRONG BEER 500ML', null),
    (90, 'GASTROBAR', '3d9dc726-53d6-44c5-9560-7108b309a0f8'::uuid, '9, 0 ORIGINAL', '9,0 ORIGINAL STRONG BEER 500ML', null),
    (91, 'FOOD SHOP', 'd8fd20c3-b7ab-5249-8581-07594bbdbe4a'::uuid, 'AGUA DASANI 500ML', 'AGUA DASANI 500ML', null),
    (91, 'GASTROBAR', 'b1e15f0e-cf35-5e34-a330-d2fb9be85193'::uuid, 'AGUA DASANI 20OZ', 'AGUA DASANI 500ML', null),
    (92, 'FOOD SHOP', '5e8a768d-dec6-5718-aecf-c69ad2e1bde1'::uuid, 'AGUA PERRIER  330ML', 'AGUA PERRIER 330ML', null),
    (92, 'GASTROBAR', '3604922b-052b-511e-af06-48cfcf7d4e74'::uuid, 'AGUA PERRIER PQ', 'AGUA PERRIER 330ML', null),
    (93, 'FOOD SHOP', '2c75e859-fc77-59c1-8e2b-d822df33a179'::uuid, 'BEEFEATER LONDON PINK STRAWBERRY', 'BEEFEATER LONDON PINK STRAWBERRY', null),
    (93, 'GASTROBAR', '30feabf8-2c6f-5021-85d8-6f6de963d1d6'::uuid, 'BEEFEATER PINK', 'BEEFEATER LONDON PINK STRAWBERRY', null),
    (94, 'FOOD SHOP', '679c9b30-7f09-554d-a552-a8f3ec0c4bbf'::uuid, 'BERINGER MAIN & VINE CABERNET SAUVIGNON', 'BERINGER MAIN & VINE CABERNET SAUVIGNON', null),
    (94, 'GASTROBAR', 'edfd643c-3d8e-5273-9555-6646a25852ea'::uuid, 'BERINGER MAIN & VINE CS', 'BERINGER MAIN & VINE CABERNET SAUVIGNON', null),
    (95, 'FOOD SHOP', 'de122d7c-3401-5be0-babd-0a41f84f9582'::uuid, 'BERNARD AMBER', 'BERNARD AMBER 1597 500ML', null),
    (95, 'GASTROBAR', 'dc51422c-b026-5eac-b94b-5e06317368c2'::uuid, 'BERNARD AMBER 1597 500ML', 'BERNARD AMBER 1597 500ML', null),
    (97, 'FOOD SHOP', '649a797e-f030-5969-833d-2c84ee992f11'::uuid, 'CERVEZA SOL', 'CERVEZA SOL 1899 355ML', null),
    (97, 'GASTROBAR', 'c973ddad-b3f2-590d-ab64-6485172345f8'::uuid, 'CERVEZA SOL 1899 355ML', 'CERVEZA SOL 1899 355ML', null),
    (98, 'FOOD SHOP', '78c64466-dcde-5be9-be7b-e55d3c09d715'::uuid, 'CHIVO LINIERO', 'CHIVO LINIERO', null),
    (98, 'GASTROBAR', '5a95b11a-72b9-535c-824a-f61c14c8312b'::uuid, 'CHIVO', 'CHIVO LINIERO', null),
    (100, 'FOOD SHOP', '2ff9b7c3-4474-5f60-aeef-cb06e090a201'::uuid, 'CORONITA 210 ML', 'CORONITA 210 ML', null),
    (100, 'GASTROBAR', '610a437f-3f7c-42e6-8b09-5175cb8f3ec0'::uuid, 'CORONITA', 'CORONITA 210 ML', null),
    (101, 'FOOD SHOP', 'c0b7fcd2-5809-5811-977b-08a6d4a998b8'::uuid, 'COUNTRY CLUB MERENGUE', 'COUNTRY CLUB MERENGUE', null),
    (101, 'GASTROBAR', '3ef59b67-a895-457e-a025-91dd288da0d0'::uuid, 'COUNTRI CLUB MERENGUE', 'COUNTRY CLUB MERENGUE', null),
    (102, 'FOOD SHOP', '66abbb4c-5ab0-54ff-b20a-4a3dcd86c417'::uuid, 'COUNTRY CLUB NARANJA', 'COUNTRY CLUB NARANJA', null),
    (102, 'GASTROBAR', '2aee7ad5-a330-4949-8090-0e94bd82b742'::uuid, 'COUNTRI CLUB NARANJA', 'COUNTRY CLUB NARANJA', null),
    (103, 'FOOD SHOP', 'afe372b0-f0a4-5427-b44c-980ee5e8fb8c'::uuid, 'COUNTRY CLUB UVA', 'COUNTRY CLUB UVA', null),
    (103, 'GASTROBAR', 'af32d3bd-f9aa-4ed0-b636-25260c784d3e'::uuid, 'COUNTRI CLUB UVA', 'COUNTRY CLUB UVA', null),
    (107, 'FOOD SHOP', '983635f5-5e0d-5e92-a6c7-525f23c34568'::uuid, 'DOS EQUIS AMBAR ESP', 'DOS EQUIS AMBAR ESPECIAL 355 ML', null),
    (107, 'GASTROBAR', 'eb933cf3-66b2-5a91-87b1-430d54ca2caf'::uuid, 'DOS EQUIS AMBAR ESPECIAL 355 ML', 'DOS EQUIS AMBAR ESPECIAL 355 ML', null),
    (108, 'FOOD SHOP', '1d27e060-efda-5fb2-a698-a6823275fe79'::uuid, 'DOS EQUIS LAGER ESP', 'DOS EQUIS LAGER ESPECIAL 355 ML', null),
    (108, 'GASTROBAR', 'b603e717-4a07-5c25-a5e6-eb1c6947bad6'::uuid, 'DOS EQUIS LAGER ESPECIAL355ML', 'DOS EQUIS LAGER ESPECIAL 355 ML', null),
    (110, 'FOOD SHOP', '6f3497f5-5509-4657-9cda-72a4de86ad38'::uuid, 'ERDINGER WEIBBIER 50 cl', 'ERDINGER WEISSBIER 500ML', null),
    (110, 'GASTROBAR', '590aa4d0-19a1-5a20-a05f-2b365f5ba358'::uuid, 'ERDINGER WEIBBIER 500ML', 'ERDINGER WEISSBIER 500ML', null),
    (111, 'FOOD SHOP', '6e98adec-5a1a-5ca7-8f48-7dd98eb02fe3'::uuid, 'ESTRELLA GALICIA', 'ESTRELLA GALICIA ESPECIAL 33CL', null),
    (111, 'GASTROBAR', '56970dc0-d497-5706-b854-b187a0bc2818'::uuid, 'ESTRELLA GALICIA ESPECIAL 33CL', 'ESTRELLA GALICIA ESPECIAL 33CL', null),
    (112, 'FOOD SHOP', '544da212-f41c-5525-9860-5ded90d6de98'::uuid, 'FIREBALL 750ML', 'FIREBALL 750ML', null),
    (112, 'GASTROBAR', 'bcfaf969-d3f2-5901-a739-8dbaebb132cc'::uuid, 'FIREBALL', 'FIREBALL 750ML', null),
    (116, 'FOOD SHOP', 'f2087053-c879-5e12-b329-818d7bdf34a2'::uuid, 'GLENFIDDICH SINGLE MALT SCOTCH 12 AÑOS', 'GLENFIDDICH 12 AÑOS', null),
    (116, 'GASTROBAR', '207ee06f-c549-5529-be61-d77b8c23fb15'::uuid, 'GLENFIDDICH 12 AÑOS', 'GLENFIDDICH 12 AÑOS', null),
    (117, 'FOOD SHOP', 'bb3ef096-2106-5f86-95b8-7e86dec8ec47'::uuid, 'JOLCA RELLENO JALAPENO', 'ACEITUNAS JOLCA RELLENO JALAPEÑO', null),
    (117, 'GASTROBAR', '13ac5634-5a32-5928-9ea2-465167dd0b57'::uuid, 'ACEITUNAS RELLENO JALAPENO', 'ACEITUNAS JOLCA RELLENO JALAPEÑO', null),
    (118, 'FOOD SHOP', '633f2698-3d45-5920-8d97-011a94dfd712'::uuid, 'JOLCA RELLENO JAMON CERRANO 300G', 'ACEITUNAS JOLCA RELLENO JAMON SERRANO 300G', null),
    (118, 'GASTROBAR', 'daa52594-242d-5cce-a0e3-815ff12d0e8b'::uuid, 'ACEITUNAS RELLENO JAMON CERRANO', 'ACEITUNAS JOLCA RELLENO JAMON SERRANO 300G', null),
    (120, 'FOOD SHOP', '85b477e0-96a9-59ae-a860-319516c97da3'::uuid, 'JW DOUBLE BLACK 750ML', 'JW DOUBLE BLACK 750ML', null),
    (120, 'GASTROBAR', '017dc44c-2e4a-5c0f-a674-226f6446b22e'::uuid, 'DOUBLE BLACK', 'JW DOUBLE BLACK 750ML', null),
    (121, 'FOOD SHOP', '79f55d56-6a7d-55d3-bf0e-248012e3fad6'::uuid, 'LA CHOUFFE 330ML', 'LA CHOUFFE 330ML', null),
    (121, 'GASTROBAR', '778f1396-cf9e-4848-a4b8-0381ce90802f'::uuid, 'LA CHOUFFE', 'LA CHOUFFE 330ML', null),
    (123, 'FOOD SHOP', 'a4c0af0a-1eaa-5b5d-a3b8-c54d9c831b39'::uuid, 'MODELO ESPECIAL RUBIA 355ML', 'MODELO ESPECIAL RUBIA 355ML', null),
    (123, 'GASTROBAR', 'a18dcdbb-9183-5c14-9d66-c3ea58687f7f'::uuid, 'MODELO RUBIA', 'MODELO ESPECIAL RUBIA 355ML', null),
    (124, 'FOOD SHOP', '79d0366c-7fe4-5c2e-a981-607881dc2500'::uuid, 'MOET CHANDON ICE IMPERIAL', 'MOET CHANDON ICE IMPERIAL', null),
    (124, 'GASTROBAR', '68167106-848c-583e-bb77-f20f51eb91f2'::uuid, 'MOET ICE', 'MOET CHANDON ICE IMPERIAL', null),
    (126, 'FOOD SHOP', '8c1c426c-1d0a-5ae4-9617-5fb3194ceb39'::uuid, 'REMY MARTIN 1738 ACCORD ROYAL 700ML', 'REMY MARTIN 1738 ACCORD ROYAL 700ML', null),
    (126, 'GASTROBAR', '244a0734-ff2f-5b7e-b57f-07401980b136'::uuid, 'REMY MARTIN 1738', 'REMY MARTIN 1738 ACCORD ROYAL 700ML', null),
    (131, 'FOOD SHOP', '54e86e3d-5856-5467-949a-34338eccdc3d'::uuid, 'TOSTONES PATACONES AJO', 'TOSTONES PATACONES AJO', null),
    (131, 'GASTROBAR', 'e8f43393-22d4-420d-a9e5-b2f5d3611aa9'::uuid, 'TOSTONES AJO GARLIC', 'TOSTONES PATACONES AJO', null),
    (134, 'FOOD SHOP', '85c8c90c-b46f-5852-b9b4-0dfd64005d90'::uuid, 'ZYN COOL MINT 6MG', 'ZYN COOL MINT 6MG', null),
    (134, 'GASTROBAR', '708faea0-8f89-5e09-bed2-b2c7ef44d37e'::uuid, 'ZYN COOL MINT STRONG', 'ZYN COOL MINT 6MG', null),
    (138, 'FOOD SHOP', 'b853d17d-06c7-5f2f-b3c0-755ea06ecbf6'::uuid, 'JOLCA ACEITUNA RELLENA DE ANCHOA 300G', 'ACEITUNAS JOLCA RELLENA DE ANCHOA 300G', null),
    (138, 'GASTROBAR', 'd0aaeab5-b7dc-5807-a688-4ece02f81f4c'::uuid, 'ACEITUNA DE ANCHOA', 'ACEITUNAS JOLCA RELLENA DE ANCHOA 300G', null),
    (140, 'FOOD SHOP', '7927a474-17f7-5994-a59f-060a6eb2ec51'::uuid, 'SILK & SPICE RED BLEND 750 ML', 'SILK & SPICE RED BLEND 750 ML', null),
    (140, 'GASTROBAR', '3c0b2807-69e0-5187-ab8a-943312d98f34'::uuid, 'SILK & SPICE', 'SILK & SPICE RED BLEND 750 ML', null),
    (141, 'FOOD SHOP', '1cac8df8-427f-4f68-91e6-591f1ea31504'::uuid, 'TRAGO JW 18 ANOS', 'TRAGO JW 18 AÑOS', null),
    (141, 'GASTROBAR', '0ccf24d9-158e-4096-b033-ad6ada13ae66'::uuid, 'TRAGO JOHNNIE 18', 'TRAGO JW 18 AÑOS', null),
    (142, 'FOOD SHOP', '71d1636b-acbb-541c-b82f-578728f44f79'::uuid, 'ZYN SPEARMINT 6MG', 'ZYN SPEARMINT 6MG', null),
    (142, 'GASTROBAR', 'c7abb91e-e113-5568-b140-cbb4ac623301'::uuid, 'ZYN SPEARMINT STRONG', 'ZYN SPEARMINT 6MG', null),
    (143, 'FOOD SHOP', '78aa0c27-69ea-56b4-b3ef-ee9499885d43'::uuid, 'AGUARDIENTE ANTIOQUENO 750ML', null, 'BEBIDAS ALCOHOLICAS'),
    (143, 'GASTROBAR', '26cc8cff-b881-57d9-a1a9-a09e9813b218'::uuid, 'AGUARDIENTE ANTIOQUEÑO 750ML', null, 'BEBIDAS ALCOHOLICAS'),
    (144, 'FOOD SHOP', 'eab1f650-ac4d-5f70-899c-c105744b9f21'::uuid, 'BUZZ BALLZ CHILI MANGO 220ML', null, 'BEBIDAS ALCOHOLICAS'),
    (144, 'GASTROBAR', '431a00ea-13a1-5373-a290-fc593fa9bc16'::uuid, 'BUZZ BALLZ CHILI MANGO 220ML', null, 'BEBIDAS ALCOHOLICAS'),
    (145, 'FOOD SHOP', '88a0ffa8-6ea1-56a4-8ed5-01a3e8a340a2'::uuid, 'BUZZ BALLZ TEQUILA RITA 200ML', null, 'BEBIDAS ALCOHOLICAS'),
    (145, 'GASTROBAR', 'ccd8fe3e-339d-563f-953b-0e43191474f4'::uuid, 'BUZZ BALLZ TEQUILA RITA 200ML', null, 'BEBIDAS ALCOHOLICAS'),
    (146, 'FOOD SHOP', '0c24e991-9e74-5ed1-bbc0-636e16ca6f7e'::uuid, 'CARLO ROSSI RED 750ML', null, 'VINOS'),
    (146, 'GASTROBAR', 'f7f892c5-dad0-48e8-acab-db7d68cb5838'::uuid, 'CARLO ROSSI RED 750ML', null, 'VINOS'),
    (147, 'FOOD SHOP', '5e1793ec-b501-4dd8-8aaf-559f0afab38c'::uuid, 'Cigarro Dulce de leche', null, 'CIGARROS'),
    (147, 'GASTROBAR', '77952d3f-f11a-4a58-beff-fee54ce4f298'::uuid, 'CIGARRO DULCE DE LECHE', null, 'CIGARROS'),
    (148, 'FOOD SHOP', '302b21b6-0a65-403d-8d4d-e640f10c5ee6'::uuid, 'CROQUETAS DE JAMON SERRANO', null, 'ENTRADAS'),
    (148, 'GASTROBAR', '4e42856e-7c13-485d-ab2b-6533af7cd2c3'::uuid, 'CROQUETAS DE JAMON SERRANO', null, 'ENTRADAS'),
    (149, 'FOOD SHOP', '428c115b-90d0-579e-a738-832a1eab9667'::uuid, 'CROQUETAS DE POLLO', null, 'ENTRADAS'),
    (149, 'GASTROBAR', '0fce3237-90d8-5f07-91d9-6ddb32fa4223'::uuid, 'CROQUETAS DE POLLO', null, 'ENTRADAS'),
    (150, 'FOOD SHOP', '6420f190-d332-4bde-9e7e-541bfa7fb005'::uuid, 'ENSALADA DE MARISCO', null, 'PLATO FUERTE'),
    (150, 'GASTROBAR', '5ba00b8b-0fba-4e0a-b10b-a12c29811bc6'::uuid, 'ENSALADA DE MARISCO', null, 'PLATO FUERTE'),
    (152, 'FOOD SHOP', '131abff5-fb24-42df-8367-1c1f00ccfd0d'::uuid, 'JUEVES WINGS Y BEER', null, 'ALIMENTOS'),
    (152, 'GASTROBAR', '631ba923-0c66-4d17-91d7-1872f94b856c'::uuid, 'JUEVES WINGS Y BEER', null, 'ALIMENTOS'),
    (154, 'FOOD SHOP', '8307bf88-50c0-5e2b-889b-fc7e864477be'::uuid, 'LEMON DROP', null, 'COCTELES'),
    (154, 'GASTROBAR', '92985ccc-9900-475f-a235-878d1521a8e4'::uuid, 'lemon drop', null, 'COCTELES'),
    (155, 'FOOD SHOP', '7530de95-04c9-47ae-a649-0d2f34927086'::uuid, 'MINI SLIDER', null, 'ENTRADAS'),
    (155, 'GASTROBAR', '87561913-54e2-4941-8885-23175962ef7f'::uuid, 'MINI SLIDER', null, 'ENTRADAS'),
    (156, 'FOOD SHOP', 'd3b3becf-7fa8-5273-b7c5-275a74f0cc61'::uuid, 'MONTADITO IBERICO', null, 'ENTRADAS'),
    (156, 'GASTROBAR', '18a89f0d-194d-4845-a3b6-dade016e0bc9'::uuid, 'MONTADITO IBÉRICO', null, 'ENTRADAS'),
    (158, 'FOOD SHOP', '12dd73ab-b4af-4583-a8d3-97cf24e678a6'::uuid, 'NACHOS SUPREMOS', null, 'ENTRADAS'),
    (158, 'GASTROBAR', '6df7fca6-7d1f-40c3-a5ae-5db68ac789d3'::uuid, 'NACHOS SUPREMOS', null, 'ENTRADAS'),
    (159, 'FOOD SHOP', 'c55e6a91-2d48-59ca-b36f-40e053a6edf0'::uuid, 'PINA COLADA CON ALCOHOL', null, 'COCTELES'),
    (159, 'GASTROBAR', 'fd26e323-ef60-407f-bbb9-deb0f0cc370b'::uuid, 'PINA COLADA CON ALCOHOL', null, 'COCTELES'),
    (160, 'FOOD SHOP', '258f3518-efda-4e40-a955-c258ddb8b9b2'::uuid, 'PUDIN DE PAN', null, 'POSTRES'),
    (160, 'GASTROBAR', '45951dea-7617-4ff3-9dfa-4742183f9487'::uuid, 'PUDIN DE PAN', null, 'POSTRES'),
    (161, 'FOOD SHOP', 'cd63143a-79bf-4805-89d6-5f23c61f684b'::uuid, 'RYDER ESTATE PINOT NOIR', null, 'VINOS'),
    (161, 'GASTROBAR', '8a5ea65f-ff02-4bba-a7d3-329a1fb1f129'::uuid, 'RYDER ESTATE PINOT NOIR', null, 'VINOS'),
    (162, 'FOOD SHOP', '89d2599d-98af-5ad0-bd14-cbe8fc2064a9'::uuid, 'SANPELLEGRINO MELOGRANO Y ARANCIA', null, 'JUGOS'),
    (162, 'GASTROBAR', '2ccbb280-b5bc-53aa-9222-1d71c852320a'::uuid, 'SANPELLEGRINO MELOGRANO Y ARANCIA', null, 'JUGOS'),
    (164, 'FOOD SHOP', '34885beb-5639-51bb-a55c-aa9356f0f291'::uuid, 'TEQUILA SUNRISE', null, 'COCTELES'),
    (164, 'GASTROBAR', '760028da-5f9d-4541-b8c9-30af130afb91'::uuid, 'TEQUILA SUNRISE', null, 'COCTELES')
  ) v(n, negocio, id, nombre_antes, nombre_final, categoria_final)
  join t_biz b on b.negocio = v.negocio;

  insert into public.zz_backup_igualar_sophisticated_20261108
         (corrida, tipo, negocio, ref_id, datos)
  values (v_corrida, 'corrida', 'AMBOS', '00000000-0000-0000-0000-000000000000',
          '{}'::jsonb);

  -- 1. Cada producto existe y es de su negocio.
  select string_agg(format('fila %s %s %s', d.n, d.negocio, d.nombre_antes), ' | ')
    into v_txt
  from t_dec d
  left join public.menu_items mi on mi.id = d.id and mi.business_id = d.business_id
  where mi.id is null;
  if v_txt is not null then
    raise exception 'No encuentro estos productos en su negocio: %. No se cambió nada.', v_txt;
  end if;

  -- 2. Nadie le cambió el nombre desde el comparador (o ya tiene el final).
  select string_agg(format('fila %s %s: «%s» ahora se llama «%s»',
                           d.n, d.negocio, d.nombre_antes, mi.name), ' | ')
    into v_txt
  from t_dec d
  join public.menu_items mi on mi.id = d.id
  where pg_temp.clave(mi.name) not in (pg_temp.clave(d.nombre_antes),
                                       pg_temp.clave(coalesce(d.nombre_final, d.nombre_antes)));
  if v_txt is not null then
    raise exception 'Cambiaron nombres desde el comparador: %. Volver a correr 05. No se cambió nada.', v_txt;
  end if;

  -- 3. El nombre nuevo no lo usa OTRO producto activo del mismo negocio.
  select string_agg(format('%s: «%s» ya es de «%s»', d.negocio, d.nombre_final, o.name), ' | ')
    into v_txt
  from t_dec d
  join public.menu_items o
    on o.business_id = d.business_id and o.is_active and o.id <> d.id
   and pg_temp.clave(o.name) = pg_temp.clave(d.nombre_final)
  where d.nombre_final is not null
    and o.id not in (select id from t_dec where nombre_final is not null);
  if v_txt is not null then
    raise exception 'Nombre repetido: %. No se cambió nada.', v_txt;
  end if;

  -- 4. Categoría destino: una sola activa en el negocio.
  create temp table t_dest on commit drop as
  select d.id, d.n, d.negocio, d.categoria_final,
         (select array_agg(c.id) from public.categories c
          where c.business_id = d.business_id and c.is_active
            and pg_temp.cat_k(c.name) = pg_temp.cat_k(d.categoria_final)) as cats
  from t_dec d
  where d.categoria_final is not null;

  select string_agg(format('fila %s %s → %s (%s)', n, negocio, categoria_final,
                           coalesce(cardinality(cats), 0)), ' | ')
    into v_txt
  from t_dest
  where coalesce(cardinality(cats), 0) <> 1;
  if v_txt is not null then
    raise exception 'Categoría destino inexistente o repetida: %. No se cambió nada.', v_txt;
  end if;

  -- Respaldo y cambios (solo lo que de verdad cambia).
  create temp table t_cambio on commit drop as
  select d.id, d.negocio,
         coalesce(d.nombre_final, mi.name) as name_despues,
         coalesce(t.cats[1], mi.category_id) as cat_despues
  from t_dec d
  join public.menu_items mi on mi.id = d.id
  left join t_dest t on t.id = d.id
  where coalesce(d.nombre_final, mi.name) is distinct from mi.name
     or coalesce(t.cats[1], mi.category_id) is distinct from mi.category_id;

  insert into public.zz_backup_igualar_sophisticated_20261108
         (corrida, tipo, negocio, ref_id, datos)
  select v_corrida, 'menu_item', c.negocio, c.id, to_jsonb(mi)
  from t_cambio c
  join public.menu_items mi on mi.id = c.id;

  update public.menu_items mi
     set name = c.name_despues,
         category_id = c.cat_despues
  from t_cambio c
  where mi.id = c.id;
end
$igualar$;

-- ── Reporte de ESTA corrida (una sola tabla) ───────────────────────────────
with ult as (
  select max(corrida) as corrida
  from public.zz_backup_igualar_sophisticated_20261108
  where tipo = 'corrida'
),
x as (
  select b.negocio, b.datos as antes, to_jsonb(m) as ahora
  from public.zz_backup_igualar_sophisticated_20261108 b
  join ult on b.corrida = ult.corrida
  join public.menu_items m on m.id = b.ref_id
  where b.tipo = 'menu_item'
),
r(negocio, orden, cambio, total, ejemplos) as (
  select negocio, 1, 'Nombre', count(*),
         string_agg(format('%s → %s', antes->>'name', ahora->>'name'), ' | '
                    order by ahora->>'name')
  from x where antes->>'name' is distinct from ahora->>'name'
  group by negocio
  union all
  select x.negocio, 2, 'Categoría', count(*),
         string_agg(format('%s: %s → %s', x.ahora->>'name', ca.name, cn.name), ' | '
                    order by x.ahora->>'name')
  from x
  left join public.categories ca on ca.id = (x.antes->>'category_id')::uuid
  left join public.categories cn on cn.id = (x.ahora->>'category_id')::uuid
  where x.antes->>'category_id' is distinct from x.ahora->>'category_id'
  group by x.negocio
  union all
  select 'AMBOS', 0, 'Productos cambiados en esta corrida', count(*), '—'
  from x
)
select negocio, cambio, total, ejemplos
from r
order by orden, negocio;
