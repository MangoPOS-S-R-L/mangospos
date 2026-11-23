-- ============================================================================
-- DIAGNÓSTICO PREVIO A LA CARGA — LA BOCA LICOR STORE · Business __BUSINESS__
--
-- ⚠ ARCHIVO GENERADO por build_import.py desde _tpl_diagnostico.sql (__GENERADO__).
--
-- CORRE ESTO PRIMERO Y PÉGAME EL RESULTADO. No escribe nada. Es UNA sola
-- consulta: el SQL Editor solo muestra la última. Sale (seccion, detalle).
--   1) negocio y ajustes        4) bodega de la que descuenta la venta
--   2) impuestos y su uso hoy   5) áreas e impresoras
--   3) menús                    6) lo que la carga encuentra ya hecho
-- ============================================================================

with
biz as (select '__BUSINESS__'::uuid as id),
skus as (select unnest(string_to_array('__SKUS__', ',')) as sku),
bcs as (select unnest(string_to_array('__BARCODES__', ',')) as barcode),
mi as (
  select m.*, exists (select 1 from public.order_items oi where oi.product_id = m.id) as vendido
  from public.menu_items m where m.business_id = (select id from biz)
),
filas(orden, seccion, detalle) as (
  select 10, '1. Negocio',
         coalesce(b.business_name, '—') || ' · ' || coalesce(b.branch_name, '—') || ' · ' || coalesce(b.status, '—')
  from public.businesses b where b.id = (select id from biz)
  union all
  select 10, '1. Negocio', 'NO EXISTE'
  where not exists (select 1 from public.businesses where id = (select id from biz))
  union all
  select 11, '1. Ajustes',
         'kitchen_enabled = ' || coalesce(bs.kitchen_enabled::text, '—')
         || ' · inventory_mode = ' || coalesce(bs.inventory_mode, '—')
         || ' · service_fee_enabled = ' || coalesce(bs.service_fee_enabled::text, 'false')
  from public.business_settings bs where bs.business_id = (select id from biz)
  union all
  select 11, '1. Ajustes', 'SIN fila en business_settings'
  where not exists (select 1 from public.business_settings where business_id = (select id from biz))
  union all
  select 12, '1. Productos hoy',
         'activos ' || (select count(*) from mi where is_active)
         || ' · con ventas ' || (select count(*) from mi where vendido)
         || ' · con sku ' || (select count(*) from mi where nullif(btrim(sku), '') is not null)
         || ' · con código de barras ' || (select count(*) from mi where nullif(btrim(barcode), '') is not null)
         || ' · inclusive ' || (select count(*) from mi where tax_mode = 'inclusive')
         || ' · exclusive ' || (select count(*) from mi where tax_mode = 'exclusive')
  -- 2) Impuestos
  union all
  select 20, '2. Impuesto',
         t.name || ' ' || t.rate || '%'
         || case when coalesce(t.is_active, true) then '' else ' (INACTIVO)' end
         || case when coalesce(t.is_service_fee, false) then ' (is_service_fee!)' else '' end
         || case when coalesce(t.apply_on_quick, true) then '' else ' (NO en venta rápida)' end
         || ' · productos activos que lo llevan hoy: '
         || (select count(*) from public.menu_item_taxes x join mi on mi.id = x.item_id
              where x.tax_id = t.id and mi.is_active)
  from public.taxes t where t.business_id = (select id from biz)
  union all
  select 20, '2. Impuesto', 'NINGUNO: la carga aborta (hace falta ITBIS 18%)'
  where not exists (select 1 from public.taxes where business_id = (select id from biz))
  union all
  select 21, '2. Productos activos sin ningún impuesto',
         (select count(*) from mi where is_active
            and not exists (select 1 from public.menu_item_taxes x where x.item_id = mi.id))::text
  -- 3) Menús
  union all
  select 30, '3. Menús activos', coalesce((
           select count(*) || ' (' || string_agg(name, ', ') || ')' from public.menus
           where business_id = (select id from biz) and coalesce(is_active, true) having count(*) > 0), '0')
  -- 4) Bodega
  union all
  select 40, '4. Bodega de la que descuenta la venta', coalesce((
           select w.name || case when coalesce(w.is_active, true) then '' else ' (INACTIVA)' end
           from public.warehouses w where w.business_id = (select id from biz)
           order by w.is_main desc, w.created_at asc nulls first, w.id asc limit 1),
           'NINGUNA: la carga aborta')
  -- 5) Áreas e impresoras
  union all
  select 50, '5. Área', a.name || ' (' || a.code || ')' || case when a.is_active then '' else ' INACTIVA' end
         || ' · impresoras: ' || coalesce((select string_agg(p.name, ', ') from public.print_area_printers x
                                           join public.printers p on p.id = x.printer_id where x.area_id = a.id), 'ninguna')
  from public.print_areas a where a.business_id = (select id from biz)
  union all
  select 51, '5. Impresora', p.name || ' · ' || p.type::text || case when p.is_active then '' else ' (INACTIVA)' end
  from public.printers p where p.business_id = (select id from biz)
  union all
  select 52, '5. Impresora pedida para Barra', __IMPRESORA_DIAG__
  -- 6) Lo que ya existe
  union all
  select 60, '6. sku o código de la carga que YA usa un producto',
         m.name || ' · sku ' || coalesce(m.sku, '—') || ' · barcode ' || coalesce(m.barcode, '—')
         || case when m.is_active then '' else ' · INACTIVO' end
  from mi m
  where m.sku in (select sku from skus) or m.barcode in (select barcode from bcs)
     or m.sku in (select barcode from bcs)
  union all
  select 61, '6. sku o código de la carga que YA usa un insumo',
         ii.name || ' · sku ' || coalesce(ii.sku, '—') || ' · movimientos '
         || (select count(*) from public.inventory_movements m where m.item_id = ii.id)
  from public.inventory_items ii
  where ii.business_id = (select id from biz)
    and (ii.sku in (select sku from skus) or ii.barcode in (select barcode from bcs))
  union all
  select 62, '6. Insumos del negocio hoy',
         (select count(*) from public.inventory_items where business_id = (select id from biz))::text
         || ' · movimientos ' || (select count(*) from public.inventory_movements where business_id = (select id from biz))
  union all
  select 63, '6. Categorías hoy', coalesce((select string_agg(name, ', ' order by position)
           from public.categories where business_id = (select id from biz)), 'ninguna')
)
select seccion, detalle from filas order by orden, detalle;
