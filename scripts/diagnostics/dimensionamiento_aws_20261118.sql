-- =============================================================================
-- Dimensionamiento de la nube nueva (AWS) — consultas de SOLO LECTURA
-- 18-nov-2026
-- =============================================================================
-- Correr en el SQL Editor de Supabase de producción, UNA consulta por vez:
-- el editor solo muestra el resultado de la última sentencia.
--
-- Las consultas pesadas empiezan con
--   set max_parallel_workers_per_gather = 0;
-- Ese SET cambia solo la sesión (evita el error 53100 por /dev/shm lleno en el
-- contenedor de la BD). No escribe datos.
--
-- Meses: los 3 últimos meses COMPLETOS, cortados en hora de Santo Domingo
-- (UTC−4). Hoy 18-nov-2026 → agosto, septiembre y octubre de 2026.
--
-- Venta cobrada = orden con closed_at dentro del mes y status_ext <> 'void'
-- (igual que el dashboard: dashboard_data_service.dart).
-- Negocio de la orden = table_sessions.business_id, o la zona de la mesa
-- (dining_tables → zones) si viene vacío.
--
-- Negocios excluidos: los 3 de prueba conocidos (los mismos que excluye
-- fn_ecf_split_excess_credit_notes), los que tienen prueba/test/demo en el
-- nombre y los que tienen status = 'inactive'. La consulta 0 los lista.
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 0) Negocios que quedan FUERA (revisar el filtro antes de correr lo demás).
-- -----------------------------------------------------------------------------
select b.id,
       b.business_name,
       b.branch_name,
       b.status,
       b.created_at::date as creado,
       case
         when b.id in ('4d068df7-a5bf-4f55-bea1-70a84d08d662',
                       '59301a9b-4959-4d6f-bbfb-78e98e221aec',
                       '27ad8a05-d26d-4461-ab2c-b0926b986600') then 'prueba (id conocido)'
         when (b.business_name || ' ' || coalesce(b.branch_name, '')) ~* '\m(prueba|pruebas|test|testing|demo)\M'
           then 'prueba (nombre)'
         else 'inactivo'
       end as motivo
from public.businesses b
where b.status <> 'active'
   or b.id in ('4d068df7-a5bf-4f55-bea1-70a84d08d662',
               '59301a9b-4959-4d6f-bbfb-78e98e221aec',
               '27ad8a05-d26d-4461-ab2c-b0926b986600')
   or (b.business_name || ' ' || coalesce(b.branch_name, '')) ~* '\m(prueba|pruebas|test|testing|demo)\M'
order by motivo, b.business_name;


-- -----------------------------------------------------------------------------
-- 1) Negocios activos por mes (al menos 1 venta cobrada) y total de negocios.
-- -----------------------------------------------------------------------------
set max_parallel_workers_per_gather = 0;

with meses as (
  select gs::date as mes,
         gs at time zone 'America/Santo_Domingo' as desde,
         (gs + interval '1 month') at time zone 'America/Santo_Domingo' as hasta
  from generate_series(
         date_trunc('month', now() at time zone 'America/Santo_Domingo') - interval '3 months',
         date_trunc('month', now() at time zone 'America/Santo_Domingo') - interval '1 month',
         interval '1 month') as gs
),
negocios as (
  select b.id, b.created_at
  from public.businesses b
  where b.status = 'active'
    and b.id not in ('4d068df7-a5bf-4f55-bea1-70a84d08d662',
                     '59301a9b-4959-4d6f-bbfb-78e98e221aec',
                     '27ad8a05-d26d-4461-ab2c-b0926b986600')
    and (b.business_name || ' ' || coalesce(b.branch_name, '')) !~* '\m(prueba|pruebas|test|testing|demo)\M'
),
cobradas as (
  select m.mes, n.id as business_id
  from meses m
  join public.orders o
    on o.closed_at >= m.desde and o.closed_at < m.hasta
   and o.status_ext <> 'void'
  join public.table_sessions ts on ts.id = o.session_id
  left join public.dining_tables dt on dt.id = ts.table_id
  left join public.zones z on z.id = dt.zone_id
  join negocios n on n.id = coalesce(ts.business_id, z.business_id)
)
select m.mes,
       (select count(distinct c.business_id) from cobradas c where c.mes = m.mes) as negocios_activos,
       (select count(*) from negocios n where n.created_at < m.hasta) as negocios_registrados,
       round(100.0 * (select count(distinct c.business_id) from cobradas c where c.mes = m.mes)
             / nullif((select count(*) from negocios n where n.created_at < m.hasta), 0), 1) as pct_activos,
       (select count(*) from public.businesses b where b.created_at < m.hasta) as negocios_en_base_incl_prueba_e_inactivos
from meses m
order by m.mes;


