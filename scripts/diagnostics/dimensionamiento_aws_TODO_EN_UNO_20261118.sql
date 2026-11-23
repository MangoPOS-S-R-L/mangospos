-- =============================================================================
-- Dimensionamiento AWS — TODO EN UNA SOLA CONSULTA (solo lectura) · 18-nov-2026
-- =============================================================================
-- Pegar COMPLETO en el SQL Editor de Supabase de producción y correr una vez.
-- Devuelve una sola tabla, una fila por métrica.
--
-- El SET de la primera línea cambia solo la sesión (evita el error 53100 por
-- /dev/shm lleno). No escribe datos. Nada de esta consulta escribe.
--
-- COLUMNAS
--   seccion, mes (vacío = foto de hoy o los 3 meses juntos), metrica, unidad
--   plataforma            total de todos los negocios reales (en picos: el pico
--                         de toda la plataforma; en llamadas: por día)
--   promedio/mediana/p90/maximo_por_negocio   entre los negocios activos
--   agora, mediotiempo    los dos negocios de referencia
--   detalle               fechas, horas, nombres y notas
--
-- SECCIONES
--   0 negocios · 1 volumen por mes · 2 picos por mes · 3 cajas, equipos y
--   usuarios por mes · 4 ventas por hora del día · 5 equipos hoy ·
--   6 catálogo hoy · 7 espacio · 8 llamadas a la base (pg_stat_statements) ·
--   9 proyección LINEAL a 80 negocios (con el último mes completo)
--
-- REGLAS
--   Meses: los 3 últimos completos, hora de Santo Domingo (UTC−4).
--   Venta = orden con closed_at en el mes y status_ext <> 'void' (como el
--   dashboard). Negocio de la orden = table_sessions.business_id o, si viene
--   vacío, la zona de la mesa.
--   Negocios reales = status 'active', sin los 3 de prueba conocidos y sin
--   prueba/test/demo en el nombre. Negocio activo = ≥ 1 venta en el mes.
--   pg_stat_statements: se lee con SQL dinámico (query_to_xml) solo si está
--   instalado y precargado; si no, la sección 8 lo dice y no da error.
--   Para otros negocios de referencia, cambia los dos uuid de "ref".
-- =============================================================================
set max_parallel_workers_per_gather = 0;

with
ref (id, clave) as (values
  ('6e18428f-fdd6-4c58-af0e-dae2403fbf1d'::uuid, 'agora'),        -- LA COCINA MEXICANA — AGORA SANTIAGO CENTER
  ('33207ebd-985d-455c-bdbb-1b38af8b36ea'::uuid, 'mediotiempo')   -- Medio Tiempo Bar
),
meses as (
  select gs::date as mes,
         gs at time zone 'America/Santo_Domingo' as desde,
         (gs + interval '1 month') at time zone 'America/Santo_Domingo' as hasta,
         extract(day from gs + interval '1 month' - interval '1 day')::int as dias
  from generate_series(
         date_trunc('month', now() at time zone 'America/Santo_Domingo') - interval '3 months',
         date_trunc('month', now() at time zone 'America/Santo_Domingo') - interval '1 month',
         interval '1 month') as gs
),
total_dias as (
  select sum(dias) as dias, max(mes) as ultimo_mes from meses
),
negocios as (
  select b.id, b.created_at,
         b.business_name || coalesce(' — ' || nullif(btrim(b.branch_name), ''), '') as nombre
  from public.businesses b
  where b.status = 'active'
    and b.id not in ('4d068df7-a5bf-4f55-bea1-70a84d08d662',
                     '59301a9b-4959-4d6f-bbfb-78e98e221aec',
                     '27ad8a05-d26d-4461-ab2c-b0926b986600')
    and (b.business_name || ' ' || coalesce(b.branch_name, '')) !~* '\m(prueba|pruebas|test|testing|demo)\M'
),

-- ---------------------------------------------------------------- órdenes ---
ordenes as (
  select m.mes, n.id as business_id, o.id, o.status_ext = 'void' as anulada,
         o.closed_at at time zone 'America/Santo_Domingo' as hora_local,
         extract(hour from o.closed_at at time zone 'America/Santo_Domingo')::int as hora_dia
  from meses m
  join public.orders o on o.closed_at >= m.desde and o.closed_at < m.hasta
  join public.table_sessions ts on ts.id = o.session_id
  left join public.dining_tables dt on dt.id = ts.table_id
  left join public.zones z on z.id = dt.zone_id
  join negocios n on n.id = coalesce(ts.business_id, z.business_id)
),
lineas_orden as (
  select oi.order_id,
         count(*) filter (where oi.status is distinct from 'void') as lineas,
         count(*) filter (where oi.status = 'void') as anuladas
  from ordenes o
  join public.order_items oi on oi.order_id = o.id
  group by oi.order_id
),

