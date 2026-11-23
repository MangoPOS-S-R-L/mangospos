-- =============================================================================
-- LA PENDA EXPRESS — ¿qué pasó con la factura B0100016808? (solo lectura)
-- =============================================================================
-- La factura impresa: ORDEN 50AE6F34 · Crédito Fiscal B0100016808 · cliente
-- RNC 131246291 · MESA M32 · 03/10/2026 18:38:31 · mesero ERISMEILY ·
-- TOTAL RD$10,727.25 pagado con TARJETA (2× TABLA PARA 6 PERSONAS, etc.).
--
-- «ORDEN 50AE6F34» son las primeras 8 del id de la orden EN EL SERVIDOR
-- (core/utils/order_number_utils.dart): la orden sí llegó a la base.
--
-- Pegar COMPLETO en el SQL Editor y correr. UNA sola tabla (seccion, detalle).
-- No escribe nada. El SET evita el error 53100 (/dev/shm lleno).
--
-- SECCIONES
--   1 la orden 50AE6F34: estado, ítems y pagos (con la caja a la que entró)
--   2 el comprobante B0100016808 y sus vecinos de secuencia (¿hueco? ¿en otra orden?)
--   3 el 03/10: cobros/comprobantes por 10,727.25 y todo lo de la mesa M32
--   4 comprobantes del cliente RNC 131246291 (¿se re-emitió?)
--   5 historial de cambios (solo existe desde el 13-oct)
-- =============================================================================
set max_parallel_workers_per_gather = 0;

