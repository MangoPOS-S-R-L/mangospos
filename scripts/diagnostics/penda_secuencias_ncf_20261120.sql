-- =============================================================================
-- LA PENDA EXPRESS — estado de las secuencias NCF (solo lectura) · 20-nov-2026
-- =============================================================================
-- El arreglo B01 de la orden 60AE6F24 abortó: «no tiene una secuencia B01
-- activa con números disponibles». Esto dice POR QUÉ: apagada, agotada o
-- vencida, y cuál fue el último B01 que se usó.
-- UNA sola tabla. No escribe nada.
-- =============================================================================
with
biz as (select '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'::uuid as id),
seq as (
  select s.*, to_jsonb(s) as j
  from public.ncf_sequences s
  where s.business_id = (select id from biz)
    and s.ncf_type::text in ('B01', 'B02', 'E31', 'E32')
)
select '1 secuencia ' || s.ncf_type::text as seccion,
       coalesce(s.prefix, '—')
       || ' · activa ' || coalesce(s.is_active::text, '—')
       || ' · va por ' || coalesce(s.current_number::text, '—')
       || ' de ' || coalesce((s.j ->> 'range_start'), '?') || '–' || coalesce(s.range_end::text, '—')
       || ' · quedan ' || coalesce((s.range_end - s.current_number)::text, '—')
       || ' · vence ' || coalesce(to_char(s.expiration_date, 'DD/MM/YYYY'), 'sin fecha')
       || case when s.expiration_date is not null and s.expiration_date <= current_date then ' (VENCIDA)' else '' end
       || ' · creada ' || coalesce(to_char((s.j ->> 'created_at')::timestamptz at time zone 'America/Santo_Domingo', 'DD/MM/YYYY'), '—')
       || ' · id ' || left(s.id::text, 8) as detalle
from seq s
union all
select '2 último ' || f.ncf_type::text || ' usado',
       f.ncf_number || ' · ' || to_char(f.created_at at time zone 'America/Santo_Domingo', 'DD/MM/YYYY HH24:MI')
       || ' · ' || coalesce(f.status::text, '—')
from (
  select distinct on (f.ncf_type) f.*
  from public.fiscal_documents f
  where f.business_id = (select id from biz)
    and f.ncf_type::text in ('B01', 'B02', 'E31', 'E32')
  order by f.ncf_type, f.created_at desc
) f
order by 1, 2;
