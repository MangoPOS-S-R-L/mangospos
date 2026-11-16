-- ============================================================================
-- Sophisticated Management — DIAGNÓSTICO DEL CATÁLOGO (3 de 3): CRUCE
--   FOOD SHOP  f054fbc2-3fb7-4e34-a020-11341ff11d84
--   GASTROBAR  af2ec2e7-2cdd-4583-bf5a-7e7476173b72  (EL ENCUENTRO GASTROBAR)
--
-- SOLO LECTURA: no tiene INSERT, UPDATE ni DELETE.
-- Pegar TODO el archivo en el SQL Editor y ejecutar. Devuelve UNA tabla que
-- compara los productos ACTIVOS de un negocio con los del otro, emparejados
-- por «clave» de nombre (minúsculas, sin acentos, solo letras y números).
--
-- Secciones:
--   0 resumen (conteos)
--   1 categorías de los dos lados (todas)
--   2 mismo producto, precio distinto        (máx. 150)
--   3 mismo producto, otra categoría         (máx. 100)
--   4 mismo producto, otro tax_mode          (máx. 50)
--   5 mismo producto, otro print_area_code   (máx. 100)
--   6 solo en FOOD SHOP                      (máx. 100, los más vendidos)
--   7 solo en GASTROBAR                      (máx. 100, los más vendidos)
-- La columna «total» dice cuántos hay en realidad en cada sección.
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
cat as materialized (
  select b.negocio, c.id, c.name, c.is_active,
         regexp_replace(
           translate(lower(c.name), 'áéíóúüñàèìòùÁÉÍÓÚÜÑÀÈÌÒÙ',
                                    'aeiouunaeiouaeiouunaeiou'),
           '[^a-z0-9]+', '', 'g') as clave
  from public.categories c
  join biz b on b.id = c.business_id
),
p as materialized (
  select b.negocio, mi.id, mi.name, mi.price, mi.tax_mode, mi.category_id,
         coalesce(to_jsonb(mi)->>'print_area_code', '(vacío)') as area_code,
         coalesce(c.name, '(sin categoría)') as cat_name,
         coalesce(c.clave, '') as cat_clave,
         regexp_replace(
           translate(lower(mi.name), 'áéíóúüñàèìòùÁÉÍÓÚÜÑÀÈÌÒÙ',
                                     'aeiouunaeiouaeiouunaeiou'),
           '[^a-z0-9]+', '', 'g') as clave,
         coalesce(v.lineas_90d, 0) as lineas_90d
  from public.menu_items mi
  join biz b on b.id = mi.business_id
  left join cat c on c.id = mi.category_id
  left join ventas v on v.product_id = mi.id
  where mi.is_active
),
pk as materialized (
  select negocio, clave,
         min(name) as nombre,
         count(*) as filas,
         string_agg(distinct price::text, ' / ') as precios,
         string_agg(distinct cat_name, ' / ')     as categorias,
         string_agg(distinct cat_clave, '/')      as cat_claves,
         string_agg(distinct tax_mode, ' / ')     as tax_modes,
         string_agg(distinct area_code, ' / ')    as areas,
         sum(lineas_90d)                          as lineas_90d
  from p
  where clave <> ''
  group by negocio, clave
),
x as materialized (
  select coalesce(f.clave, g.clave) as clave,
         coalesce(f.nombre, g.nombre) as nombre,
         f.clave is not null as en_fs, g.clave is not null as en_gb,
         f.precios as fs_precios, g.precios as gb_precios,
         f.categorias as fs_cat, g.categorias as gb_cat,
         f.cat_claves as fs_cat_clave, g.cat_claves as gb_cat_clave,
         f.tax_modes as fs_tax, g.tax_modes as gb_tax,
         f.areas as fs_area, g.areas as gb_area,
         f.lineas_90d as fs_90d, g.lineas_90d as gb_90d
  from (select * from pk where negocio = 'FOOD SHOP') f
  full join (select * from pk where negocio = 'GASTROBAR') g on g.clave = f.clave
),
catn as materialized (
  select cat.negocio, cat.clave, cat.name,
         cat.name || case when cat.is_active then '' else ' (inactiva)' end
           || ': ' || (select count(*) from p where p.category_id = cat.id)
           || ' activos' as resumen
  from cat
),
catx as (
  select coalesce(f.clave, g.clave) as clave,
         coalesce(f.nombres, g.nombres) as nombre,
         f.resumen as fs, g.resumen as gb
  from (select clave, string_agg(name, ' / ' order by name) as nombres,
               string_agg(resumen, ' / ' order by name) as resumen
        from catn where negocio = 'FOOD SHOP' group by clave) f
  full join
       (select clave, string_agg(name, ' / ' order by name) as nombres,
               string_agg(resumen, ' / ' order by name) as resumen
        from catn where negocio = 'GASTROBAR' group by clave) g
    on g.clave = f.clave
),
r(orden, seccion, item, food_shop, gastrobar, orden_item) as (
  select 0, '0 Resumen', v.item, v.fs, v.gb, v.n::text
  from (values
    (1, 'Productos activos (claves distintas)',
        (select count(*) from x where en_fs)::text,
        (select count(*) from x where en_gb)::text),
    (2, 'En los DOS negocios',
        (select count(*) from x where en_fs and en_gb)::text,
        (select count(*) from x where en_fs and en_gb)::text),
    (3, 'Solo en un negocio',
        (select count(*) from x where en_fs and not en_gb)::text,
        (select count(*) from x where en_gb and not en_fs)::text)
  ) v(n, item, fs, gb)

  union all
  select 1, '1 Categoría', c.nombre,
         coalesce(c.fs, '—'), coalesce(c.gb, '—'), c.nombre
  from catx c

  union all
  select 2, '2 Mismo producto, PRECIO distinto', x.nombre,
         x.fs_precios, x.gb_precios, x.nombre
  from x
  where x.en_fs and x.en_gb and x.fs_precios <> x.gb_precios

  union all
  select 3, '3 Mismo producto, OTRA categoría', x.nombre,
         x.fs_cat, x.gb_cat, x.nombre
  from x
  where x.en_fs and x.en_gb and x.fs_cat_clave <> x.gb_cat_clave

  union all
  select 4, '4 Mismo producto, OTRO tax_mode', x.nombre,
         x.fs_tax, x.gb_tax, x.nombre
  from x
  where x.en_fs and x.en_gb and x.fs_tax <> x.gb_tax

  union all
  select 5, '5 Mismo producto, OTRO print_area_code', x.nombre,
         x.fs_area, x.gb_area, x.nombre
  from x
  where x.en_fs and x.en_gb and x.fs_area <> x.gb_area

  union all
  select 6, '6 Solo en FOOD SHOP', x.nombre,
         format('%s · %s · %s ventas en 90 días', x.fs_precios, x.fs_cat, x.fs_90d), '—',
         lpad((999999 - x.fs_90d)::text, 7, '0') || x.nombre
  from x
  where x.en_fs and not x.en_gb

  union all
  select 7, '7 Solo en GASTROBAR', x.nombre,
         '—', format('%s · %s · %s ventas en 90 días', x.gb_precios, x.gb_cat, x.gb_90d),
         lpad((999999 - x.gb_90d)::text, 7, '0') || x.nombre
  from x
  where x.en_gb and not x.en_fs
),
numerado as (
  select r.*,
         count(*) over (partition by orden) as total,
         row_number() over (partition by orden order by orden_item) as rn
  from r
)
select seccion, total, item, food_shop, gastrobar
from numerado
where rn <= case orden when 2 then 150 when 4 then 50 when 1 then 1000 else 100 end
order by orden, rn;
