-- CAFETERIA MARICELA, TE0117, cuenta 7a2abcb0: los intentos de quitar
-- COSTILLA BBQ no dejaron rastro en el servidor (un rechazo hace rollback).
-- El servidor rechaza borrar algo ya enviado por una de dos razones:
--   FACTURA   = la cuenta (o su subcuenta) ya tiene un comprobante activo:
--               «No se puede eliminar un producto de una cuenta ya facturada».
--   PERMISO   = la cuenta conectada que abrió la mesa no tiene
--               ventas.orden.eliminar_item (42501) y no hubo PIN de supervisor.
-- (SOLO LECTURA)
select 'FACTURA' as tipo,
       to_char(fd.created_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS') as hora,
       fd.ncf_number as detalle,
       coalesce(fd.status, '?') as estado,
       coalesce((select c.label from public.order_checks c where c.id = fd.check_id), 'toda la cuenta') as alcance
  from public.fiscal_documents fd
 where fd.order_id::text like '7a2abcb0%'
union all
select 'PERMISO',
       to_char(ts.opened_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS'),
       coalesce(p.full_name, '') || ' <' || coalesce(p.email, ts.opened_by::text) || '>',
       case when coalesce((
              select bool_or(ep.allowed)
                from public.fn_user_effective_permissions(
                       ts.opened_by, '1971ae49-935c-464a-9bfc-131d76a63be3'::uuid) ep
               where ep.code = 'ventas.orden.eliminar_item'), false)
            then 'SÍ puede eliminar' else 'NO puede eliminar' end,
       'abrió la mesa'
  from public.orders o
  join public.table_sessions ts on ts.id = o.session_id
  left join public.profiles p on p.id = ts.opened_by
 where o.id::text like '7a2abcb0%'
 order by 1, 2;
