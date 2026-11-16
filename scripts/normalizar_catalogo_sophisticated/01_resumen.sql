-- ============================================================================
-- Sophisticated Management — DIAGNÓSTICO DEL CATÁLOGO (1 de 3): RESUMEN
--   FOOD SHOP  f054fbc2-3fb7-4e34-a020-11341ff11d84
--   GASTROBAR  af2ec2e7-2cdd-4583-bf5a-7e7476173b72  (EL ENCUENTRO GASTROBAR)
--
-- SOLO LECTURA: no tiene INSERT, UPDATE ni DELETE.
-- Pegar TODO el archivo en el SQL Editor y ejecutar. Devuelve UNA tabla:
-- una fila por métrica, con la columna de cada negocio lado a lado.
--
-- «Activo» = menu_items.is_active. «Con ventas» = el producto aparece en
-- alguna línea de orden del negocio (esos NO se pueden borrar, solo apagar).
-- «Clave» de nombre = minúsculas, sin acentos y sin nada que no sea letra o
-- número: «COCA-COLA 12 oz» y «Coca Cola 12oz» cuentan como repetidos.
-- Las columnas que la base viva puede no tener se leen por JSON
-- (to_jsonb(...)->>'col'): si falta la columna sale NULL, no error.
-- ============================================================================

set max_parallel_workers_per_gather = 0;

