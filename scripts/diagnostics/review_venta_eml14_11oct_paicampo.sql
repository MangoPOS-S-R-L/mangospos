-- Pai Campo: ¿la venta sin internet del 11-oct en la mesa EML14 (Presidente Grande Light,
-- Coronas, cobro RD$500) se volvió a digitar en el servidor? (SOLO LECTURA)
-- La tablet la tiene trabada desde el 11-oct 14:50: «No se pudo resolver la mesa».
with pai as (
  select b.id from public.businesses b
   where (to_jsonb(b) ->> 'business_name') ilike '%pai%campo%'
),
o as (
  select o.id, o.created_at, o.closed_at, o.status_ext::text as estado, dt.code as mesa
    from public.orders o
    join public.table_sessions ts on ts.id = o.session_id
    left join public.dining_tables dt on dt.id = ts.table_id
    left join public.zones z on z.id = dt.zone_id
   where coalesce(ts.business_id, z.business_id) in (select id from pai)
     and o.created_at >= timestamptz '2026-10-11 12:00:00-04'
     and o.created_at <  timestamptz '2026-10-12 06:00:00-04'
     and (upper(replace(coalesce(dt.code, ''), ' ', '')) like '%EML%'
          or exists (select 1 from public.order_items x
                      where x.order_id = o.id
                        and x.product_name ilike '%grande%light%'))
)
select 'CUENTA' as tipo,
       format('mesa %s | cuenta %s | abierta %s | cerrada %s | estado %s | cobrado RD$%s',
              coalesce(o.mesa, '?'), left(o.id::text, 8),
              to_char(o.created_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI'),
              coalesce(to_char(o.closed_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI'), '-'),
              o.estado,
              coalesce((select sum(p.amount)::text from public.payments p
                         where p.order_id = o.id
                           and coalesce(to_jsonb(p) ->> 'status', 'completed') not in ('cancelled', 'refunded')), '0'))
         as detalle,
       o.created_at as orden
  from o
union all
select 'PRODUCTO',
       format('   mesa %s | %s x%s | %s | agregado %s',
              coalesce(o.mesa, '?'), oi.product_name, oi.quantity, oi.status::text,
              to_char(oi.created_at at time zone 'America/Santo_Domingo', 'HH24:MI:SS')),
       o.created_at + (oi.created_at - o.created_at) / 1000000
  from o join public.order_items oi on oi.order_id = o.id
 order by orden, tipo;
