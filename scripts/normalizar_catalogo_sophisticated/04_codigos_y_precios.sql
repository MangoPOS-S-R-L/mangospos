-- ============================================================================
-- Sophisticated Management — DIAGNÓSTICO DEL CATÁLOGO (4): CÓDIGOS Y PRECIOS
--   FOOD SHOP  f054fbc2-3fb7-4e34-a020-11341ff11d84
--   GASTROBAR  af2ec2e7-2cdd-4583-bf5a-7e7476173b72  (EL ENCUENTRO GASTROBAR)
--
-- SOLO LECTURA: no tiene INSERT, UPDATE ni DELETE.
-- Pegar TODO el archivo en el SQL Editor y ejecutar. Devuelve UNA tabla.
--
-- Por qué: los códigos repetidos de 02 tienen casi todos 11 dígitos
-- (07235927511, 74601995907…). Un EAN-13 tiene 13 y un UPC-A 12. Si la carga
-- cortó los 2 últimos dígitos, los sabores de una misma marca quedan con el
-- mismo código, y la pistola (que manda los 13) no encuentra ninguno.
-- Secciones:
--   1 largo del código de barras (activos): cuántos y 3 ejemplos por largo
--   2 SKU igual al código de barras (activos)
--   3 precio menor a $10 (activos): posibles precios de relleno ($1.00)
-- ============================================================================

with
biz(negocio, id) as (
  values ('FOOD SHOP', 'f054fbc2-3fb7-4e34-a020-11341ff11d84'::uuid),
         ('GASTROBAR', 'af2ec2e7-2cdd-4583-bf5a-7e7476173b72'::uuid)
),
p as materialized (
  select b.negocio, mi.name, mi.price, mi.is_active,
         nullif(btrim(mi.sku), '')     as sku,
         nullif(btrim(mi.barcode), '') as barcode,
         c.name as cat_name
  from public.menu_items mi
  join biz b on b.id = mi.business_id
  left join public.categories c on c.id = mi.category_id
  where mi.is_active
),
largo as (
  select negocio,
         case when barcode is null then '(sin código)'
              when barcode ~ '^[0-9]+$' then lpad(length(barcode)::text, 2, '0') || ' dígitos'
              else 'con letras o signos' end as tipo,
         barcode, name
  from p
),
r(negocio, orden, seccion, total, item, detalle) as (
  select l.negocio, 1, '1 Largo del código de barras', count(*), l.tipo,
         coalesce((array_agg(l.barcode || ' ' || l.name order by l.name)
                   filter (where l.barcode is not null))[1:3]::text, '—')
  from largo l
  group by l.negocio, l.tipo

  union all
  select p.negocio, 2, '2 SKU igual al código de barras', count(*), 'activos',
         format('de %s activos con código de barras',
                count(*) filter (where p.barcode is not null))
  from p
  where p.sku = p.barcode
  group by p.negocio

  union all
  select p.negocio, 3, '3 Precio menor a $10',
         count(*) over (partition by p.negocio), p.name,
         format('$%s · categoría %s · código %s',
                p.price, coalesce(p.cat_name, '—'), coalesce(p.barcode, '—'))
  from p
  where p.price > 0 and p.price < 10
)
select negocio, seccion, total, item, detalle
from (select r.*, row_number() over (partition by negocio, orden order by item) as rn
      from r) x
where rn <= 80
order by negocio, orden, item;