-- -----------------------------------------------------------------------------
-- 2) Volumen por negocio activo y por mes: promedio, mediana, p90 y máximo de
--    ventas cobradas, líneas, pagos, anulaciones, sesiones de caja y
--    movimientos de inventario. Solo negocios con al menos 1 venta en el mes;
--    el que no tuvo pagos o inventario cuenta como 0.
-- -----------------------------------------------------------------------------
set max_parallel_workers_per_gather = 0;

with meses as (
  select gs::date as mes,
         gs at time zone 'America/Santo_Domingo' as desde,
         (gs + interval '1 month') at time zone 'America/Santo_Domingo' as hasta
  from generate_series(
         date_trunc('month', now() at time zone 'America/Santo_Domingo') - interval '3 months',
         date_trunc('month', now() at time zone 'America/Santo_Domingo') - interval '1 month',
         interval '1 month') as gs
),
negocios as (
  select b.id
  from public.businesses b
  where b.status = 'active'
    and b.id not in ('4d068df7-a5bf-4f55-bea1-70a84d08d662',
                     '59301a9b-4959-4d6f-bbfb-78e98e221aec',
                     '27ad8a05-d26d-4461-ab2c-b0926b986600')
    and (b.business_name || ' ' || coalesce(b.branch_name, '')) !~* '\m(prueba|pruebas|test|testing|demo)\M'
),
-- Órdenes cerradas en el mes: cobradas y anuladas.
ordenes as (
  select m.mes, n.id as business_id, o.id, o.status_ext = 'void' as anulada
  from meses m
  join public.orders o on o.closed_at >= m.desde and o.closed_at < m.hasta
  join public.table_sessions ts on ts.id = o.session_id
  left join public.dining_tables dt on dt.id = ts.table_id
  left join public.zones z on z.id = dt.zone_id
  join negocios n on n.id = coalesce(ts.business_id, z.business_id)
),
por_orden as (
  select mes, business_id,
         count(*) filter (where not anulada) as ventas,
         count(*) filter (where anulada) as ordenes_anuladas
  from ordenes
  group by 1, 2
),
lineas as (
  select o.mes, o.business_id,
         count(*) filter (where not o.anulada and oi.status is distinct from 'void') as lineas,
         count(*) filter (where oi.status = 'void') as lineas_anuladas
  from ordenes o
  join public.order_items oi on oi.order_id = o.id
  group by 1, 2
),
pagos as (
  select m.mes, p.business_id, count(*) as pagos
  from meses m
  join public.payments p on p.created_at >= m.desde and p.created_at < m.hasta
  where p.status = 'completed'
  group by 1, 2
),
cajas as (
  select m.mes, cr.business_id, count(*) as sesiones_caja
  from meses m
  join public.cash_register_sessions s on s.opened_at >= m.desde and s.opened_at < m.hasta
  join public.cash_registers cr on cr.id = s.cash_register_id
  group by 1, 2
),
inventario as (
  select m.mes, im.business_id, count(*) as movimientos
  from meses m
  join public.inventory_movements im on im.created_at >= m.desde and im.created_at < m.hasta
  group by 1, 2
),
por_negocio as (
  select v.mes,
         v.ventas,
         coalesce(l.lineas, 0) as lineas,
         coalesce(p.pagos, 0) as pagos,
         v.ordenes_anuladas,
         coalesce(l.lineas_anuladas, 0) as lineas_anuladas,
         coalesce(c.sesiones_caja, 0) as sesiones_caja,
         coalesce(i.movimientos, 0) as movimientos_inventario
  from por_orden v
  left join lineas l using (mes, business_id)
  left join pagos p using (mes, business_id)
  left join cajas c using (mes, business_id)
  left join inventario i using (mes, business_id)
  where v.ventas > 0
)
select pn.mes,
       x.metrica,
       count(*) as negocios,
       round(avg(x.valor), 1) as promedio,
       round(percentile_cont(0.5) within group (order by x.valor)::numeric, 1) as mediana,
       round(percentile_cont(0.9) within group (order by x.valor)::numeric, 1) as p90,
       max(x.valor) as maximo,
       sum(x.valor) as total
from por_negocio pn
cross join lateral (values
  (1, 'ventas_cobradas',        pn.ventas),
  (2, 'lineas_de_venta',        pn.lineas),
  (3, 'pagos',                  pn.pagos),
  (4, 'ordenes_anuladas',       pn.ordenes_anuladas),
  (5, 'lineas_anuladas',        pn.lineas_anuladas),
  (6, 'sesiones_de_caja',       pn.sesiones_caja),
  (7, 'movimientos_inventario', pn.movimientos_inventario)
) as x(orden, metrica, valor)
group by pn.mes, x.orden, x.metrica
order by pn.mes, x.orden;


-- -----------------------------------------------------------------------------
-- 3) Cajas, equipos y usuarios activos por negocio activo y por mes
--    (promedio, mediana y máximo).
--    cajas_usadas = cajas (cash_registers) con al menos una sesión abierta.
--    equipos_que_abrieron_caja = equipos distintos (device_id) que abrieron caja.
--    usuarios_activos = usuarios distintos que cobraron, abrieron caja o
--    abrieron / atendieron una mesa.
-- -----------------------------------------------------------------------------
set max_parallel_workers_per_gather = 0;

