-- =============================================================================
-- La Penda Express (35c5076a) · conteo del día 2 · renglones por confirmar
-- SOLO LECTURA. Una sola tabla.
--
-- Búsqueda AMPLIA (por patrón) de los renglones de las hojas que el script B
-- no resolvió solo: fusionados (HAPPYTOT), presentaciones dudosas (galleta de
-- coco pequeña, Big Father, Saga, The One 8 oz), Dynasty, Mordisco, Omeprazol,
-- sándwiches y el código suelto (Trident). Trae insumos y productos, activos
-- e inactivos, con códigos, precio y existencia por almacén.
-- =============================================================================
with t(renglon, patron) as (values
  ('J9-J10 HAPPYTOT',             'BESTIE|HAPPY ?TOT'),
  ('J7 MORDISCO',                 'MORDISCO'),
  ('J12-J17 DYNASTY',             'DYNASTY'),
  ('J17 NUECES + CHOCOLATE',      'NUEC.*CHOC|CHOC.*NUEC|MIX.*CHOC'),
  ('J12 ALMENDRAS',               'ALMENDRA'),
  ('W1 GALLETA DE COCO',          'GALLET.*COCO|COCO.*GALLET'),
  ('W3 THE ONE',                  '\mTHE ONE\M'),
  ('W5 BIG FATHER',               'BIG FATHER|AMERICO'),
  ('W6 SAGA',                     '\mSAGA\M'),
  ('W7 OMEPRAZOL',                'OMEPRAZOL'),
  ('W8-W9 SANDWICH',              '\mSAND?WICH|BAGUE'),
  ('W10 TRIDENT (7622201735432)', 'TRIDENT')
),
ins as materialized (
  select i.id, i.name, i.unit, i.is_active, i.barcode, i.sku, i.cost,
         upper(translate(i.name, 'áéíóúüñÁÉÍÓÚÜÑ', 'aeiouunAEIOUUN')) as nom
    from public.inventory_items i
   where i.business_id = '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'
),
prod as materialized (
  select m.id, m.name, m.is_active, m.price, m.barcode, m.sku,
         m.inventory_item_id, m.is_inventory_tracked,
         upper(translate(m.name, 'áéíóúüñÁÉÍÓÚÜÑ', 'aeiouunAEIOUUN')) as nom,
         exists (select 1 from public.recipes r where r.menu_item_id = m.id) as tiene_receta
    from public.menu_items m
   where m.business_id = '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'
),
hits as (
  -- insumo (con su producto vinculado, si lo hay)
  select t.renglon, i.id as insumo_id, p.id as producto_id
    from t
    join ins i on i.nom ~ t.patron
    left join prod p on p.inventory_item_id = i.id
  union
  -- producto (aunque no tenga insumo vinculado: platos con receta)
  select t.renglon, p.inventory_item_id, p.id
    from t
    join prod p on p.nom ~ t.patron
)
select
  h.renglon,
  i.name                                       as insumo,
  i.unit                                       as unidad,
  i.is_active                                  as insumo_activo,
  nullif(concat_ws(' / ', nullif(i.barcode, ''), nullif(i.sku, '')), '')
                                               as codigo_insumo,
  round(i.cost, 2)                             as costo,
  p.name                                       as producto,
  p.is_active                                  as producto_activo,
  p.price                                      as precio,
  nullif(concat_ws(' / ', nullif(p.barcode, ''), nullif(p.sku, '')), '')
                                               as codigo_producto,
  p.tiene_receta,
  p.is_inventory_tracked                       as descuenta,
  (select string_agg(w.name || ': ' || round(s.quantity, 2)::text, ' | ' order by w.name)
     from public.inventory_stock s
     join public.warehouses w on w.id = s.warehouse_id
    where s.item_id = i.id)                    as existencia_hoy,
  h.insumo_id,
  h.producto_id
from hits h
left join ins  i on i.id = h.insumo_id
left join prod p on p.id = h.producto_id
order by h.renglon, coalesce(i.name, p.name), p.name;
