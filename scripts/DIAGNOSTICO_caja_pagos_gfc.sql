-- =============================================================================
-- DIAGNÓSTICO (solo lectura): cada cobro de la caja abierta de GFC y el estado
-- de su orden EN EL SERVIDOR; y, de las órdenes cobradas que siguen abiertas,
-- sus productos y subcuentas.
--
-- Contexto (2026-11-10): Inicio decía ventas del día RD$ 2,198.40 y la caja
-- RD$ 6,189.40. RD$ 3,991.00 son cobros de una orden de GR3 (vale 4,183.00)
-- que en el servidor seguía abierta con la mesa ocupada. El dueño dice que en
-- el POS esas órdenes se cerraron hoy: si aquí salen abiertas, el cierre no
-- llegó al servidor.
--
-- Secciones (un solo resultado; el SQL Editor solo muestra el último):
--   1 PAGO      cada cobro de la caja abierta, con su mesa y si su orden y su
--               mesa están cerradas en el servidor
--   2 PRODUCTO  productos de las órdenes cobradas que siguen abiertas
--   3 SUBCUENTA subcuentas de esas órdenes
-- Horas en hora RD.
-- =============================================================================

with biz as (
  select b.id
  from public.businesses b
  where b.business_name ilike 'GFC%'
    and coalesce(b.branch_name, '') ilike '%principal%'
),
caja as (
  select s.id
  from public.cash_register_sessions s
  join public.cash_registers cr on cr.id = s.cash_register_id
  join biz on biz.id = cr.business_id
  where s.closed_at is null
    and coalesce(s.status, 'open') = 'open'
),
pagos as (
  select p.*, o.closed_at as orden_cerrada, o.status_ext::text as orden_estado,
         ts.closed_at as mesa_liberada, coalesce(dt.label, dt.code, ts.origin::text, '-') as mesa
  from public.payments p
  left join public.orders o on o.id = p.order_id
  left join public.table_sessions ts on ts.id = o.session_id
  left join public.dining_tables dt on dt.id = ts.table_id
  where p.session_id in (select id from caja)
),
abiertas as (
  select distinct order_id from pagos
  where order_id is not null and orden_cerrada is null
)
select
  '1 PAGO' as seccion,
  (p.created_at at time zone 'America/Santo_Domingo')::timestamp(0) as hora,
  p.mesa,
  coalesce(pm.code, pm.name, 'sin método') || ' · ' || p.status
    || coalesce(' · subcuenta ' || oc.label, '') as detalle,
  round((p.amount - coalesce(p.change_amount, 0))::numeric, 2) as monto,
  'orden ' || coalesce(p.orden_estado, 'sin orden')
    || case when p.order_id is null then ''
            when p.orden_cerrada is null then ' · ABIERTA en el servidor'
            else ' · cerrada ' || to_char(p.orden_cerrada at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI') end
    || case when p.order_id is null then ''
            when p.mesa_liberada is null then ' · mesa ocupada'
            else ' · mesa liberada ' || to_char(p.mesa_liberada at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI') end
    as estado,
  p.order_id as orden
from pagos p
left join public.payment_methods pm on pm.id = p.payment_method_id
left join public.order_checks oc on oc.id = p.check_id

union all

select
  '2 PRODUCTO',
  (i.created_at at time zone 'America/Santo_Domingo')::timestamp(0),
  null,
  trim_scale(i.qty)::text || ' x ' || coalesce(i.product_name, 'Producto')
    || coalesce(' · subcuenta ' || oc.label, '')
    || case when coalesce(i.discounts, 0) <> 0 then ' · descuento ' || i.discounts else '' end,
  round((i.subtotal + i.tax - coalesce(i.discounts, 0))::numeric, 2),
  'ítem ' || i.status::text,
  i.order_id
from public.order_items i
left join public.order_checks oc on oc.id = i.check_id
where i.order_id in (select order_id from abiertas)

union all

select
  '3 SUBCUENTA',
  ((to_jsonb(c) ->> 'closed_at')::timestamptz at time zone 'America/Santo_Domingo')::timestamp(0),
  null,
  'subcuenta ' || coalesce(c.label, c.position::text),
  round(coalesce(c.total, 0)::numeric, 2),
  case when coalesce(c.is_closed, false) then 'pagada' else 'pendiente' end,
  c.order_id
from public.order_checks c
where c.order_id in (select order_id from abiertas)

order by 1, 2;
