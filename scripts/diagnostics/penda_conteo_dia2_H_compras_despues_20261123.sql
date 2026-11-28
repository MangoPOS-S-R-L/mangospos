-- =============================================================================
-- La Penda Express (35c5076a) · Conteo del 02-nov · ANTES del PASO 2
-- ¿Las compras que el PASO 1 vuelve a sumar ya estaban CONTADAS?
-- SOLO LECTURA. Una sola tabla. Necesita `_penda_c0211_plan` (PASO 1).
--
-- El PASO 1 suma de vuelta lo comprado entre el momento en que se tecleó cada
-- renglón y el cierre del 04-nov (Principal: +4,058 uds / +RD$186k). Eso es
-- correcto si la mercancía LLEGÓ después de contar. Si llegó antes (o durante)
-- y se registró en el sistema el 03/04-nov, ya estaba en lo contado y se
-- sumaría dos veces.
--
-- La app no guarda la fecha de la factura (document_date va vacío y
-- reception_date = día en que se registró), así que la prueba es el propio
-- conteo: se compara lo contado con lo que el sistema tenía EN ESE MOMENTO
-- (stock al cerrar − lo movido después de contar).
--   · contado ≈ sistema al contar            → la compra llegó después: OK.
--   · contado ≈ sistema al contar + compra   → ya estaba contada: DOBLE.
-- Marca además las órdenes con unidades tecleadas en el campo de caja (C):
-- si caen en la ventana, el PASO 2 volvería a meter la cantidad inflada.
-- =============================================================================
with p as materialized (
  select p.*, l.snapshot_quantity, l.stock_at_complete, l.applied_variance,
         l.created_at as congelado_en
    from public._penda_c0211_plan p
    join public.physical_count_lines l on l.id = p.line_id
   where p.tipo = 'cierre_tardio'
     and p.compras <> 0
),
cm as materialized (
  select p.line_id, m.id as movement_id, m.created_at, m.quantity, m.cost_per_unit,
         m.reference_type, m.reference_id, m.notes,
         prl.reception_id,
         coalesce(poi_a.id, prl.purchase_order_item_id, poi_c.id) as poi_id
    from p
    join public.inventory_movements m
      on m.business_id  = '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'
     and m.warehouse_id = p.warehouse_id
     and m.item_id      = p.item_id
     and m.created_at   > p.contado_en
     and m.created_at   < p.completed_at
     and m.movement_type::text = 'purchase'
     and coalesce(m.reference_type, '') <> 'physical_count'
    left join public.purchase_reception_lines prl
      on m.reference_type = 'purchase_reception_line' and prl.id = m.reference_id
    left join public.purchase_order_items poi_a
      on m.reference_type in ('purchase_order_item', 'purchase_order_edit',
                              'purchase_order_edit_reversal')
     and poi_a.id = m.reference_id
    left join lateral (
      select x.id
        from public.purchase_order_items x
       where m.reference_type = 'purchase_order'
         and x.purchase_order_id = m.reference_id
         and x.inventory_item_id = m.item_id
       order by x.id
       limit 1
    ) poi_c on true
),
det as materialized (
  select cm.line_id,
         round(sum(cm.quantity * coalesce(cm.cost_per_unit, 0)), 2) as valor_compra,
         bool_or(po.order_number in ('PO-00438', 'PO-00456', 'PO-00475', 'PO-00589'))
                                                                     as orden_con_error_c,
         bool_or(po.created_at < p.contado_en)                       as orden_creada_antes,
         string_agg(
           coalesce(po.order_number, cm.reference_type, '?')
           || ' · reg ' || to_char(cm.created_at at time zone 'America/Santo_Domingo', 'DD-MM HH24:MI')
           || ' · ' || round(cm.quantity, 2)::text
           || case when coalesce(poi.pack_size, 1) > 1
                   then ' (' || round(cm.quantity / poi.pack_size, 2)::text || ' '
                        || coalesce(poi.purchase_unit, 'caja') || ' x' || round(poi.pack_size, 2)::text || ')'
                   else '' end
           || ' · ' || coalesce(s.name, 'sin suplidor')
           || coalesce(' · NCF ' || coalesce(pr.ncf, po.ncf, po.invoice_number), '')
           || coalesce(' · orden creada ' || to_char(po.created_at at time zone 'America/Santo_Domingo', 'DD-MM HH24:MI'), '')
           || coalesce(' · entrega ' || to_char(po.expected_date, 'DD-MM'), ''),
           ' | ' order by cm.created_at)                             as compras_detalle
    from cm
    join p on p.line_id = cm.line_id
    left join public.purchase_order_items poi on poi.id = cm.poi_id
    left join public.purchase_receptions pr  on pr.id = cm.reception_id
    left join public.purchase_orders po
           on po.id = coalesce(poi.purchase_order_id, pr.purchase_order_id,
                               case when cm.reference_type = 'purchase_order' then cm.reference_id end)
    left join public.suppliers s on s.id = coalesce(pr.supplier_id, po.supplier_id)
   group by cm.line_id
),
r as materialized (
  select p.*,
         -- Lo que el sistema tenía cuando se tecleó el renglón.
         p.stock_at_complete - p.delta                 as sistema_al_contar,
         p.contado - (p.stock_at_complete - p.delta)   as dif_al_contar
    from p
)
select
  r.code                                                              as sesion,
  r.almacen,
  r.insumo,
  r.unit                                                              as unidad,
  round(r.contado, 2)                                                 as contado,
  (r.contado_en at time zone 'America/Santo_Domingo')::timestamp(0)   as tecleado,
  round(r.snapshot_quantity, 2)                                       as sistema_al_congelar,
  round(r.sistema_al_contar, 2)                                       as sistema_al_contar,
  round(r.compras, 2)                                                 as compra_despues,
  round(r.dif_al_contar, 2)                                           as sobrante_al_contar,
  case
    when d.orden_con_error_c
      then 'OJO ORDEN CON CAJAS MAL TECLEADAS (C): no sumar hasta corregir la orden'
    when r.compras > 0 and r.dif_al_contar >= 0.7 * r.compras
      then 'PROBABLE DOBLE: lo contado ya traía la compra; NO volver a sumarla'
    when r.compras > 0 and abs(r.dif_al_contar) <= 0.3 * r.compras
      then 'OK: lo contado cuadra sin la compra; llegó después'
    when r.compras > 0 and r.dif_al_contar < -0.3 * r.compras
      then 'OK compra después; además faltaban ' || round(-r.dif_al_contar, 2)::text || ' al contar'
    when r.compras > 0
      then 'REVISAR: sobrante parcial (' || round(100 * r.dif_al_contar / r.compras)::text || '% de la compra)'
    else 'REVISAR: compra negativa (devolución / reversa)'
  end                                                                 as lectura,
  d.orden_creada_antes                                                as orden_creada_antes_de_contar,
  round(r.compras * r.costo, 2)                                       as valor_al_costo_plan,
  d.valor_compra                                                      as valor_segun_compra,
  d.compras_detalle,
  r.line_id,
  r.item_id
from r
left join det d on d.line_id = r.line_id
order by (d.orden_con_error_c is true) desc,
         (r.compras > 0 and r.dif_al_contar >= 0.7 * r.compras) desc,
         abs(r.compras * r.costo) desc,
         r.insumo;
