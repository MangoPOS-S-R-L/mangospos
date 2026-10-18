-- =============================================================================
-- Comandas repetidas, productos de más y sincronización — 17-oct (SOLO LECTURA)
-- =============================================================================
-- Fotos del dueño: comanda #2E73976E (MESA 6) salió 2 veces, la 2ª casi al irse
-- los clientes (pie 19:40:03, abierta 18:40); bar de la Mesa C14 (Corona +
-- Coca Cola Cero) recibió más productos de los digitados.
--
-- Una sola tabla, hora de República Dominicana:
--   1 FUNCIONES  ¿están vivas las piezas que evitan duplicados?
--   2 CUENTA     las cuentas de las fotos
--   3 PRODUCTO   cada línea: cuándo entró, cuándo la confirmó el servidor a
--                cocina (kitchen_sent_at = 1ª vez) y quién la digitó
--   4 COLA       comandas de esas cuentas que pasaron por la cola de la nube
--                (print_jobs) y la HORA IMPRESA dentro del papel guardado
--   5 HISTORIAL  cambios registrados de esas cuentas (si el historial los tiene)
--   6 DOBLE      mismo producto agregado 2+ veces en la misma cuenta en < 2 min
--   7 TARDÍA     comandas de hoy que salieron de la cola > 2 min tarde o siguen
--                pendientes
--   8 RESUMEN    cola de impresión de hoy por estado
--   9 EQUIPO     versión de la app de cada equipo activo
-- =============================================================================
with
win as (
  select now() - interval '30 hours' as desde
),
fn as (
  select f.nombre, f.para,
         exists (
           select 1 from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname = f.nombre
         ) as viva,
         exists (
           select 1 from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname = f.nombre
              and p.prosrc like '%DELIVERY_UNCERTAIN%'
         ) as nueva
    from (values
      ('fn_add_item_from_menu_idempotent',
       'alta de producto sin duplicar si se corta la respuesta (20260929_0001)'),
      ('fn_confirm_order_items_to_kitchen',
       'confirmar solo la ronda impresa (20261010_0002)'),
      ('fn_renew_print_job_claims',
       'el agente renueva comandas en fila (20261009_0001)'),
      ('fn_claim_print_job', 'reclamo atómico de la cola de impresión'),
      ('fn_reclaim_stale_print_jobs',
       'trabajos colgados: la versión nueva NO los reimprime (DELIVERY_UNCERTAIN)')
    ) as f(nombre, para)
),
ord_base as (
  select o.id, o.created_at, o.closed_at, o.status_ext::text as estado,
         coalesce(dt.code, '?') as mesa,
         coalesce(ts.business_id, z.business_id) as business_id,
         to_jsonb(ts) ->> 'precheck_printed_at' as precuenta,
         'FOTO #2E73976E' as caso
    from public.orders o
    join public.table_sessions ts on ts.id = o.session_id
    left join public.dining_tables dt on dt.id = ts.table_id
    left join public.zones z on z.id = dt.zone_id
   where o.id between '2e73976e-0000-0000-0000-000000000000'::uuid
                  and '2e73976e-ffff-ffff-ffff-ffffffffffff'::uuid
  union all
  select o.id, o.created_at, o.closed_at, o.status_ext::text,
         coalesce(dt.code, '?'),
         coalesce(ts.business_id, z.business_id),
         to_jsonb(ts) ->> 'precheck_printed_at',
         'MESA C14'
    from public.orders o
    join public.table_sessions ts on ts.id = o.session_id
    join public.dining_tables dt on dt.id = ts.table_id
    left join public.zones z on z.id = dt.zone_id
   where o.created_at >= (select desde from win)
     and upper(trim(dt.code)) = 'C14'
     and exists (
       select 1 from public.order_items x
        where x.order_id = o.id and x.product_name ilike '%corona%'
     )
),
ord as (
  select ob.*,
         coalesce(to_jsonb(b) ->> 'business_name', '?')
           || coalesce(' · ' || (to_jsonb(b) ->> 'branch_name'), '') as negocio
    from ord_base ob
    left join public.businesses b on b.id = ob.business_id
),
biz as (
  select distinct business_id from ord where business_id is not null
),
it as (
  select ord.caso, ord.mesa, oi.id, oi.order_id, oi.product_name,
         oi.quantity, oi.status::text as estado, oi.created_at,
         to_jsonb(oi) as j
    from ord
    join public.order_items oi on oi.order_id = ord.id
),
pj as (
  select ord.caso, ord.mesa, p.created_at, p.printed_at, p.status,
         to_jsonb(p) - 'data_hex' as j,
         case when p.data_hex ~ '^([0-9a-fA-F]{2})+$'
              then encode(decode(p.data_hex, 'hex'), 'escape')
         end as papel
    from ord
    join public.print_jobs p
      on p.business_id = ord.business_id
     and p.created_at >= ord.created_at - interval '1 minute'
     and to_jsonb(p) ->> 'idempotency_key' like 'kitchen-' || ord.id::text || '%'
),
hist as (
  select ord.caso, ord.mesa, h.changed_at, h.table_name, h.action, h.label,
         h.actor_name, h.source, h.changes
    from ord
    join public.change_history h
      on h.business_id = ord.business_id
     and h.changed_at >= ord.created_at - interval '1 minute'
     and (h.row_id = ord.id::text
          or h.row_id in (select x.id::text from it x where x.order_id = ord.id))
),
dob as (
  select coalesce(ts.business_id, z.business_id) as business_id,
         coalesce(dt.code, '?') as mesa, b2.order_id, b2.product_name,
         a2.created_at as primero, b2.created_at as segundo,
         extract(epoch from b2.created_at - a2.created_at) as seg,
         a2.status::text as estado_a, b2.status::text as estado_b,
         to_jsonb(a2) ->> 'kitchen_sent_at' as cocina_a,
         to_jsonb(b2) ->> 'kitchen_sent_at' as cocina_b
    from public.orders o
    join public.table_sessions ts on ts.id = o.session_id
    left join public.dining_tables dt on dt.id = ts.table_id
    left join public.zones z on z.id = dt.zone_id
    join public.order_items b2 on b2.order_id = o.id
    join lateral (
      select a.* from public.order_items a
       where a.order_id = b2.order_id
         and a.product_name = b2.product_name
         and a.id <> b2.id
         and a.created_at <= b2.created_at
         and a.created_at > b2.created_at - interval '2 minutes'
       order by a.created_at desc
       limit 1
    ) a2 on true
   where o.created_at >= (select desde from win) - interval '12 hours'
     and coalesce(ts.business_id, z.business_id) in (select business_id from biz)
     and b2.created_at >= (select desde from win)
),
late as (
  select p.business_id, p.created_at, p.printed_at, p.status,
         to_jsonb(p) - 'data_hex' as j,
         case when p.data_hex ~ '^([0-9a-fA-F]{2})+$'
              then encode(decode(p.data_hex, 'hex'), 'escape')
         end as papel
    from public.print_jobs p
   where p.business_id in (select business_id from biz)
     and p.created_at >= (select desde from win)
     and coalesce(to_jsonb(p) ->> 'kind', '') = 'kitchen_order'
     and (p.printed_at > p.created_at + interval '2 minutes'
          or p.status not in ('printed', 'done', 'completed', 'cancelled'))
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
dev as (
  select d.business_id, d.device_name, d.platform, d.app_version,
         d.user_name, d.employee_name, d.last_seen_at, d.signed_out_at
    from public.device_sessions d
   where d.business_id in (select business_id from biz)
     and d.last_seen_at >= (select desde from win)
),
salida as (
  select 1 as orden, f.nombre as k,
         format('%s  %s  — %s', case when f.viva then 'SÍ' else 'NO' end
                || case when f.nombre = 'fn_reclaim_stale_print_jobs' and f.viva
                        then case when f.nueva then ' (nueva)' else ' (VIEJA)' end
                        else '' end,
                f.nombre, f.para) as detalle
    from fn f
  union all
  select 2, ord.caso || ord.id::text,
         format('%s | %s | mesa %s | cuenta %s | abierta %s | última precuenta %s | 1er cobro %s | cerrada %s | estado %s',
                ord.caso, ord.negocio, ord.mesa, left(ord.id::text, 8),
                to_char(ord.created_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS'),
                coalesce(to_char(ord.precuenta::timestamptz at time zone 'America/Santo_Domingo', 'HH24:MI:SS'), '-'),
                coalesce((select to_char(min(pay.created_at) at time zone 'America/Santo_Domingo', 'HH24:MI:SS')
                            from public.payments pay where pay.order_id = ord.id), '-'),
                coalesce(to_char(ord.closed_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS'), '-'),
                ord.estado)
    from ord
  union all
  select 3, it.caso || to_char(it.created_at, 'YYYYMMDDHH24MISSUS'),
         format('%s | %s x%s | estado %s | agregado %s | cocina(servidor) %s | por %s | mods: %s | subcuenta %s | línea %s',
                it.caso, it.product_name, it.quantity, it.estado,
                to_char(it.created_at at time zone 'America/Santo_Domingo', 'HH24:MI:SS'),
                coalesce(to_char((it.j ->> 'kitchen_sent_at')::timestamptz
                                   at time zone 'America/Santo_Domingo', 'HH24:MI:SS'), 'NUNCA'),
                coalesce(nullif(trim(coalesce(e.first_name, '') || ' ' || coalesce(e.last_name, '')), ''), '-'),
                coalesce((select string_agg(m.name, ', ') from public.order_item_modifiers m
                           where m.item_id = it.id), '-'),
                coalesce(left(it.j ->> 'check_id', 8), '-'),
                left(it.id::text, 8))
    from it
    left join public.employees e
      on e.id::text = it.j ->> 'created_by_employee_id'
  union all
  select 4, pj.caso || to_char(pj.created_at, 'YYYYMMDDHH24MISSUS'),
         format('%s | área %s | estado %s | encolada %s | impresa %s | horas DENTRO del papel: %s | intentos %s | reclamada por %s | error %s',
                pj.caso, coalesce(pj.j ->> 'area_code', '?'), pj.status,
                to_char(pj.created_at at time zone 'America/Santo_Domingo', 'HH24:MI:SS'),
                coalesce(to_char(pj.printed_at at time zone 'America/Santo_Domingo', 'HH24:MI:SS'), '-'),
                coalesce((select string_agg(m[1], ' / ')
                            from regexp_matches(pj.papel, '([0-2][0-9]:[0-5][0-9]:[0-5][0-9])', 'g') m), '-'),
                coalesce(pj.j ->> 'retry_count', pj.j ->> 'attempts', pj.j ->> 'print_attempts', '-'),
                coalesce(left(coalesce(pj.j ->> 'claimed_by', pj.j ->> 'print_claimed_by'), 12), '-'),
                left(coalesce(pj.j ->> 'last_error', pj.j ->> 'error', pj.j ->> 'print_error', '-'), 120))
    from pj
  union all
  select 5, hist.caso || to_char(hist.changed_at, 'YYYYMMDDHH24MISSUS'),
         format('%s | %s | %s %s «%s» | por %s | vía %s | %s',
                hist.caso,
                to_char(hist.changed_at at time zone 'America/Santo_Domingo', 'HH24:MI:SS'),
                hist.table_name, hist.action, hist.label, hist.actor_name,
                coalesce(hist.source, '-'), left(hist.changes::text, 160))
    from hist
  union all
  select 6, dob.mesa || to_char(dob.segundo, 'YYYYMMDDHH24MISSUS'),
         format('mesa %s | cuenta %s | %s | 1º %s (%s, cocina %s) → 2º %s (%s, cocina %s) | %s s después',
                dob.mesa, left(dob.order_id::text, 8), dob.product_name,
                to_char(dob.primero at time zone 'America/Santo_Domingo', 'HH24:MI:SS'),
                dob.estado_a,
                coalesce(to_char(dob.cocina_a::timestamptz at time zone 'America/Santo_Domingo', 'HH24:MI:SS'), 'NUNCA'),
                to_char(dob.segundo at time zone 'America/Santo_Domingo', 'HH24:MI:SS'),
                dob.estado_b,
                coalesce(to_char(dob.cocina_b::timestamptz at time zone 'America/Santo_Domingo', 'HH24:MI:SS'), 'NUNCA'),
                round(dob.seg::numeric, 2))
    from dob
  union all
  select 7, to_char(late.created_at, 'YYYYMMDDHH24MISSUS'),
         format('cuenta %s | área %s | estado %s | encolada %s | impresa %s | %s min tarde | horas en el papel: %s | error %s',
                coalesce(substring(late.j ->> 'idempotency_key' from 'kitchen-(.{8})'), '?'),
                coalesce(late.j ->> 'area_code', '?'), late.status,
                to_char(late.created_at at time zone 'America/Santo_Domingo', 'HH24:MI:SS'),
                coalesce(to_char(late.printed_at at time zone 'America/Santo_Domingo', 'HH24:MI:SS'), '-'),
                coalesce(round(extract(epoch from late.printed_at - late.created_at)::numeric / 60, 1)::text, '-'),
                coalesce((select string_agg(m[1], ' / ')
                            from regexp_matches(late.papel, '([0-2][0-9]:[0-5][0-9]:[0-5][0-9])', 'g') m), '-'),
                left(coalesce(late.j ->> 'last_error', late.j ->> 'error', '-'), 120))
    from late
  union all
  select 8, res.tipo || res.status,
         format('%s | %s: %s trabajos (%s salieron > 2 min tarde)',
                res.tipo, res.status, res.n, res.tarde)
    from res
  union all
  select 9, coalesce(dev.app_version, '') || coalesce(dev.device_name, ''),
         format('%s | %s | versión %s | usuario %s | empleado %s | visto %s | %s',
                coalesce(dev.device_name, '?'), coalesce(dev.platform, '?'),
                coalesce(dev.app_version, '?'), coalesce(dev.user_name, '-'),
                coalesce(dev.employee_name, '-'),
                to_char(dev.last_seen_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI'),
                case when dev.signed_out_at is null then 'conectado' else 'salió' end)
    from dev
)
select case orden
         when 1 then '1 FUNCIONES' when 2 then '2 CUENTA' when 3 then '3 PRODUCTO'
         when 4 then '4 COLA' when 5 then '5 HISTORIAL' when 6 then '6 DOBLE'
         when 7 then '7 TARDÍA' when 8 then '8 RESUMEN' else '9 EQUIPO'
       end as seccion,
       detalle
  from salida
 order by orden, k;
