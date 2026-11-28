-- =============================================================================
-- La Penda Express (35c5076a) · conteo del 02-nov · ¿cuánto se borró al
-- cerrarlo el 04-nov?
-- SOLO LECTURA. Una sola tabla (una fila por sesión).
--
-- HECHO (fn_physical_count_complete): al cerrar, cada renglón contado queda
-- en «lo contado», comparado contra el stock VIVO de ese momento. Las 4
-- sesiones se congelaron el 02-nov 01:02 y se cerraron el 04-nov ~10:35:
-- todo lo que se movió en esos ~2.4 días de los insumos CONTADOS (ventas,
-- compras, traslados) quedó pisado por el número del conteo.
--   · venta en la ventana  → el sistema quedó con DE MÁS
--   · compra en la ventana → el sistema quedó con DE MENOS
-- Lo correcto habría sido: contado + lo movido desde el momento del conteo.
--
-- «ventas_02nov/03nov/04nov» sirven para saber a qué hora se contó de verdad
-- (si el 02-nov se vendió normal y el conteo fue de madrugada, la ventana
-- completa es error).
-- =============================================================================
with s as materialized (
  select s.id, s.code, w.name as almacen, s.warehouse_id, s.frozen_at, s.completed_at
    from public.physical_count_sessions s
    join public.warehouses w on w.id = s.warehouse_id
   where s.business_id = '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'
     and s.code in ('PC-2026-000013', 'PC-2026-000014', 'PC-2026-000015', 'PC-2026-000016')
),
l as materialized (
  select s.code, s.almacen, s.warehouse_id, s.frozen_at, s.completed_at,
         l.item_id, l.snapshot_quantity, l.counted_quantity, l.stock_at_complete,
         coalesce(l.unit_cost, i.cost, 0) as costo, l.updated_at
    from s
    join public.physical_count_lines l on l.session_id = s.id
    join public.inventory_items i      on i.id = l.item_id
   where l.counted_quantity is not null
),
mv as materialized (
  select l.code, l.item_id,
         sum(m.quantity) filter (where m.movement_type::text = 'sale')           as ventas,
         sum(m.quantity) filter (where m.movement_type::text = 'purchase')       as compras,
         sum(m.quantity) filter (where m.movement_type::text like 'transfer%')   as traslados,
         sum(m.quantity) filter (where m.movement_type::text not in ('sale', 'purchase')
                                   and m.movement_type::text not like 'transfer%') as otros,
         sum(m.quantity)                                                          as neto,
         sum(m.quantity) filter (where m.movement_type::text = 'sale'
           and m.created_at <  timestamptz '2026-11-03 00:00:00-04')              as v02,
         sum(m.quantity) filter (where m.movement_type::text = 'sale'
           and m.created_at >= timestamptz '2026-11-03 00:00:00-04'
           and m.created_at <  timestamptz '2026-11-04 00:00:00-04')              as v03,
         sum(m.quantity) filter (where m.movement_type::text = 'sale'
           and m.created_at >= timestamptz '2026-11-04 00:00:00-04')              as v04
    from l
    join public.inventory_movements m
      on m.business_id  = '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'
     and m.warehouse_id = l.warehouse_id
     and m.item_id      = l.item_id
     and m.created_at  >= l.frozen_at
     and m.created_at  <  l.completed_at
     and coalesce(m.reference_type, '') <> 'physical_count'
   group by l.code, l.item_id
)
select
  l.code                                                             as sesion,
  l.almacen,
  (min(l.frozen_at)    at time zone 'America/Santo_Domingo')::timestamp(0) as congelada,
  (min(l.completed_at) at time zone 'America/Santo_Domingo')::timestamp(0) as cerrada,
  (min(l.updated_at)   at time zone 'America/Santo_Domingo')::timestamp(0) as primer_renglon_tecleado,
  (max(l.updated_at)   at time zone 'America/Santo_Domingo')::timestamp(0) as ultimo_renglon_tecleado,
  count(*)                                                           as contados,
  count(*) filter (where coalesce(mv.neto, 0) <> 0)                  as con_movimiento_en_ventana,
  round(-sum(coalesce(mv.ventas, 0)), 2)                             as unidades_vendidas_pisadas,
  round(-sum(coalesce(mv.ventas, 0) * l.costo), 2)                   as rd_vendido_pisado,
  round(sum(coalesce(mv.compras, 0)), 2)                             as unidades_compradas_pisadas,
  round(sum(coalesce(mv.compras, 0) * l.costo), 2)                   as rd_comprado_pisado,
  round(sum(coalesce(mv.traslados, 0) * l.costo), 2)                 as rd_traslados_pisados,
  round(sum(coalesce(mv.otros, 0) * l.costo), 2)                     as rd_otros_pisados,
  -- lo que habría que sumar hoy para dejarlo «contado + movido»
  round(sum(coalesce(mv.neto, 0) * l.costo), 2)                      as rd_correccion_neta,
  round(-sum(coalesce(mv.v02, 0)), 2)                                as uds_vendidas_02nov,
  round(-sum(coalesce(mv.v03, 0)), 2)                                as uds_vendidas_03nov,
  round(-sum(coalesce(mv.v04, 0)), 2)                                as uds_vendidas_04nov,
  -- control: lo que el propio cierre vio moverse (stock al cerrar − congelado)
  round(sum(coalesce(l.stock_at_complete, 0) - l.snapshot_quantity), 2) as control_deriva_cierre,
  round(sum(coalesce(mv.neto, 0)), 2)                                as control_neto_movido
from l
left join mv on mv.code = l.code and mv.item_id = l.item_id
group by l.code, l.almacen
order by l.code;
