-- ============================================================================
-- DIAGNÓSTICO PREVIO A LA CARGA.  Business __BUSINESS__
--
-- ⚠ ARCHIVO GENERADO por build_import_5e5b2fb6.py desde _tpl_diagnostico.sql.
--
-- CORRE ESTO PRIMERO Y PÉGAME EL RESULTADO. No escribe nada.
-- Es UNA sola consulta a propósito: el SQL Editor de Supabase solo muestra el
-- resultado de la última. Sale una tabla (seccion, detalle):
--   1) negocio, ajustes, impuestos, menús, bodega y áreas de comanda
--   2) catálogo actual: cuántos productos, insumos y categorías tiene
--   3) productos o insumos que YA tienen un código del reporte
--   4) códigos de barras repetidos entre productos activos (la carga aborta)
-- ============================================================================

with
biz as (
  select '__BUSINESS__'::uuid as id
),
skus as (
  select unnest(string_to_array('__SKUS__', ',')) as sku
),
codes as (
  select unnest(string_to_array('__CODES__', ',')) as codigo
),
bcs as (
  select unnest(string_to_array('__BARCODES__', ',')) as barcode
),
mi as (
  select m.*, c.name as cat,
         exists (select 1 from public.order_items oi where oi.product_id = m.id) as vendido
  from public.menu_items m
  left join public.categories c on c.id = m.category_id
  where m.business_id = (select id from biz)
),
ya as (
  select 'producto: ' || m.name || ' · sku ' || coalesce(m.sku, '—')
         || ' · barcode ' || coalesce(m.barcode, '—') || ' · $' || m.price
         || ' · ' || coalesce(m.cat, 'SIN CATEGORÍA')
         || ' · ' || case when m.is_active then 'activo' else 'INACTIVO' end
         || ' · ' || case when m.vendido then 'CON ventas' else 'sin ventas' end as detalle
  from mi m
  where m.sku in (select sku from skus)
     or m.sku in (select codigo from codes)
     or m.barcode in (select barcode from bcs)
     or m.barcode in (select codigo from codes)
  union all
  select 'insumo: ' || ii.name || ' · sku ' || coalesce(ii.sku, '—')
         || ' · barcode ' || coalesce(ii.barcode, '—') || ' · movimientos '
         || (select count(*) from public.inventory_movements mv where mv.item_id = ii.id)
  from public.inventory_items ii
  where ii.business_id = (select id from biz)
    and (ii.sku in (select sku from skus)
         or ii.sku in (select codigo from codes)
         or ii.barcode in (select barcode from bcs)
         or ii.barcode in (select codigo from codes))
),
filas(orden, sub, seccion, detalle) as (
  -- 1) Negocio y ajustes
  select 10, 0, '1. Negocio',
         coalesce(b.business_name, '—') || ' · ' || coalesce(b.branch_name, '—')
         || ' · tipo ' || coalesce(b.business_type, '—')
         || ' · ' || coalesce(b.status, '—')
  from public.businesses b
  where b.id = (select id from biz)
  union all
  select 10, 1, '1. Negocio', 'NO EXISTE'
  where not exists (select 1 from public.businesses where id = (select id from biz))
  union all
  select 11, 0, '1. Ajustes',
         'kitchen_enabled = ' || coalesce(bs.kitchen_enabled, true)::text
         || ' · inventory_mode = ' || coalesce(bs.inventory_mode, 'none')
         || ' · service_fee_enabled = ' || coalesce(bs.service_fee_enabled, false)::text
  from public.business_settings bs
  where bs.business_id = (select id from biz)
  union all
  select 11, 1, '1. Ajustes', 'SIN fila en business_settings'
  where not exists (select 1 from public.business_settings
                    where business_id = (select id from biz))
  union all
  select 12, 0, '1. Ajustes', 'Impuestos: ' || coalesce((
           select string_agg(t.name || ' ' || t.rate || '%'
                  || case when coalesce(t.is_active, true) then '' else ' (inactivo)' end
                  || case when coalesce(t.is_service_fee, false) then ' (is_service_fee!)' else '' end
                  || case when coalesce(t.apply_on_quick, true) then '' else ' (NO en venta rápida)' end,
                  ', ')
           from public.taxes t where t.business_id = (select id from biz)), 'ninguno')
  union all
  select 13, 0, '1. Ajustes', 'Menús activos: ' || coalesce((
           select count(*) || ' (' || string_agg(name, ', ') || ')'
           from public.menus
           where business_id = (select id from biz) and coalesce(is_active, true)
           having count(*) > 0), '0')
  union all
  select 14, 0, '1. Ajustes', 'Bodega de la que descuenta la venta: ' || coalesce((
           select w.name || case when coalesce(w.is_active, true) then '' else ' (INACTIVA)' end
           from public.warehouses w
           where w.business_id = (select id from biz)
           order by w.is_main desc, w.created_at asc nulls first, w.id asc
           limit 1), 'NINGUNA')
  union all
  select 15, 0, '1. Ajustes', 'Áreas de comanda: ' || coalesce((
           select string_agg(a.name || ' (' || a.code || ', '
                  || (select count(*) from public.print_area_printers p where p.area_id = a.id)
                  || ' impresoras)', ', ')
           from public.print_areas a
           where a.business_id = (select id from biz)
             and a.is_active
             and a.code not in ('cashier', 'fiscal', 'cash_close')), 'ninguna')

  -- 2) Catálogo actual
  union all
  select 20, 0, '2. Catálogo actual',
         'productos ' || (select count(*) from mi)
         || ' (activos ' || (select count(*) from mi where is_active)
         || ', con ventas ' || (select count(*) from mi where vendido) || ')'
         || ' · insumos ' || (select count(*) from public.inventory_items
                              where business_id = (select id from biz))
         || ' · movimientos de inventario ' || (select count(*) from public.inventory_movements
                                                where business_id = (select id from biz))
  union all
  select 21, c.position, '2. Categoría',
         c.name || ' · posición ' || c.position
         || ' · ' || (select count(*) from mi m where m.category_id = c.id) || ' productos'
         || case when c.is_active then '' else ' · INACTIVA' end
  from public.categories c
  where c.business_id = (select id from biz)

  -- 3) Códigos del reporte que ya existen
  union all
  select 30, 0, '3. Código del reporte que YA existe', detalle from ya
  union all
  select 30, 0, '3. Código del reporte que YA existe', 'ninguno: la carga solo inserta'
  where not exists (select 1 from ya)

  -- 4) Códigos de barras repetidos
  union all
  select 40, 0, '4. Código de barras repetido (activos)',
         m.barcode || ': ' || string_agg(m.name, ' / ')
  from mi m
  where m.is_active and nullif(btrim(m.barcode), '') is not null
  group by m.barcode
  having count(*) > 1
)
select seccion, detalle
from filas
order by orden, sub, detalle;