with
params as (
  select '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'::uuid as penda,
         'B0100016808'::text as ncf,
         '131246291'::text as rnc,
         10727.25::numeric as total,
         ('2026-10-03'::timestamp at time zone 'America/Santo_Domingo') as desde,
         ('2026-10-04'::timestamp at time zone 'America/Santo_Domingo') as hasta
),
orden as (
  select o.id, o.status::text as status, o.status_ext::text as status_ext, o.created_at, o.closed_at,
         o.subtotal, o.tax, o.total, to_jsonb(o) as j,
         ts.id as sid, ts.business_id as ts_biz, ts.opened_at as s_open, ts.closed_at as s_close,
         ts.customer_name, coalesce(dt.label, dt.code) as mesa, z.business_id as zona_biz
  from public.orders o
  left join public.table_sessions ts on ts.id = o.session_id
  left join public.dining_tables dt on dt.id = ts.table_id
  left join public.zones z on z.id = dt.zone_id
  where o.id between '50ae6f34-0000-0000-0000-000000000000'::uuid
                 and '50ae6f34-ffff-ffff-ffff-ffffffffffff'::uuid
),
fd as (
  select f.* from public.fiscal_documents f
  where f.ncf_number = (select ncf from params)
     or f.order_id in (select id from orden)
),
bizs as (
  select penda as id from params
  union select coalesce(ts_biz, zona_biz) from orden where coalesce(ts_biz, zona_biz) is not null
  union select business_id from fd
),
pagos as (
  select p.*, pm.name as metodo
  from public.payments p
  left join public.payment_methods pm on pm.id = p.payment_method_id
  where p.order_id in (select id from orden)
     or p.id in (select payment_id from fd where payment_id is not null)
),
caja as (
  select s.id, s.opened_at, s.closed_at, s.status::text as status, cr.name as registradora,
         coalesce(pr.email, pr.full_name, left(s.user_id::text, 8)) as cajero
  from public.cash_register_sessions s
  left join public.cash_registers cr on cr.id = s.cash_register_id
  left join public.profiles pr on pr.id = s.user_id
  where s.id in (select session_id from pagos)
),
filas(orden, seccion, detalle) as (
  -- 0 · negocio
  select 0, '0 negocio', b.id || ' · ' || b.business_name || coalesce(' — ' || b.branch_name, '')
  from public.businesses b where b.id in (select id from bizs)

  -- 1 · la orden
  union all
  select 10, '1 orden 50AE6F34',
         'id ' || o.id
         || ' · mesa ' || coalesce(o.mesa, '—') || coalesce(' (' || o.customer_name || ')', '')
         || ' · status ' || o.status || '/' || coalesce(o.status_ext, '—')
         || ' · creada ' || to_char(o.created_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS')
         || ' · cerrada ' || coalesce(to_char(o.closed_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS'), 'NO')
         || ' · subtotal ' || coalesce(o.subtotal::text, '—') || ' · itbis ' || coalesce(o.tax::text, '—')
         || ' · total ' || coalesce(o.total::text, '—')
         || ' · sesión de mesa ' || coalesce(to_char(o.s_open at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI'), '—')
         || '→' || coalesce(to_char(o.s_close at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI'), 'ABIERTA')
         || coalesce(' · nota de venta=' || (o.j ->> 'is_sales_note'), '')
         || coalesce(' · revisión: ' || (o.j ->> 'review_reason'), '')
         || coalesce(' · sale de ' || left(o.j ->> 'review_source_order_id', 8), '')
  from orden o
  union all
  select 10, '1 orden 50AE6F34', 'NO EXISTE en la base: la orden fue BORRADA (o el número del ticket no es de esta base)'
  where not exists (select 1 from orden)
  union all
  select 11, '1 ítems de la orden',
         count(*) filter (where oi.status::text <> 'void') || ' activos · '
         || count(*) filter (where oi.status::text = 'void') || ' anulados · suma activos '
         || coalesce(sum(oi.total) filter (where oi.status::text <> 'void'), 0)
         || ' · ' || coalesce(string_agg(coalesce(oi.qty, oi.quantity)::text || '× ' || coalesce(oi.product_name, '?')
                                         || case when oi.status::text = 'void' then ' (ANULADO)' else '' end,
                                         ', ' order by oi.created_at), 'SIN ÍTEMS')
  from orden o left join public.order_items oi on oi.order_id = o.id
  group by o.id
  union all
  select 12, '1 pago',
         to_char(p.created_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS')
         || ' · ' || p.amount || ' · ' || coalesce(p.metodo, '?') || ' · status ' || coalesce(p.status::text, '—')
         || ' · orden ' || coalesce(left(p.order_id::text, 8), '—')
         || ' · caja ' || coalesce(left(p.session_id::text, 8), 'NINGUNA')
         || coalesce(' (' || c.registradora || ', ' || c.cajero || ', '
                     || to_char(c.opened_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI') || '→'
                     || coalesce(to_char(c.closed_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI'), 'ABIERTA') || ')', '')
         || ' · comprobante ' || coalesce(left(p.fiscal_document_id::text, 8), 'ninguno')
  from pagos p left join caja c on c.id = p.session_id
  union all
  select 12, '1 pago', 'NINGÚN pago de esta orden ni del comprobante'
  where not exists (select 1 from pagos)

  -- 2 · el comprobante
  union all
  select 20, '2 comprobante',
         d.ncf_number || ' (' || d.ncf_type::text || ') · status ' || coalesce(d.status::text, '—')
         || ' · total ' || coalesce(d.total::text, '—') || ' · itbis ' || coalesce(d.itbis_amount::text, '—')
         || ' · cliente ' || coalesce(d.customer_name, '—') || ' RNC ' || coalesce(d.customer_rnc, '—')
         || ' · emitido ' || coalesce(to_char(coalesce(d.issued_at, d.created_at) at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS'), '—')
         || ' · orden ' || coalesce(left(d.order_id::text, 8), '—')
         || case when d.order_id is not null and not exists (select 1 from public.orders x where x.id = d.order_id)
                 then ' (ESA ORDEN YA NO EXISTE)' else '' end
         || ' · pago ' || coalesce(left(d.payment_id::text, 8), '—')
         || coalesce(' · ANULADO ' || to_char(d.cancelled_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI')
                     || ' (' || coalesce(d.cancellation_reason, 'sin motivo') || ')', '')
         || coalesce(' · relacionado ' || left(d.related_document_id::text, 8), '')
  from fd d
  union all
  select 20, '2 comprobante', 'NINGÚN comprobante con B0100016808 ni de la orden 50AE6F34'
  where not exists (select 1 from fd)
  union all
  select 21, '2 secuencia B01 vecina',
         d.ncf_number || ' · orden ' || coalesce(left(d.order_id::text, 8), '—')
         || ' · ' || coalesce(d.total::text, '—') || ' · ' || coalesce(d.status::text, '—')
         || ' · ' || coalesce(to_char(coalesce(d.issued_at, d.created_at) at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS'), '—')
         || ' · ' || coalesce(d.customer_name, '—')
  from public.fiscal_documents d
  where d.business_id in (select id from bizs)
    and d.ncf_number between 'B0100016803' and 'B0100016813'

  -- 3 · el 03/10
  union all
  select 30, '3 cobro del 03/10 por 10,727.25',
         to_char(p.created_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS')
         || ' · ' || p.amount || ' · ' || coalesce(pm.name, '?') || ' · status ' || coalesce(p.status::text, '—')
         || ' · orden ' || coalesce(left(p.order_id::text, 8), '—')
         || case when p.order_id is not null and not exists (select 1 from public.orders x where x.id = p.order_id)
                 then ' (ESA ORDEN YA NO EXISTE)' else '' end
  from public.payments p
  left join public.payment_methods pm on pm.id = p.payment_method_id
  cross join params
  where p.business_id in (select id from bizs)
    and p.created_at >= params.desde and p.created_at < params.hasta
    and abs(p.amount - params.total) < 0.02
  union all
  select 31, '3 comprobante del 03/10 por 10,727.25',
         d.ncf_number || ' · orden ' || coalesce(left(d.order_id::text, 8), '—') || ' · ' || coalesce(d.status::text, '—')
         || ' · ' || coalesce(d.customer_name, '—')
  from public.fiscal_documents d cross join params
  where d.business_id in (select id from bizs)
    and d.created_at >= params.desde and d.created_at < params.hasta
    and abs(d.total - params.total) < 0.02
  union all
  select 32, '3 mesa M32 el 03/10',
         'sesión ' || left(ts.id::text, 8) || ' '
         || to_char(ts.opened_at at time zone 'America/Santo_Domingo', 'HH24:MI') || '→'
         || coalesce(to_char(ts.closed_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI'), 'ABIERTA')
         || coalesce(' (' || ts.customer_name || ')', '')
         || ' · órdenes: ' || coalesce((
              select string_agg(left(o.id::text, 8) || ' ' || o.status::text || '/' || coalesce(o.status_ext::text, '—')
                                || ' $' || coalesce(o.total::text, '—')
                                || ' (' || (select count(*) from public.order_items oi where oi.order_id = o.id) || ' ítems)',
                                ', ' order by o.created_at)
              from public.orders o where o.session_id = ts.id), 'ninguna')
  from public.table_sessions ts
  join public.dining_tables dt on dt.id = ts.table_id
  join public.zones z on z.id = dt.zone_id
  cross join params
  where z.business_id in (select id from bizs)
    and upper(btrim(coalesce(dt.label, dt.code))) in ('M32', 'M-32', 'MESA 32')
    and ts.opened_at >= params.desde - interval '12 hours' and ts.opened_at < params.hasta

  -- 4 · el cliente
  union all
  select 40, '4 comprobantes del cliente RNC 131246291',
         d.ncf_number || ' · ' || to_char(d.created_at at time zone 'America/Santo_Domingo', 'DD/MM/YYYY HH24:MI')
         || ' · ' || coalesce(d.total::text, '—') || ' · ' || coalesce(d.status::text, '—')
         || ' · orden ' || coalesce(left(d.order_id::text, 8), '—')
  from public.fiscal_documents d cross join params
  where d.business_id in (select id from bizs)
    and regexp_replace(coalesce(d.customer_rnc, ''), '\D', '', 'g') = params.rnc

  -- 5 · historial de cambios (desde el 13-oct)
  union all
  select 50, '5 historial de cambios',
         to_char(h.changed_at at time zone 'America/Santo_Domingo', 'DD/MM/YYYY HH24:MI') || ' · '
         || h.table_name || ' ' || h.action || ' · ' || coalesce(nullif(h.label, ''), left(h.row_id, 8))
         || coalesce(' · ' || nullif(h.actor_name, ''), '') || coalesce(' · ' || h.source, '')
  from public.change_history h
  where h.business_id in (select id from bizs)
    and (h.row_id in (select id::text from orden)
         or h.row_id in (select id::text from pagos)
         or h.row_id in (select id::text from fd)
         or h.label ilike '%B0100016808%')
)
select seccion, detalle
from filas
order by orden, detalle;
