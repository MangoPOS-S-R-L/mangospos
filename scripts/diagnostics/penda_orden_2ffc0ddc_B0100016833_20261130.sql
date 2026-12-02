-- =============================================================================
-- LA PENDA EXPRESS — orden 2FFC0DDC (mesa M9, 06/10/2026 09:13:55):
-- dos papeles con el MISMO NCF B0100016833 (solo lectura) · 30-nov-2026
-- =============================================================================
-- Los dos papeles (fotos del dueño, 30-nov), mismo cliente DOCTORES MALLEN
-- GUERRA RNC 101003383, mesero ERISMEILY, ambos pagados con TARJETA:
--   A) «COPIA - FACTURA»: café dominicano 104.40 + omelette 275.00 + agua
--      Dasani 42.37 → 421.77 + ITBIS 75.92 + ley 42.18 = 539.87 (nota a mano:
--      «factura de Elon, RNC duplicado con el de Angelo»).
--   B) «FACTURA»: capuccino italiano 180.00 + agua Dasani 42.37 → 222.37 +
--      ITBIS 40.03 + ley 22.24 = 284.64.
-- Sospecha: el mismo caso que 60AE6F24 (03/10, resuelto el 20-nov con
-- B0100017749): mesa dividida en subcuentas, y la función de esa fecha (antes
-- del 08-oct) le devolvió al 2º cobro el comprobante ACTIVO de la orden. Un
-- cobro quedó sin comprobante propio y su papel salió con el NCF del otro.
--
-- Pegar COMPLETO en el SQL Editor y correr. UNA sola tabla (seccion, detalle).
-- No escribe nada.
--
-- SECCIONES
--   1 la orden y sus subcuentas (con sus ítems)
--   2 cada cobro de la orden y el NCF que le quedó
--   3 los comprobantes de la orden (y de qué subcuenta son)
--   4 cobrado contra cubierto por comprobantes
--   5 B0100016833 y sus vecinos (16830–16836) en La Penda, de cualquier orden
-- =============================================================================
set max_parallel_workers_per_gather = 0;

