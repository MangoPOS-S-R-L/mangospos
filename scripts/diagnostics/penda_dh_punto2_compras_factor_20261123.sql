-- =============================================================================
-- La Penda Express (35c5076a) · DH punto 2 · «el factor de compra se aplica
-- de forma desigual» (27,000 huevos, 17,640 croissants, queso Geo, Dorina…)
-- SOLO LECTURA. Una sola tabla.
--
-- Cada ENTRADA/SALIDA no-venta desde el 01-oct de los 11 insumos que cita DH,
-- con lo necesario para saber POR QUÉ salió esa cantidad:
--   · documento (NCF de la recepción / NCF o factura de la orden), suplidor;
--   · empaque GUARDADO EN LA LÍNEA de compra (foto al crear la orden) vs el
--     empaque que tiene HOY el insumo;
--   · «lectura»: tecleado en unidad de compra (cantidad × empaque), línea sin
--     empaque (el empaque se puso después), traslado entre almacenes (no es
--     recepción), ajuste/conteo;
--   · cambios_empaque: cuándo y quién cambió unidad / unidad de compra /
--     empaque del insumo (historial de cambios, desde el 13-oct).
-- Recordatorio: stock, movimientos, recetas y costo van en unidad BASE.
-- =============================================================================
with nombres(n) as (values
  ('QUESO GEO'), ('HUEVOS FRECOS'), ('QUESO DE FREIR BLANCO'), ('MARGARINA DORINA'),
  ('QUESO MOZARELLA LIBRAS'), ('CROISSANT READY'), ('PAN MEDIA BAGUETTE'),
  ('SMIRNOF ICE GREEN APPLE 330 ML'), ('PARMESANO BELGIOIOSO P/24LB'),
  ('REFRESCO GINGER ALE LATA'), ('AGUA EVIAN 1L')
),
it as materialized (
  select nm.n as buscado, i.id, i.name, i.unit, i.purchase_unit, i.pack_size, i.cost, i.is_active
    from nombres nm
    left join public.inventory_items i
      on i.business_id = '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'
     and upper(trim(i.name)) = nm.n
),
ch as materialized (
  select h.row_id,
         string_agg(
           to_char(h.changed_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI')
           || ' ' || coalesce(nullif(h.actor_name, ''), '?') || ': '
           || case when h.action = 'create'
                   then 'alta en ' || coalesce(h.changes->>'unit', '?')
                        || ', empaque ' || coalesce(h.changes->>'purchase_unit', '-')
                        || ' x' || coalesce(h.changes->>'pack_size', '1')
                   else (select string_agg(k || ' ' || coalesce(h.changes->k->>0, '-')
                                           || ' -> ' || coalesce(h.changes->k->>1, '-'), ', ')
                           from unnest(array['unit', 'purchase_unit', 'pack_size']) as k
                          where h.changes ? k)
              end,
           ' | ' order by h.changed_at) as cambios
    from public.change_history h
   where h.business_id = '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'
     and h.table_name  = 'inventory_items'
     and h.row_id in (select id::text from it where id is not null)
     and (h.action = 'create'
          or h.changes ?| array['unit', 'purchase_unit', 'pack_size'])
   group by h.row_id
),
mv as materialized (
  select m.*
    from public.inventory_movements m
   where m.business_id = '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'
     and m.item_id in (select id from it where id is not null)
     and m.created_at >= timestamptz '2026-10-01 00:00:00-04'
     and m.movement_type::text not in ('sale', 'waste')
),
ref as materialized (
  select m.id as movement_id,
         prl.reception_id,
         coalesce(poi_a.id, prl.purchase_order_item_id, poi_c.id) as poi_id
    from mv m
    left join public.purchase_reception_lines prl
      on m.reference_type = 'purchase_reception_line' and prl.id = m.reference_id
    left join public.purchase_order_items poi_a
      on m.reference_type in ('purchase_order_item', 'purchase_order_edit',
                              'purchase_order_edit_reversal')
     and poi_a.id = m.reference_id
    left join lateral (
      select p.id
        from public.purchase_order_items p
       where m.reference_type = 'purchase_order'
         and p.purchase_order_id = m.reference_id
         and p.inventory_item_id = m.item_id
       order by p.id
       limit 1
    ) poi_c on true
)
select
  it.buscado                                                          as insumo_dh,
  coalesce(it.name, '-- NO EXISTE con ese nombre exacto --')          as insumo,
  it.unit                                                             as unidad_base,
  case when it.id is not null
       then coalesce(it.purchase_unit, '-') || ' x' || coalesce(round(it.pack_size, 2)::text, '1')
  end                                                                 as empaque_hoy,
  (m.created_at at time zone 'America/Santo_Domingo')::timestamp(0)   as fecha,
  w.name                                                              as almacen,
  m.movement_type::text                                               as tipo,
  round(m.quantity, 3)                                                as cantidad_base,
  round(m.cost_per_unit, 4)                                           as costo_unitario,
  round(m.quantity * m.cost_per_unit, 2)                              as importe,
  coalesce(pr.ncf, po.ncf, po.invoice_number, po.order_number)        as documento,
  s.name                                                              as suplidor,
  case when poi.id is not null
       then coalesce(poi.purchase_unit, '-') || ' x' || coalesce(round(poi.pack_size, 2)::text, '1')
  end                                                                 as empaque_en_la_linea,
  case
    when it.id is null then null
    when m.id is null   then 'Sin entradas ni ajustes desde el 01-oct'
    when m.movement_type::text like 'transfer%'
      then 'TRASLADO entre almacenes (no es recepcion de suplidor)'
    when m.movement_type::text in ('adjustment', 'count')
      then 'AJUSTE / conteo'
    when poi.id is null
      then 'Entrada sin linea de orden (recepcion libre / directa / otro)'
    when coalesce(poi.pack_size, 1) > 1
      then 'Tecleado en ' || coalesce(poi.purchase_unit, 'empaque') || ': '
           || round(m.quantity / poi.pack_size, 2)::text || ' x ' || round(poi.pack_size, 2)::text
           || ' = ' || round(m.quantity, 2)::text || ' ' || coalesce(it.unit, '')
    when coalesce(it.pack_size, 1) > 1
      then 'Linea guardada SIN empaque (1:1); el empaque x'
           || round(it.pack_size, 2)::text || ' se puso despues'
    else 'Sin conversion (1:1)'
  end                                                                 as lectura,
  ch.cambios                                                          as cambios_empaque,
  m.notes                                                             as notas,
  m.reference_type,
  m.id                                                                as movement_id
from it
left join mv m                          on m.item_id = it.id
left join ref                           on ref.movement_id = m.id
left join public.purchase_order_items poi on poi.id = ref.poi_id
left join public.purchase_receptions pr on pr.id = ref.reception_id
left join public.purchase_orders po
       on po.id = coalesce(poi.purchase_order_id, pr.purchase_order_id,
                           case when m.reference_type = 'purchase_order' then m.reference_id end)
left join public.suppliers s            on s.id = coalesce(pr.supplier_id, po.supplier_id)
left join public.warehouses w           on w.id = m.warehouse_id
left join ch                            on ch.row_id = it.id::text
order by it.buscado, m.created_at;
