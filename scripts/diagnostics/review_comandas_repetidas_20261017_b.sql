-- =============================================================================
-- Comandas repetidas 17-oct — 2ª vuelta (SOLO LECTURA)
-- =============================================================================
-- La 1ª vuelta mostró que FAJITAS / EXTRA DE TORTILLAS / TACOS DE BIRRIA de la
-- cuenta 2e73976e (La Cocina Mexicana, MESA 6) se crearon en el servidor a las
-- 18:35–18:36, pero esa cuenta se abrió a las 18:40:23: vivían en OTRA cuenta y
-- llegaron después. El servidor los confirmó a cocina recién a las 19:40:03 con
-- la RPC vieja de orden completa (solo la usan versiones anteriores a c6f03b3f).
--
-- Una sola tabla, hora de República Dominicana:
--   1 CUENTA     cuentas de hoy de la MESA 6 y cuentas que tuvieron esos platos
--   2 PRODUCTO   sus productos 18:25–19:50 (también los anulados)
--   3 HISTORIAL  todo lo registrado de esas cuentas, sesiones y productos
--   4 QUIÉN      qué equipo y versión mandó cada comanda de esas cuentas
--   5 EQUIPO     versión de la app de cada equipo de los 2 negocios
--   6 COLA       cola de impresión en la nube de hoy por estado
--   7 MESA1      foto de la tablet de nicole (v2.0.22): «Enviar Pedido» con
--                1 × Mofongo de Pollo dio «Error al enviar el pedido» ~21:10.
--                Productos de esa cuenta y sus comandas
--   8 MESA1-COM  comandas de esa cuenta: hora, quién, función y versión
--   9 D13        Medio Tiempo, comanda de bar #304B9405: la NOTA «CON FRESA» era
--                solo del Mojito Chinola y salió también en el Daiquiri. Cada
--                línea con su nota guardada, hora y autor
--  10 D13-COM    comandas de esa cuenta y desde qué equipo/versión
--  11 MI-USUARIO equipos que tienen abierta la sesión de cristiangomez0517@gmail.com
--                (comanda «con mi usuario» en La Cocina Mexicana, 16-oct)
--  12 MI-COMANDA comandas registradas a nombre de ese usuario desde el 15-oct
-- =============================================================================
with
win as (
  select now() - interval '30 hours' as desde
),
foto as (
  select o.id, ts.table_id, coalesce(ts.business_id, z.business_id) as business_id
    from public.orders o
    join public.table_sessions ts on ts.id = o.session_id
    left join public.dining_tables dt on dt.id = ts.table_id
    left join public.zones z on z.id = dt.zone_id
   where o.id between '2e73976e-0000-0000-0000-000000000000'::uuid
                  and '2e73976e-ffff-ffff-ffff-ffffffffffff'::uuid
),
c14 as (
  select coalesce(ts.business_id, z.business_id) as business_id
    from public.orders o
    join public.table_sessions ts on ts.id = o.session_id
    left join public.dining_tables dt on dt.id = ts.table_id
    left join public.zones z on z.id = dt.zone_id
   where o.id between 'eba1c4b3-0000-0000-0000-000000000000'::uuid
                  and 'eba1c4b3-ffff-ffff-ffff-ffffffffffff'::uuid
),
m1 as (
  select o.id, o.created_at, o.closed_at, o.status_ext::text as estado,
         coalesce(ts.business_id, z.business_id) as business_id
    from public.orders o
    join public.table_sessions ts on ts.id = o.session_id
    join public.dining_tables dt on dt.id = ts.table_id
    left join public.zones z on z.id = dt.zone_id
   where o.created_at >= (select desde from win)
     and upper(replace(trim(dt.code), ' ', '')) = 'MESA1'
     and exists (
       select 1 from public.order_items x
        where x.order_id = o.id
          and x.product_name ilike 'mofongo de pollo%'
          and x.created_at between timestamptz '2026-10-17 20:30:00-04'
                               and timestamptz '2026-10-17 21:40:00-04')
),
biz as (
  select business_id from foto union select business_id from c14
  union select business_id from m1
),
d13 as (
  select o.id, o.created_at, coalesce(ts.business_id, z.business_id) as business_id
    from public.orders o
    join public.table_sessions ts on ts.id = o.session_id
    left join public.dining_tables dt on dt.id = ts.table_id
    left join public.zones z on z.id = dt.zone_id
   where o.id between '304b9405-0000-0000-0000-000000000000'::uuid
                  and '304b9405-ffff-ffff-ffff-ffffffffffff'::uuid
),
yo as (
  select u.id from auth.users u where lower(u.email) = 'cristiangomez0517@gmail.com'
),
yo_dev as (
  select d.*, coalesce(to_jsonb(b) ->> 'business_name', '?') as negocio
    from public.device_sessions d
    left join public.businesses b on b.id = d.business_id
   where d.user_id in (select id from yo)
     and (d.signed_out_at is null or d.last_seen_at >= now() - interval '3 days')
),
yo_com as (
  select h.changed_at, h.label, h.source, h.changes, h.business_id,
         coalesce(to_jsonb(b) ->> 'business_name', '?') as negocio
    from public.change_history h
    left join public.businesses b on b.id = h.business_id
   where h.actor_user_id in (select id from yo)
     and h.table_name = 'kitchen_rounds'
     and h.changed_at >= timestamptz '2026-10-15 00:00:00-04'
),
m1_hist as (
  select h.changed_at, h.actor_name, h.actor_user_id, h.source, h.changes, h.row_id
    from public.change_history h
    join m1 on m1.business_id = h.business_id and h.row_id = m1.id::text
   where h.table_name = 'kitchen_rounds'
     and h.changed_at >= m1.created_at
),
cand as (
  select o.id, o.session_id, o.created_at, o.closed_at, o.status_ext::text as estado,
         to_jsonb(o) as j, coalesce(dt.code, '?') as mesa,
         ts.opened_at, ts.closed_at as sesion_cerrada
    from public.orders o
    join public.table_sessions ts on ts.id = o.session_id
    left join public.dining_tables dt on dt.id = ts.table_id
    left join public.zones z on z.id = dt.zone_id
   where coalesce(ts.business_id, z.business_id) = (select business_id from foto)
     and o.created_at >= (select desde from win)
     and (ts.table_id = (select table_id from foto)
          or exists (
            select 1 from public.order_items x
             where x.order_id = o.id
               and x.product_name in ('FAJITAS', 'EXTRA DE TORTILLAS', 'TACOS DE BIRRIA')
               and x.created_at between timestamptz '2026-10-17 18:25:00-04'
                                    and timestamptz '2026-10-17 18:45:00-04'))
),
it as (
  select oi.id, oi.order_id, oi.product_name, oi.quantity, oi.status::text as estado,
         oi.created_at, to_jsonb(oi) as j
    from cand
    join public.order_items oi on oi.order_id = cand.id
),
hist as (
  select h.changed_at, h.table_name, h.action, h.label, h.context, h.actor_name,
         h.actor_user_id, h.source, h.changes, h.row_id
    from public.change_history h
   where h.business_id = (select business_id from foto)
     and h.changed_at >= (select desde from win)
     and (h.row_id in (select id::text from cand)
          or h.row_id in (select session_id::text from cand)
          or h.row_id in (select id::text from it))
),
dev as (
  select d.business_id, d.user_id, d.device_name, d.platform, d.app_version,
         d.user_name, d.employee_name, d.last_seen_at, d.signed_out_at
    from public.device_sessions d
   where d.business_id in (select business_id from biz)
     and d.last_seen_at >= (select desde from win)
),
res as (
  select p.business_id, coalesce(to_jsonb(p) ->> 'kind', '?') as tipo,
         p.status, count(*) as n,
         count(*) filter (where p.printed_at > p.created_at + interval '2 minutes') as tarde
    from public.print_jobs p
   where p.business_id in (select business_id from biz)
     and p.created_at >= (select desde from win)
   group by 1, 2, 3
),
salida as (
  select 1 as orden, to_char(cand.created_at, 'YYYYMMDDHH24MISSUS') as k,
         format('mesa %s | cuenta %s | sesión %s (abierta %s, cerrada %s) | cuenta abierta %s | cerrada %s | estado %s | revisión: %s %s | tomada por mesa %s',
                cand.mesa, left(cand.id::text, 8), left(cand.session_id::text, 8),
                to_char(cand.opened_at at time zone 'America/Santo_Domingo', 'HH24:MI:SS'),
                coalesce(to_char(cand.sesion_cerrada at time zone 'America/Santo_Domingo', 'HH24:MI:SS'), '-'),
                to_char(cand.created_at at time zone 'America/Santo_Domingo', 'HH24:MI:SS'),
                coalesce(to_char(cand.closed_at at time zone 'America/Santo_Domingo', 'HH24:MI:SS'), '-'),
                cand.estado,
                coalesce(cand.j ->> 'review_reason', '-'),
                coalesce('(de ' || left(cand.j ->> 'review_source_order_id', 8) || ')', ''),
                coalesce(left(cand.j ->> 'taken_at_table_id', 8), '-')) as detalle
    from cand
  union all
  select 2, left(it.order_id::text, 8) || to_char(it.created_at, 'YYYYMMDDHH24MISSUS'),
         format('cuenta %s | %s x%s | estado %s | agregado %s | cocina(servidor) %s | por %s | línea %s',
                left(it.order_id::text, 8), it.product_name, it.quantity, it.estado,
                to_char(it.created_at at time zone 'America/Santo_Domingo', 'HH24:MI:SS'),
                coalesce(to_char((it.j ->> 'kitchen_sent_at')::timestamptz
                                   at time zone 'America/Santo_Domingo', 'HH24:MI:SS'), 'NUNCA'),
                coalesce(nullif(trim(coalesce(e.first_name, '') || ' ' || coalesce(e.last_name, '')), ''), '-'),
                left(it.id::text, 8))
    from it
    left join public.employees e on e.id::text = it.j ->> 'created_by_employee_id'
   where it.created_at between timestamptz '2026-10-17 18:25:00-04'
                           and timestamptz '2026-10-17 19:50:00-04'
  union all
  select 3, to_char(hist.changed_at, 'YYYYMMDDHH24MISSUS'),
         format('%s | %s %s «%s» %s | por %s | vía %s | fila %s | %s',
                to_char(hist.changed_at at time zone 'America/Santo_Domingo', 'HH24:MI:SS'),
                hist.table_name, hist.action, hist.label,
                coalesce(nullif(hist.context, ''), ''),
                hist.actor_name, coalesce(hist.source, '-'), left(hist.row_id, 8),
                left(hist.changes::text, 200))
    from hist
  union all
  select 4, to_char(hist.changed_at, 'YYYYMMDDHH24MISSUS'),
         format('%s | comanda por %s vía %s | equipo(s) de ese usuario: %s',
                to_char(hist.changed_at at time zone 'America/Santo_Domingo', 'HH24:MI:SS'),
                hist.actor_name, coalesce(hist.source, '-'),
                coalesce((select string_agg(format('%s (%s, versión %s)',
                                                   coalesce(d.device_name, '?'),
                                                   coalesce(d.platform, '?'),
                                                   coalesce(d.app_version, '?')), ' · ')
                            from dev d where d.user_id = hist.actor_user_id),
                         'sin equipo registrado'))
    from hist
   where hist.table_name = 'kitchen_rounds'
  union all
  select 5, coalesce(b.n, '') || coalesce(dev.app_version, '') || coalesce(dev.device_name, ''),
         format('%s | %s | %s | versión %s | usuario %s | empleado %s | visto %s | %s',
                coalesce(b.n, '?'),
                coalesce(dev.device_name, '?'), coalesce(dev.platform, '?'),
                coalesce(dev.app_version, '?'), coalesce(dev.user_name, '-'),
                coalesce(dev.employee_name, '-'),
                to_char(dev.last_seen_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI'),
                case when dev.signed_out_at is null then 'conectado' else 'salió' end)
    from dev
    left join lateral (
      select coalesce(to_jsonb(bb) ->> 'business_name', '?') as n
        from public.businesses bb where bb.id = dev.business_id
    ) b on true
  union all
  select 6, coalesce(b.n, '') || res.tipo || res.status,
         format('%s | %s | %s: %s trabajos (%s salieron > 2 min tarde)',
                coalesce(b.n, '?'), res.tipo, res.status, res.n, res.tarde)
    from res
    left join lateral (
      select coalesce(to_jsonb(bb) ->> 'business_name', '?') as n
        from public.businesses bb where bb.id = res.business_id
    ) b on true
  union all
  select 7, left(oi.order_id::text, 8) || to_char(oi.created_at, 'YYYYMMDDHH24MISSUS'),
         format('%s | cuenta %s (%s, cerrada %s) | %s x%s | estado %s | agregado %s | cocina(servidor) %s | por %s',
                coalesce(b.n, '?'), left(m1.id::text, 8), m1.estado,
                coalesce(to_char(m1.closed_at at time zone 'America/Santo_Domingo', 'HH24:MI:SS'), '-'),
                oi.product_name, oi.quantity, oi.status::text,
                to_char(oi.created_at at time zone 'America/Santo_Domingo', 'HH24:MI:SS'),
                coalesce(to_char((to_jsonb(oi) ->> 'kitchen_sent_at')::timestamptz
                                   at time zone 'America/Santo_Domingo', 'HH24:MI:SS'), 'NUNCA'),
                coalesce(nullif(trim(coalesce(e.first_name, '') || ' ' || coalesce(e.last_name, '')), ''), '-'))
    from m1
    join public.order_items oi on oi.order_id = m1.id
    left join public.employees e on e.id::text = to_jsonb(oi) ->> 'created_by_employee_id'
    left join lateral (
      select coalesce(to_jsonb(bb) ->> 'business_name', '?') as n
        from public.businesses bb where bb.id = m1.business_id
    ) b on true
  union all
  select 8, to_char(m1_hist.changed_at, 'YYYYMMDDHH24MISSUS'),
         format('%s | cuenta %s | comanda por %s vía %s | %s | equipo(s): %s',
                to_char(m1_hist.changed_at at time zone 'America/Santo_Domingo', 'HH24:MI:SS'),
                left(m1_hist.row_id, 8), m1_hist.actor_name, coalesce(m1_hist.source, '-'),
                left(m1_hist.changes::text, 200),
                coalesce((select string_agg(format('%s (%s, versión %s)',
                                                   coalesce(d.device_name, '?'),
                                                   coalesce(d.platform, '?'),
                                                   coalesce(d.app_version, '?')), ' · ')
                            from dev d where d.user_id = m1_hist.actor_user_id),
                         'sin equipo registrado'))
    from m1_hist
  union all
  select 9, to_char(oi.created_at, 'YYYYMMDDHH24MISSUS'),
         format('%s x%s | nota «%s» | estado %s | agregado %s | cocina(servidor) %s | por %s | línea %s | versión %s',
                oi.product_name, oi.quantity,
                coalesce(nullif(replace(oi.notes, E'\n', ' / '), ''), '-'),
                oi.status::text,
                to_char(oi.created_at at time zone 'America/Santo_Domingo', 'HH24:MI:SS.MS'),
                coalesce(to_char((to_jsonb(oi) ->> 'kitchen_sent_at')::timestamptz
                                   at time zone 'America/Santo_Domingo', 'HH24:MI:SS'), 'NUNCA'),
                coalesce(nullif(trim(coalesce(e.first_name, '') || ' ' || coalesce(e.last_name, '')), ''), '-'),
                left(oi.id::text, 8),
                coalesce(to_jsonb(oi) ->> 'version', '-'))
    from d13
    join public.order_items oi on oi.order_id = d13.id
    left join public.employees e on e.id::text = to_jsonb(oi) ->> 'created_by_employee_id'
  union all
  select 10, to_char(h.changed_at, 'YYYYMMDDHH24MISSUS'),
         format('%s | %s %s «%s» | por %s | vía %s | %s | equipo(s): %s',
                to_char(h.changed_at at time zone 'America/Santo_Domingo', 'HH24:MI:SS'),
                h.table_name, h.action, h.label, h.actor_name, coalesce(h.source, '-'),
                left(h.changes::text, 220),
                coalesce((select string_agg(format('%s (%s, versión %s)',
                                                   coalesce(d.device_name, '?'),
                                                   coalesce(d.platform, '?'),
                                                   coalesce(d.app_version, '?')), ' · ')
                            from public.device_sessions d
                           where d.user_id = h.actor_user_id
                             and d.business_id = h.business_id),
                         'sin equipo registrado'))
    from d13
    join public.change_history h
      on h.business_id = d13.business_id
     and h.changed_at >= d13.created_at
     and (h.row_id = d13.id::text
          or h.row_id in (select x.id::text from public.order_items x where x.order_id = d13.id))
  union all
  select 11, yo_dev.negocio || coalesce(yo_dev.device_name, ''),
         format('%s | %s | %s | versión %s | entró %s | visto %s | %s',
                yo_dev.negocio, coalesce(yo_dev.device_name, '?'),
                coalesce(yo_dev.platform, '?'), coalesce(yo_dev.app_version, '?'),
                to_char(yo_dev.signed_in_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI'),
                to_char(yo_dev.last_seen_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI'),
                case when yo_dev.signed_out_at is null then 'SESIÓN ABIERTA' else 'cerró sesión' end)
    from yo_dev
  union all
  select 12, to_char(yo_com.changed_at, 'YYYYMMDDHH24MISSUS'),
         format('%s | %s | mesa «%s» | vía %s | %s',
                to_char(yo_com.changed_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS'),
                yo_com.negocio, yo_com.label, coalesce(yo_com.source, '-'),
                left(yo_com.changes::text, 200))
    from yo_com
)
select case orden
         when 1 then '1 CUENTA' when 2 then '2 PRODUCTO' when 3 then '3 HISTORIAL'
         when 4 then '4 QUIÉN' when 5 then '5 EQUIPO' when 6 then '6 COLA'
         when 7 then '7 MESA1' when 8 then '8 MESA1-COM'
         when 9 then '9 D13' when 10 then '10 D13-COM'
         when 11 then '11 MI-USUARIO' else '12 MI-COMANDA'
       end as seccion,
       detalle
  from salida
 order by orden, k;