-- ------------------------------------------------ por negocio y por mes ---
ventas_neg as (
  select o.mes, o.business_id,
         count(*) filter (where not o.anulada) as ventas,
         count(*) filter (where o.anulada) as ordenes_anuladas,
         coalesce(sum(l.lineas) filter (where not o.anulada), 0) as lineas,
         coalesce(sum(l.anuladas), 0) as lineas_anuladas
  from ordenes o
  left join lineas_orden l on l.order_id = o.id
  group by o.mes, o.business_id
),
pagos_neg as (
  select m.mes, p.business_id, count(*) as pagos
  from meses m
  join public.payments p on p.created_at >= m.desde and p.created_at < m.hasta
  where p.status = 'completed'
  group by 1, 2
),
caja as (
  select m.mes, cr.business_id, s.cash_register_id, s.user_id,
         -- device_id se lee como JSON: si la columna no existe, da NULL en vez de error.
         nullif(to_jsonb(s) ->> 'device_id', '') as device_id
  from meses m
  join public.cash_register_sessions s on s.opened_at >= m.desde and s.opened_at < m.hasta
  join public.cash_registers cr on cr.id = s.cash_register_id
),
caja_neg as (
  select mes, business_id,
         count(*) as sesiones,
         count(distinct cash_register_id) as cajas,
         count(distinct device_id) as equipos
  from caja
  group by 1, 2
),
inv_neg as (
  select m.mes, im.business_id, count(*) as movimientos
  from meses m
  join public.inventory_movements im on im.created_at >= m.desde and im.created_at < m.hasta
  group by 1, 2
),
fis_neg as (
  select m.mes, fd.business_id,
         count(*) as comprobantes,
         count(*) filter (where fd.is_electronic) as ecf
  from meses m
  join public.fiscal_documents fd on fd.created_at >= m.desde and fd.created_at < m.hasta
  group by 1, 2
),
usr_neg as (
  select u.mes, u.business_id, count(distinct u.user_id) as usuarios
  from (
    select m.mes, p.business_id, p.processed_by as user_id
    from meses m
    join public.payments p on p.created_at >= m.desde and p.created_at < m.hasta
    where p.processed_by is not null
    union all
    select mes, business_id, user_id from caja
    union all
    select m.mes, coalesce(ts.business_id, z.business_id), x.user_id
    from meses m
    join public.table_sessions ts on ts.opened_at >= m.desde and ts.opened_at < m.hasta
    left join public.dining_tables dt on dt.id = ts.table_id
    left join public.zones z on z.id = dt.zone_id
    cross join lateral (values (ts.opened_by), (ts.waiter_user_id)) as x(user_id)
    where x.user_id is not null
  ) u
  group by 1, 2
),
dia_neg as (
  select distinct on (mes, business_id) mes, business_id, hora_local::date as dia, count(*) as ventas
  from ordenes
  where not anulada
  group by mes, business_id, hora_local::date
  order by mes, business_id, count(*) desc, hora_local::date
),
hora_neg as (
  select distinct on (mes, business_id) mes, business_id, date_trunc('hour', hora_local) as hora, count(*) as ventas
  from ordenes
  where not anulada
  group by mes, business_id, date_trunc('hour', hora_local)
  order by mes, business_id, count(*) desc, date_trunc('hour', hora_local)
),
por_mes as (
  select v.mes, v.business_id, m.dias,
         v.ventas, v.lineas, v.ordenes_anuladas, v.lineas_anuladas,
         coalesce(p.pagos, 0) as pagos,
         coalesce(c.sesiones, 0) as sesiones_caja,
         coalesce(c.cajas, 0) as cajas,
         coalesce(c.equipos, 0) as equipos_caja,
         coalesce(i.movimientos, 0) as movimientos,
         coalesce(f.comprobantes, 0) as comprobantes,
         coalesce(f.ecf, 0) as ecf,
         coalesce(u.usuarios, 0) as usuarios,
         d.ventas as ventas_mejor_dia, d.dia as mejor_dia,
         h.ventas as ventas_mejor_hora, h.hora as mejor_hora
  from ventas_neg v
  join meses m on m.mes = v.mes
  left join pagos_neg p on p.mes = v.mes and p.business_id = v.business_id
  left join caja_neg c on c.mes = v.mes and c.business_id = v.business_id
  left join inv_neg i on i.mes = v.mes and i.business_id = v.business_id
  left join fis_neg f on f.mes = v.mes and f.business_id = v.business_id
  left join usr_neg u on u.mes = v.mes and u.business_id = v.business_id
  left join dia_neg d on d.mes = v.mes and d.business_id = v.business_id
  left join hora_neg h on h.mes = v.mes and h.business_id = v.business_id
  where v.ventas > 0
),
activos_3m as (
  select distinct business_id from por_mes
),

