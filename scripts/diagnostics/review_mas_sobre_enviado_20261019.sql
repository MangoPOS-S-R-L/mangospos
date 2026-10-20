-- «+» sobre una línea ya enviada (2.0.27, mesas con cambios sin subir): la
-- app subía la cantidad EN LA MISMA LÍNEA en vez de crear una nueva, el
-- servidor lo aceptaba (cobrado) y esa unidad nunca salió en una comanda.
-- Si después la agregaron desde el menú, quedó cobrada DOS veces.
-- Lista cada subida de cantidad en sitio desde el 15-oct en Pai Campo y MAX
-- Pícame el Pollo. Una subida sobre una línea todavía «por enviar» es normal
-- (salió completa al enviar); revisa sobre todo las marcadas. (SOLO LECTURA)
with biz as (
  select b.id,
         coalesce(to_jsonb(b) ->> 'business_name', '?')
           || coalesce(' · ' || (to_jsonb(b) ->> 'branch_name'), '') as negocio
    from public.businesses b
   where b.id::text like 'd16497fa%'
      or concat_ws(' ', to_jsonb(b) ->> 'business_name', to_jsonb(b) ->> 'branch_name')
           ilike any (array['%pai%campo%', '%paicampo%', '%picame%', '%pícame%'])
),
ups as (
  select g.created_at as cambio_at, g.order_id,
         (a ->> 'item_id')::uuid as item_id,
         (a -> 'expected' ->> 'qty')::numeric as antes,
         (a -> 'args' ->> 'qty')::numeric as despues
    from public.order_group_edit_ops g
    cross join lateral jsonb_array_elements(g.payload) a
   where g.created_at >= timestamptz '2026-10-15 00:00:00-04'
     and coalesce(g.result ->> 'status', '') = 'applied'
     and a ->> 'kind' = 'details'
     and (a -> 'args' ->> 'qty')::numeric > (a -> 'expected' ->> 'qty')::numeric
     -- Sin línea nueva para lo sumado: el «+» lo puso en la misma línea.
     and not exists (select 1 from jsonb_array_elements(g.payload) b
                      where b ->> 'kind' = 'add'
                        and b ->> 'source_id' = a ->> 'item_id')
)
select biz.negocio,
       coalesce(dt.code, '?') as mesa,
       to_char(u.cambio_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI') as cuando,
       oi.product_name as producto,
       format('%s → %s', u.antes::float8, u.despues::float8) as cantidad,
       oi.status::text as estado_ahora,
       concat_ws(' · ',
         case when oi.started_at is not null and oi.started_at < u.cambio_at
              then 'ya estaba en cocina (KDS) antes del cambio' end,
         case when exists (
                select 1 from public.order_items o2
                 where o2.order_id = u.order_id and o2.id <> oi.id
                   and o2.product_id is not distinct from oi.product_id
                   and o2.created_at between u.cambio_at and u.cambio_at + interval '2 hours'
                   and coalesce(o2.status::text, '') <> 'void')
              then 'lo agregaron OTRA VEZ después (posible cobro doble)' end
       ) as revisar
  from ups u
  join public.order_items oi on oi.id = u.item_id
  join public.orders o on o.id = u.order_id
  join public.table_sessions ts on ts.id = o.session_id
  left join public.dining_tables dt on dt.id = ts.table_id
  left join public.zones z on z.id = dt.zone_id
  join biz on biz.id = coalesce(ts.business_id, z.business_id)
 order by (case when oi.started_at < u.cambio_at
                  or exists (select 1 from public.order_items o2
                              where o2.order_id = u.order_id and o2.id <> oi.id
                                and o2.product_id is not distinct from oi.product_id
                                and o2.created_at between u.cambio_at and u.cambio_at + interval '2 hours'
                                and coalesce(o2.status::text, '') <> 'void')
                then 0 else 1 end),
          biz.negocio, u.cambio_at;
