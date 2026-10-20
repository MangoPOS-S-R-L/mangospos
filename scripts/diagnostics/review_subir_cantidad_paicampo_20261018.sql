-- ¿Por qué falla «subir cantidad» de una línea enviada? (18-oct, Pai Campo) — SOLO LECTURA
-- fn_apply_order_item_group (20261015_0001) inserta la línea nueva y copia extras/oferta.
with
need as (
  select * from (values
    ('order_item_modifiers', 'menu_item_id'),
    ('order_item_modifiers', 'modifier_id'),
    ('order_items', 'promotion_id'),
    ('order_items', 'qty'),
    ('order_items', 'original_tax_rate'),
    ('order_items', 'created_by_employee_id'),
    ('order_items', 'version')
  ) v(tabla, columna)
),
fn as (
  select f.nombre, p.oid
    from (values ('fn_apply_order_item_group'), ('fn_apply_order_edit'),
                 ('fn_reprice_order_offer_groups'), ('is_member_of_business'),
                 ('fn_recalc_order_totals'), ('fn_note_order_item_removal')) f(nombre)
    left join pg_proc p on p.proname = f.nombre and p.pronamespace = 'public'::regnamespace
),
pai as (
  select b.id from public.businesses b
   where (to_jsonb(b) ->> 'business_name') ilike '%pai%campo%'
),
ops as (
  select g.created_at, g.result ->> 'status' as estado, g.result ->> 'reason' as motivo,
         left(g.payload::text, 160) as que
    from public.order_group_edit_ops g
    join public.orders o on o.id = g.order_id
    join public.table_sessions ts on ts.id = o.session_id
    left join public.dining_tables dt on dt.id = ts.table_id
    left join public.zones z on z.id = dt.zone_id
   where coalesce(ts.business_id, z.business_id) in (select id from pai)
     and g.created_at >= now() - interval '24 hours'
)
select '1 COLUMNA' as seccion,
       format('%s.%s: %s', n.tabla, n.columna,
              case when c.column_name is null then 'NO EXISTE' else 'ok' end) as detalle
  from need n
  left join information_schema.columns c
    on c.table_schema = 'public' and c.table_name = n.tabla and c.column_name = n.columna
union all
select '2 FUNCIÓN',
       format('%s: %s', fn.nombre,
              case when fn.oid is null then 'NO EXISTE'
                   else 'ok (huella ' || left(md5(pg_get_functiondef(fn.oid)), 8) || ')' end)
  from fn
union all
select '3 TABLA', format('order_checks: %s', coalesce(to_regclass('public.order_checks')::text, 'NO EXISTE'))
union all
select '4 HOY', format('ediciones de grupo de Pai Campo en 24 h: %s aplicadas, %s con conflicto',
                       count(*) filter (where estado = 'applied'),
                       count(*) filter (where estado is distinct from 'applied'))
  from ops
union all
(select '5 ÚLTIMAS', format('%s | %s %s | %s',
                           to_char(created_at at time zone 'America/Santo_Domingo', 'HH24:MI:SS'),
                           coalesce(estado, '?'), coalesce(motivo, ''), que)
   from ops order by created_at desc limit 8);
