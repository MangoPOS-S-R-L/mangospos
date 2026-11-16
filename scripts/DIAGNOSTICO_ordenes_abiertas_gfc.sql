-- =============================================================================
-- DIAGNÓSTICO (solo lectura): las órdenes ABIERTAS de GFC, una por una.
--
-- Contexto (2026-11-10, DIAGNOSTICO_inicio_vs_caja_gfc.sql): «Por Cobrar»
-- RD$ 120k en ~28 órdenes «activas»; RD$ 119,165.92 son 25 órdenes de días
-- anteriores (la más vieja del 2026-06-27) sin ningún cobro, y hoy hay una
-- orden de RD$ 4,183.00 con RD$ 3,991.00 cobrados (faltan RD$ 192.00).
--
-- Para decidir qué hacer con cada una:
--   * mesa_ocupada = la sesión sigue abierta: el POS la muestra ocupada.
--     Si es false, la mesa se liberó y la orden quedó huérfana.
--   * origen: dine_in (mesa), delivery, self_service…
--   * ultimo_producto: cuándo se le agregó algo por última vez.
-- =============================================================================

with biz as (
  select b.id
  from public.businesses b
  where b.business_name ilike 'GFC%'
    and coalesce(b.branch_name, '') ilike '%principal%'
)
select
  (o.created_at at time zone 'America/Santo_Domingo')::timestamp(0) as creada,
  ts.origin::text as origen,
  coalesce(dt.label, dt.code, '-') as mesa,
  nullif(trim(ts.customer_name), '') as cliente,
  (ts.closed_at is null) as mesa_ocupada,
  (ts.closed_at at time zone 'America/Santo_Domingo')::timestamp(0) as mesa_liberada,
  o.status_ext::text as estado,
  to_jsonb(o) ->> 'review_reason' as en_revision,
  (select count(*) from public.order_items i
    where i.order_id = o.id and i.status::text <> 'void') as productos,
  (select round(coalesce(sum(i.subtotal + i.tax - coalesce(i.discounts, 0)), 0)::numeric, 2)
     from public.order_items i
    where i.order_id = o.id and i.status::text <> 'void') as vendido,
  (select round(coalesce(sum(p.amount - coalesce(p.change_amount, 0)), 0)::numeric, 2)
     from public.payments p
    where p.order_id = o.id and p.status not in ('void', 'cancelled')) as cobrado,
  (select (max(i.created_at) at time zone 'America/Santo_Domingo')::timestamp(0)
     from public.order_items i
    where i.order_id = o.id) as ultimo_producto,
  o.id as orden
from public.orders o
join public.table_sessions ts on ts.id = o.session_id
join biz on biz.id = ts.business_id
left join public.dining_tables dt on dt.id = ts.table_id
where o.closed_at is null
  and o.status_ext::text <> 'void'
  and coalesce(ts.origin::text, '') not in ('quick', 'manual')
order by o.created_at;