with meses as (
  select gs::date as mes,
         gs at time zone 'America/Santo_Domingo' as desde,
         (gs + interval '1 month') at time zone 'America/Santo_Domingo' as hasta
  from generate_series(
         date_trunc('month', now() at time zone 'America/Santo_Domingo') - interval '3 months',
         date_trunc('month', now() at time zone 'America/Santo_Domingo') - interval '1 month',
         interval '1 month') as gs
),
negocios as (
  select b.id
  from public.businesses b
  where b.status = 'active'
    and b.id not in ('4d068df7-a5bf-4f55-bea1-70a84d08d662',
                     '59301a9b-4959-4d6f-bbfb-78e98e221aec',
                     '27ad8a05-d26d-4461-ab2c-b0926b986600')
    and (b.business_name || ' ' || coalesce(b.branch_name, '')) !~* '\m(prueba|pruebas|test|testing|demo)\M'
),
activos as (
  select distinct m.mes, n.id as business_id
  from meses m
  join public.orders o
    on o.closed_at >= m.desde and o.closed_at < m.hasta
   and o.status_ext <> 'void'
  join public.table_sessions ts on ts.id = o.session_id
  left join public.dining_tables dt on dt.id = ts.table_id
  left join public.zones z on z.id = dt.zone_id
  join negocios n on n.id = coalesce(ts.business_id, z.business_id)
),
sesiones_caja as (
  select m.mes, cr.business_id, s.cash_register_id, s.user_id,
         -- device_id se lee como JSON: si la columna no existe, da NULL en vez de error.
         nullif(to_jsonb(s) ->> 'device_id', '') as device_id
  from meses m
  join public.cash_register_sessions s on s.opened_at >= m.desde and s.opened_at < m.hasta
  join public.cash_registers cr on cr.id = s.cash_register_id
),
cajas as (
  select mes, business_id,
         count(distinct cash_register_id) as cajas_usadas,
         count(distinct device_id) as equipos_con_caja
  from sesiones_caja
  group by 1, 2
),
usuarios as (
  select u.mes, u.business_id, count(distinct u.user_id) as usuarios
  from (
    select m.mes, p.business_id, p.processed_by as user_id
    from meses m
    join public.payments p on p.created_at >= m.desde and p.created_at < m.hasta
    where p.processed_by is not null
    union all
    select mes, business_id, user_id
    from sesiones_caja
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
por_negocio as (
  select a.mes,
         coalesce(c.cajas_usadas, 0) as cajas_usadas,
         coalesce(c.equipos_con_caja, 0) as equipos_con_caja,
         coalesce(u.usuarios, 0) as usuarios
  from activos a
  left join cajas c using (mes, business_id)
  left join usuarios u using (mes, business_id)
)
select pn.mes,
       x.metrica,
       count(*) as negocios,
       round(avg(x.valor), 1) as promedio,
       round(percentile_cont(0.5) within group (order by x.valor)::numeric, 1) as mediana,
       max(x.valor) as maximo,
       sum(x.valor) as total
from por_negocio pn
cross join lateral (values
  (1, 'cajas_usadas',              pn.cajas_usadas),
  (2, 'equipos_que_abrieron_caja', pn.equipos_con_caja),
  (3, 'usuarios_activos',          pn.usuarios)
) as x(orden, metrica, valor)
group by pn.mes, x.orden, x.metrica
order by pn.mes, x.orden;


-- -----------------------------------------------------------------------------
-- 3b) Equipos conectados HOY (foto, no por mes): todos los equipos con sesión
--     de app (cajas, tabletas de mesero, KDS), vistos en los últimos 30 días.
--     device_sessions guarda una sola fila por equipo y negocio, y existe
--     desde el 18-sep-2026: no sirve para meses pasados.
-- -----------------------------------------------------------------------------
with negocios as (
  select b.id,
         b.business_name || coalesce(' — ' || nullif(btrim(b.branch_name), ''), '') as nombre
  from public.businesses b
  where b.status = 'active'
    and b.id not in ('4d068df7-a5bf-4f55-bea1-70a84d08d662',
                     '59301a9b-4959-4d6f-bbfb-78e98e221aec',
                     '27ad8a05-d26d-4461-ab2c-b0926b986600')
    and (b.business_name || ' ' || coalesce(b.branch_name, '')) !~* '\m(prueba|pruebas|test|testing|demo)\M'
),
vistos as (
  select ds.*, n.nombre
  from public.device_sessions ds
  join negocios n on n.id = ds.business_id
  where ds.last_seen_at >= now() - interval '30 days'
),
por_negocio as (
  select business_id, nombre,
         count(*) as equipos,
         count(*) filter (where last_seen_at >= now() - interval '15 minutes'
                            and signed_out_at is null
                            and revoked_at is null) as en_linea
  from vistos
  group by 1, 2
)
select count(*) as negocios_con_equipos,
       sum(equipos) as equipos_30d_total,
       round(avg(equipos), 1) as promedio_por_negocio,
       round(percentile_cont(0.5) within group (order by equipos)::numeric, 1) as mediana,
       round(percentile_cont(0.9) within group (order by equipos)::numeric, 1) as p90,
       max(equipos) as maximo,
       (array_agg(nombre order by equipos desc))[1] as negocio_con_mas,
       sum(en_linea) as en_linea_ultimos_15_min,
       (select string_agg(plataforma || ': ' || cantidad, ', ' order by cantidad desc)
          from (select coalesce(nullif(platform, ''), '?') as plataforma, count(*) as cantidad
                from vistos group by 1) p) as por_plataforma
from por_negocio;


-- -----------------------------------------------------------------------------
-- 4a) Ventas cobradas por hora del día (hora de Santo Domingo), por mes,
--     todos los negocios juntos. ventas_por_dia = promedio diario a esa hora.
-- -----------------------------------------------------------------------------
set max_parallel_workers_per_gather = 0;

