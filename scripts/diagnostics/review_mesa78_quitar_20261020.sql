-- MESA78, cuenta 8cdb3c92 (20-oct ~00:43): al quitar un producto el servidor
-- respondió «otro equipo quitó este producto». ¿Qué le pasó a esa línea?
-- Línea de tiempo de la cuenta: cambios sueltos (incluye mover a subcuentas
-- y unir líneas), cambios de grupo, productos quitados y las líneas de hoy.
-- (SOLO LECTURA)
with o as (
  select id from public.orders where id::text like '8cdb3c92%'
),
t as (
  select e.created_at as at, 'CAMBIO ' || e.kind as que,
         format('línea %s · %s%s', coalesce(left(e.target_id::text, 8), '-'),
                coalesce(e.result ->> 'status', '?'),
                coalesce(' · ' || (e.result ->> 'reason'), '')) as detalle
    from public.order_edit_ops e join o on o.id = e.order_id
  union all
  select g.created_at, 'GRUPO ' || (a ->> 'kind'),
         format('línea %s%s · %s', left(coalesce(a ->> 'item_id', '-'), 8),
                coalesce(' (de ' || left(a ->> 'source_id', 8) || ')', ''),
                coalesce('cant ' || (a -> 'args' ->> 'qty'), ''))
    from public.order_group_edit_ops g join o on o.id = g.order_id
    cross join lateral jsonb_array_elements(g.payload) a
  union all
  select r.removed_at, 'QUITADO ' || r.change_type,
         format('línea %s · %s · %s → %s', left(r.item_id::text, 8), r.product_name,
                r.qty_before::float8, r.qty_after::float8)
    from public.order_item_removals r join o on o.id = r.order_id
  union all
  select i.created_at, 'LÍNEA hoy',
         format('línea %s · %s x%s · %s · %s', left(i.id::text, 8), i.product_name,
                coalesce(i.qty, i.quantity)::float8, i.status::text,
                coalesce((select c.label from public.order_checks c where c.id = i.check_id), 'sin subcuenta'))
    from public.order_items i join o on o.id = i.order_id
)
select to_char(at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS') as hora,
       que, detalle
  from t
 order by at, que;