-- ------------------------------------------------ foto de hoy por negocio ---
por_hora_neg as (
  select a.business_id, h.hora,
         round(coalesce(q.ventas, 0)::numeric / (select dias from total_dias), 2) as ventas_dia
  from activos_3m a
  cross join generate_series(0, 23) as h(hora)
  left join (select business_id, hora_dia, count(*) as ventas
             from ordenes where not anulada
             group by 1, 2) q
    on q.business_id = a.business_id and q.hora_dia = h.hora
),
equipos_hoy as (
  select ds.business_id,
         count(*) filter (where ds.last_seen_at >= now() - interval '30 days') as vistos_30d,
         count(*) filter (where ds.last_seen_at >= now() - interval '15 minutes'
                            and ds.signed_out_at is null
                            and ds.revoked_at is null) as en_linea,
         string_agg(distinct coalesce(nullif(ds.platform, ''), '?'), ', ')
           filter (where ds.last_seen_at >= now() - interval '30 days') as plataformas
  from public.device_sessions ds
  group by ds.business_id
),
pagos_hist as (
  select p.business_id, count(*) as pagos from public.payments p group by p.business_id
),
public_bytes as (
  select sum(pg_total_relation_size(c.oid)) as bytes
  from pg_class c
  join pg_namespace ns on ns.oid = c.relnamespace
  where ns.nspname = 'public' and c.relkind in ('r', 'm')
),
snap as (
  select a.business_id,
         (select count(*) from public.menu_items mi where mi.business_id = a.business_id) as productos,
         (select count(*) from public.menu_items mi where mi.business_id = a.business_id and mi.is_active) as productos_activos,
         (select count(*) from public.categories c where c.business_id = a.business_id) as categorias,
         (select count(*) from public.customers cu where cu.business_id = a.business_id) as clientes,
         coalesce(e.vistos_30d, 0) as equipos_30d,
         coalesce(e.en_linea, 0) as en_linea,
         e.plataformas,
         coalesce(ph.pagos, 0) as pagos_hist,
         -- Espacio estimado = tamaño de public × la parte de los pagos históricos del negocio.
         round(pb.bytes * coalesce(ph.pagos, 0)
               / nullif((select sum(pagos) from pagos_hist), 0) / 1048576, 1) as mb_estimados
  from activos_3m a
  left join equipos_hoy e on e.business_id = a.business_id
  left join pagos_hist ph on ph.business_id = a.business_id
  cross join public_bytes pb
),

