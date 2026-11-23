-- =============================================================================
-- LA PENDA EXPRESS — orden 60AE6F24 (mesa M32, 03/10): ¿subcuentas con el
-- mismo NCF? (solo lectura) · 20-nov-2026
-- =============================================================================
-- Lo que dio el primer diagnóstico (penda_factura_perdida_B0100016808_20261120.sql):
--   * El ticket dice ORDEN 60AE6F24 (no 50AE6F34: mala lectura de la foto).
--   * 18:38:31 cobro tarjeta 2,519.30 → B0100016808 por 2,519.30 (ITBIS 354.28).
--   * 18:44:43 cobro tarjeta 10,727.25, misma orden → SIN comprobante propio.
--   * El papel impreso dice B0100016808 · 18:38:31 · total 10,727.25.
-- Sospecha: cuenta dividida en 2 subcuentas, y issue_fiscal_document le reusó
-- al 2º cobro el comprobante de la 1ª (reuse a nivel ORDEN; el arreglo
-- 20260620_0003 quedó SIN APLICAR en junio).
--
-- Pegar COMPLETO en el SQL Editor y correr. UNA sola tabla (seccion, detalle).
-- No escribe nada.
--
-- SECCIONES
--   1 la orden y sus subcuentas (con sus ítems)
--   2 cada cobro de la orden y el NCF que le quedó
--   3 los comprobantes de la orden (y de qué subcuenta son)
--   4 la función VIVA issue_fiscal_document: ¿reusa por orden o por subcuenta?
--   5 alcance en La Penda desde el 01-ago: cobros de subcuenta SIN comprobante
--     propio cuando otra subcuenta de la misma orden sí lo tiene, por mes
-- =============================================================================
set max_parallel_workers_per_gather = 0;

with
params as (
  select '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'::uuid as penda,
         ('2026-08-01'::timestamp at time zone 'America/Santo_Domingo') as desde
),
orden as (
  select o.id, o.status::text as status, o.status_ext::text as status_ext, o.created_at, o.closed_at,
         coalesce(dt.label, dt.code) as mesa, ts.customer_name
  from public.orders o
  left join public.table_sessions ts on ts.id = o.session_id
  left join public.dining_tables dt on dt.id = ts.table_id
  where o.id between '60ae6f24-0000-0000-0000-000000000000'::uuid
                 and '60ae6f24-ffff-ffff-ffff-ffffffffffff'::uuid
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
-- Alcance: cobro de subcuenta SIN comprobante propio (ningún comprobante con
-- su payment_id) en una orden donde otro cobro, de OTRA subcuenta, sí tiene el
-- suyo. El dueño del comprobante es su payment_id: fiscal_documents.check_id
-- puede venir vacío (la función vieja no lo llenaba).
cruzados as (
  select p.id, p.created_at, p.amount, x.tipo
  from public.payments p
  cross join params
  cross join lateral (
    select f2.ncf_type::text as tipo
    from public.payments p2
    join public.fiscal_documents f2 on f2.payment_id = p2.id
    where p2.order_id = p.order_id and p2.id <> p.id
      and p2.status::text = 'completed'
      and p2.check_id is distinct from p.check_id
    order by p2.created_at
    limit 1
  ) x
  where p.business_id = params.penda
    and p.created_at >= params.desde
    and p.status::text = 'completed'
    and p.check_id is not null
    and not exists (select 1 from public.fiscal_documents f where f.payment_id = p.id)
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
  select 10, '1 orden', 'NO EXISTE una orden 60AE6F24…' where not exists (select 1 from orden)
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
         || ' · ' || p.amount || ' · ' || coalesce(p.metodo, '?') || ' · ' || coalesce(p.status::text, '—')
         || ' · pago ' || left(p.id::text, 8)
         || ' · subcuenta ' || coalesce((select c.label from checks c where c.id = p.check_id), left(p.check_id::text, 8), 'NINGUNA (orden entera)')
         || ' · NCF propio ' || coalesce((select f.ncf_number || ' por ' || f.total from public.fiscal_documents f
                                           where f.payment_id = p.id limit 1), 'NINGUNO')
         || coalesce(' · apunta a ' || (select f.ncf_number || ' (de otro cobro)' from public.fiscal_documents f
                                       where f.id = p.fiscal_document_id and f.payment_id is distinct from p.id), '')
         || coalesce(' · ref ' || nullif(p.reference, ''), '')
  from pagos p

  -- 3 · los comprobantes
  union all
  select 30, '3 comprobante',
         f.ncf_number || ' · total ' || coalesce(f.total::text, '—') || ' · itbis ' || coalesce(f.itbis_amount::text, '—')
         || ' · ' || coalesce(f.status::text, '—')
         || ' · emitido ' || to_char(coalesce(f.issued_at, f.created_at) at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS')
         || ' · de la subcuenta ' || coalesce((select c.label from checks c where c.id::text = f.fd_check), f.fd_check, 'NINGUNA (columna vacía o no existe)')
         || ' · pago ' || coalesce(left(f.payment_id::text, 8), '—')
         || ' · cobros que lo usan: ' || (select count(*) from pagos p where p.fiscal_document_id = f.id)
  from fd f

  -- 4 · la función viva
  union all
  select 40, '4 issue_fiscal_document (función viva)',
         p.oid::regprocedure::text || ' · '
         || case when p.prosrc ilike '%check_id is not distinct from%'
                 then 'reusa el comprobante POR SUBCUENTA (arreglo 20260620_0003 aplicado)'
                 else 'reusa el comprobante a nivel de ORDEN: el 2º cobro de una cuenta dividida se queda con el NCF del 1º' end
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace and n.nspname = 'public'
  where p.proname = 'issue_fiscal_document'

  -- 5 · alcance en La Penda
  union all
  select 50, '5 cobros de subcuenta SIN comprobante propio (desde 01-ago)',
         to_char(date_trunc('month', c.created_at at time zone 'America/Santo_Domingo'), 'YYYY-MM')
         || ' · ' || count(*) || ' cobros · RD$' || sum(c.amount)
         || ' · de ellos con B01 en la otra subcuenta: ' || count(*) filter (where c.tipo = 'B01')
         || ' cobros, RD$' || coalesce(sum(c.amount) filter (where c.tipo = 'B01'), 0)
  from cruzados c
  group by date_trunc('month', c.created_at at time zone 'America/Santo_Domingo')
  union all
  select 51, '5 total desde 01-ago',
         count(*) || ' cobros · RD$' || coalesce(sum(amount), 0)
         || ' · B01: ' || count(*) filter (where tipo = 'B01') || ' · último '
         || coalesce(to_char(max(created_at) at time zone 'America/Santo_Domingo', 'DD/MM/YYYY HH24:MI'), '—')
  from cruzados
)
select seccion, detalle
from filas
order by orden, detalle;
