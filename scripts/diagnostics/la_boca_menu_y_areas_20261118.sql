-- =============================================================================
-- LA BOCA LIQUOR STORE — menú y áreas de producción (solo lectura) · 18-nov-2026
-- =============================================================================
-- Pegar COMPLETO en el SQL Editor de Supabase de producción y correr una vez.
-- Devuelve UNA tabla (seccion, negocio, detalle). Si sale larga, descárgala en
-- CSV y pásame el archivo.
--
-- No escribe nada. El SET de la primera línea cambia solo la sesión (evita el
-- error 53100 por /dev/shm lleno).
--
-- Busca el negocio por nombre: todo negocio con "boca" en el nombre o en la
-- sucursal. La sección 0 da el id de cada uno; si sale más de uno, dime cuál es.
--
-- SECCIONES
--   0 negocio      id, estado y tipo
--   1 ajustes      cocina encendida o no, modo de inventario, menús, totales
--   2 área         cada área de comanda: impresoras y cuántos productos la usan
--   3 impresora    cada impresora y a qué áreas está pegada
--   4 categoría    productos por categoría y su reparto por área
--   5 producto     un producto por fila: precio, área, ventas de 90 días
--   6 problema     ruteos rotos: sin área, code que no existe, N:M ≠ legacy,
--                  área con productos y sin impresora de comandas
--
-- REGLAS
--   Área efectiva de un producto = sus filas en menu_item_print_areas (N:M);
--   si no tiene ninguna, menu_items.print_area_code (legacy).
--   Ventas = unidades en order_items de los últimos 90 días, sin las anuladas.
-- =============================================================================
set max_parallel_workers_per_gather = 0;