-- ---------------------------------------------- métricas en formato largo ---
m_neg (orden, seccion, mes, metrica, unidad, business_id, valor, detalle) as (
  select x.orden, x.seccion, pm.mes, x.metrica, x.unidad, pm.business_id, x.valor, x.detalle
  from por_mes pm
  cross join lateral (values
    (110, '1 volumen por mes', 'ventas cobradas',            'ventas',       pm.ventas::numeric,                          null::text),
    (111, '1 volumen por mes', 'ventas por día',             'ventas/día',   round(pm.ventas::numeric / pm.dias, 2),      null),
    (112, '1 volumen por mes', 'líneas de venta',            'líneas',       pm.lineas::numeric,                          null),
    (113, '1 volumen por mes', 'líneas por venta',           'líneas',       round(pm.lineas::numeric / pm.ventas, 2),    null),
    (114, '1 volumen por mes', 'pagos',                      'pagos',        pm.pagos::numeric,                           null),
    (115, '1 volumen por mes', 'órdenes anuladas',           'órdenes',      pm.ordenes_anuladas::numeric,                null),
    (116, '1 volumen por mes', 'líneas anuladas',            'líneas',       pm.lineas_anuladas::numeric,                 null),
    (117, '1 volumen por mes', 'sesiones de caja',           'sesiones',     pm.sesiones_caja::numeric,                   null),
    (118, '1 volumen por mes', 'movimientos de inventario',  'movimientos',  pm.movimientos::numeric,                     null),
    (119, '1 volumen por mes', 'comprobantes fiscales',      'comprobantes', pm.comprobantes::numeric,                    null),
    (120, '1 volumen por mes', 'e-CF electrónicos',          'e-CF',         pm.ecf::numeric,                             null),
    (200, '2 picos por mes',   'ventas en el mejor día',     'ventas',       pm.ventas_mejor_dia::numeric,  to_char(pm.mejor_dia, 'DD/MM')),
    (201, '2 picos por mes',   'ventas en la mejor hora',    'ventas/hora',  pm.ventas_mejor_hora::numeric, to_char(pm.mejor_hora, 'DD/MM HH24:00')),
    (300, '3 cajas, equipos y usuarios', 'cajas usadas',              'cajas',    pm.cajas::numeric,        null),
    (301, '3 cajas, equipos y usuarios', 'equipos que abrieron caja', 'equipos',  pm.equipos_caja::numeric, null),
    (302, '3 cajas, equipos y usuarios', 'usuarios activos',          'usuarios', pm.usuarios::numeric,     null)
  ) as x(orden, seccion, metrica, unidad, valor, detalle)
  union all
  select 400 + ph.hora, '4 ventas por hora del día (promedio diario, 3 meses)', null,
         'hora ' || lpad(ph.hora::text, 2, '0'), 'ventas/día', ph.business_id, ph.ventas_dia, null
  from por_hora_neg ph
  union all
  select x.orden, x.seccion, null, x.metrica, x.unidad, s.business_id, x.valor, x.detalle
  from snap s
  cross join lateral (values
    (500, '5 equipos hoy',  'equipos vistos en 30 días',  'equipos',   s.equipos_30d::numeric,       s.plataformas),
    (501, '5 equipos hoy',  'equipos en línea (15 min)',  'equipos',   s.en_linea::numeric,          null::text),
    (600, '6 catálogo hoy', 'productos',                  'productos', s.productos::numeric,         null),
    (601, '6 catálogo hoy', 'productos activos',          'productos', s.productos_activos::numeric, null),
    (602, '6 catálogo hoy', 'categorías',                 'categorías', s.categorias::numeric,       null),
    (603, '6 catálogo hoy', 'clientes',                   'clientes',  s.clientes::numeric,          null),
    (700, '7 espacio',      'espacio estimado del negocio en public', 'MB', s.mb_estimados,
          s.pagos_hist || ' pagos desde el inicio')
  ) as x(orden, seccion, metrica, unidad, valor, detalle)
),
stats as (
  select g.orden, g.seccion, g.mes, g.metrica, g.unidad,
         sum(g.valor) as total,
         avg(g.valor) as promedio,
         percentile_cont(0.5) within group (order by g.valor::float8) as mediana,
         percentile_cont(0.9) within group (order by g.valor::float8) as p90,
         max(g.valor) as maximo,
         max(g.valor)   filter (where g.business_id = (select id from ref where clave = 'agora'))       as agora,
         max(g.valor)   filter (where g.business_id = (select id from ref where clave = 'mediotiempo')) as mediotiempo,
         max(g.detalle) filter (where g.business_id = (select id from ref where clave = 'agora'))       as det_agora,
         max(g.detalle) filter (where g.business_id = (select id from ref where clave = 'mediotiempo')) as det_mediotiempo,
         (array_agg(n.nombre order by g.valor desc nulls last))[1] as negocio_max
  from m_neg g
  left join negocios n on n.id = g.business_id
  group by g.orden, g.seccion, g.mes, g.metrica, g.unidad
),
-- Valores de PLATAFORMA que no son la suma de los negocios.
plat (orden, mes, valor, detalle) as (
  select 113, mes, round(sum(lineas)::numeric / nullif(sum(ventas), 0), 2), null::text
  from por_mes group by mes
  union all
  select 200, d.mes, d.ventas, to_char(d.dia, 'DD/MM')
  from (select distinct on (mes) mes, hora_local::date as dia, count(*)::numeric as ventas
        from ordenes where not anulada
        group by mes, hora_local::date
        order by mes, count(*) desc, hora_local::date) d
  union all
  select 201, h.mes, h.ventas, to_char(h.hora, 'DD/MM HH24:00')
  from (select distinct on (mes) mes, date_trunc('hour', hora_local) as hora, count(*)::numeric as ventas
        from ordenes where not anulada
        group by mes, date_trunc('hour', hora_local)
        order by mes, count(*) desc, date_trunc('hour', hora_local)) h
),

