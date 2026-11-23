-- =============================================================================
-- VENTAS COBRADAS SIN COMPROBANTE PROPIO (solo lectura) · 20-nov-2026
-- =============================================================================
-- Caso que lo destapó: LA PENDA, orden 60AE6F24 (mesa M32, 03/10). Cuenta
-- dividida: C2 se cobró por su subcuenta (B0100016808 por 2,519.30) y el resto
-- (C3, 10,727.25) se cobró como «orden entera». La función de esa fecha le
-- devolvió a ese cobro el comprobante ACTIVO de la orden (el de C2): el papel
-- salió con B0100016808 y el total de C3, y en la base ese cobro quedó SIN
-- comprobante. Desde el 08-oct la función separa por subcuenta.
--
-- Criterio (no depende de check_id): orden que tiene AL MENOS un comprobante de
-- venta vigente, y lo COBRADO NETO de cambio (pagos completados, amount −
-- change_amount) supera lo CUBIERTO por sus
-- comprobantes de venta vigentes en más de RD$1. Esa diferencia es venta sin
-- comprobante (no va al 607). Las notas de crédito/débito no cuentan.
-- OJO: si un negocio cobra propina dentro del pago y el comprobante no la
-- incluye, sale como diferencia: mira la columna «propina en el comprobante».
--
-- Pegar COMPLETO en el SQL Editor. UNA sola tabla (seccion, detalle). No escribe.
--
-- SECCIONES
--   1 La Penda, por mes desde el 01-ago (¿paró después del 08-oct?)
--   2 La Penda, cada orden donde el cliente pidió crédito fiscal (B01): esas
--     son las que tienen un cliente con un papel que no cuadra con el 607
--   3 toda la plataforma desde el 01-ago, por negocio
-- =============================================================================
set max_parallel_workers_per_gather = 0;

with
params as (
  select '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'::uuid as penda,
         ('2026-08-01'::timestamp at time zone 'America/Santo_Domingo') as desde
),
cobrado as (
  select p.order_id, max(p.business_id::text)::uuid as business_id,
         -- NETO de cambio: en efectivo «amount» es lo que entregó el cliente
         -- (2,000 por una cuenta de 1,215.43). Mismo criterio que fn_recompute_fd_for_scope.
         sum(p.amount - coalesce(p.change_amount, 0)) as cobrado, max(p.created_at) as ultimo_cobro, count(*) as cobros
  from public.payments p cross join params
  where p.created_at >= params.desde
    and p.status::text = 'completed'
    and p.order_id is not null
  group by p.order_id
),
cubierto as (
  select f.order_id,
         sum(f.total) as cubierto,
         sum(coalesce(f.tip, 0)) as propina,
         string_agg(f.ncf_number, ', ' order by f.created_at) as ncfs,
         bool_or(f.ncf_type::text in ('B01', 'E31')) as con_credito,
         max(f.customer_name) filter (where f.ncf_type::text in ('B01', 'E31')) as cliente,
         max(f.customer_rnc) filter (where f.ncf_type::text in ('B01', 'E31')) as rnc
  from public.fiscal_documents f
  where f.order_id in (select order_id from cobrado)
    and f.ncf_type::text not in ('B03', 'B04', 'E33', 'E34')
    and coalesce(f.status::text, '') !~* '^(cancel|void|anul)'
  group by f.order_id
),
hueco as (
  select c.order_id, c.business_id, c.ultimo_cobro, c.cobros, c.cobrado, d.cubierto, d.propina,
         c.cobrado - d.cubierto as sin_comprobante, d.ncfs, d.con_credito, d.cliente, d.rnc
  from cobrado c join cubierto d on d.order_id = c.order_id
  where c.cobrado - d.cubierto > 1
),
filas(orden, sub, seccion, detalle) as (
  -- 1 · La Penda por mes
  select 10, to_char(date_trunc('month', h.ultimo_cobro at time zone 'America/Santo_Domingo'), 'YYYY-MM'),
         '1 La Penda por mes',
         to_char(date_trunc('month', h.ultimo_cobro at time zone 'America/Santo_Domingo'), 'YYYY-MM')
         || ' · ' || count(*) || ' órdenes · RD$' || round(sum(h.sin_comprobante), 2) || ' sin comprobante'
         || ' · con crédito fiscal: ' || count(*) filter (where h.con_credito)
         || ' (RD$' || round(coalesce(sum(h.sin_comprobante) filter (where h.con_credito), 0), 2) || ')'
         || ' · última ' || to_char(max(h.ultimo_cobro) at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI')
         || ' · propina en el comprobante RD$' || round(sum(h.propina), 2)
  from hueco h cross join params
  where h.business_id = params.penda
  group by date_trunc('month', h.ultimo_cobro at time zone 'America/Santo_Domingo')
  union all
  select 10, '', '1 La Penda por mes', 'NINGUNA orden con cobros sin comprobante desde el 01-ago'
  where not exists (select 1 from hueco h, params where h.business_id = params.penda)

  -- 2 · La Penda, las de crédito fiscal
  union all
  select 20, to_char(h.ultimo_cobro, 'YYYYMMDDHH24MISS'), '2 La Penda con crédito fiscal',
         to_char(h.ultimo_cobro at time zone 'America/Santo_Domingo', 'DD/MM/YYYY HH24:MI')
         || ' · orden ' || upper(left(h.order_id::text, 8))
         || ' · mesa ' || coalesce((select coalesce(dt.label, dt.code) from public.orders o
                                     join public.table_sessions ts on ts.id = o.session_id
                                     join public.dining_tables dt on dt.id = ts.table_id
                                    where o.id = h.order_id), '—')
         || ' · cobrado ' || h.cobrado || ' en ' || h.cobros || ' cobros'
         || ' · cubierto ' || h.cubierto || ' (' || h.ncfs || ')'
         || ' · SIN COMPROBANTE ' || round(h.sin_comprobante, 2)
         || ' · ' || coalesce(h.cliente, '—') || ' RNC ' || coalesce(h.rnc, '—')
  from hueco h cross join params
  where h.business_id = params.penda and h.con_credito

  -- 3 · toda la plataforma
  union all
  select 30, lpad((1000000000 - round(sum(h.sin_comprobante)))::bigint::text, 12, '0'), '3 plataforma por negocio',
         coalesce(b.business_name || coalesce(' — ' || nullif(btrim(b.branch_name), ''), ''), h.business_id::text)
         || ' · ' || count(*) || ' órdenes · RD$' || round(sum(h.sin_comprobante), 2)
         || ' · con crédito fiscal ' || count(*) filter (where h.con_credito)
         || ' · última ' || to_char(max(h.ultimo_cobro) at time zone 'America/Santo_Domingo', 'DD/MM/YYYY')
  from hueco h
  left join public.businesses b on b.id = h.business_id
  group by h.business_id, b.business_name, b.branch_name
)
select seccion, detalle
from filas
order by orden, sub;