with meses as (
  select gs::date as mes,
         gs at time zone 'America/Santo_Domingo' as desde,
         (gs + interval '1 month') at time zone 'America/Santo_Domingo' as hasta,
         extract(day from gs + interval '1 month' - interval '1 day')::int as dias
  from generate_series(
         date_trunc('month', now() at time zone 'America/Santo_Domingo') - interval '3 months',
         date_trunc('month', now() at time zone 'America/Santo_Domingo') - interval '1 month',
         interval '1 month') as gs
),
negocios as (
  select b.id
  from public.businesses b
  where b.status = 'active'
    and b.id not in ('4d068df7-a5bf-4f55-bea1-70a84d08d662',
                     '59301a9b-4959-4d6f-bbfb-78e98e221aec',
                     '27ad8a05-d26d-4461-ab2c-b0926b986600')
    and (b.business_name || ' ' || coalesce(b.branch_name, '')) !~* '\m(prueba|pruebas|test|testing|demo)\M'
),
cobradas as (
  select m.mes,
         extract(hour from o.closed_at at time zone 'America/Santo_Domingo')::int as hora
  from meses m
  join public.orders o
    on o.closed_at >= m.desde and o.closed_at < m.hasta
   and o.status_ext <> 'void'
  join public.table_sessions ts on ts.id = o.session_id
  left join public.dining_tables dt on dt.id = ts.table_id
  left join public.zones z on z.id = dt.zone_id
  join negocios n on n.id = coalesce(ts.business_id, z.business_id)
),
por_hora as (
  select mes, hora, count(*) as ventas
  from cobradas
  group by 1, 2
)
select m.mes,
       h.hora,
       coalesce(p.ventas, 0) as ventas,
       round(coalesce(p.ventas, 0)::numeric / m.dias, 1) as ventas_por_dia,
       round(100.0 * coalesce(p.ventas, 0)
             / nullif(sum(coalesce(p.ventas, 0)) over (partition by m.mes), 0), 1) as pct_del_mes
from meses m
cross join generate_series(0, 23) as h(hora)
left join por_hora p on p.mes = m.mes and p.hora = h.hora
order by m.mes, h.hora;


-- -----------------------------------------------------------------------------
-- 4b) Picos por mes: el día con más ventas (toda la plataforma), la hora con
--     más ventas de toda la plataforma y la hora con más ventas de UN negocio.
-- -----------------------------------------------------------------------------
set max_parallel_workers_per_gather = 0;

with meses as (
  select gs::date as mes,
         gs at time zone 'America/Santo_Domingo' as desde,
         (gs + interval '1 month') at time zone 'America/Santo_Domingo' as hasta,
         extract(day from gs + interval '1 month' - interval '1 day')::int as dias
  from generate_series(
         date_trunc('month', now() at time zone 'America/Santo_Domingo') - interval '3 months',
         date_trunc('month', now() at time zone 'America/Santo_Domingo') - interval '1 month',
         interval '1 month') as gs
),
negocios as (
  select b.id,
         b.business_name || coalesce(' — ' || nullif(btrim(b.branch_name), ''), '') as nombre
  from public.businesses b
  where b.status = 'active'
    and b.id not in ('4d068df7-a5bf-4f55-bea1-70a84d08d662',
                     '59301a9b-4959-4d6f-bbfb-78e98e221aec',
                     '27ad8a05-d26d-4461-ab2c-b0926b986600')
    and (b.business_name || ' ' || coalesce(b.branch_name, '')) !~* '\m(prueba|pruebas|test|testing|demo)\M'
),
cobradas as (
  select m.mes, n.nombre,
         o.closed_at at time zone 'America/Santo_Domingo' as hora_local
  from meses m
  join public.orders o
    on o.closed_at >= m.desde and o.closed_at < m.hasta
   and o.status_ext <> 'void'
  join public.table_sessions ts on ts.id = o.session_id
  left join public.dining_tables dt on dt.id = ts.table_id
  left join public.zones z on z.id = dt.zone_id
  join negocios n on n.id = coalesce(ts.business_id, z.business_id)
),
por_dia as (
  select mes, hora_local::date as dia, count(*) as ventas
  from cobradas group by 1, 2
),
por_hora as (
  select mes, date_trunc('hour', hora_local) as hora, count(*) as ventas
  from cobradas group by 1, 2
),
por_hora_negocio as (
  select mes, nombre, date_trunc('hour', hora_local) as hora, count(*) as ventas
  from cobradas group by 1, 2, 3
)
select m.mes,
       round((select count(*) from cobradas c where c.mes = m.mes)::numeric / m.dias, 0) as ventas_dia_promedio,
       d.dia as dia_pico,
       d.ventas as ventas_dia_pico,
       h.hora as hora_pico_plataforma,
       h.ventas as ventas_hora_pico_plataforma,
       hn.nombre as negocio_hora_pico,
       hn.hora as hora_pico_negocio,
       hn.ventas as ventas_hora_pico_negocio
