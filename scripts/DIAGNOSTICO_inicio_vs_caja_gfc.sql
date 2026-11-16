-- =============================================================================
-- DIAGNÓSTICO (solo lectura): Inicio del dashboard vs. Cierre de Caja — GFC
--
-- Lo que se vio (2026-11-10, ~2:40 PM):
--   * Caja principal (abierta por Gina Taveras): ventas RD$ 6,189.40
--     (efectivo 3,472.00 · tarjeta 2,717.40).
--   * Inicio del dashboard: ventas del día RD$ 2,198.40 (tarjeta 1,308.40 ·
--     efectivo 890.00); 28 órdenes activas; Por Cobrar RD$ 120,637.92.
--
-- POR QUÉ PUEDEN NO PEGAR (cada fila de la sección A dice cuál pasa):
--   * La caja suma TODO pago de su sesión (payments.session_id), sin mirar la
--     fecha ni si la orden se cerró.
--   * «Ventas del día» suma solo pagos de HOY (corte 5 AM) de órdenes
--     CERRADAS hoy (orders.closed_at) con orders.business_id del negocio
--     (alcance canónico del dashboard).
--
-- SECCIONES (un solo resultado; el SQL Editor solo muestra el último):
--   0  el negocio encontrado (si sale más de uno, ajustar el filtro de abajo)
--   A  cada pago de la(s) caja(s) abierta(s) y de hoy, con el MOTIVO por el que
--      el dashboard lo cuenta o no lo cuenta como venta de hoy
--   B  las órdenes abiertas que el dashboard llama «activas» / «Por Cobrar»:
--      cobradas completas sin cerrar, con pago parcial, sin pago; y su edad
-- =============================================================================

with biz as (
  select b.id, b.business_name, b.branch_name
  from public.businesses b
  where b.business_name ilike 'GFC%'
    and coalesce(b.branch_name, '') ilike '%principal%'
),
params as (
  select
    (select id from biz limit 1) as bid,
    -- Corte del día operativo del dashboard: 5 AM hora RD.
    ((date_trunc('day', (now() at time zone 'America/Santo_Domingo') - interval '5 hours')
      + interval '5 hours') at time zone 'America/Santo_Domingo') as desde,
    ((date_trunc('day', (now() at time zone 'America/Santo_Domingo') - interval '5 hours')
      + interval '29 hours') at time zone 'America/Santo_Domingo') as hasta
),
cajas_abiertas as (
  select s.id, s.opened_at, cr.name as caja
  from public.cash_register_sessions s
  join public.cash_registers cr on cr.id = s.cash_register_id
  cross join params p
  where cr.business_id = p.bid
    and s.closed_at is null
    and coalesce(s.status, 'open') = 'open'
),
pagos as (
  select
    p.id,
    p.created_at,
    p.business_id as pay_business,
    p.session_id,
    p.amount - coalesce(p.change_amount, 0) as neto,
    coalesce(pm.code, pm.name, 'sin método') as metodo,
    o.id as order_id,
    o.status_ext::text as order_status,
    o.closed_at,
    o.business_id as order_business,
    ts.origin::text as origen
  from public.payments p
  cross join params pr
  left join public.payment_methods pm on pm.id = p.payment_method_id
  left join public.orders o on o.id = p.order_id
  left join public.table_sessions ts on ts.id = o.session_id
  where p.status not in ('void', 'cancelled')
    and (p.session_id in (select id from cajas_abiertas)
         or (p.business_id = pr.bid and p.created_at >= pr.desde and p.created_at < pr.hasta))
),
seccion_a as (
  select
    'A' as seccion,
    case
      when pg.order_id is null then 'NO cuenta: pago sin orden (abono / depósito)'
      when pg.created_at < pr.desde then 'NO cuenta: pago de ANTES del corte de hoy (la caja viene de otro día)'
      when pg.pay_business is distinct from pr.bid then 'NO cuenta: payments.business_id vacío o de otro negocio'
      when pg.order_status = 'void' then 'NO cuenta: la orden está anulada'
      when pg.closed_at is null then 'NO cuenta: la orden SIGUE ABIERTA (status_ext=' || coalesce(pg.order_status, '?') || ')'
      when pg.order_business is distinct from pr.bid then 'NO cuenta: orders.business_id vacío o de otro negocio'
      when pg.closed_at < pr.desde or pg.closed_at >= pr.hasta then 'NO cuenta: la orden se cerró otro día'
      else 'SÍ cuenta como venta de hoy'
    end as motivo,
    pg.metodo,
    count(*) as cantidad,
    round(sum(pg.neto)::numeric, 2) as monto,
    min(pg.created_at) as desde_cuando,
    bool_or(pg.session_id in (select id from cajas_abiertas)) as en_caja_abierta
  from pagos pg
  cross join params pr
  group by 1, 2, 3
),
ordenes_abiertas as (
  select
    o.id,
    o.created_at,
    o.status_ext::text as order_status,
    (select coalesce(sum(i.subtotal + i.tax - coalesce(i.discounts, 0)), 0)
       from public.order_items i
      where i.order_id = o.id and i.status::text <> 'void') as valor,
    (select coalesce(sum(i.subtotal + i.tax - coalesce(i.discounts, 0)), 0)
       from public.order_items i
      where i.order_id = o.id and i.status::text not in ('void', 'paid')) as abierto,
    (select coalesce(sum(p.amount - coalesce(p.change_amount, 0)), 0)
       from public.payments p
      where p.order_id = o.id and p.status not in ('void', 'cancelled')) as cobrado
  from public.orders o
  join public.table_sessions ts on ts.id = o.session_id
  cross join params pr
  where ts.business_id = pr.bid
    and o.status_ext::text <> 'void'
    and o.closed_at is null
    and coalesce(ts.origin::text, '') not in ('quick', 'manual')
),
seccion_b as (
  select
    'B' as seccion,
    case
      when cobrado > 0 and cobrado + 1 >= valor then 'Abierta pero COBRADA COMPLETA (debió cerrarse)'
      when cobrado > 0 then 'Abierta con pago parcial'
      when valor = 0 then 'Abierta vacía (sin productos)'
      else 'Abierta sin pago'
    end
      || case when created_at < (select desde from params) - interval '1 day'
              then ' — de días anteriores' else ' — de hoy/ayer' end as motivo,
    'status_ext=' || order_status as metodo,
    count(*) as cantidad,
    round(sum(valor)::numeric, 2) as monto,
    min(created_at) as desde_cuando,
    null::boolean as en_caja_abierta
  from ordenes_abiertas
  group by 1, 2, 3
),
cero as (
  select
    '0' as seccion,
    'Negocio: ' || string_agg(business_name || ' - ' || coalesce(branch_name, ''), ' | ')
      || ' (coincidencias: ' || count(*) || ')' as motivo,
    string_agg(id::text, ', ') as metodo,
    count(*) as cantidad,
    null::numeric as monto,
    (select desde from params) as desde_cuando,
    null::boolean as en_caja_abierta
  from biz
  union all
  select '0', 'Caja abierta: ' || caja, id::text, null, null, opened_at, true
  from cajas_abiertas
)
select * from cero
union all select * from seccion_a
union all select * from seccion_b
order by seccion, motivo, metodo;
