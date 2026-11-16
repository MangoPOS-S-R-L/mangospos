-- ============================================================================
-- Sophisticated Management — INVENTARIABLES QUE NO SALEN EN INSUMOS (solo lectura)
--   FOOD SHOP  f054fbc2-3fb7-4e34-a020-11341ff11d84
--   GASTROBAR  af2ec2e7-2cdd-4583-bf5a-7e7476173b72
--
-- Reporte 08-nov: «está inventariable pero no sale como insumo, ej. CORONA».
-- Un producto inventariable descuenta de UN insumo:
--   - producto terminado: menu_items.inventory_item_id (enlace directo);
--   - receta: los insumos de recipe_ingredients.
-- Al marcar «Inventariable», fn_menu_item_set_inventory_tracked BUSCA un
-- insumo del negocio con el mismo SKU o el mismo nombre y, si lo encuentra,
-- lo ENLAZA en vez de crear uno nuevo. Con SKU repetidos (códigos cortados a
-- 11 dígitos) un producto puede quedar colgado del insumo de OTRO producto.
--
-- No escribe nada. Pegar TODO el archivo en el SQL Editor. Sale UNA tabla:
--   0 Resumen por negocio (activos inventariables).
--   1 Todo lo que se llame CORONA: productos (con su insumo) e insumos.
--   2 Problemas, máx. 150 por negocio y tipo:
--       SIN INSUMO · INSUMO BORRADO/AJENO · INSUMO APAGADO ·
--       INSUMO COMPARTIDO (varios productos descuentan del mismo) ·
--       NOMBRE DISTINTO (el insumo se llama distinto que el producto;
--       aparte los que solo cambiaron por el renombre del 08-nov).
-- ============================================================================

set max_parallel_workers_per_gather = 0;

