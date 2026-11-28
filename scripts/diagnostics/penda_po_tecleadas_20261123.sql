-- =============================================================================
-- La Penda Express (35c5076a) · DH punto 2 · LAS 4 ÓRDENES CON UNIDADES
-- TECLEADAS EN EL CAMPO DE CAJAS: PO-00438, PO-00456, PO-00475, PO-00589
-- SOLO LECTURA. Una sola tabla: una fila por línea de esas 4 órdenes.
--
-- Sirve para armar el arreglo con datos de HOY:
--   · como_se_tecleo: «210 CAJA x84 = 17,640». Si la cantidad era en unidades,
--     lo real es 210 (y el costo x84); el total de la línea no cambia.
--     OJO huevos: el insumo está en «caja» con empaque x30, así que
--     «900 Caja x30 = 27,000 caja» eran 900 huevos = 30 cajas a 166.50.
--   · movs_de_la_linea: las entradas de esa línea en el kardex (si ya alguien
--     la corrigió con «Corregir orden», aparecen la reversa y la reentrada).
--   · conteo_que_lo_absorbio: el PRIMER conteo cerrado del mismo almacén,
--     después de la compra, que contó ese insumo. Si existe, el conteo ya bajó
--     la cantidad inflada (su diferencia aplicada sale grande y negativa) y el
--     arreglo NO debe volver a restarla.
--   · despues_de_la_compra: lo que se movió del insumo en ese almacén después
--     de la compra (ventas, traslados, conteos, otras compras).
--   · ultima_compra_del_insumo: si hay una compra MÁS NUEVA, el arreglo no
--     debe pisar el costo del insumo con el de esta orden.
--   · cxp: la cuenta por pagar de la orden (el arreglo no cambia el total).
-- =============================================================================
with po as materialized (
  select o.*
    from public.purchase_orders o
   where o.business_id  = '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'
     and o.order_number in ('PO-00438', 'PO-00456', 'PO-00475', 'PO-00589')
),
li as materialized (
  select l.*, po.order_number, po.warehouse_id as po_wh
    from public.purchase_order_items l
    join po on po.id = l.purchase_order_id
),
mv as materialized (
  -- Movimientos de cada línea, por los 3 caminos de registro de compras.
  select li.id as poi_id, m.*
    from li
    join public.inventory_movements m
      on m.business_id = '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'
     and m.item_id = li.inventory_item_id
     and (   (m.reference_type = 'purchase_order' and m.reference_id = li.purchase_order_id)
          or (m.reference_type in ('purchase_order_item', 'purchase_order_edit',
                                   'purchase_order_edit_reversal', 'purchase_order_cancel')
              and m.reference_id = li.id)
          or (m.reference_type = 'purchase_reception_line'
              and m.reference_id in (select prl.id
                                       from public.purchase_reception_lines prl
                                       join public.purchase_receptions pr on pr.id = prl.reception_id
                                      where pr.purchase_order_id = li.purchase_order_id
                                        and prl.item_id = li.inventory_item_id)))
),
ent as materialized (
  -- La entrada original de la línea (primera positiva): fecha y almacén.
  select distinct on (poi_id) poi_id, id as mov_id, warehouse_id, created_at, quantity, cost_per_unit
    from mv
   where quantity > 0
   order by poi_id, created_at, id
),
cnt as materialized (
  -- Primer conteo cerrado del almacén, después de la compra, que contó el insumo.
  select distinct on (e.poi_id)
         e.poi_id, s.code, s.completed_at, cl.counted_quantity, cl.stock_at_complete,
         cl.applied_variance, cl.updated_at as contado_en, cl.id as line_id
    from ent e
    join li on li.id = e.poi_id
    join public.physical_count_sessions s
      on s.business_id  = '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'
     and s.warehouse_id = e.warehouse_id
     and s.status       = 'completed'
     and s.completed_at > e.created_at
    join public.physical_count_lines cl
      on cl.session_id = s.id
     and cl.item_id    = li.inventory_item_id
     and cl.counted_quantity is not null
   order by e.poi_id, s.completed_at
),
aft as materialized (
  select e.poi_id,
         round(sum(m.quantity) filter (where m.movement_type::text = 'sale'), 2)                          as ventas,
         round(sum(m.quantity) filter (where m.movement_type::text in ('transfer_in', 'transfer_out')), 2) as traslados,
         round(sum(m.quantity) filter (where m.reference_type = 'physical_count'), 2)                     as conteos,
         round(sum(m.quantity) filter (where m.movement_type::text = 'purchase'
                                          and not exists (select 1 from mv x
                                                           where x.poi_id = e.poi_id
                                                             and x.id = m.id)), 2)                        as otras_compras,
         round(sum(m.quantity) filter (where m.movement_type::text not in ('sale', 'transfer_in', 'transfer_out', 'purchase')
                                          and coalesce(m.reference_type, '') <> 'physical_count'), 2)     as otros
    from ent e
    join li on li.id = e.poi_id
    join public.inventory_movements m
      on m.business_id  = '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'
     and m.item_id      = li.inventory_item_id
     and m.warehouse_id = e.warehouse_id
     and m.created_at   > e.created_at
   group by e.poi_id
),
lastp as materialized (
  select distinct on (m.item_id) m.item_id, m.created_at, m.cost_per_unit, m.reference_type, m.notes
    from public.inventory_movements m
   where m.business_id = '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'
     and m.item_id in (select inventory_item_id from li)
     and m.movement_type::text = 'purchase'
     and m.quantity > 0
     and coalesce(m.cost_per_unit, 0) > 0
   order by m.item_id, m.created_at desc
)
select
  li.order_number                                                     as orden,
  to_char(po.created_at at time zone 'America/Santo_Domingo', 'DD-MM-YY HH24:MI')
                                                                      as registrada,
  po.status::text                                                     as estado,
  coalesce(po.ncf, po.invoice_number, '-')                            as ncf,
  sp.name                                                             as suplidor,
  wpo.name                                                            as almacen_orden,
  coalesce(ii.name, li.description)                                   as insumo,
  ii.unit                                                             as unidad_hoy,
  coalesce(ii.purchase_unit, '-') || ' x' || coalesce(round(ii.pack_size, 2)::text, '1')
                                                                      as empaque_hoy,
  coalesce(li.purchase_unit, '-') || ' x' || coalesce(round(li.pack_size, 2)::text, '1')
                                                                      as empaque_linea,
  round(li.quantity_ordered, 3)                                       as pedido,
  round(li.quantity_received, 3)                                      as recibido,
  round(li.unit_cost, 4)                                              as costo_linea,
  round(li.total, 2)                                                  as total_linea,
  round(li.quantity_ordered * li.unit_cost, 2)                        as cant_x_costo,
  case when coalesce(li.pack_size, 1) > 1 then
    round(li.quantity_ordered / li.pack_size, 2)::text || ' ' || coalesce(li.purchase_unit, 'empaque')
    || ' x' || round(li.pack_size, 2)::text || ' = ' || round(li.quantity_ordered, 2)::text
    || ' ' || coalesce(ii.unit, '')
  end                                                                 as como_se_tecleo,
  case when coalesce(li.pack_size, 1) > 1 then
    round(li.quantity_ordered / li.pack_size, 4)::text || ' a '
    || round(li.unit_cost * li.pack_size, 4)::text
  end                                                                 as si_eran_unidades,
  (select string_agg(m.movement_type::text || ' ' || round(m.quantity, 3)::text
                     || ' @' || coalesce(round(m.cost_per_unit, 4)::text, '-')
                     || ' · ' || w.name || ' · ' || m.reference_type
                     || ' · ' || to_char(m.created_at at time zone 'America/Santo_Domingo', 'DD-MM HH24:MI'),
                     ' | ' order by m.created_at)
     from mv m join public.warehouses w on w.id = m.warehouse_id
    where m.poi_id = li.id)                                           as movs_de_la_linea,
  (select round(sum(m.quantity), 3) from mv m where m.poi_id = li.id) as neto_de_la_linea,
  case when c.code is not null then
    c.code || ' cerrado ' || to_char(c.completed_at at time zone 'America/Santo_Domingo', 'DD-MM HH24:MI')
    || ' · contado ' || round(c.counted_quantity, 2)::text
    || ' · sistema ' || round(c.stock_at_complete, 2)::text
    || ' · diferencia ' || coalesce(round(c.applied_variance, 2)::text, '-')
  else 'NINGUNO: la cantidad inflada sigue en el stock' end           as conteo_que_lo_absorbio,
  'ventas ' || coalesce(a.ventas, 0)::text || ' · traslados ' || coalesce(a.traslados, 0)::text
  || ' · conteos ' || coalesce(a.conteos, 0)::text || ' · otras compras ' || coalesce(a.otras_compras, 0)::text
  || ' · otros ' || coalesce(a.otros, 0)::text                        as despues_de_la_compra,
  (select string_agg(w.name || ': ' || round(s.quantity, 2)::text, ' | ' order by w.name)
     from public.inventory_stock s
     join public.warehouses w on w.id = s.warehouse_id
    where s.item_id = li.inventory_item_id and s.quantity <> 0)       as existencia_hoy,
  round(ii.cost, 4)                                                   as costo_insumo_hoy,
  to_char(lp.created_at at time zone 'America/Santo_Domingo', 'DD-MM-YY HH24:MI')
    || ' @' || round(lp.cost_per_unit, 4)::text || ' · ' || coalesce(lp.notes, lp.reference_type, '')
                                                                      as ultima_compra_del_insumo,
  (lp.created_at > e.created_at)                                      as hay_compra_mas_nueva,
  (select count(*) from public.recipe_ingredients ri
     join public.recipes r on r.id = ri.recipe_id
    where ri.inventory_item_id = li.inventory_item_id)                as lineas_de_receta,
  (select string_agg(distinct round(ri.quantity, 4)::text || ' ' || coalesce(ri.unit, '?'), ', ')
     from public.recipe_ingredients ri
    where ri.inventory_item_id = li.inventory_item_id)                as receta_usa,
  (select string_agg(sc.status || ' ' || round(sc.original_amount, 2)::text
                     || ' saldo ' || round(sc.balance, 2)::text
                     || ' abonado ' || coalesce((select round(sum(p.amount), 2)::text
                                                   from public.supplier_credit_payments p
                                                  where p.supplier_credit_id = sc.id), '0'), ' | ')
     from public.supplier_credits sc
    where sc.purchase_order_id = po.id)                               as cxp,
  round(po.total, 2)                                                  as total_orden,
  (select count(*) from public.purchase_order_edits pe
    where pe.purchase_order_id = po.id)                               as ediciones_previas,
  (select bs.inventory_costing_method from public.business_settings bs
    where bs.business_id = po.business_id limit 1)                    as metodo_costeo,
  po.id                                                               as po_id,
  li.id                                                               as poi_id,
  li.inventory_item_id                                                as item_id,
  e.mov_id                                                            as mov_entrada_id,
  c.line_id                                                           as linea_conteo_id
from li
join po on po.id = li.purchase_order_id
left join public.inventory_items ii on ii.id = li.inventory_item_id
left join public.suppliers sp       on sp.id = po.supplier_id
left join public.warehouses wpo     on wpo.id = po.warehouse_id
left join ent e   on e.poi_id = li.id
left join cnt c   on c.poi_id = li.id
left join aft a   on a.poi_id = li.id
left join lastp lp on lp.item_id = li.inventory_item_id
order by li.order_number, coalesce(ii.name, li.description);