-- ---------------------------------------- referencia: filas desde el inicio ---
ordenes_ref as (
  select r.clave, o.id
  from public.orders o
  join public.table_sessions ts on ts.id = o.session_id
  left join public.dining_tables dt on dt.id = ts.table_id
  left join public.zones z on z.id = dt.zone_id
  join ref r on r.id = coalesce(ts.business_id, z.business_id)
),
filas_ref as (
  select r.clave, x.orden, x.tabla, x.filas
  from ref r
  cross join lateral (values
    (1, 'orders',              (select count(*) from ordenes_ref o where o.clave = r.clave)),
    (2, 'order_items',         (select count(*) from ordenes_ref o
                                  join public.order_items oi on oi.order_id = o.id
                                 where o.clave = r.clave)),
    (3, 'payments',            (select count(*) from public.payments p where p.business_id = r.id)),
    (4, 'table_sessions',      (select count(*) from public.table_sessions ts
                                  left join public.dining_tables dt on dt.id = ts.table_id
                                  left join public.zones z on z.id = dt.zone_id
                                 where coalesce(ts.business_id, z.business_id) = r.id)),
    (5, 'inventory_movements', (select count(*) from public.inventory_movements im where im.business_id = r.id)),
    (6, 'fiscal_documents',    (select count(*) from public.fiscal_documents fd where fd.business_id = r.id)),
    (7, 'customers',           (select count(*) from public.customers cu where cu.business_id = r.id)),
    (8, 'menu_items',          (select count(*) from public.menu_items mi where mi.business_id = r.id))
  ) as x(orden, tabla, filas)
),
tabla_info as (
  select c.relname::text as tabla,
         greatest(c.reltuples, 0)::numeric as filas_total,
         pg_total_relation_size(c.oid)::numeric / nullif(greatest(c.reltuples, 0), 0)::numeric as bytes_por_fila
  from pg_class c
  join pg_namespace ns on ns.oid = c.relnamespace and ns.nspname = 'public'
  where c.relkind = 'r'
),
archivos_ref as (
  select r.clave, count(o.id) as archivos,
         coalesce(sum(nullif(o.metadata ->> 'size', '')::bigint), 0) as bytes
  from ref r
  left join storage.objects o on strpos(o.name, r.id::text) > 0
  group by r.clave
),

-- ------------------------------------------------------ pg_stat_statements ---
pss_cfg as (
  select e.extnamespace::regnamespace::text as esquema,
         string_to_array(e.extversion, '.')::int[] >= array[1, 9] as version_ok,
         exists (select 1 from pg_settings where name = 'pg_stat_statements.max') as cargada
  from pg_extension e
  where e.extname = 'pg_stat_statements'
),
pss_xml as (
  select case when c.cargada and c.version_ok then
           query_to_xml(replace($q$
             select t.categoria,
                    sum(t.calls)::bigint as llamadas,
                    round(sum(t.total_exec_time)::numeric, 1) as ms,
                    count(*) as consultas,
                    (select i.stats_reset from {esq}.pg_stat_statements_info i) as desde,
                    (select i.dealloc from {esq}.pg_stat_statements_info i) as descartadas
             from (
               select s.calls, s.total_exec_time,
                      case
                        when r.rolname like 'supabase_realtime%' or s.query ~* '\mrealtime\.' then 'realtime'
                        when r.rolname = 'supabase_auth_admin' or s.query ~* '\mauth\.' then 'auth (login y sesiones)'
                        when r.rolname = 'supabase_storage_admin' or s.query ~* '\mstorage\.' then 'storage (archivos)'
                        when s.query ~* '\mcron\.' then 'pg_cron'
                        when s.query ~* 'set_config\(' then 'postgrest: preparación de cada petición'
                        when s.query ~* '\m(insert\s+into|update|delete\s+from)\M' then 'escrituras'
                        when s.query ~* '"public"\."[a-z0-9_]+"\(' or s.query ~* '\mpublic\.(fn_|rpc_)' then 'rpc (funciones)'
                        when s.query ~* '^\s*(with|select)\M' then 'lecturas'
                        else 'otros (transacciones, mantenimiento)'
                      end as categoria
               from {esq}.pg_stat_statements s
               left join pg_roles r on r.oid = s.userid
               where s.dbid = (select oid from pg_database where datname = current_database())
                 and s.toplevel
             ) t
             group by t.categoria
           $q$, '{esq}', quote_ident(c.esquema)), false, false, '')
         end as x
  from pss_cfg c
),
pss as (
  select (xpath('/row/categoria/text()', r))[1]::text as categoria,
         ((xpath('/row/llamadas/text()', r))[1]::text)::numeric as llamadas,
         ((xpath('/row/ms/text()', r))[1]::text)::numeric as ms,
         ((xpath('/row/desde/text()', r))[1]::text)::timestamptz as desde,
         ((xpath('/row/descartadas/text()', r))[1]::text)::bigint as descartadas
  from pss_xml px
  cross join lateral unnest(xpath('/table/row', px.x)) as r
  where px.x is not null
),
pss_periodo as (
  select d.desde, d.descartadas,
         greatest(extract(epoch from now() - d.desde) / 86400, 1.0 / 24) as dias,
         (select count(*) from public.orders o
           where o.closed_at >= d.desde and o.status_ext <> 'void') as ventas
  from (select min(desde) as desde, max(descartadas) as descartadas from pss) d
  where d.desde is not null
),
pss_tot as (
  select sum(llamadas) as llamadas,
         sum(llamadas) filter (where categoria in ('postgrest: preparación de cada petición',
                                                   'lecturas', 'escrituras', 'rpc (funciones)')) as ligadas_a_ventas,
         sum(llamadas) filter (where categoria = 'postgrest: preparación de cada petición') as peticiones_rest
  from pss
),