with
biz(negocio, id) as (
  values ('FOOD SHOP', 'f054fbc2-3fb7-4e34-a020-11341ff11d84'::uuid),
         ('GASTROBAR', 'af2ec2e7-2cdd-4583-bf5a-7e7476173b72'::uuid)
),
mi as materialized (
  select b.negocio, m.id, m.business_id, m.name, m.sku, m.barcode, m.is_active,
         coalesce((to_jsonb(m)->>'is_inventory_tracked')::boolean, false) as tracked,
         nullif(to_jsonb(m)->>'inventory_item_id', '')::uuid as inv_id,
         regexp_replace(translate(lower(m.name), 'áéíóúüñ', 'aeiouun'),
                        '[^a-z0-9]+', '', 'g') as k
  from public.menu_items m
  join biz b on b.id = m.business_id
),
ii as materialized (
  select i.id, i.business_id, i.name, i.sku, i.is_active,
         regexp_replace(translate(lower(i.name), 'áéíóúüñ', 'aeiouun'),
                        '[^a-z0-9]+', '', 'g') as k,
         (select coalesce(sum(s.quantity), 0)
          from public.inventory_stock s
          join public.warehouses w on w.id = s.warehouse_id and coalesce(w.is_active, true)
          where s.item_id = i.id) as stock
  from public.inventory_items i
  where i.business_id in (select id from biz)
     or i.id in (select inv_id from mi where inv_id is not null)
),
rec as materialized (
  select r.menu_item_id, ri.inventory_item_id, ri.quantity
  from public.recipes r
  join public.recipe_ingredients ri on ri.recipe_id = r.id
  where r.menu_item_id in (select id from mi)
),
-- Cuántos productos del mismo negocio cuelgan del mismo insumo directo.
uso as (
  select inv_id, count(*) as n,
         string_agg(name, ' / ' order by name) as productos
  from mi
  where inv_id is not null and is_active
  group by inv_id
),
-- Nombre anterior al 08-nov (si los scripts de normalización lo renombraron).
previo as (
  select distinct on (ref_id) ref_id, datos->>'name' as nombre
  from (
    select ref_id, corrida, datos from public.zz_backup_catalogo_sophisticated_20261108
    where tipo = 'menu_item'
    union all
    select ref_id, corrida, datos from public.zz_backup_igualar_sophisticated_20261108
    where tipo = 'menu_item'
  ) x
  order by ref_id, corrida
),
diag as materialized (
  select m.negocio, m.id, m.name, m.sku, m.barcode, m.tracked, m.is_active,
         i.name as inv_name, i.is_active as inv_activo, i.business_id as inv_biz,
         i.stock, u.n as n_uso, u.productos as uso_productos,
         exists (select 1 from rec where rec.menu_item_id = m.id) as tiene_receta,
         case
           when not exists (select 1 from rec where rec.menu_item_id = m.id)
                and m.inv_id is null                                  then 'SIN INSUMO'
           when m.inv_id is not null
                and (i.id is null or i.business_id <> m.business_id)  then 'INSUMO BORRADO O AJENO'
           when m.inv_id is not null and i.is_active = false          then 'INSUMO APAGADO'
           when coalesce(u.n, 0) > 1                                  then 'INSUMO COMPARTIDO'
           when m.inv_id is not null and i.k <> m.k
                and i.k = regexp_replace(translate(lower(coalesce(pv.nombre, '')),
                                         'áéíóúüñ', 'aeiouun'), '[^a-z0-9]+', '', 'g')
                                                                      then 'NOMBRE DISTINTO (renombre 08-nov)'
           when m.inv_id is not null and i.k <> m.k                   then 'NOMBRE DISTINTO'
           else 'OK'
         end as problema
  from mi m
  left join ii i on i.id = m.inv_id
  left join uso u on u.inv_id = m.inv_id
  left join previo pv on pv.ref_id = m.id
  where m.tracked and m.is_active
),
r(negocio, orden, seccion, total, producto, detalle) as (
  select b.negocio, 0, '0 Resumen', null::bigint, v.n || '. ' || v.metrica, v.valor::text
  from biz b
  cross join lateral (values
    (1, 'Activos inventariables',
        (select count(*) from diag d where d.negocio = b.negocio)),
    (2, 'OK (insumo propio, activo, mismo nombre) o con receta',
        (select count(*) from diag d where d.negocio = b.negocio and d.problema = 'OK')),
    (3, 'SIN INSUMO',
        (select count(*) from diag d where d.negocio = b.negocio and d.problema = 'SIN INSUMO')),
    (4, 'INSUMO BORRADO O AJENO',
        (select count(*) from diag d where d.negocio = b.negocio and d.problema = 'INSUMO BORRADO O AJENO')),
    (5, 'INSUMO APAGADO',
        (select count(*) from diag d where d.negocio = b.negocio and d.problema = 'INSUMO APAGADO')),
    (6, 'INSUMO COMPARTIDO',
        (select count(*) from diag d where d.negocio = b.negocio and d.problema = 'INSUMO COMPARTIDO')),
    (7, 'NOMBRE DISTINTO (renombre 08-nov)',
        (select count(*) from diag d where d.negocio = b.negocio and d.problema = 'NOMBRE DISTINTO (renombre 08-nov)')),
    (8, 'NOMBRE DISTINTO',
        (select count(*) from diag d where d.negocio = b.negocio and d.problema = 'NOMBRE DISTINTO')),
    (9, 'Activos NO inventariables',
        (select count(*) from mi m where m.negocio = b.negocio and m.is_active and not m.tracked))
  ) v(n, metrica, valor)

  union all
  select m.negocio, 1, '1 CORONA · producto', null::bigint, m.name,
         format('activo=%s · inventariable=%s · sku=%s · barcode=%s · insumo directo=%s%s · receta=%s · problema=%s',
                m.is_active, m.tracked, coalesce(m.sku, '—'), coalesce(m.barcode, '—'),
                coalesce('«' || i.name || '»', 'ninguno'),
                case when i.id is null then ''
                     else format(' (activo=%s, stock=%s, lo usan %s: %s)', i.is_active, i.stock,
                                 coalesce(u.n, 0), coalesce(u.productos, '—')) end,
                coalesce((select string_agg(x.name || ' ×' || rec.quantity, ', ')
                          from rec join ii x on x.id = rec.inventory_item_id
                          where rec.menu_item_id = m.id), 'no'),
                coalesce((select d.problema from diag d where d.id = m.id), '—'))
  from mi m
  left join ii i on i.id = m.inv_id
  left join uso u on u.inv_id = m.inv_id
  where m.k like '%corona%'

  union all
  select b.negocio, 1, '1 CORONA · insumo', null::bigint, i.name,
         format('activo=%s · sku=%s · stock=%s · productos enlazados: %s',
                i.is_active, coalesce(i.sku, '—'), i.stock,
                coalesce((select string_agg(m.name, ' / ') from mi m where m.inv_id = i.id), 'ninguno'))
  from ii i
  join biz b on b.id = i.business_id
  where i.k like '%corona%'

  union all
  select d.negocio, 2, '2 ' || d.problema, count(*) over (partition by d.negocio, d.problema),
         d.name,
         case d.problema
           when 'SIN INSUMO' then format('sku=%s · no tiene insumo ni receta: no descuenta nada', coalesce(d.sku, '—'))
           when 'INSUMO BORRADO O AJENO' then 'el insumo enlazado no existe o es de otro negocio'
           when 'INSUMO APAGADO' then format('insumo «%s» apagado · stock=%s', d.inv_name, d.stock)
           when 'INSUMO COMPARTIDO' then format('insumo «%s» (stock=%s) lo usan %s: %s',
                                               d.inv_name, d.stock, d.n_uso, d.uso_productos)
           else format('insumo «%s» · sku=%s · stock=%s', d.inv_name, coalesce(d.sku, '—'), d.stock)
         end
  from diag d
  where d.problema <> 'OK'
)
select negocio, seccion, total, producto, detalle
from (select r.*, row_number() over (partition by negocio, orden, seccion order by producto) as rn
      from r) x
where orden < 2 or rn <= 150
order by negocio, orden, seccion, producto;