from meses m
left join lateral (
  select pd.dia, pd.ventas from por_dia pd
  where pd.mes = m.mes order by pd.ventas desc, pd.dia limit 1) d on true
left join lateral (
  select ph.hora, ph.ventas from por_hora ph
  where ph.mes = m.mes order by ph.ventas desc, ph.hora limit 1) h on true
left join lateral (
  select pn.nombre, pn.hora, pn.ventas from por_hora_negocio pn
  where pn.mes = m.mes order by pn.ventas desc, pn.hora limit 1) hn on true
order by m.mes;


-- -----------------------------------------------------------------------------
-- 5) Tamaño del catálogo por negocio (foto de hoy): productos, categorías y
--    clientes. Solo negocios con al menos 1 venta en los 3 meses.
-- -----------------------------------------------------------------------------
set max_parallel_workers_per_gather = 0;

with meses as (
  select gs at time zone 'America/Santo_Domingo' as desde,
         (gs + interval '1 month') at time zone 'America/Santo_Domingo' as hasta
  from generate_series(
         date_trunc('month', now() at time zone 'America/Santo_Domingo') - interval '3 months',
         date_trunc('month', now() at time zone 'America/Santo_Domingo') - interval '1 month',
         interval '1 month') as gs
),
negocios as (
  select b.id,
         b.business_name || coalesce(' — ' || nullif(btrim(b.branch_name), ''), '') as nombre
  from public.businesses b
  where b.status = 'active'
    and b.id not in ('4d068df7-a5bf-4f55-bea1-70a84d08d662',
                     '59301a9b-4959-4d6f-bbfb-78e98e221aec',
                     '27ad8a05-d26d-4461-ab2c-b0926b986600')
    and (b.business_name || ' ' || coalesce(b.branch_name, '')) !~* '\m(prueba|pruebas|test|testing|demo)\M'
),
activos as (
  select distinct n.id, n.nombre
  from public.orders o
  join public.table_sessions ts on ts.id = o.session_id
  left join public.dining_tables dt on dt.id = ts.table_id
  left join public.zones z on z.id = dt.zone_id
  join negocios n on n.id = coalesce(ts.business_id, z.business_id)
  where o.closed_at >= (select min(desde) from meses)
    and o.closed_at <  (select max(hasta) from meses)
    and o.status_ext <> 'void'
),
catalogo as (
  select a.nombre,
         (select count(*) from public.menu_items mi where mi.business_id = a.id) as productos,
         (select count(*) from public.menu_items mi where mi.business_id = a.id and mi.is_active) as productos_activos,
         (select count(*) from public.categories c where c.business_id = a.id) as categorias,
         (select count(*) from public.customers cu where cu.business_id = a.id) as clientes
  from activos a
)
select x.metrica,
       count(*) as negocios,
       round(avg(x.valor), 1) as promedio,
       round(percentile_cont(0.5) within group (order by x.valor)::numeric, 1) as mediana,
       round(percentile_cont(0.9) within group (order by x.valor)::numeric, 1) as p90,
       max(x.valor) as maximo,
       (array_agg(c.nombre order by x.valor desc))[1] as negocio_con_mas,
       sum(x.valor) as total
from catalogo c
cross join lateral (values
  (1, 'productos',         c.productos),
  (2, 'productos_activos', c.productos_activos),
  (3, 'categorias',        c.categorias),
  (4, 'clientes',          c.clientes)
) as x(orden, metrica, valor)
group by x.orden, x.metrica
order by x.orden;