-- ------------------------------------------------------------ proyección ---
ultimo as (
  select count(*) as activos, sum(ventas) as ventas, sum(lineas) as lineas, sum(pagos) as pagos
  from por_mes
  where mes = (select ultimo_mes from total_dias)
),
pico_ultimo as (
  select valor as ventas_hora from plat
  where orden = 201 and mes = (select ultimo_mes from total_dias)
),

-- -------------------------------------------- filas solo de plataforma ---
solo_plat (orden, seccion, mes, metrica, unidad, plataforma, agora, mediotiempo, detalle) as (
  -- 0 · negocios
  select 1, '0 negocios', null::date, 'negocios de referencia', null::text, null::numeric, null::numeric, null::numeric,
         'agora = ' || coalesce((select b.business_name || coalesce(' — ' || nullif(btrim(b.branch_name), ''), '')
                                   from public.businesses b where b.id = (select id from ref where clave = 'agora')), 'NO EXISTE')
         || ' · mediotiempo = ' || coalesce((select b.business_name || coalesce(' — ' || nullif(btrim(b.branch_name), ''), '')
                                   from public.businesses b where b.id = (select id from ref where clave = 'mediotiempo')), 'NO EXISTE')
  union all
  select 100, '0 negocios', m.mes, 'negocios activos (≥ 1 venta)', 'negocios',
         (select count(*) from por_mes pm where pm.mes = m.mes), null, null, null
  from meses m
  union all
  select 101, '0 negocios', m.mes, 'negocios reales registrados', 'negocios',
         (select count(*) from negocios n where n.created_at < m.hasta), null, null, null
  from meses m
  union all
  select 102, '0 negocios', m.mes, 'negocios en la base (con prueba e inactivos)', 'negocios',
         (select count(*) from public.businesses b where b.created_at < m.hasta), null, null, null
  from meses m

  -- 7 · espacio de la plataforma
  union all
  select 710, '7 espacio', null, 'base de datos: ' || d.datname, 'MB',
         round(pg_database_size(d.oid) / 1048576.0, 1), null, null, null
  from pg_database d
  where not d.datistemplate and has_database_privilege(d.oid, 'CONNECT')
  union all
  select 720, '7 espacio', null, 'esquema: ' || ns.nspname, 'MB',
         round(sum(pg_total_relation_size(c.oid)) / 1048576.0, 1), null, null,
         'índices ' || round(sum(pg_indexes_size(c.oid)) / 1048576.0, 1) || ' MB'
  from pg_class c
  join pg_namespace ns on ns.oid = c.relnamespace
  where c.relkind in ('r', 'm')
  group by ns.nspname
  union all
  select 730, '7 espacio', null, 'tabla: ' || t.relname, 'MB',
         round(pg_total_relation_size(t.relid) / 1048576.0, 1), null, null,
         t.n_live_tup || ' filas · ' || t.n_dead_tup || ' muertas · índices '
         || round(pg_indexes_size(t.relid) / 1048576.0, 1) || ' MB'
  from (select * from pg_stat_user_tables
        where schemaname = 'public'
        order by pg_total_relation_size(relid) desc
        limit 20) t
  union all
  select 740, '7 espacio', null, 'Storage bucket: ' || o.bucket_id, 'MB',
         round(sum(coalesce(nullif(o.metadata ->> 'size', '')::bigint, 0)) / 1048576.0, 1), null, null,
         count(*) || ' archivos'
  from storage.objects o
  group by o.bucket_id
  union all
  select 750 + f.orden, '7 espacio', null, 'filas en ' || f.tabla || ' (desde el inicio)', 'filas',
         round(ti.filas_total),
         max(f.filas) filter (where f.clave = 'agora'),
         max(f.filas) filter (where f.clave = 'mediotiempo'),
         'agora ≈ ' || round(max(f.filas) filter (where f.clave = 'agora') * ti.bytes_por_fila / 1048576, 1)
         || ' MB · mediotiempo ≈ ' || round(max(f.filas) filter (where f.clave = 'mediotiempo') * ti.bytes_por_fila / 1048576, 1)
         || ' MB'
  from filas_ref f
  left join tabla_info ti on ti.tabla = f.tabla
  group by f.orden, f.tabla, ti.filas_total, ti.bytes_por_fila
  union all
  select 760, '7 espacio', null, 'archivos de Storage del negocio', 'MB', null,
         round(max(a.bytes) filter (where a.clave = 'agora') / 1048576.0, 1),
         round(max(a.bytes) filter (where a.clave = 'mediotiempo') / 1048576.0, 1),
         'agora ' || max(a.archivos) filter (where a.clave = 'agora') || ' archivos · mediotiempo '
         || max(a.archivos) filter (where a.clave = 'mediotiempo') || ' archivos'
  from archivos_ref a

  -- 8 · llamadas a la base
  union all
  select 800, '8 llamadas a la base', null, 'estado de pg_stat_statements', null, null, null, null,
         case
           when not exists (select 1 from pss_cfg)
             then 'NO instalado: sin datos. Mira Studio › Logs › API Gateway para contar peticiones.'
           when not (select cargada from pss_cfg)
             then 'instalado pero NO precargado (shared_preload_libraries): sin datos.'
           when not (select version_ok from pss_cfg)
             then 'versión menor a 1.9: sin datos.'
           when not exists (select 1 from pss_periodo)
             then 'activo pero vacío.'
           else 'activo desde ' || (select to_char(desde at time zone 'America/Santo_Domingo', 'DD/MM/YYYY HH24:MI') from pss_periodo)
                || ' (' || (select round(dias, 1) from pss_periodo) || ' días) · ventas en ese periodo (todos los negocios): '
                || (select ventas from pss_periodo) || ' · sentencias descartadas: '
                || coalesce((select descartadas from pss_periodo)::text, '?')
         end
  union all
  select 810, '8 llamadas a la base', null, 'llamadas: ' || p.categoria, 'llamadas/día',
         round(p.llamadas / pp.dias), null, null,
         round(p.llamadas / nullif(pp.ventas, 0), 1) || ' por venta · '
         || round(100 * p.llamadas / nullif(sum(p.llamadas) over (), 0), 1) || ' % · '
         || round(p.ms / nullif(p.llamadas, 0), 2) || ' ms promedio · '
         || round(p.llamadas / pp.dias / 86400, 2) || ' por segundo'
  from pss p
  cross join pss_periodo pp
  union all
  select 830, '8 llamadas a la base', null, 'llamadas TOTALES', 'llamadas/día',
         round(t.llamadas / pp.dias), null, null,
         round(t.llamadas / nullif(pp.ventas, 0), 1) || ' por venta · '
         || round(t.llamadas / pp.dias / 86400, 2) || ' por segundo'
  from pss_tot t cross join pss_periodo pp
  union all
  select 831, '8 llamadas a la base', null, 'llamadas que siguen a las ventas (postgrest + lecturas + escrituras + rpc)', 'llamadas/día',
         round(t.ligadas_a_ventas / pp.dias), null, null,
         round(t.ligadas_a_ventas / nullif(pp.ventas, 0), 1) || ' por venta'
  from pss_tot t cross join pss_periodo pp
  union all
  select 832, '8 llamadas a la base', null, 'peticiones HTTP a PostgREST (≈ set_config)', 'peticiones/día',
         round(t.peticiones_rest / pp.dias), null, null,
         round(t.peticiones_rest / nullif(pp.ventas, 0), 1) || ' por venta · '
         || round(t.peticiones_rest / pp.dias / 86400, 2) || ' por segundo en promedio'
  from pss_tot t cross join pss_periodo pp

  -- 9 · proyección lineal a 80 negocios (último mes completo)
  union all
  select 900, '9 proyección a 80 negocios', (select ultimo_mes from total_dias), 'negocios activos usados como base', 'negocios',
         u.activos, null, null, 'todo lo de abajo = valor del último mes ÷ activos × 80'
  from ultimo u
  union all
  select 901, '9 proyección a 80 negocios', (select ultimo_mes from total_dias), 'ventas por mes', 'ventas',
         round(u.ventas::numeric / nullif(u.activos, 0) * 80), null, null, null
  from ultimo u
  union all
  select 902, '9 proyección a 80 negocios', (select ultimo_mes from total_dias), 'líneas por mes', 'líneas',
         round(u.lineas::numeric / nullif(u.activos, 0) * 80), null, null, null
  from ultimo u
  union all
  select 903, '9 proyección a 80 negocios', (select ultimo_mes from total_dias), 'pagos por mes', 'pagos',
         round(u.pagos::numeric / nullif(u.activos, 0) * 80), null, null, null
  from ultimo u
  union all
  select 904, '9 proyección a 80 negocios', (select ultimo_mes from total_dias), 'ventas en la hora pico', 'ventas/hora',
         round(p.ventas_hora / nullif(u.activos, 0) * 80), null, null,
         round(p.ventas_hora / nullif(u.activos, 0) * 80 / 3600, 3) || ' ventas por segundo (techo: supone que todos pican a la vez)'
  from ultimo u cross join pico_ultimo p
  union all
  select 905, '9 proyección a 80 negocios', null, 'equipos conectados', 'equipos',
         round(sum(s.equipos_30d)::numeric / nullif(count(*) filter (where s.equipos_30d > 0), 0) * 80), null, null,
         'equipos vistos en 30 días por negocio con equipos × 80'
  from snap s
  union all
  select 906, '9 proyección a 80 negocios', null, 'espacio de public', 'MB',
         round(pb.bytes / 1048576.0 / nullif((select count(*) from activos_3m), 0) * 80), null, null,
         'tamaño actual de public ÷ negocios activos en 3 meses × 80 (incluye todo el historial)'
  from public_bytes pb
  union all
  select 907, '9 proyección a 80 negocios', null, 'llamadas a la base', 'llamadas/día',
         round(t.llamadas / pp.dias / nullif(u.activos, 0) * 80), null, null,
         round(t.llamadas / pp.dias / nullif(u.activos, 0) * 80 / 86400, 1) || ' por segundo en promedio'
  from pss_tot t cross join pss_periodo pp cross join ultimo u
  union all
  select 908, '9 proyección a 80 negocios', null, 'peticiones a PostgREST en la hora pico', 'peticiones/seg',
         round(t.peticiones_rest / nullif(pp.ventas, 0) * p.ventas_hora / nullif(u.activos, 0) * 80 / 3600, 1), null, null,
         'peticiones por venta × ventas de la hora pico × 80 ÷ 3600 (techo)'
  from pss_tot t cross join pss_periodo pp cross join ultimo u cross join pico_ultimo p
),

