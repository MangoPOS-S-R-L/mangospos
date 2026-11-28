-- =============================================================================
-- La Penda Express (35c5076a) · DH puntos 1-3 · COSTO de los insumos a los que
-- se les cambió la unidad a mano (más PAPAS)
-- SOLO LECTURA. Una sola tabla: hasta 3 compras por insumo (las últimas).
--
-- Cambiar la unidad del insumo en la app NO convierte el costo: el panko quedó
-- a RD$2,415 «por oz» y el parmesano a RD$435 «por oz». Para fijar el costo
-- correcto se mira lo que se pagó de verdad: cada compra con su costo por la
-- unidad QUE TENÍA el insumo ese día (sale del historial de cambios), y ese
-- costo convertido a la unidad de HOY (lb→oz /16, g→oz x28.35…). Entre g y
-- «unidad» no hay conversión física: ahí sale vacío.
-- =============================================================================
with u(alias, dim, f) as (values
  ('g', 'peso', 1::numeric), ('gr', 'peso', 1), ('grs', 'peso', 1), ('gramo', 'peso', 1), ('gramos', 'peso', 1),
  ('kg', 'peso', 1000), ('kgs', 'peso', 1000), ('kilo', 'peso', 1000), ('kilos', 'peso', 1000),
  ('lb', 'peso', 453.59237), ('lbs', 'peso', 453.59237), ('libra', 'peso', 453.59237), ('libras', 'peso', 453.59237),
  ('oz', null, null), ('onza', null, null), ('onzas', null, null),
  ('ml', 'vol', 1), ('l', 'vol', 1000), ('lt', 'vol', 1000), ('litro', 'vol', 1000), ('litros', 'vol', 1000),
  ('gal', 'vol', 3785.411784), ('galon', 'vol', 3785.411784),
  ('unidad', 'unidad', 1), ('unidades', 'unidad', 1), ('ud', 'unidad', 1), ('und', 'unidad', 1)
),
ch as materialized (
  select h.row_id::uuid as item_id, h.changed_at,
         h.changes->'unit'->>0 as antes, h.changes->'unit'->>1 as despues,
         coalesce(nullif(h.actor_name, ''), '?') as quien
    from public.change_history h
   where h.business_id = '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'
     and h.table_name  = 'inventory_items'
     and h.action      = 'update'
     and h.changes ? 'unit'
),
it as materialized (
  select i.id, i.name, i.unit, i.cost, i.purchase_unit, i.pack_size
    from public.inventory_items i
   where i.business_id = '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'
     and (i.id in (select item_id from ch)
          or i.id = '266b01e8-d6d6-4fd3-a526-c3267ce38efb')   -- PAPAS
),
mv as materialized (
  select m.*,
         row_number() over (partition by m.item_id order by m.created_at desc) as rn,
         -- la unidad que tenía el insumo ese día = el «antes» del primer cambio
         -- posterior a la compra (si no hubo cambio después, la de hoy)
         coalesce((select c.antes from ch c
                    where c.item_id = m.item_id and c.changed_at > m.created_at
                    order by c.changed_at limit 1),
                  (select i.unit from it i where i.id = m.item_id))             as unidad_ese_dia
    from public.inventory_movements m
   where m.business_id = '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'
     and m.item_id in (select id from it)
     and m.movement_type::text = 'purchase'
     and m.quantity > 0
),
mv3 as materialized (
  select mv.*,
         lower(trim(mv.unidad_ese_dia)) as n_then
    from mv
   where mv.rn <= 3
),
ref as materialized (
  select m.id as movement_id, prl.reception_id,
         coalesce(poi_a.id, prl.purchase_order_item_id, poi_c.id) as poi_id
    from mv3 m
    left join public.purchase_reception_lines prl
      on m.reference_type = 'purchase_reception_line' and prl.id = m.reference_id
    left join public.purchase_order_items poi_a
      on m.reference_type in ('purchase_order_item', 'purchase_order_edit', 'purchase_order_edit_reversal')
     and poi_a.id = m.reference_id
    left join lateral (
      select x.id from public.purchase_order_items x
       where m.reference_type = 'purchase_order'
         and x.purchase_order_id = m.reference_id
         and x.inventory_item_id = m.item_id
       order by x.id limit 1
    ) poi_c on true
),
conv as materialized (
  select m.id as movement_id,
         -- «oz» toma la dimensión del otro lado (peso por defecto)
         coalesce(ut.dim, case when ut.alias in ('oz', 'onza', 'onzas') then coalesce(un.dim, 'peso') end) as dim_then,
         coalesce(un.dim, case when un.alias in ('oz', 'onza', 'onzas') then coalesce(ut.dim, 'peso') end) as dim_now,
         ut.f as f_then0, un.f as f_now0
    from mv3 m
    join it i on i.id = m.item_id
    left join u ut on ut.alias = m.n_then
    left join u un on un.alias = lower(trim(i.unit))
)
select
  it.name                                                             as insumo,
  it.unit                                                             as unidad_hoy,
  round(it.cost, 4)                                                   as costo_hoy,
  (select string_agg(coalesce(c.antes, '-') || '→' || coalesce(c.despues, '-')
                     || ' ' || to_char(c.changed_at at time zone 'America/Santo_Domingo', 'DD-MM')
                     || ' (' || c.quien || ')', ' · ' order by c.changed_at)
     from ch c where c.item_id = it.id)                               as cambios_de_unidad,
  (select string_agg(w.name || ': ' || round(s.quantity, 2)::text, ' | ' order by w.name)
     from public.inventory_stock s
     join public.warehouses w on w.id = s.warehouse_id
    where s.item_id = it.id and s.quantity <> 0)                      as existencia_hoy,
  (m.created_at at time zone 'America/Santo_Domingo')::timestamp(0)   as compra_fecha,
  round(m.quantity, 3)::text || ' ' || coalesce(m.unidad_ese_dia, '?')
                                                                      as compra_cantidad,
  case when coalesce(poi.pack_size, 1) > 1
       then round(m.quantity / poi.pack_size, 2)::text || ' ' || coalesce(poi.purchase_unit, 'empaque')
            || ' x' || round(poi.pack_size, 2)::text
  end                                                                 as como_se_tecleo,
  round(m.cost_per_unit, 4)::text || ' por ' || coalesce(m.unidad_ese_dia, '?')
                                                                      as costo_pagado,
  case
    when lower(trim(m.unidad_ese_dia)) = lower(trim(it.unit)) then round(m.cost_per_unit, 4)
    when cv.dim_then is not null and cv.dim_then = cv.dim_now then
      round(m.cost_per_unit
            * coalesce(cv.f_now0,  case cv.dim_now  when 'peso' then 28.349523125 else 29.5735 end)
            / coalesce(cv.f_then0, case cv.dim_then when 'peso' then 28.349523125 else 29.5735 end), 4)
  end                                                                 as costo_por_unidad_de_hoy,
  coalesce(pr.ncf, po.ncf, po.invoice_number, po.order_number)        as documento,
  s.name                                                              as suplidor,
  it.id                                                               as item_id
from it
left join mv3 m   on m.item_id = it.id
left join conv cv on cv.movement_id = m.id
left join ref     on ref.movement_id = m.id
left join public.purchase_order_items poi on poi.id = ref.poi_id
left join public.purchase_receptions pr  on pr.id = ref.reception_id
left join public.purchase_orders po
       on po.id = coalesce(poi.purchase_order_id, pr.purchase_order_id,
                           case when m.reference_type = 'purchase_order' then m.reference_id end)
left join public.suppliers s on s.id = coalesce(pr.supplier_id, po.supplier_id)
order by it.name, m.created_at desc nulls last;
