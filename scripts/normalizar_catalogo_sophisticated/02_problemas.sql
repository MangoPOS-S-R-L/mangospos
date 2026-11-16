-- ============================================================================
-- Sophisticated Management — DIAGNÓSTICO DEL CATÁLOGO (2 de 3): PROBLEMAS
--   FOOD SHOP  f054fbc2-3fb7-4e34-a020-11341ff11d84
--   GASTROBAR  af2ec2e7-2cdd-4583-bf5a-7e7476173b72  (EL ENCUENTRO GASTROBAR)
--
-- SOLO LECTURA: no tiene INSERT, UPDATE ni DELETE.
-- Pegar TODO el archivo en el SQL Editor y ejecutar. Devuelve UNA tabla con
-- ejemplos de cada problema: máximo 80 por problema y negocio. La columna
-- «total» dice cuántos hay en realidad.
--
-- Problemas:
--    1 nombre repetido (activos)          8 precio 0 (activos)
--    2 SKU repetido (activos)             9 costo mayor que precio
--    3 código de barras repetido         10 área inexistente o apagada
--    4 categoría con nombre repetido     11 sin área en menu_item_print_areas
--    5 categoría activa vacía            12 print_area_code distinto a sus áreas
--    6 categoría inactiva con activos    13 nombre con espacios sobrantes
--    7 sin categoría o categoría ajena   14 inactivo que vendió en 90 días
-- «Clave» de nombre = minúsculas, sin acentos, solo letras y números.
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
  select b.negocio, a.id, a.code, a.is_active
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
         mi.sku, mi.barcode, mi.is_active, mi.category_id,
         to_jsonb(mi)->>'print_area_code' as area_code,
         c.name as cat_name,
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
cat as materialized (
  select b.negocio, c.id, c.name, c.position, c.is_active,
         regexp_replace(
           translate(lower(c.name), 'áéíóúüñàèìòùÁÉÍÓÚÜÑÀÈÌÒÙ',
                                    'aeiouunaeiouaeiouunaeiou'),
           '[^a-z0-9]+', '', 'g') as clave,
         (select count(*) from p where p.category_id = c.id and p.is_active) as activos
  from public.categories c
  join biz b on b.id = c.business_id
),
prob(negocio, orden, problema, item, detalle) as (
  select p.negocio, 1, '01 Nombre repetido (activos)', min(p.name),
         format('%s filas · nombres: %s · precios: %s · categorías: %s · con ventas: %s · ids: %s',
                count(*),
                string_agg(distinct p.name, ' / '),
                string_agg(distinct p.price::text, ' / '),
                string_agg(distinct coalesce(p.cat_name, '—'), ' / '),
                count(*) filter (where p.con_ventas),
                string_agg(left(p.id::text, 8), ',' order by p.id))
  from p
  where p.is_active and p.clave <> ''
  group by p.negocio, p.clave
  having count(*) > 1

  union all
  select p.negocio, 2, '02 SKU repetido (activos)', btrim(p.sku),
         format('%s filas · %s', count(*),
                string_agg(p.name || ' $' || p.price, ' / ' order by p.name))
  from p
  where p.is_active and nullif(btrim(p.sku), '') is not null
  group by p.negocio, btrim(p.sku)
  having count(*) > 1

  union all
  select p.negocio, 3, '03 Código de barras repetido (activos)', btrim(p.barcode),
         format('%s filas · %s', count(*),
                string_agg(p.name || ' $' || p.price, ' / ' order by p.name))
  from p
  where p.is_active and nullif(btrim(p.barcode), '') is not null
  group by p.negocio, btrim(p.barcode)
  having count(*) > 1

  union all
  select cat.negocio, 4, '04 Categoría con nombre repetido', min(cat.name),
         format('%s categorías · %s', count(*),
                string_agg(cat.name
                           || case when cat.is_active then '' else ' (inactiva)' end
                           || ' → ' || cat.activos || ' activos',
                           ' / ' order by cat.name))
  from cat
  where cat.clave <> ''
  group by cat.negocio, cat.clave
  having count(*) > 1

  union all
  select cat.negocio, 5, '05 Categoría activa SIN productos activos', cat.name,
         format('posición %s · productos inactivos: %s', cat.position,
                (select count(*) from p where p.category_id = cat.id and not p.is_active))
  from cat
  where cat.is_active and cat.activos = 0

  union all
  select cat.negocio, 6, '06 Categoría INACTIVA con productos activos', cat.name,
         format('%s productos activos quedan escondidos o sueltos', cat.activos)
  from cat
  where not cat.is_active and cat.activos > 0

  union all
  select p.negocio, 7, '07 Sin categoría o categoría de otro negocio', p.name,
         format('$%s · activo=%s · %s', p.price, p.is_active,
                case when p.category_id is null then 'sin categoría'
                     when p.cat_business_id is null then 'categoría borrada'
                     else 'categoría de OTRO negocio: ' || p.cat_name end)
  from p
  where (p.is_active and p.category_id is null)
     or (p.category_id is not null
         and (p.cat_business_id is null or p.cat_business_id <> p.business_id))

  union all
  select p.negocio, 8, '08 Precio 0 (activos)', p.name,
         format('$%s · categoría %s · ventas 90 días: %s',
                coalesce(p.price::text, 'NULL'), coalesce(p.cat_name, '—'), p.lineas_90d)
  from p
  where p.is_active and coalesce(p.price, 0) <= 0

  union all
  select p.negocio, 9, '09 Costo MAYOR que precio (activos)', p.name,
         format('precio $%s · costo $%s · categoría %s',
                p.price, p.cost, coalesce(p.cat_name, '—'))
  from p
  where p.is_active and p.price > 0 and p.cost > p.price

  union all
  select p.negocio, 10, '10 Área inexistente o apagada (activos)', p.name,
         format('print_area_code=%s · categoría %s',
                coalesce(p.area_code, '(vacío)'), coalesce(p.cat_name, '—'))
  from p
  where p.is_active
    and not exists (select 1 from pa where pa.negocio = p.negocio and pa.is_active
                    and pa.code = p.area_code)

  union all
  select p.negocio, 11, '11 Sin área en menu_item_print_areas (activos)', p.name,
         format('print_area_code=%s · categoría %s',
                coalesce(p.area_code, '(vacío)'), coalesce(p.cat_name, '—'))
  from p
  where p.is_active
    and not exists (select 1 from nm where nm.menu_item_id = p.id)

  union all
  select p.negocio, 12, '12 print_area_code distinto a sus áreas (activos)', p.name,
         format('print_area_code=%s · áreas N:M=%s',
                coalesce(p.area_code, '(vacío)'),
                (select string_agg(nm.code, ',' order by nm.code)
                 from nm where nm.menu_item_id = p.id))
  from p
  where p.is_active
    and exists (select 1 from nm where nm.menu_item_id = p.id)
    and not exists (select 1 from nm where nm.menu_item_id = p.id
                    and nm.code = p.area_code)

  union all
  select p.negocio, 13, '13 Nombre con espacios sobrantes', '«' || p.name || '»',
         format('activo=%s · quedaría «%s»', p.is_active,
                btrim(regexp_replace(p.name, '\s+', ' ', 'g')))
  from p
  where p.name <> btrim(regexp_replace(p.name, '\s+', ' ', 'g'))

  union all
  select p.negocio, 14, '14 INACTIVO que vendió en los últimos 90 días', p.name,
         format('$%s · líneas en 90 días: %s · categoría %s',
                p.price, p.lineas_90d, coalesce(p.cat_name, '—'))
  from p
  where not p.is_active and p.lineas_90d > 0
),
numerado as (
  select prob.*,
         count(*) over (partition by negocio, orden) as total,
         row_number() over (partition by negocio, orden order by item) as rn
  from prob
)
select negocio, problema, total, item, detalle
from numerado
where rn <= 80
order by negocio, orden, item;