-- -----------------------------------------------------------------------------
-- 6a) ¿Está activo pg_stat_statements? (instalado + precargado).
--     Si version_instalada sale vacío o precargada = false, NO corras la 6b.
-- -----------------------------------------------------------------------------
select exists (select 1 from pg_available_extensions where name = 'pg_stat_statements') as disponible,
       (select e.extversion from pg_extension e where e.extname = 'pg_stat_statements') as version_instalada,
       (select e.extnamespace::regnamespace::text from pg_extension e where e.extname = 'pg_stat_statements') as esquema,
       (select s.setting ~ 'pg_stat_statements' from pg_settings s where s.name = 'shared_preload_libraries') as precargada,
       (select s.setting from pg_settings s where s.name = 'pg_stat_statements.track') as track,
       (select s.setting from pg_settings s where s.name = 'pg_stat_statements.max') as max_consultas;


-- -----------------------------------------------------------------------------
-- 6b) Las 20 consultas SQL con más llamadas desde el último reset.
--     Si 6a mostró otro esquema (p. ej. public), cambia "extensions." por ese.
--     llamadas_todas_por_mes_aprox = todas las llamadas (no solo las 20)
--     llevadas a 30 días.
-- -----------------------------------------------------------------------------
with desde as (
  select stats_reset from extensions.pg_stat_statements_info
),
todas as (
  select r.rolname as rol,
         s.calls,
         s.total_exec_time,
         s.mean_exec_time,
         s.rows,
         s.query,
         sum(s.calls) over () as llamadas_todas
  from extensions.pg_stat_statements s
  left join pg_roles r on r.oid = s.userid
  where s.dbid = (select oid from pg_database where datname = current_database())
    -- Solo sentencias de primer nivel: con track = all también se cuentan las
    -- que corren DENTRO de las funciones, y eso infla el total.
    and s.toplevel
)
select t.rol,
       t.calls as llamadas,
       round(t.total_exec_time::numeric / 1000, 1) as tiempo_total_seg,
       round(t.mean_exec_time::numeric, 2) as tiempo_medio_ms,
       t.rows as filas,
       round(100.0 * t.calls / nullif(t.llamadas_todas, 0), 1) as pct_llamadas,
       d.stats_reset as cuenta_desde,
       round(extract(epoch from now() - d.stats_reset) / 86400, 1) as dias_contados,
       round(t.llamadas_todas / greatest(extract(epoch from now() - d.stats_reset) / 86400, 1) * 30)
         as llamadas_todas_por_mes_aprox,
       left(regexp_replace(t.query, '\s+', ' ', 'g'), 200) as consulta
from todas t
cross join desde d
order by t.calls desc
limit 20;


-- -----------------------------------------------------------------------------
-- 7) Resumen: una fila por mes. Negocios activos, ventas y líneas totales,
--    ventas por negocio por día, y la hora pico de toda la plataforma.
--    Las columnas _x80 son una proyección LINEAL a 80 negocios activos.
-- -----------------------------------------------------------------------------
set max_parallel_workers_per_gather = 0;

with meses as (
  select gs::date as mes,
         gs at time zone 'America/Santo_Domingo' as desde,
         (gs + interval '1 month') at time zone 'America/Santo_Domingo' as hasta,
         extract(day from gs + interval '1 month' - interval '1 day')::int as dias
  from generate_series(
         date_trunc('month', now() at time zone 'America/Santo_Domingo') - interval '3 months',
         date_trunc('month', now() at time zone 'America/Santo_Domingo') - interval '1 month',
         interval '1 month') as gs
),
negocios as (
  select b.id
  from public.businesses b
  where b.status = 'active'
    and b.id not in ('4d068df7-a5bf-4f55-bea1-70a84d08d662',
                     '59301a9b-4959-4d6f-bbfb-78e98e221aec',
                     '27ad8a05-d26d-4461-ab2c-b0926b986600')
    and (b.business_name || ' ' || coalesce(b.branch_name, '')) !~* '\m(prueba|pruebas|test|testing|demo)\M'
),
cobradas as (
  select m.mes, n.id as business_id, o.id,
         date_trunc('hour', o.closed_at at time zone 'America/Santo_Domingo') as hora
  from meses m
  join public.orders o
    on o.closed_at >= m.desde and o.closed_at < m.hasta
   and o.status_ext <> 'void'
  join public.table_sessions ts on ts.id = o.session_id
  left join public.dining_tables dt on dt.id = ts.table_id
  left join public.zones z on z.id = dt.zone_id
  join negocios n on n.id = coalesce(ts.business_id, z.business_id)
),
con_lineas as (
  select c.mes, c.business_id, c.hora, count(oi.id) as lineas
  from cobradas c
  left join public.order_items oi
    on oi.order_id = c.id
   and oi.status is distinct from 'void'
  group by c.mes, c.business_id, c.hora, c.id
),
resumen as (
  select mes,
         count(distinct business_id) as negocios_activos,
         count(*) as ventas,
         sum(lineas) as lineas
  from con_lineas
  group by mes
),
pico as (
  select distinct on (mes) mes, hora, ventas, lineas
  from (select mes, hora, count(*) as ventas, sum(lineas) as lineas
        from con_lineas group by mes, hora) ph
  order by mes, ventas desc, hora
),
pagos as (
  select m.mes, count(*) as pagos
  from meses m
  join public.payments p on p.created_at >= m.desde and p.created_at < m.hasta
  join negocios n on n.id = p.business_id
  where p.status = 'completed'
  group by m.mes
)
select m.mes,
       m.dias,
       r.negocios_activos,
       r.ventas as ventas_totales,
       r.lineas as lineas_totales,
       pg.pagos as pagos_totales,
       round(r.ventas::numeric / nullif(r.negocios_activos, 0) / m.dias, 1) as ventas_por_negocio_por_dia,
       pk.hora as hora_pico,
       pk.ventas as ventas_hora_pico,
       pk.lineas as lineas_hora_pico,
       round(r.ventas::numeric / nullif(r.negocios_activos, 0) * 80) as ventas_mes_x80,
       round(pk.ventas::numeric / nullif(r.negocios_activos, 0) * 80) as ventas_hora_pico_x80
