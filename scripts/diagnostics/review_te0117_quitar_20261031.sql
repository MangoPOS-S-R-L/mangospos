-- CAFETERIA MARICELA (1971ae49), mesa TE0117 (video 31-oct): «Quitar
-- producto» sobre Costilla BBQ cierra el modal pero la línea sigue en la
-- cuenta. ¿Llegó el retiro al servidor?
-- Cuentas del negocio de los últimos 3 días en la mesa TE0117 o con Costilla
-- (en la cuenta o quitada):
--   GRUPO delete / CAMBIO  = el servidor ACEPTÓ el cambio (un rechazo hace
--                            rollback y no deja fila).
--   QUITADO                = el registro de retiros lo anotó.
--   APROBACIÓN PIN         = el servidor validó un PIN de supervisor (D1).
--   LÍNEA hoy              = cómo están las líneas ahora.
-- Si no hay GRUPO delete ni QUITADO para Costilla: el retiro nunca llegó o el
-- servidor lo rechazó (mirar en el equipo «Sincronización» → «Sin resolver»).
-- (SOLO LECTURA)
with o as (
  select ord.id, coalesce(dt.code, dt.label, '-') as mesa
    from public.orders ord
    join public.table_sessions ts on ts.id = ord.session_id
    left join public.dining_tables dt on dt.id = ts.table_id
    left join public.zones z on z.id = dt.zone_id
   where coalesce(nullif(to_jsonb(ord) ->> 'business_id', '')::uuid,
                  nullif(to_jsonb(ts) ->> 'business_id', '')::uuid,
                  z.business_id) = '1971ae49-935c-464a-9bfc-131d76a63be3'::uuid
     and ord.created_at >= now() - interval '3 days'
     and (dt.code ilike '%TE0117%' or dt.label ilike '%TE0117%'
          or exists (select 1 from public.order_items i
                      where i.order_id = ord.id and i.product_name ilike '%costilla%')
          or exists (select 1 from public.order_item_removals r
                      where r.order_id = ord.id and r.product_name ilike '%costilla%'))
),
t as (
  select o.mesa, o.id as order_id, e.created_at as at, 'CAMBIO ' || e.kind as que,
         format('línea %s · %s%s', coalesce(left(e.target_id::text, 8), '-'),
                coalesce(e.result ->> 'status', '?'),
                coalesce(' · ' || (e.result ->> 'reason'), '')) as detalle
    from public.order_edit_ops e join o on o.id = e.order_id
  union all
  select o.mesa, o.id, g.created_at, 'GRUPO ' || (a ->> 'kind'),
         format('línea %s%s · %s%s', left(coalesce(a ->> 'item_id', '-'), 8),
                coalesce(' (de ' || left(a ->> 'source_id', 8) || ')', ''),
                coalesce('cant ' || (a -> 'args' ->> 'qty'), ''),
                case when a -> 'args' ? 'approval_token' then ' · con PIN' else '' end)
    from public.order_group_edit_ops g join o on o.id = g.order_id
    cross join lateral jsonb_array_elements(g.payload) a
  union all
  select o.mesa, o.id, r.removed_at, 'QUITADO ' || r.change_type,
         format('línea %s · %s · %s → %s', left(r.item_id::text, 8), r.product_name,
                r.qty_before::float8, r.qty_after::float8)
    from public.order_item_removals r join o on o.id = r.order_id
  union all
  select o.mesa, o.id, ap.created_at, 'APROBACIÓN PIN',
         format('líneas %s · empleado %s',
                (select string_agg(left(x::text, 8), ', ') from unnest(ap.item_ids) x),
                coalesce(left(ap.approved_by_employee_id::text, 8), '-'))
    from public.order_item_removal_approvals ap join o on o.id = ap.order_id
  union all
  select o.mesa, o.id, i.created_at, 'LÍNEA hoy',
         format('línea %s · %s x%s · %s · %s', left(i.id::text, 8), i.product_name,
                coalesce(i.qty, i.quantity)::float8, i.status::text,
                coalesce((select c.label from public.order_checks c where c.id = i.check_id), 'sin subcuenta'))
    from public.order_items i join o on o.id = i.order_id
)
select mesa, left(order_id::text, 8) as cuenta,
       to_char(at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS') as hora,
       que, detalle
  from t
 order by order_id, at, que;