-- ----------------------------------------------------------------- salida ---
salida as (
  select s.orden, s.seccion, s.mes, s.metrica, s.unidad,
         coalesce(p.valor, s.total) as plataforma,
         s.promedio::numeric as promedio,
         s.mediana::numeric as mediana,
         s.p90::numeric as p90,
         s.maximo,
         s.agora, s.mediotiempo,
         concat_ws(' | ',
                   'plataforma: ' || p.detalle,
                   'máx: ' || s.negocio_max,
                   'agora: ' || s.det_agora,
                   'mediotiempo: ' || s.det_mediotiempo) as detalle
  from stats s
  left join plat p on p.orden = s.orden and p.mes is not distinct from s.mes
  union all
  select orden, seccion, mes, metrica, unidad, plataforma,
         null, null, null, null, agora, mediotiempo, detalle
  from solo_plat
)
select seccion,
       mes,
       metrica,
       unidad,
       round(plataforma, 2) as plataforma,
       round(promedio, 2) as promedio_por_negocio,
       round(mediana, 2) as mediana_por_negocio,
       round(p90, 2) as p90_por_negocio,
       round(maximo, 2) as maximo_por_negocio,
       round(agora, 2) as agora,
       round(mediotiempo, 2) as mediotiempo,
       detalle
from salida
order by orden, mes nulls first, plataforma desc nulls last, metrica;