with
params as (
  select '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'::uuid as penda
),
orden as (
  select o.id, o.status::text as status, o.status_ext::text as status_ext, o.created_at, o.closed_at,
         coalesce(dt.label, dt.code) as mesa, ts.customer_name
  from public.orders o
  left join public.table_sessions ts on ts.id = o.session_id
  left join public.dining_tables dt on dt.id = ts.table_id
  where o.id between '2ffc0ddc-0000-0000-0000-000000000000'::uuid
                 and '2ffc0ddc-ffff-ffff-ffff-ffffffffffff'::uuid
),
checks as (
  select c.*, to_jsonb(c) as j from public.order_checks c where c.order_id in (select id from orden)
),
pagos as (
  select p.*, pm.name as metodo from public.payments p
  left join public.payment_methods pm on pm.id = p.payment_method_id
  where p.order_id in (select id from orden)
),
fd as (
  select f.*, to_jsonb(f) ->> 'check_id' as fd_check
  from public.fiscal_documents f
  where f.order_id in (select id from orden) or f.id in (select fiscal_document_id from pagos)
),
filas(orden, seccion, detalle) as (
  -- 1 · la orden y sus subcuentas
  select 10, '1 orden',
         'id ' || o.id || ' · mesa ' || coalesce(o.mesa, '—') || coalesce(' (' || o.customer_name || ')', '')
         || ' · ' || o.status || '/' || coalesce(o.status_ext, '—')
         || ' · creada ' || to_char(o.created_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS')
         || ' · cerrada ' || coalesce(to_char(o.closed_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS'), 'NO')
  from orden o
  union all
  select 10, '1 orden', 'NO EXISTE una orden 2FFC0DDC…' where not exists (select 1 from orden)
  union all
  select 11, '1 subcuenta',
         coalesce(c.label, '?') || ' (pos ' || coalesce(c.position::text, '—') || ', ' || left(c.id::text, 8) || ')'
         || ' · cerrada ' || coalesce(c.is_closed::text, '—')
         || ' · total ' || coalesce(c.total::text, '—')
         || coalesce(' · pide ' || (c.j ->> 'requested_ncf_type'), '')
         || coalesce(' · RNC ' || (c.j ->> 'customer_rnc'), '')
         || ' · ítems: ' || coalesce((
              select count(*) || ' (' || coalesce(sum(oi.total), 0) || ') ' || string_agg(
                       coalesce(oi.qty, oi.quantity)::text || '× ' || coalesce(oi.product_name, '?'), ', ' order by oi.created_at)
              from public.order_items oi
              where oi.check_id = c.id and oi.status::text <> 'void'), '0')
  from checks c
  union all
  select 12, '1 ítems SIN subcuenta',
         count(*) || ' (' || coalesce(sum(oi.total), 0) || ') '
         || coalesce(string_agg(coalesce(oi.qty, oi.quantity)::text || '× ' || coalesce(oi.product_name, '?')
                                || case when oi.status::text = 'void' then ' (ANULADO)' else '' end, ', ' order by oi.created_at), '')
  from public.order_items oi
  where oi.order_id in (select id from orden) and oi.check_id is null
  having count(*) > 0
  union all
  select 13, '1 ítems anulados con subcuenta',
         count(*) || ': ' || string_agg(coalesce(oi.product_name, '?'), ', ')
  from public.order_items oi
  where oi.order_id in (select id from orden) and oi.check_id is not null and oi.status::text = 'void'
  having count(*) > 0

  -- 2 · los cobros
  union all
  select 20, '2 cobro',
         to_char(p.created_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS')
         || ' · ' || p.amount || coalesce(' (cambio ' || nullif(p.change_amount, 0) || ')', '')
         || ' · ' || coalesce(p.metodo, '?') || ' · ' || coalesce(p.status::text, '—')
         || ' · pago ' || left(p.id::text, 8)
         || ' · subcuenta ' || coalesce((select c.label from checks c where c.id = p.check_id), left(p.check_id::text, 8), 'NINGUNA (orden entera)')
         || ' · NCF propio ' || coalesce((select f.ncf_number || ' por ' || f.total from public.fiscal_documents f
                                           where f.payment_id = p.id limit 1), 'NINGUNO')
         || coalesce(' · apunta a ' || (select f.ncf_number || ' (de otro cobro)' from public.fiscal_documents f
                                       where f.id = p.fiscal_document_id and f.payment_id is distinct from p.id), '')
         || coalesce(' · ref ' || nullif(p.reference, ''), '')
  from pagos p
  union all
  select 20, '2 cobro', 'la orden NO tiene cobros' where exists (select 1 from orden) and not exists (select 1 from pagos)

  -- 3 · los comprobantes
  union all
  select 30, '3 comprobante',
         f.ncf_number || ' (' || coalesce(f.ncf_type::text, '?') || ')'
         || ' · total ' || coalesce(f.total::text, '—') || ' · itbis ' || coalesce(f.itbis_amount::text, '—')
         || ' · ' || coalesce(f.status::text, '—')
         || ' · emitido ' || to_char(coalesce(f.issued_at, f.created_at) at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS')
         || ' · ' || coalesce(f.customer_name, '—') || ' RNC ' || coalesce(f.customer_rnc, '—')
         || ' · de la subcuenta ' || coalesce((select c.label from checks c where c.id::text = f.fd_check), f.fd_check, 'NINGUNA (columna vacía o no existe)')
         || ' · pago ' || coalesce(left(f.payment_id::text, 8), '—')
         || ' · cobros que lo usan: ' || (select count(*) from pagos p where p.fiscal_document_id = f.id)
  from fd f

  -- 4 · cobrado contra cubierto (mismo criterio que ventas_sin_ncf_propio)
  union all
  select 40, '4 cobrado vs cubierto',
         'cobrado neto ' || coalesce((select sum(p.amount - coalesce(p.change_amount, 0)) from pagos p
                                       where p.status::text = 'completed'), 0)
         || ' · cubierto por comprobantes de venta vigentes ' || coalesce((
              select sum(f.total) from fd f
               where f.ncf_type::text not in ('B03', 'B04', 'E33', 'E34')
                 and coalesce(f.status::text, '') !~* '^(cancel|void|anul)'), 0)
  where exists (select 1 from orden)

  -- 5 · el NCF y sus vecinos
  union all
  select 50, '5 NCF en La Penda',
         f.ncf_number || ' · total ' || coalesce(f.total::text, '—') || ' · ' || coalesce(f.status::text, '—')
         || ' · emitido ' || to_char(coalesce(f.issued_at, f.created_at) at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS')
         || ' · orden ' || coalesce(upper(left(f.order_id::text, 8)), '—')
         || ' · pago ' || coalesce(left(f.payment_id::text, 8), '—')
         || ' · ' || coalesce(f.customer_name, '—') || ' RNC ' || coalesce(f.customer_rnc, '—')
  from public.fiscal_documents f cross join params
  where f.business_id = params.penda
    and f.ncf_number between 'B0100016830' and 'B0100016836'
)
select seccion, detalle
from filas
order by orden, detalle;