from meses m
left join resumen r using (mes)
left join pico pk using (mes)
left join pagos pg using (mes)
order by m.mes;


-- -----------------------------------------------------------------------------
-- 8) Espacio ocupado HOY, en una sola tabla, por secciones:
--    1. cada base de datos del servidor (postgres = la de MangoPOS; las demás
--       son de Supabase, p. ej. _supabase con los logs de Logflare);
--    2. cada esquema de esta base (public, auth, storage, realtime…);
--    3. las 25 tablas más grandes de public: datos, índices y filas muertas;
--    4. los archivos de Storage por bucket (lo que irá a S3).
-- -----------------------------------------------------------------------------
with bases (orden, seccion, nombre, bytes, filas, datos, indices, filas_muertas) as (
  select 1, 'base de datos', d.datname::text,
         case when has_database_privilege(d.oid, 'CONNECT') then pg_database_size(d.oid) end,
         null::bigint, null::bigint, null::bigint, null::bigint
  from pg_database d
  where not d.datistemplate
),
esquemas (orden, seccion, nombre, bytes, filas, datos, indices, filas_muertas) as (
  select 2, 'esquema (esta base)', n.nspname::text,
         sum(pg_total_relation_size(c.oid))::bigint,
         sum(greatest(c.reltuples, 0))::bigint,
         sum(pg_total_relation_size(c.oid) - pg_indexes_size(c.oid))::bigint,
         sum(pg_indexes_size(c.oid))::bigint,
         null::bigint
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  where c.relkind in ('r', 'm')
  group by n.nspname
),
tablas (orden, seccion, nombre, bytes, filas, datos, indices, filas_muertas) as (
  select 3, 'tabla (public)', t.relname::text,
         pg_total_relation_size(t.relid),
         t.n_live_tup,
         pg_total_relation_size(t.relid) - pg_indexes_size(t.relid),
         pg_indexes_size(t.relid),
         t.n_dead_tup
  from pg_stat_user_tables t
  where t.schemaname = 'public'
  order by pg_total_relation_size(t.relid) desc
  limit 25
),
archivos (orden, seccion, nombre, bytes, filas, datos, indices, filas_muertas) as (
  select 4, 'archivos de Storage (bucket)', o.bucket_id::text,
         sum(coalesce(nullif(o.metadata ->> 'size', '')::bigint, 0))::bigint,
         count(*)::bigint,
         null::bigint, null::bigint, null::bigint
  from storage.objects o
  group by o.bucket_id
)
select x.seccion,
       x.nombre,
       pg_size_pretty(x.bytes) as tamano,
       x.filas as filas_o_archivos,
       pg_size_pretty(x.datos) as datos,
       pg_size_pretty(x.indices) as indices,
       x.filas_muertas,
       x.bytes
from (select * from bases
      union all select * from esquemas
      union all select * from tablas
      union all select * from archivos) x
order by x.orden, x.bytes desc nulls last;


-- -----------------------------------------------------------------------------
-- 9) Llamadas a la base por TIPO, desde el último reset de pg_stat_statements
--    (correr la 6a antes). Solo sentencias de primer nivel.
--    "postgrest: preparación de cada petición" es el set_config() que PostgREST
--    corre UNA vez por petición HTTP: sus llamadas ≈ peticiones REST + RPC
--    (app, dashboard y edge functions). Realtime, auth y pg_cron crecen con el
--    tiempo y los equipos conectados, no con las ventas.
-- -----------------------------------------------------------------------------
with info as (
  select stats_reset from extensions.pg_stat_statements_info
),
st as (
  select s.calls, s.total_exec_time, s.rows, s.query,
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
  from extensions.pg_stat_statements s
  left join pg_roles r on r.oid = s.userid
  where s.dbid = (select oid from pg_database where datname = current_database())
    and s.toplevel
),
dias as (
  select greatest(extract(epoch from now() - stats_reset) / 86400, 1.0 / 24) as d, stats_reset
  from info
)
select st.categoria,
       sum(st.calls) as llamadas,
       round(100.0 * sum(st.calls) / nullif(sum(sum(st.calls)) over (), 0), 1) as pct,
       round(sum(st.calls) / d.d) as llamadas_por_dia,
       round(sum(st.calls) / (d.d * 86400), 2) as llamadas_por_segundo,
       round(sum(st.total_exec_time)::numeric / 1000, 1) as tiempo_total_seg,
       round((sum(st.total_exec_time) / nullif(sum(st.calls), 0))::numeric, 2) as tiempo_medio_ms,
       count(*) as consultas_distintas,
       round(d.d, 1) as dias_contados,
       d.stats_reset as cuenta_desde
