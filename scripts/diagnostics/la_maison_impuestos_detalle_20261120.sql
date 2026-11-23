-- =============================================================================
-- LA MAISON FRANCAISE — detalle antes del cambio a exclusivo (SOLO LECTURA)
-- · 20-nov-2026 · negocio d15b231d-ff9d-43c3-b467-f4a06f2a56d4
-- =============================================================================
-- La consulta general (la_maison_impuestos_20261120.sql) dio:
--   · 36 productos a los que les falta algún impuesto activo: 34 sin ninguno
--     y 2 con LEY pero sin ITBIS (¿exentos a propósito, como el agua?);
--   · 4 mesas abiertas con productos, la más vieja del 07/07/2026.
-- Esta consulta lista los dos grupos para decidir antes de correr el cambio.
-- No escribe nada. Pegar COMPLETO en el SQL Editor: es UNA sola tabla.
--   seccion 1 = productos a los que les falta algún impuesto activo
--   seccion 2 = mesas abiertas con productos
-- =============================================================================

with prod as (
  select i.id, i.name, i.price, i.tax_mode, i.is_active,
         coalesce(c.name, '(sin categoría)') as categoria,
         coalesce((select string_agg(t.name, ' + ' order by t.name)
                   from public.menu_item_taxes x
                   join public.taxes t on t.id = x.tax_id and t.is_active
                   where x.item_id = i.id), '—') as tiene,
         (select string_agg(t.name, ' + ' order by t.name)
          from public.taxes t
          where t.business_id = i.business_id and t.is_active
            and not exists (select 1 from public.menu_item_taxes x
                            where x.item_id = i.id and x.tax_id = t.id)) as falta,
         (select count(*) from public.order_items oi
          where oi.product_id = i.id
            and oi.created_at >= now() - interval '90 days'
            and oi.status::text is distinct from 'void') as vendidos_90d
  from public.menu_items i
  left join public.categories c on c.id = i.category_id
  where i.business_id = 'd15b231d-ff9d-43c3-b467-f4a06f2a56d4'::uuid
),
mesa as (
  select o.id, dt.code as mesa, o.status_ext::text as estado, o.created_at,
         count(oi.id) as items,
         sum(oi.total) as total,
         max(oi.created_at) as ultimo_item
  from public.orders o
  join public.order_items oi on oi.order_id = o.id
                            and oi.status::text is distinct from 'void'
  join public.menu_items mi on mi.id = oi.product_id
                           and mi.business_id = 'd15b231d-ff9d-43c3-b467-f4a06f2a56d4'::uuid
  left join public.table_sessions ts on ts.id = o.session_id
  left join public.dining_tables dt on dt.id = ts.table_id
  where o.status_ext::text in ('open', 'sent_to_kitchen', 'partially_paid')
  group by o.id, dt.code, o.status_ext, o.created_at
)
select seccion, nombre, a, b, c, d from (
  select 1 as seccion, p.name as nombre,
         'categoría: ' || p.categoria
           || case when p.is_active then '' else ' · INACTIVO' end as a,
         'precio ' || to_char(p.price, 'FM999,990.00') || ' · ' || p.tax_mode as b,
         'tiene: ' || p.tiene || ' · falta: ' || p.falta as c,
         'vendidos 90 días: ' || p.vendidos_90d as d,
         p.categoria as k1, p.name as k2
  from prod p
  where p.falta is not null

  union all
  select 2, coalesce(m.mesa, '(sin mesa)') || ' · ' || left(m.id::text, 8),
         'abierta: ' || to_char(m.created_at at time zone 'America/Santo_Domingo', 'DD/MM/YYYY HH24:MI'),
         'estado: ' || m.estado,
         m.items || ' ítems · total ' || to_char(m.total, 'FM999,990.00'),
         'último ítem: ' || to_char(m.ultimo_item at time zone 'America/Santo_Domingo', 'DD/MM/YYYY HH24:MI'),
         to_char(m.created_at, 'YYYYMMDDHH24MISS'), m.id::text
  from mesa m
) r
order by seccion, k1, k2;
