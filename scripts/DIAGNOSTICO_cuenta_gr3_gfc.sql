-- =============================================================================
-- DIAGNÓSTICO (solo lectura): ¿la cuenta de GR3 sigue abierta EN EL SERVIDOR?
--
-- Contexto (2026-11-10): la caja tiene RD$ 3,991.00 cobrados en 4 subcuentas
-- de GR3 (C2, C3, C4, C5) que Inicio no cuenta porque la orden seguía abierta
-- con la subcuenta C6 (RD$ 192.00) pendiente. Esto muestra su estado actual.
--
-- Un solo resultado (el SQL Editor solo muestra el último):
--   1 ORDEN      cada orden de GR3 abierta o creada en las últimas 36 h:
--                si está abierta, si la mesa sigue ocupada, vendido y cobrado
--   2 SUBCUENTA  sus subcuentas: pagada o PENDIENTE, total y cobrado
--   3 PENDIENTE  productos de órdenes abiertas que no están en una subcuenta
--                pagada (lo que falta cobrar)
-- Horas en hora RD.
-- =============================================================================

with biz as (
  select b.id
  from public.businesses b
  where b.business_name ilike 'GFC%'
    and coalesce(b.branch_name, '') ilike '%principal%'
),
ordenes as (
  select o.id, o.created_at, o.closed_at, o.status_ext::text as estado,
         ts.closed_at as mesa_liberada, coalesce(dt.label, dt.code) as mesa
  from public.orders o
  join public.table_sessions ts on ts.id = o.session_id
  join biz on biz.id = ts.business_id
  join public.dining_tables dt on dt.id = ts.table_id
  where (dt.label ilike 'GR3' or dt.code ilike 'GR3')
    and (o.closed_at is null or o.created_at >= now() - interval '36 hours')
),
cobros as (
  select p.order_id, p.check_id, p.amount - coalesce(p.change_amount, 0) as neto
  from public.payments p
  where p.order_id in (select id from ordenes)
    and p.status not in ('void', 'cancelled')
)
select
  '1 ORDEN' as seccion,
  (o.created_at at time zone 'America/Santo_Domingo')::timestamp(0) as hora,
  o.mesa,
  'orden ' || o.estado
    || case when o.closed_at is null then ' · ABIERTA'
            else ' · cerrada ' || to_char(o.closed_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI') end
    || case when o.mesa_liberada is null then ' · mesa ocupada'
            else ' · mesa liberada ' || to_char(o.mesa_liberada at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI') end
    as detalle,
  v.vendido as monto,
  'cobrado ' || p.cobrado || ' · falta ' || (v.vendido - p.cobrado) as estado,
  o.id as orden
from ordenes o
cross join lateral (
  select round(coalesce(sum(i.subtotal + i.tax - coalesce(i.discounts, 0)), 0)::numeric, 2) as vendido
  from public.order_items i
  where i.order_id = o.id and i.status::text <> 'void'
) v
cross join lateral (
  select round(coalesce(sum(c.neto), 0)::numeric, 2) as cobrado
  from cobros c
  where c.order_id = o.id
) p

union all

select
  '2 SUBCUENTA',
  ((to_jsonb(c) ->> 'closed_at')::timestamptz at time zone 'America/Santo_Domingo')::timestamp(0),
  null,
  'subcuenta ' || coalesce(c.label, c.position::text),
  round(coalesce(c.total, 0)::numeric, 2),
  case when coalesce(c.is_closed, false) then 'pagada' else 'PENDIENTE' end
    || ' · cobrado '
    || (select round(coalesce(sum(p.neto), 0)::numeric, 2) from cobros p where p.check_id = c.id),
  c.order_id
from public.order_checks c
where c.order_id in (select id from ordenes)

union all

select
  '3 PENDIENTE',
  (i.created_at at time zone 'America/Santo_Domingo')::timestamp(0),
  null,
  trim_scale(i.qty)::text || ' x ' || coalesce(i.product_name, 'Producto')
    || coalesce(' · subcuenta ' || oc.label, ' · sin subcuenta'),
  round((i.subtotal + i.tax - coalesce(i.discounts, 0))::numeric, 2),
  'ítem ' || i.status::text,
  i.order_id
from public.order_items i
left join public.order_checks oc on oc.id = i.check_id
where i.order_id in (select id from ordenes where closed_at is null)
  and i.status::text <> 'void'
  and not coalesce(oc.is_closed, false)

order by 1, 2;
