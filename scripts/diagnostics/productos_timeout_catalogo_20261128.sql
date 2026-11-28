-- =============================================================================
-- «Error cargando productos. El servidor tardó demasiado en responder.»
-- (pantalla Productos, 2.0.30, 28-nov-2026)
--
-- SOLO LECTURA. Una sola consulta (el SQL Editor muestra solo el último
-- resultado). Devuelve filas (que, detalle):
--   · timeout     → statement_timeout de cada rol (authenticated corta la RPC)
--   · tiempos     → pg_stat_statements de las lecturas de la pantalla
--                   Productos: llamadas, promedio, máximo, desviación (ms)
--   · catalogo    → negocios con más productos (los primeros en cortarse)
--   · def_rpc     → cuerpo vivo de get_products_catalog (no está en el repo)
--   · def_vista   → cuerpo vivo de v_menu_items_stock (lo embebe la RPC)
-- =============================================================================
with pss_cfg as (
  select e.extnamespace::regnamespace::text as esquema
  from pg_extension e
  where e.extname = 'pg_stat_statements'
),
pss as (
  select x.*
  from pss_cfg c
  cross join lateral xmltable(
    '/table/row' passing query_to_xml(format($q$
      select s.calls,
             round(s.mean_exec_time::numeric, 1)   as mean_ms,
             round(s.max_exec_time::numeric, 1)    as max_ms,
             round(s.stddev_exec_time::numeric, 1) as stddev_ms,
             left(regexp_replace(s.query, '\s+', ' ', 'g'), 180) as consulta
      from %I.pg_stat_statements s
      where s.dbid = (select oid from pg_database where datname = current_database())
        and (s.query ilike '%%get_products_catalog%%'
          or s.query ilike '%%v_menu_items_stock%%'
          or s.query ilike '%%menu_item_print_areas%%')
      order by s.total_exec_time desc
      limit 12
    $q$, c.esquema), false, false, '')
    columns calls bigint, mean_ms numeric, max_ms numeric, stddev_ms numeric,
            consulta text
  ) x
),
catalogo as (
  select concat_ws(' · ', b.business_name, b.branch_name) as negocio,
         mi.business_id, count(*) as productos,
         count(*) filter (where mi.is_active) as activos
  from public.menu_items mi
  join public.businesses b on b.id = mi.business_id
  group by b.business_name, b.branch_name, mi.business_id
  order by count(*) desc
  limit 10
)
select 1 as orden, 'timeout' as que,
       r.rolname || ': ' || coalesce(array_to_string(r.rolconfig, ', '), '(sin config propia)') as detalle
from pg_roles r
where r.rolname in ('authenticated', 'anon', 'authenticator', 'service_role')
union all
select 2, 'tiempos',
       format('%s llamadas · prom %s ms · máx %s ms · desv %s ms · %s',
              p.calls, p.mean_ms, p.max_ms, p.stddev_ms, p.consulta)
from pss p
union all
select 3, 'catalogo',
       format('%s (%s): %s productos, %s activos',
              c.negocio, c.business_id, c.productos, c.activos)
from catalogo c
union all
select 4, 'def_rpc', pg_get_functiondef(p.oid)
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and p.proname = 'get_products_catalog'
union all
select 5, 'def_vista', pg_get_viewdef('public.v_menu_items_stock'::regclass, true)
order by 1;
