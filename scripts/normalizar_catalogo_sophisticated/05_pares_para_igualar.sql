-- ============================================================================
-- Sophisticated Management — COMPARADOR ENTRE NEGOCIOS (solo lectura)
--   FOOD SHOP  f054fbc2-3fb7-4e34-a020-11341ff11d84
--   GASTROBAR  af2ec2e7-2cdd-4583-bf5a-7e7476173b72
--
-- No escribe nada. Da lo mismo correrlo antes o después de
-- 10_aplicar_limpieza.sql: compara sin mayúsculas ni acentos, y cuenta la
-- categoría AGUAS del GastroBar como AGUAS Y HIELO (lo que hace la limpieza).
-- Pegar TODO el archivo en el SQL Editor. Devuelve UNA tabla:
--
--   1 «Par probable»: producto ACTIVO que está en un solo negocio y se parece
--     a uno que está solo en el otro (PRESIDENTE REGULAR PEQUEÑA ↔
--     PRESIDENTE REGULAR PQ). Parecido = palabras en común / palabras totales,
--     sin acentos, con PQ = PEQUEÑA, GDE = GRANDE y sin unidades (ML, OZ, L,
--     G) ni palabras sueltas (DE, LA, CON, Y…). Solo pares donde cada uno es
--     el más parecido del otro y el parecido es 0.40 o más. Máx. 400.
--   2 «Mismo nombre, otra categoría»: el mismo producto activo en los dos
--     negocios, en categorías distintas.
--   3 «Categoría solo en un negocio»: categorías activas sin pareja.
-- Las columnas fs_id / gb_id sirven para aplicar después lo que se decida.
-- Nada se cambia solo: revisar y decir qué pares se igualan y con qué nombre.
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
         case k when 'aguas' then 'aguasyhielo' else k end as clave
  from public.categories c
  join biz b on b.id = c.business_id
  cross join lateral (
    select regexp_replace(
             translate(lower(c.name), 'áéíóúüñàèìòùÁÉÍÓÚÜÑÀÈÌÒÙ',
                                      'aeiouunaeiouaeiouunaeiou'),
             '[^a-z0-9]+', '', 'g') as k
  ) x
),
p as materialized (
  select b.negocio, mi.id, mi.name, mi.price,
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
-- Productos que están en UN solo negocio (por clave exacta).
solo as materialized (
  select p.* from p
  where not exists (select 1 from p o
                    where o.clave = p.clave and o.negocio <> p.negocio)
),
tok as materialized (
  select distinct s.negocio, s.id,
         case w when 'pq' then 'pequena' when 'peq' then 'pequena'
                when 'pequeno' then 'pequena' when 'pequenas' then 'pequena'
                when 'gde' then 'grande' when 'grandes' then 'grande'
                when 'lts' then 'lt' when 'litro' then 'lt' when 'litros' then 'lt'
                else w end as w
  from solo s
  cross join lateral regexp_split_to_table(
    btrim(regexp_replace(regexp_replace(regexp_replace(
      translate(lower(s.name), 'áéíóúüñàèìòùÁÉÍÓÚÜÑÀÈÌÒÙ',
                               'aeiouunaeiouaeiouunaeiou'),
      '([0-9])([a-z])', '\1 \2', 'g'),
      '([a-z])([0-9])', '\1 \2', 'g'),
      '[^a-z0-9]+', ' ', 'g')), ' ') as w
  where w <> ''
    and w not in ('de', 'del', 'la', 'las', 'el', 'los', 'con', 'y', 'en', 'a',
                  'ml', 'oz', 'onz', 'l', 'g', 'gr', 'cl', 'lt')
),
n as (
  select negocio, id, count(*) as n_tok from tok group by negocio, id
),
par as materialized (
  select f.id as fs_id, g.id as gb_id,
         count(*) as comunes,
         count(*) filter (where f.w !~ '^[0-9]+$') as comunes_letras
  from tok f
  join tok g on g.w = f.w and g.negocio = 'GASTROBAR'
  where f.negocio = 'FOOD SHOP'
  group by f.id, g.id
),
score as materialized (
  select par.fs_id, par.gb_id,
         round(par.comunes::numeric / (nf.n_tok + ng.n_tok - par.comunes), 2) as parecido
  from par
  join n nf on nf.id = par.fs_id
  join n ng on ng.id = par.gb_id
  where par.comunes_letras > 0
),
mejor as (
  select s.*,
         row_number() over (partition by fs_id order by parecido desc, gb_id) as r_fs,
         row_number() over (partition by gb_id order by parecido desc, fs_id) as r_gb
  from score s
),
-- Mismo nombre en los dos: conjunto de categorías de cada lado.
mismo as (
  select p.negocio, p.clave, min(p.name) as nombre,
         string_agg(distinct p.cat_name, ' / ') as cats,
         array_agg(distinct p.cat_clave order by p.cat_clave) as cat_set,
         string_agg(p.id::text, ',' order by p.id) as ids
  from p
  where exists (select 1 from p o where o.clave = p.clave and o.negocio <> p.negocio)
  group by p.negocio, p.clave
),
catk as (
  select negocio, clave, string_agg(name, ' / ' order by name) as nombres,
         string_agg(id::text, ',' order by id) as ids,
         (select count(*) from p where p.cat_clave = cat.clave
                                   and p.negocio = cat.negocio) as activos
  from cat
  where is_active
  group by negocio, clave
),
r(orden, seccion, parecido, food_shop, gastrobar, fs_id, gb_id, orden_item) as (
  select 1, '1 Par probable', m.parecido,
         format('%s · $%s · %s · %s ventas 90d', f.name, f.price, f.cat_name, f.lineas_90d),
         format('%s · $%s · %s · %s ventas 90d', g.name, g.price, g.cat_name, g.lineas_90d),
         f.id::text, g.id::text,
         lpad((100 - m.parecido * 100)::int::text, 3, '0') || f.name
  from mejor m
  join solo f on f.id = m.fs_id
  join solo g on g.id = m.gb_id
  where m.r_fs = 1 and m.r_gb = 1 and m.parecido >= 0.40

  union all
  select 2, '2 Mismo nombre, otra categoría', null::numeric,
         format('%s · %s', f.nombre, f.cats),
         format('%s · %s', g.nombre, g.cats),
         f.ids, g.ids, f.nombre
  from mismo f
  join mismo g on g.clave = f.clave and g.negocio = 'GASTROBAR'
  where f.negocio = 'FOOD SHOP' and f.cat_set <> g.cat_set

  union all
  select 3, '3 Categoría solo en un negocio', null::numeric,
         case when c.negocio = 'FOOD SHOP'
              then format('%s · %s activos', c.nombres, c.activos) else '—' end,
         case when c.negocio = 'GASTROBAR'
              then format('%s · %s activos', c.nombres, c.activos) else '—' end,
         case when c.negocio = 'FOOD SHOP' then c.ids end,
         case when c.negocio = 'GASTROBAR' then c.ids end,
         c.negocio || c.nombres
  from catk c
  where not exists (select 1 from catk o
                    where o.clave = c.clave and o.negocio <> c.negocio)
)
select seccion, total, parecido, food_shop, gastrobar, fs_id, gb_id
from (select r.*,
             count(*) over (partition by orden) as total,
             row_number() over (partition by orden order by orden_item) as rn
      from r) x
where rn <= 400
order by orden, rn;