from st
cross join dias d
group by st.categoria, d.d, d.stats_reset
order by llamadas desc;


-- -----------------------------------------------------------------------------
-- 10) Llamadas por TABLA o FUNCIÓN (las 40 con más llamadas): qué se pide a
--     la base y cuánto tarda. ejemplo = el texto de la sentencia más llamada.
-- -----------------------------------------------------------------------------
with info as (
  select stats_reset from extensions.pg_stat_statements_info
),
st as (
  select s.calls, s.total_exec_time, s.rows, s.query,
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
         end as categoria,
         coalesce(substring(s.query from '"public"\."([A-Za-z0-9_]+)"'),
                  substring(s.query from '(?i)\mpublic\.([a-z0-9_]+)'),
                  substring(s.query from '(?i)\m((?:realtime|auth|storage|cron)\.[a-z0-9_]+)'),
                  '—') as objeto
  from extensions.pg_stat_statements s
  left join pg_roles r on r.oid = s.userid
  where s.dbid = (select oid from pg_database where datname = current_database())
    and s.toplevel
),
dias as (
  select greatest(extract(epoch from now() - stats_reset) / 86400, 1.0 / 24) as d
  from info
),
agrupado as (
  select categoria, objeto,
         sum(calls) as llamadas,
         sum(total_exec_time) as ms,
         sum(rows) as filas,
         count(*) as consultas_distintas,
         (array_agg(left(regexp_replace(query, '\s+', ' ', 'g'), 160) order by calls desc))[1] as ejemplo
  from st
  group by categoria, objeto
)
select a.categoria,
       a.objeto,
       a.llamadas,
       round(100.0 * a.llamadas / nullif(sum(a.llamadas) over (), 0), 1) as pct,
       round(a.llamadas / d.d) as llamadas_por_dia,
       round(a.ms::numeric / 1000, 1) as tiempo_total_seg,
       round((a.ms / nullif(a.llamadas, 0))::numeric, 2) as tiempo_medio_ms,
       round(a.filas::numeric / nullif(a.llamadas, 0), 1) as filas_por_llamada,
       a.consultas_distintas,
       a.ejemplo
from agrupado a
cross join dias d
order by a.llamadas desc
limit 40;


-- -----------------------------------------------------------------------------
-- 11) Llamadas a la base POR VENTA (y por pago), por tipo, desde el último
--     reset de pg_stat_statements. Ventas = órdenes cerradas no anuladas de
--     TODOS los negocios en ese mismo periodo (las llamadas también son de
--     todos). entradas_descartadas > 0 = pg_stat_statements se llenó y botó
--     sentencias poco usadas: el total queda un poco corto.
-- -----------------------------------------------------------------------------
set max_parallel_workers_per_gather = 0;

with info as (
  select stats_reset, dealloc from extensions.pg_stat_statements_info
),
st as (
  select s.calls,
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
  from extensions.pg_stat_statements s
  left join pg_roles r on r.oid = s.userid
  where s.dbid = (select oid from pg_database where datname = current_database())
    and s.toplevel
),
periodo as (
  select i.stats_reset,
         i.dealloc,
         greatest(extract(epoch from now() - i.stats_reset) / 86400, 1.0 / 24) as dias,
         (select count(*) from public.orders o
           where o.closed_at >= i.stats_reset and o.status_ext <> 'void') as ventas,
         (select count(*) from public.payments p
           where p.created_at >= i.stats_reset and p.status = 'completed') as pagos
  from info i
),
por_tipo as (
  select categoria, sum(calls) as llamadas from st group by categoria
  union all
  select 'TOTAL', sum(calls) from st
)
select t.categoria,
       t.llamadas,
       round(t.llamadas / nullif(p.ventas, 0), 1) as llamadas_por_venta,
       round(t.llamadas / nullif(p.pagos, 0), 1) as llamadas_por_pago,
       round(t.llamadas / p.dias) as llamadas_por_dia,
       p.ventas as ventas_en_el_periodo,
       p.pagos as pagos_en_el_periodo,
       round(p.ventas / p.dias) as ventas_por_dia,
       round(p.dias, 1) as dias_contados,
       p.stats_reset as cuenta_desde,
       p.dealloc as entradas_descartadas
from por_tipo t
cross join periodo p
order by t.categoria = 'TOTAL', t.llamadas desc;