with
biz as (
  select b.id,
         b.business_name || coalesce(' — ' || nullif(btrim(b.branch_name), ''), '') as negocio
  from public.businesses b
  where (b.business_name || ' ' || coalesce(b.branch_name, '')) ilike '%boca%'
),
areas as (
  select a.id, a.business_id, a.code, a.name, a.is_active, a.display_order, z.negocio,
         a.code in ('cashier', 'fiscal', 'cash_close') as de_sistema
  from public.print_areas a
  join biz z on z.id = a.business_id
),
mi as (
  select m.id, m.business_id, z.negocio, m.name, m.price, m.barcode, m.is_active,
         m.is_beverage, coalesce(m.position, 0) as position,
         to_jsonb(m) ->> 'item_type' as item_type,
         nullif(btrim(m.print_area_code), '') as legacy,
         m.category_id, c.name as cat, c.position as cat_pos,
         r.nm,
         coalesce(r.nm, case when nullif(btrim(m.print_area_code), '') is not null
                             then array[btrim(m.print_area_code)] end) as rutas
  from public.menu_items m
  join biz z on z.id = m.business_id
  left join public.categories c on c.id = m.category_id
  left join lateral (
    select array_agg(a.code order by a.code) as nm
    from public.menu_item_print_areas x
    join public.print_areas a on a.id = x.print_area_id
    where x.menu_item_id = m.id
  ) r on true
),
ventas as (
  select oi.product_id, sum(coalesce(oi.qty, oi.quantity)) as uds
  from public.order_items oi
  where oi.product_id in (select id from mi)
    and oi.created_at >= now() - interval '90 days'
    and oi.status is distinct from 'void'
  group by oi.product_id
),
cat as (
  select c.id, c.business_id, z.negocio, c.name, c.position, c.is_active
  from public.categories c
  join biz z on z.id = c.business_id
  union all
  select null::uuid, z.id, z.negocio, '(sin categoría)', 99999, true
  from biz z
  where exists (select 1 from mi where mi.business_id = z.id and mi.category_id is null)
),
cat_ruta as (
  select mi.business_id, mi.category_id,
         coalesce(array_to_string(mi.rutas, '+'), 'SIN ÁREA') as ruta,
         count(*) as n
  from mi
  where mi.is_active
  group by 1, 2, 3
),
filas (orden, sub, seccion, negocio, detalle) as (
  -- 0 · negocio
  select 0, '', '0 negocio', z.negocio,
         'id ' || b.id || ' · ' || coalesce(b.status, '—')
         || ' · tipo ' || coalesce(b.business_type, '—')
         || ' · creado ' || to_char(b.created_at at time zone 'America/Santo_Domingo', 'DD/MM/YYYY')
  from biz z
  join public.businesses b on b.id = z.id
  union all
  select 0, '', '0 negocio', '—',
         'NINGÚN negocio con "boca" en el nombre: pásame el id o el nombre exacto'
  where not exists (select 1 from biz)

  -- 1 · ajustes
  union all
  select 10, '', '1 ajustes', z.negocio,
         'cocina (kitchen_enabled) = ' || coalesce(bs.kitchen_enabled::text, 'SIN fila en business_settings')
         || ' · inventory_mode = ' || coalesce(bs.inventory_mode, '—')
         || ' · menús activos: ' || coalesce((select string_agg(mn.name, ', ')
                                                from public.menus mn
                                               where mn.business_id = z.id and mn.is_active), 'ninguno')
         || ' · productos ' || (select count(*) from mi where mi.business_id = z.id)
         || ' (activos ' || (select count(*) from mi where mi.business_id = z.id and mi.is_active) || ')'
         || ' · categorías ' || (select count(*) from public.categories c where c.business_id = z.id)
  from biz z
  left join public.business_settings bs on bs.business_id = z.id

  -- 2 · áreas
  union all
  select 20, lpad(a.display_order::text, 5, '0') || a.code, '2 área', a.negocio,
         a.name || ' (code ' || a.code || ')'
         || case when a.is_active then '' else ' · INACTIVA' end
         || case when a.de_sistema then ' · de sistema' else '' end
         || ' · impresoras: ' || coalesce((
              select string_agg(p.name
                       || case when pp.enabled then '' else ' (apagada)' end
                       || case when pp.prints_orders then '' else ' (no imprime comandas)' end,
                       ', ' order by pp.priority, p.name)
              from public.print_area_printers pp
              join public.printers p on p.id = pp.printer_id
              where pp.area_id = a.id), 'NINGUNA')
         || ' · productos activos que la usan: '
         || (select count(*) from mi where mi.business_id = a.business_id
                                       and mi.is_active and a.code = any (mi.rutas))
  from areas a

  -- 3 · impresoras
  union all
  select 30, p.name, '3 impresora', z.negocio,
         p.name || ' · ' || p.type::text
         || ' · ' || coalesce(p.ip_address, host(p.ip), p.device_path, 'sin dirección')
         || coalesce(':' || p.port, '')
         || case when p.is_active then '' else ' · INACTIVA' end
         || ' · áreas: ' || coalesce((
              select string_agg(a.code, ', ' order by a.code)
              from public.print_area_printers pp
              join public.print_areas a on a.id = pp.area_id
              where pp.printer_id = p.id), 'NINGUNA (no imprime comandas)')
  from public.printers p
  join biz z on z.id = p.business_id

  -- 4 · categorías
  union all
  select 40, lpad(c.position::text, 5, '0') || c.name, '4 categoría', c.negocio,
         c.name || case when c.is_active then '' else ' (INACTIVA)' end
         || ' · ' || (select count(*) from mi where mi.business_id = c.business_id
                                              and mi.category_id is not distinct from c.id)
         || ' productos (' || (select count(*) from mi where mi.business_id = c.business_id
                                                   and mi.category_id is not distinct from c.id
                                                   and mi.is_active) || ' activos)'
         || ' · áreas de los activos: ' || coalesce((
              select string_agg(cr.ruta || ' ' || cr.n, ', ' order by cr.n desc, cr.ruta)
              from cat_ruta cr
              where cr.business_id = c.business_id
                and cr.category_id is not distinct from c.id), '—')
         || ' · vendidos 90 días: ' || coalesce((
              select sum(v.uds) from mi join ventas v on v.product_id = mi.id
              where mi.business_id = c.business_id
                and mi.category_id is not distinct from c.id), 0)
  from cat c

  -- 5 · productos
  union all
  select 50,
         lpad(coalesce(mi.cat_pos, 99999)::text, 5, '0') || coalesce(mi.cat, '')
           || lpad(mi.position::text, 5, '0') || mi.name,
         '5 producto', mi.negocio,
         coalesce(mi.cat, '(sin categoría)') || ' › ' || mi.name
         || ' · $' || mi.price
         || case when mi.is_active then '' else ' · INACTIVO' end
         || case when coalesce(mi.item_type, 'standard') <> 'standard' then ' · ' || mi.item_type else '' end
         || ' · área: ' || coalesce(array_to_string(mi.rutas, '+'), 'SIN ÁREA')
         || case when mi.nm is null and mi.rutas is not null then ' (solo legacy)' else '' end
         || ' · bebida: ' || case when mi.is_beverage then 'sí' else 'no' end
         || ' · vendidos 90 días: ' || coalesce(v.uds, 0)
         || coalesce(' · barcode ' || nullif(btrim(mi.barcode), ''), '')
  from mi
  left join ventas v on v.product_id = mi.id

  -- 6 · problemas de ruteo
  union all
  select 60, mi.name, '6 problema', mi.negocio,
         'ACTIVO SIN ÁREA (bloquea "Enviar a cocina" de la orden): '
         || coalesce(mi.cat, '(sin categoría)') || ' › ' || mi.name
  from mi
  where mi.is_active and mi.rutas is null
  union all
  select 61, mi.name, '6 problema', mi.negocio,
         'ÁREA QUE NO EXISTE o inactiva: ' || mi.name || ' → ' || r.code
  from mi
  cross join lateral unnest(mi.rutas) as r(code)
  where mi.is_active
    and not exists (select 1 from areas a
                     where a.business_id = mi.business_id and a.code = r.code and a.is_active)
  union all
  select 62, mi.name, '6 problema', mi.negocio,
         'LEGACY ≠ N:M: ' || mi.name || ' · legacy ' || mi.legacy
         || ' · N:M ' || array_to_string(mi.nm, '+')
  from mi
  where mi.is_active and mi.nm is not null and mi.legacy is not null
    and not (mi.legacy = any (mi.nm))
  union all
  select 63, mi.name, '6 problema', mi.negocio,
         'N:M SIN LEGACY (sin red se rutea mal): ' || mi.name || ' · N:M ' || array_to_string(mi.nm, '+')
  from mi
  where mi.is_active and mi.nm is not null and mi.legacy is null
  union all
  select 64, a.code, '6 problema', a.negocio,
         'ÁREA CON PRODUCTOS Y SIN IMPRESORA DE COMANDAS: ' || a.name || ' (' || a.code || ') · '
         || (select count(*) from mi where mi.business_id = a.business_id
                                       and mi.is_active and a.code = any (mi.rutas)) || ' productos'
  from areas a
  where a.is_active
    and not a.de_sistema
    and exists (select 1 from mi where mi.business_id = a.business_id
                                   and mi.is_active and a.code = any (mi.rutas))
    and not exists (select 1 from public.print_area_printers pp
                    join public.printers p on p.id = pp.printer_id
                    where pp.area_id = a.id and pp.enabled and pp.prints_orders and p.is_active)
)
select seccion, negocio, detalle
from filas
order by negocio, orden, sub, detalle;
