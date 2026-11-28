-- =============================================================================
-- La Penda Express (35c5076a) · ¿cuál es el conteo del día 2?
-- SOLO LECTURA. Una sola tabla.
--
-- Lista las sesiones de conteo físico desde el 25-sep (cubre 02-oct y 02-nov:
-- la hoja de Junior y Alfonsina dice 02-10-2026 y la de Winifer 02-11-2026).
-- Con esto se ve si el conteo del día 2 se tecleó en la app, en qué almacén,
-- si sigue abierto y cuántos renglones tiene contados.
-- =============================================================================
select
  s.code                                                         as sesion,
  w.name                                                         as almacen,
  s.status                                                       as estado,
  (s.started_at   at time zone 'America/Santo_Domingo')::timestamp(0) as iniciada,
  (s.frozen_at    at time zone 'America/Santo_Domingo')::timestamp(0) as congelada,
  (s.completed_at at time zone 'America/Santo_Domingo')::timestamp(0) as cerrada,
  (s.cancelled_at at time zone 'America/Santo_Domingo')::timestamp(0) as anulada,
  s.notes                                                        as notas,
  count(l.id)                                                    as renglones,
  count(l.counted_quantity)                                      as contados,
  count(*) filter (where l.counted_quantity is not null
                     and l.counted_quantity <> l.snapshot_quantity) as con_diferencia,
  s.id                                                           as session_id
from public.physical_count_sessions s
join public.warehouses w on w.id = s.warehouse_id
left join public.physical_count_lines l on l.session_id = s.id
where s.business_id = '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'
  and s.started_at >= timestamptz '2026-09-25 00:00:00-04'
group by s.id, w.name
order by s.started_at desc;