with
biz(negocio, id) as (
  values ('FOOD SHOP', 'f054fbc2-3fb7-4e34-a020-11341ff11d84'::uuid),
         ('GASTROBAR', 'af2ec2e7-2cdd-4583-bf5a-7e7476173b72'::uuid)
),
ventas as materialized (
  select oi.product_id,
         count(*) filter (where o.created_at >= now() - interval '90 days') as lineas_90d
  from public.orders o
  join public.order_items oi on oi.order_id = o.id
  where o.business_id in (select id from biz)
    and oi.product_id is not null
  group by oi.product_id
),
pa as materialized (
  select b.negocio, a.id, a.code, a.name, a.is_active
  from public.print_areas a
  join biz b on b.id = a.business_id
),
nm as materialized (
  select x.menu_item_id, a.code
  from public.menu_item_print_areas x
  join pa a on a.id = x.print_area_id
),
p as materialized (
  select b.negocio, mi.id, mi.business_id, mi.name, mi.price, mi.cost,
         mi.sku, mi.barcode, mi.is_active, mi.tax_mode, mi.category_id,
         mi.is_beverage, mi.sold_by::text as sold_by,
         to_jsonb(mi) as j,
         c.business_id as cat_business_id,
         c.is_active as cat_activa,
         regexp_replace(
           translate(lower(mi.name), 'áéíóúüñàèìòùÁÉÍÓÚÜÑÀÈÌÒÙ',
                                     'aeiouunaeiouaeiouunaeiou'),
           '[^a-z0-9]+', '', 'g') as clave,
         v.product_id is not null as con_ventas,
         coalesce(v.lineas_90d, 0) as lineas_90d
  from public.menu_items mi
  join biz b on b.id = mi.business_id
  left join public.categories c on c.id = mi.category_id
  left join ventas v on v.product_id = mi.id
),
p2 as materialized (
  select p.*,
         p.j->>'print_area_code' as area_code,
         exists (select 1 from pa where pa.negocio = p.negocio and pa.is_active
                 and pa.code = p.j->>'print_area_code') as area_code_ok,
         exists (select 1 from nm where nm.menu_item_id = p.id) as tiene_nm,
         exists (select 1 from nm where nm.menu_item_id = p.id
                 and nm.code = p.j->>'print_area_code') as nm_coincide
  from p
),
cat as materialized (
  select b.negocio, c.id, c.name, c.is_active,
         regexp_replace(
           translate(lower(c.name), 'áéíóúüñàèìòùÁÉÍÓÚÜÑÀÈÌÒÙ',
                                    'aeiouunaeiouaeiouunaeiou'),
           '[^a-z0-9]+', '', 'g') as clave,
         (select count(*) from p where p.category_id = c.id and p.is_active) as activos
  from public.categories c
  join biz b on b.id = c.business_id
),
agg as (
  select b.negocio,
    count(p.id)                                                          as total,
    count(p.id) filter (where p.is_active)                               as activos,
    count(p.id) filter (where not p.is_active)                           as inactivos,
    count(p.id) filter (where p.con_ventas)                              as con_ventas,
    count(p.id) filter (where p.is_active and p.lineas_90d = 0)          as activos_sin_venta_90d,
    count(p.id) filter (where not p.is_active and p.lineas_90d > 0)      as inactivos_con_venta_90d,
    count(p.id) filter (where p.is_active and p.category_id is null)     as sin_categoria,
    count(p.id) filter (where p.category_id is not null
                          and (p.cat_business_id is null
                               or p.cat_business_id <> p.business_id))  as cat_ajena,
    count(p.id) filter (where p.is_active and p.cat_activa = false)      as cat_inactiva,
    count(p.id) filter (where p.is_active and coalesce(p.price, 0) <= 0) as precio_cero,
    count(p.id) filter (where p.is_active and coalesce(p.cost, 0) = 0)   as sin_costo,
    count(p.id) filter (where p.is_active and p.price > 0
                          and p.cost > p.price)                          as costo_mayor,
    count(p.id) filter (where p.name <> btrim(regexp_replace(p.name, '\s+', ' ', 'g')))
                                                                         as espacios,
    count(p.id) filter (where p.name = upper(p.name) and p.name <> lower(p.name))
                                                                         as mayus,
    count(p.id) filter (where p.name = lower(p.name) and p.name <> upper(p.name))
                                                                         as minus,
    count(p.id) filter (where p.name <> upper(p.name) and p.name <> lower(p.name))
                                                                         as mixto,
    count(p.id) filter (where p.is_active and nullif(btrim(p.sku), '') is null)
                                                                         as sin_sku,
    count(p.id) filter (where p.is_active and nullif(btrim(p.barcode), '') is null)
                                                                         as sin_barcode,
    count(p.id) filter (where (p.sku is not null and p.sku <> btrim(p.sku))
                           or (p.barcode is not null and p.barcode <> btrim(p.barcode)))
                                                                         as codigo_espacios,
    count(p.id) filter (where p.tax_mode = 'inclusive')                  as inclusive,
    count(p.id) filter (where p.tax_mode = 'exclusive')                  as exclusive,
    count(p.id) filter (where p.is_active and p.is_beverage)             as bebidas,
    count(p.id) filter (where p.is_active and p.j->>'is_inventory_tracked' = 'true')
                                                                         as inventariables,
    count(p.id) filter (where p.is_active and p.j->>'auto_disabled' = 'true')
                                                                         as auto86
  from biz b
  left join p on p.negocio = b.negocio
  group by b.negocio
),
agg_area as (
  select b.negocio,
    count(p2.id) filter (where p2.is_active and not p2.area_code_ok)     as area_inexistente,
    count(p2.id) filter (where p2.is_active and not p2.tiene_nm)         as sin_nm,
    count(p2.id) filter (where p2.is_active and p2.tiene_nm
                           and not p2.nm_coincide)                       as nm_distinto
  from biz b
  left join p2 on p2.negocio = b.negocio
  group by b.negocio
),
dup as (
  select negocio, 'nombre' as tipo, clave as k, count(*) as n
  from p where p.is_active and clave <> '' group by 1, 2, 3 having count(*) > 1
  union all
  select negocio, 'sku', btrim(sku), count(*)
  from p where p.is_active and nullif(btrim(sku), '') is not null
  group by 1, 2, 3 having count(*) > 1
  union all
  select negocio, 'barcode', btrim(barcode), count(*)
  from p where p.is_active and nullif(btrim(barcode), '') is not null
  group by 1, 2, 3 having count(*) > 1
  union all
  select negocio, 'categoria', clave, count(*)
  from cat where clave <> '' group by 1, 2, 3 having count(*) > 1
),
m(negocio, orden, metrica, valor) as (
  select b.negocio, 0, '00 Negocio',
         coalesce(x.j->>'business_name', 'NO EXISTE')
           || coalesce(' · ' || nullif(btrim(x.j->>'branch_name'), ''), '')
  from biz b
  left join (select bu.id, to_jsonb(bu) as j from public.businesses bu) x on x.id = b.id

  union all
  select a.negocio, v.orden, v.metrica, v.valor::text
  from agg a
  cross join lateral (values
    (10, '10 Productos (total)',                          a.total),
    (11, '11 Activos',                                    a.activos),
    (12, '12 Inactivos',                                  a.inactivos),
    (13, '13 Con ventas alguna vez (no se pueden borrar)', a.con_ventas),
    (14, '14 Activos SIN venta en 90 días',               a.activos_sin_venta_90d),
    (15, '15 Inactivos CON venta en 90 días',             a.inactivos_con_venta_90d),
    (30, '30 Activos sin categoría',                      a.sin_categoria),
    (31, '31 Con categoría de OTRO negocio o borrada',    a.cat_ajena),
    (32, '32 Activos en categoría INACTIVA',              a.cat_inactiva),
    (40, '40 Activos con precio 0',                       a.precio_cero),
    (41, '41 Activos sin costo (vacío o 0)',              a.sin_costo),
    (42, '42 Activos con costo MAYOR que el precio',      a.costo_mayor),
    (50, '50 Nombres con espacios sobrantes',             a.espacios),
    (51, '51 Nombres TODO MAYÚSCULAS',                    a.mayus),
    (52, '52 Nombres todo minúsculas',                    a.minus),
    (53, '53 Nombres Mixtos',                             a.mixto),
    (60, '60 Activos sin SKU',                            a.sin_sku),
    (62, '62 Activos sin código de barras',               a.sin_barcode),
    (64, '64 SKU o código de barras con espacios',        a.codigo_espacios),
    (70, '70 tax_mode inclusive',                         a.inclusive),
    (71, '71 tax_mode exclusive',                         a.exclusive),
    (74, '74 Activos marcados bebida',                    a.bebidas),
    (75, '75 Activos inventariables',                     a.inventariables),
    (76, '76 Activos apagados por stock (auto-86)',       a.auto86)
  ) v(orden, metrica, valor)

  union all
  select a.negocio, v.orden, v.metrica, v.valor::text
  from agg_area a
  cross join lateral (values
    (81, '81 Activos con área (print_area_code) inexistente o apagada', a.area_inexistente),
    (82, '82 Activos SIN área en menu_item_print_areas',                a.sin_nm),
    (83, '83 Activos con print_area_code distinto a sus áreas',         a.nm_distinto)
  ) v(orden, metrica, valor)

  union all
  select b.negocio, v.orden, v.metrica,
         coalesce((select count(*) || ' grupos / ' || coalesce(sum(d.n), 0) || ' filas'
                   from dup d where d.negocio = b.negocio and d.tipo = v.tipo), '0')
  from biz b
  cross join (values
    (16, '16 Activos con NOMBRE repetido',       'nombre'),
    (61, '61 Activos con SKU repetido',          'sku'),
    (63, '63 Activos con código de barras repetido', 'barcode'),
    (23, '23 Categorías con nombre repetido',    'categoria')
  ) v(orden, metrica, tipo)

  union all
  select b.negocio, v.orden, v.metrica, v.valor::text
  from biz b
  cross join lateral (values
    (20, '20 Categorías (total)',
         (select count(*) from cat where cat.negocio = b.negocio)),
    (21, '21 Categorías activas',
         (select count(*) from cat where cat.negocio = b.negocio and cat.is_active)),
    (22, '22 Categorías activas SIN productos activos',
         (select count(*) from cat where cat.negocio = b.negocio and cat.is_active
                                     and cat.activos = 0)),
    (24, '24 Categorías INACTIVAS con productos activos',
         (select count(*) from cat where cat.negocio = b.negocio and not cat.is_active
                                     and cat.activos > 0)),
    (90, '90 Grupos de modificadores',
         (select count(*) from public.modifier_groups g
          join biz bb on bb.id = g.business_id where bb.negocio = b.negocio)),
    (91, '91 Activos con modificadores',
         (select count(distinct y.menu_item_id) from public.menu_item_groups y
          join p on p.id = y.menu_item_id
          where p.negocio = b.negocio and p.is_active))
  ) v(orden, metrica, valor)

  union all
  select b.negocio, 72, '72 Vendido por (activos)',
         coalesce((select string_agg(s.sold_by || ' ' || s.n, ' · ' order by s.n desc)
                   from (select sold_by, count(*) as n from p
                         where p.negocio = b.negocio and p.is_active
                         group by sold_by) s), '—')
  from biz b
  union all
  select b.negocio, 73, '73 item_type (activos)',
         coalesce((select string_agg(s.t || ' ' || s.n, ' · ' order by s.n desc)
                   from (select coalesce(p.j->>'item_type', '(sin columna)') as t,
                                count(*) as n
                         from p where p.negocio = b.negocio and p.is_active
                         group by 1) s), '—')
  from biz b
  union all
  select b.negocio, 80, '80 Áreas de comanda (code · activa · productos N:M)',
         coalesce((select string_agg(pa.code || ' «' || pa.name || '» '
                                     || case when pa.is_active then 'sí' else 'NO' end
                                     || ' · ' || (select count(*)
                                                  from public.menu_item_print_areas x
                                                  where x.print_area_id = pa.id),
                                     ' | ' order by pa.code)
                   from pa where pa.negocio = b.negocio), 'ninguna')
  from biz b
  union all
  select b.negocio, 84, '84 Activos por print_area_code',
         coalesce((select string_agg(s.code || ' ' || s.n, ' · ' order by s.n desc)
                   from (select coalesce(p2.area_code, '(vacío)') as code, count(*) as n
                         from p2 where p2.negocio = b.negocio and p2.is_active
                         group by 1) s), '—')
  from biz b
)
select metrica,
       coalesce(max(valor) filter (where negocio = 'FOOD SHOP'), '0') as food_shop,
       coalesce(max(valor) filter (where negocio = 'GASTROBAR'), '0') as gastrobar
from m
group by orden, metrica
order by orden;
