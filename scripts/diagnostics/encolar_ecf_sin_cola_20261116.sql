-- e-CF emitidos ANTES de que el negocio tuviera business_alanube_settings.
-- El trigger tg_alanube_enqueue_emission solo dejó last_error
-- «business_alanube_settings missing» y NO los encoló; el cron
-- alanube_emit_retry solo mira alanube_emit_outbox, así que nunca los intenta.
-- Pasa cuando se enciende el switch «Modalidad e-CF» desde la POS antes de
-- «Activar» en el panel (el panel sí lo bloquea; la POS no).
--
-- 16-nov-2026: La Penda (9 E31) y Agora (6 E32) ya salieron con esto.
-- Pendientes al escribirlo: GFC y EL RINCÓN DE ADDA (1 E32 cada uno).
--
-- ESCRIBE en prod. Para CUALQUIER negocio que HOY ya tenga
-- business_alanube_settings (mode ≠ physical), mete en la cola sus e-CF
-- activos, en pending, sin alanube_document_id y sin fila en la cola, de los
-- últimos 30 días. Igual que el trigger. Los negocios sin activar se saltan
-- (salen abajo como «sin cola» con su motivo). Negocios de PRUEBA fuera.
-- El cron los manda a emit-document en la siguiente vuelta (cada 5 min,
-- después de 2 min en cola). Correrlo varias veces no duplica nada.
-- Pegar completo; la tabla que sale es el estado final.

with pendientes as (
  select fd.id, fd.business_id, s.id as settings_id
  from public.fiscal_documents fd
  join public.business_alanube_settings s
    on s.business_id = fd.business_id and s.mode <> 'physical'
  where fd.is_electronic
    and fd.status = 'active'
    and fd.ecf_status = 'pending'
    and fd.alanube_document_id is null
    and fd.issued_at >= now() - interval '30 days'
    and fd.business_id not in (
      '4d068df7-a5bf-4f55-bea1-70a84d08d662',  -- cristian (prueba)
      '59301a9b-4959-4d6f-bbfb-78e98e221aec',  -- Restaurante Vistamar (prueba)
      '27ad8a05-d26d-4461-ab2c-b0926b986600'   -- Prueba
    )
    and not exists (select 1 from public.alanube_emit_outbox ob where ob.fiscal_document_id = fd.id)
),
encoladas as (
  insert into public.alanube_emit_outbox (fiscal_document_id, business_id, settings_id)
  select id, business_id, settings_id from pendientes
  on conflict (fiscal_document_id) do nothing
  returning fiscal_document_id
)
insert into public.fiscal_document_status_events (fiscal_document_id, previous_status, new_status, source, note)
select fiscal_document_id, 'pending', 'pending', 'manual',
       'encolada a mano 16-nov: se emitió antes de business_alanube_settings'
from encoladas;

select b.business_name || coalesce(' — ' || nullif(btrim(b.branch_name), ''), '') as negocio,
       fd.ncf_number,
       to_char(fd.issued_at at time zone 'America/Santo_Domingo', 'DD/MM/YYYY HH24:MI') as emitida,
       fd.total,
       fd.ecf_status,
       coalesce(ob.status, 'sin cola') as cola,
       ob.attempts as intentos,
       exists (select 1 from public.business_alanube_settings s
                where s.business_id = fd.business_id and s.mode <> 'physical') as activado,
       left(coalesce(ob.error, fd.last_error, '—'), 160) as motivo
from public.fiscal_documents fd
join public.businesses b on b.id = fd.business_id
left join public.alanube_emit_outbox ob on ob.fiscal_document_id = fd.id
where fd.is_electronic
  and fd.status = 'active'
  and fd.ecf_status = 'pending'
  and fd.alanube_document_id is null
  and fd.issued_at >= now() - interval '30 days'
  and fd.business_id not in (
    '4d068df7-a5bf-4f55-bea1-70a84d08d662',
    '59301a9b-4959-4d6f-bbfb-78e98e221aec',
    '27ad8a05-d26d-4461-ab2c-b0926b986600'
  )
order by negocio, fd.ncf_number;
