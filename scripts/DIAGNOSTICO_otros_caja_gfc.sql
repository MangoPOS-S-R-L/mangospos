-- =============================================================================
-- DIAGNÓSTICO (solo lectura): «Otros» RD$ 25,162.80 en la caja de GFC
--
-- Lo que se vio (2026-11-10, ~4:20 PM), app del dueño:
--   * Cierres de Caja → Caja principal (abierta por Gina Taveras):
--     efectivo 4,341.88 · tarjeta 2,717.40 · OTROS 25,162.80 · total 32,222.08.
--   * Inicio: «Otro» RD$ 25,162.80 (89.1 % de las ventas del día).
--   * A las 2:40 PM la misma caja tenía 6,189.40 y NADA en «Otros».
--   * El usuario: «todas las cuentas que se habían dividido se cerraron».
--
-- Cómo cuenta la app del dueño (mango_dashboard,
-- cash_register_data_service.dart:226-271): suma TODO pago de la sesión de caja
-- (payments.session_id) que no esté void/cancelled; si payment_methods.code no
-- es cash/card/transfer, o el pago NO tiene método, va a «Otros».
--
-- Una fila por orden que tiene pagos «Otros» en la(s) caja(s) abierta(s).
-- La columna `veredicto` dice si ese «Otros» es dinero de más (la orden ya
-- estaba cobrada en efectivo/tarjeta) o si completa el cobro.
-- `total_otros_caja` debe dar 25,162.80 (o lo que muestre la caja ahora).
-- =============================================================================

with biz as (
  select b.id
  from public.businesses b
  where b.business_name ilike 'GFC%'
    and coalesce(b.branch_name, '') ilike '%principal%'
),
cajas as (
  select s.id
  from public.cash_register_sessions s
  join public.cash_registers cr on cr.id = s.cash_register_id
  join biz on biz.id = cr.business_id
  where s.closed_at is null
    and coalesce(s.status, 'open') = 'open'
),
-- Los pagos que la caja pone en «Otros» (mismo filtro que la app del dueño).
otros as (
  select p.*, pm.code as metodo_code, pm.name as metodo_nombre
  from public.payments p
  left join public.payment_methods pm on pm.id = p.payment_method_id
  where p.session_id in (select id from cajas)
    and p.status not in ('void', 'cancelled')
    and coalesce(pm.code, '') not in ('cash', 'card', 'transfer')
),
ordenes as (
  select distinct order_id from otros
),
-- TODOS los cobros completados de esas órdenes, de cualquier caja y día.
pagos_orden as (
  select
    p.order_id,
    sum(p.amount - coalesce(p.change_amount, 0)) filter (where pm.code = 'cash')     as efectivo,
    sum(p.amount - coalesce(p.change_amount, 0)) filter (where pm.code = 'card')     as tarjeta,
    sum(p.amount - coalesce(p.change_amount, 0)) filter (where pm.code = 'transfer') as transferencia,
    sum(p.amount - coalesce(p.change_amount, 0))
      filter (where coalesce(pm.code, '') not in ('cash', 'card', 'transfer'))       as otros,
    sum(p.amount - coalesce(p.change_amount, 0))                                     as cobrado_total,
    count(*)                                                                         as n_pagos,
    count(*) filter (where p.check_id is not null)                                   as n_pagos_por_subcuenta
  from public.payments p
  left join public.payment_methods pm on pm.id = p.payment_method_id
  where p.order_id in (select order_id from ordenes where order_id is not null)
    and p.status = 'completed'
  group by p.order_id
),
detalle as (
  select
    coalesce(left(o.id::text, 8), 'SIN ORDEN') as orden,
    coalesce(dt.label, dt.code, '—') as mesa,
    to_char(o.created_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI') as creada,
    to_char(o.closed_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI') as orden_cerrada,
    o.status_ext::text as estado,
    round((select coalesce(sum(i.subtotal + i.tax - coalesce(i.discounts, 0)), 0)
             from public.order_items i
            where i.order_id = o.id and i.status::text <> 'void'), 2) as vendido,
    (select count(*) from public.order_checks c where c.order_id = o.id) as subcuentas,
    (select count(*) from public.order_checks c where c.order_id = o.id and c.is_closed) as subcuentas_cerradas,
    round((select sum(x.amount - coalesce(x.change_amount, 0))
             from otros x where x.order_id is not distinct from od.order_id), 2) as otros_en_esta_caja,
    (select string_agg(distinct coalesce(x.metodo_code, 'SIN MÉTODO') || ' / ' || coalesce(x.metodo_nombre, '-'), ', ')
       from otros x where x.order_id is not distinct from od.order_id) as metodo_otros,
    (select string_agg(distinct x.status, ', ')
       from otros x where x.order_id is not distinct from od.order_id) as estado_pago_otros,
    (select string_agg(distinct to_char(x.created_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS'), ', ')
       from otros x where x.order_id is not distinct from od.order_id) as hora_otros,
    (select string_agg(distinct coalesce(pr.full_name, pr.email, x.processed_by::text, 'sin usuario'), ', ')
       from otros x left join public.profiles pr on pr.id = x.processed_by
      where x.order_id is not distinct from od.order_id) as quien_otros,
    (select string_agg(distinct x.reference, ' | ')
       from otros x where x.order_id is not distinct from od.order_id) as referencia_otros,
    round(coalesce(po.efectivo, 0), 2)      as efectivo,
    round(coalesce(po.tarjeta, 0), 2)       as tarjeta,
    round(coalesce(po.transferencia, 0), 2) as transferencia,
    round(coalesce(po.otros, 0), 2)         as otros_total,
    round(coalesce(po.cobrado_total, 0), 2) as cobrado_total,
    po.n_pagos,
    po.n_pagos_por_subcuenta
  from ordenes od
  left join public.orders o on o.id = od.order_id
  left join public.table_sessions ts on ts.id = o.session_id
  left join public.dining_tables dt on dt.id = ts.table_id
  left join pagos_orden po on po.order_id = o.id
)
select
  case
    when orden = 'SIN ORDEN' then 'Pago sin orden (abono / depósito)'
    when efectivo + tarjeta + transferencia + 1 >= vendido
      then 'DE MÁS: ya estaba cobrada en efectivo/tarjeta/transf.; «Otros» sobra'
    when cobrado_total > vendido + 1 then 'SOBRECOBRO: lo cobrado pasa lo vendido'
    when cobrado_total + 1 >= vendido then '«Otros» completa el cobro: ¿con qué se pagó de verdad?'
    else 'Cobrada a medias'
  end as veredicto,
  d.*,
  round(sum(d.otros_en_esta_caja) over (), 2) as total_otros_caja
from detalle d
order by d.hora_otros nulls first;
