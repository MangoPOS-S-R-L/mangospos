-- RAMON3 y ELIDO1 (18-oct): qué tiene el SERVIDOR de esas cuentas (SOLO LECTURA)
-- La tablet dice «Pendiente sync · 12/7» y «Sync parcial: 0 OK, 7 con error».
with o as (
  select o.id, o.created_at, o.closed_at, o.status_ext::text as estado,
         dt.code as mesa,
         coalesce(to_jsonb(b) ->> 'business_name', '?') as negocio
    from public.orders o
    join public.table_sessions ts on ts.id = o.session_id
    join public.dining_tables dt on dt.id = ts.table_id
    left join public.zones z on z.id = dt.zone_id
    left join public.businesses b on b.id = coalesce(ts.business_id, z.business_id)
   where o.created_at >= now() - interval '24 hours'
     and upper(replace(trim(dt.code), ' ', '')) in ('RAMON3', 'ELIDO1')
),
salida as (
  select 1 as orden, o.mesa || to_char(o.created_at, 'YYYYMMDDHH24MISS') as k,
         format('%s | mesa %s | cuenta %s | abierta %s | cerrada %s | estado %s',
                o.negocio, o.mesa, left(o.id::text, 8),
                to_char(o.created_at at time zone 'America/Santo_Domingo', 'HH24:MI'),
                coalesce(to_char(o.closed_at at time zone 'America/Santo_Domingo', 'HH24:MI'), '-'),
                o.estado) as detalle
    from o
  union all
  select 2, o.mesa || to_char(oi.created_at, 'YYYYMMDDHH24MISSUS'),
         format('mesa %s | %s x%s | estado %s | agregado %s | cocina %s | versión %s | por %s | nota «%s»',
                o.mesa, oi.product_name, oi.quantity, oi.status::text,
                to_char(oi.created_at at time zone 'America/Santo_Domingo', 'HH24:MI:SS'),
                coalesce(to_char((to_jsonb(oi) ->> 'kitchen_sent_at')::timestamptz
                                   at time zone 'America/Santo_Domingo', 'HH24:MI:SS'), 'NUNCA'),
                coalesce(to_jsonb(oi) ->> 'version', '-'),
                coalesce(nullif(trim(coalesce(e.first_name, '') || ' ' || coalesce(e.last_name, '')), ''), '-'),
                coalesce(nullif(replace(oi.notes, E'\n', ' / '), ''), '-'))
    from o
    join public.order_items oi on oi.order_id = o.id
    left join public.employees e on e.id::text = to_jsonb(oi) ->> 'created_by_employee_id'
)
select case orden when 1 then '1 CUENTA' else '2 PRODUCTO' end as seccion, detalle
  from salida
 order by orden, k;
