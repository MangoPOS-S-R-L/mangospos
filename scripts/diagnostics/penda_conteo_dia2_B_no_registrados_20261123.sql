-- =============================================================================
-- La Penda Express (35c5076a) · conteo del día 2 · «productos que no están en
-- inventario» (hojas de JUNIOR Y ALFONSINA y de WINIFER)
-- SOLO LECTURA. Una sola tabla.
--
-- Busca cada renglón de las dos hojas en los INSUMOS y en los PRODUCTOS del
-- menú, activos e inactivos:
--   · por código de barras: exacto, sin ceros a la izquierda, y con UN dígito
--     de más o de menos al final (Excel se come el 0 inicial y a veces el
--     dígito verificador: «1657195283» es el 016571952836 de Sparkling Ice);
--   · por nombre: palabras clave (plural tolerante: CERVEZAS = CERVEZA).
-- Hasta 4 candidatos por renglón, el mejor primero. «SIN COINCIDENCIA» =
-- no existe ni parecido → hay que crearlo.
-- =============================================================================
with conteo(fuente, renglon, nombre, cantidad, codigo) as (values
  ('JUNIOR Y ALFONSINA',  1, 'OCEAN SPRAY CRANBERRY 1.89 LITROS',                    6::numeric, '31200200075'),
  ('JUNIOR Y ALFONSINA',  2, 'AGUA PERRIER SOURCE 750ML',                            4,  '7613032913342'),
  ('JUNIOR Y ALFONSINA',  3, 'SPARKING ICE ZERO SUGAR STRABERRY CITRUS 16ONZ',      10,  '1657195283'),
  ('JUNIOR Y ALFONSINA',  4, 'SPARKING ICE ZERO SUGAR TROPICAL PUNCH 16 ONZ',       14,  '1657195282'),
  ('JUNIOR Y ALFONSINA',  5, 'SPARKING ICE ZERO SUGAR WATERMELON LEMONADE 16 ONZ',   5,  '1657195743'),
  ('JUNIOR Y ALFONSINA',  6, 'OIKOS PROTEIN SHAKE VAINILLA 12 ONZ',                  3,  '3663202426'),
  ('JUNIOR Y ALFONSINA',  7, 'MORDISCO ORIGINAL',                                    3,  '7506306417571'),
  ('JUNIOR Y ALFONSINA',  8, 'BOLT RASPBERRY 60G',                                   6,  '5315310050'),
  ('JUNIOR Y ALFONSINA',  9, 'HAPPYTOT BESTIE BARS APPLE AND OATS',                  4,  null),
  ('JUNIOR Y ALFONSINA', 10, 'HAPPYTOT BESTIE BARS BANANA AND OATS',                 1,  null),
  ('JUNIOR Y ALFONSINA', 11, 'OREO GOLDEN VAINILLA Y FRESA',                        41,  '7622202368783'),
  ('JUNIOR Y ALFONSINA', 12, 'DYNASTY SEMILLAS ALMENDRAS ENTERAS 4 ONZ',             7,  null),
  ('JUNIOR Y ALFONSINA', 13, 'DYNASTY SEMILLAS MARAÑON TOSTADO 4 ONZ',               9,  null),
  ('JUNIOR Y ALFONSINA', 14, 'DYNASTY SEMILLAS PISTACHO TOSTADOS 4 ONZ',            11,  null),
  ('JUNIOR Y ALFONSINA', 15, 'DYNASTY SEMILLAS MANI CON PASAS 4 ONZ',                7,  null),
  ('JUNIOR Y ALFONSINA', 16, 'DYNASTY SEMILLAS NUECES Y UVAS SECAS MIXTAS 6 ONZ',    6,  null),
  ('JUNIOR Y ALFONSINA', 17, 'DYNASTY SEMILLAS NUECES MIXTAS Y CHOCOLATES',          3,  null),
  ('WINIFER',             1, 'GALLETASA DE COCO PEQUEÑAS',                          30,  '647697659069'),
  ('WINIFER',             2, 'GALLETAS DE JENGIBRE PEQUEÑAS',                        4,  '647697659069'),
  ('WINIFER',             3, 'CERVEZAS THE ONE DE 8 ONZ 237 ML',                    12,  '7463172804068'),
  ('WINIFER',             4, 'ZIBAS CHILE TOREADO',                                  5,  '750894613311'),
  ('WINIFER',             5, 'CIGARRO AMERICO BIG FATHER',                           5,  null),
  ('WINIFER',             6, 'CIGARRO SAGA FACTORY 100%',                            7,  null),
  ('WINIFER',             7, 'OMEPRAZOL DE 20MG',                                   37,  '7460347609626'),
  ('WINIFER',             8, 'SANDWICH ITALIANO',                                   10,  null),
  ('WINIFER',             9, 'SANDWICH BAGUE JAMON Y QUESO',                         7,  null),
  ('WINIFER',            10, null,                                                 null, '7622201735432')
),
c as materialized (
  select c.*,
         nullif(ltrim(regexp_replace(coalesce(c.codigo, ''), '\D', '', 'g'), '0'), '') as cod,
         array(
           select distinct w
             from regexp_split_to_table(
                    upper(translate(coalesce(c.nombre, ''),
                                    'áéíóúüñÁÉÍÓÚÜÑ', 'aeiouunAEIOUUN')),
                    '[^A-Z0-9]+') as w
            where length(w) >= 3
              and w !~ '^\d'            -- 16ONZ, 750ML, 60G, 20MG: medidas, no nombre
              and w not in ('CON', 'DEL', 'LAS', 'LOS', 'PARA', 'SIN', 'THE', 'AND',
                            'ONZ', 'ONZA', 'ONZAS', 'LITRO', 'LITROS',
                            'PEQUENA', 'PEQUENAS', 'PEQUENO', 'PEQUENOS',
                            'ZERO', 'SUGAR')
         ) as palabras
    from conteo c
),
ins as materialized (
  select i.id, i.name, i.unit, i.is_active, i.barcode,
         nullif(ltrim(regexp_replace(coalesce(i.barcode, ''), '\D', '', 'g'), '0'), '') as bc,
         nullif(ltrim(regexp_replace(coalesce(i.sku, ''),     '\D', '', 'g'), '0'), '') as skun,
         upper(translate(i.name, 'áéíóúüñÁÉÍÓÚÜÑ', 'aeiouunAEIOUUN'))                   as nom
    from public.inventory_items i
   where i.business_id = '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'
),
prod as materialized (
  select m.id, m.name, m.is_active, m.price, m.inventory_item_id,
         nullif(ltrim(regexp_replace(coalesce(m.barcode, ''), '\D', '', 'g'), '0'), '') as bc,
         nullif(ltrim(regexp_replace(coalesce(m.sku, ''),     '\D', '', 'g'), '0'), '') as skun,
         upper(translate(m.name, 'áéíóúüñÁÉÍÓÚÜÑ', 'aeiouunAEIOUUN'))                   as nom
    from public.menu_items m
   where m.business_id = '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'
),
cand as (
  -- Insumo por código
  select c.fuente, c.renglon, 'INSUMO por codigo'::text as via,
         i.id as insumo_id, null::uuid as producto_id, 1000 as score
    from c
    join ins i
      on c.cod is not null and length(c.cod) >= 8
     and (   i.bc = c.cod or i.skun = c.cod
          or i.bc like c.cod || '_'
          or (length(i.bc) >= 7 and c.cod like i.bc || '_'))
  union all
  -- Producto del menú por código (y su insumo vinculado, si tiene)
  select c.fuente, c.renglon, 'PRODUCTO por codigo',
         p.inventory_item_id, p.id, 900
    from c
    join prod p
      on c.cod is not null and length(c.cod) >= 8
     and (   p.bc = c.cod or p.skun = c.cod
          or p.bc like c.cod || '_'
          or (length(p.bc) >= 7 and c.cod like p.bc || '_'))
  union all
  -- Insumo por nombre
  select c.fuente, c.renglon, 'INSUMO por nombre', i.id, null::uuid, x.n
    from c
    join ins i on cardinality(c.palabras) > 0
    cross join lateral (
      select count(*)::int as n
        from unnest(c.palabras) as w
       where i.nom ~ ('\m' || case when length(w) > 4 and w like '%S'
                                   then left(w, -1) || 'S?' else w end || '\M')
    ) x
   where x.n >= greatest(1, ceil(cardinality(c.palabras) * 0.5))
  union all
  -- Producto por nombre
  select c.fuente, c.renglon, 'PRODUCTO por nombre', p.inventory_item_id, p.id, x.n
    from c
    join prod p on cardinality(c.palabras) > 0
    cross join lateral (
      select count(*)::int as n
        from unnest(c.palabras) as w
       where p.nom ~ ('\m' || case when length(w) > 4 and w like '%S'
                                   then left(w, -1) || 'S?' else w end || '\M')
    ) x
   where x.n >= greatest(1, ceil(cardinality(c.palabras) * 0.5))
),
ranked as (
  select fuente, renglon, insumo_id, producto_id,
         string_agg(distinct via, ' + ') as via,
         max(score)                      as score,
         row_number() over (partition by fuente, renglon
                            order by max(score) desc, insumo_id, producto_id) as rn
    from cand
   group by fuente, renglon, insumo_id, producto_id
)
select
  c.fuente,
  c.renglon,
  coalesce(c.nombre, '(sin nombre)')          as en_la_hoja,
  c.cantidad                                  as contado,
  c.codigo                                    as codigo_en_hoja,
  coalesce(k.via, '-- SIN COINCIDENCIA --')   as encontrado_por,
  k.score                                     as puntaje,
  i.name                                      as insumo,
  i.unit                                      as unidad,
  i.is_active                                 as insumo_activo,
  i.barcode                                   as codigo_insumo,
  p.name                                      as producto_menu,
  p.is_active                                 as producto_activo,
  p.price                                     as precio,
  (select string_agg(w.name || ': ' || round(s.quantity, 2)::text, ' | ' order by w.name)
     from public.inventory_stock s
     join public.warehouses w on w.id = s.warehouse_id
    where s.item_id = i.id)                   as existencia_hoy,
  k.insumo_id,
  k.producto_id
from c
left join ranked k on k.fuente = c.fuente and k.renglon = c.renglon and k.rn <= 4
left join ins  i on i.id = k.insumo_id
left join prod p on p.id = k.producto_id
order by c.fuente, c.renglon, k.rn;
