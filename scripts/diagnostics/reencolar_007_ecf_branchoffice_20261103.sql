-- 007 BAR & SNACK (3c5c3b8e-28e6-45f0-8dc7-85e3efe8d30c): reenviar los e-CF que Alanube
-- rechazó el 2026-11-03 con
--   "instance.sender.branchOffice does not meet maximum length of 20"
-- ESCRIBE en prod. Pegar completo en el SQL Editor: devuelve UNA sola tabla.
--
-- ANTES de correrlo: desplegar _shared/ecf-payload.ts corregido (ya no manda una
-- sucursal igual a la razón social, y recorta a 20). Sin eso vuelven a rebotar igual.
--
-- Por qué se puede reenviar con el MISMO e-NCF: Alanube los rechazó en la validación
-- del esquema (400), antes de firmarlos y mandarlos. La DGII nunca los recibió
-- (alanube_document_id sigue NULL). No es un comprobante duplicado.
--
-- Qué toca:
--   1) Rechazados por branchOffice: doc -> ecf_status 'pending'; outbox -> 'pending', attempts 0.
--   2) E310000000001 (12:28, antes de existir business_alanube_settings): el trigger no lo
--      encoló nunca. Se le crea su fila en alanube_emit_outbox.
-- Solo documentos ACTIVOS (los anulados no se mandan) y sin alanube_document_id.
--
-- EMPEZAR POR UNO: con solo_uno = true se reencola solo el más reciente. Si la DGII lo
-- acepta, correr de nuevo con solo_uno = false para el resto.
-- Si vuelve con el MISMO 400 sin cambios: Alanube está devolviendo la respuesta guardada
-- de su Idempotency-Key. En ese caso parar y avisar; NO cambiar idempotency_key a mano.

with params as (
  select '3c5c3b8e-28e6-45f0-8dc7-85e3efe8d30c'::uuid as bid,
         false as solo_uno         -- 03-nov: la prueba con uno (E320000000031) quedó accepted
),
candidatos as (
  select fd.id, fd.ncf_number, fd.issued_at, 'branchOffice' as motivo
  from public.fiscal_documents fd
  join public.alanube_emit_outbox ob on ob.fiscal_document_id = fd.id
  cross join params p
  where fd.business_id = p.bid
    and fd.is_electronic = true
    and fd.status = 'active'
    and fd.alanube_document_id is null
    and fd.ecf_status = 'rejected'
    and ob.status = 'failed'
    and coalesce(fd.last_error, ob.error) like '%branchOffice does not meet maximum length%'
  union all
  select fd.id, fd.ncf_number, fd.issued_at, 'sin encolar'
  from public.fiscal_documents fd
  cross join params p
  where fd.business_id = p.bid
    and fd.is_electronic = true
    and fd.status = 'active'
    and fd.alanube_document_id is null
    and fd.ecf_status = 'pending'
    and fd.last_error = 'business_alanube_settings missing - configurar antes de emitir'
    and not exists (select 1 from public.alanube_emit_outbox o where o.fiscal_document_id = fd.id)
),
elegidos as (
  select c.*
  from candidatos c, params p
  order by c.issued_at desc
  limit (select case when solo_uno then 1 else 1000 end from params)
),
reset_doc as (
  update public.fiscal_documents fd
     set ecf_status = 'pending',
         last_error = null
    from elegidos e
   where fd.id = e.id
  returning fd.id
),
reset_outbox as (
  update public.alanube_emit_outbox o
     set status = 'pending',
         attempts = 0,
         error = null,
         next_attempt_at = now()
         -- Sin last_http_status/last_outcome a proposito: son de 20261010_0009 y el
         -- emit-document vivo (03-nov) es el de e881a181, anterior a esa migracion.
    from elegidos e
   where o.fiscal_document_id = e.id
     and e.motivo = 'branchOffice'
  returning o.fiscal_document_id
),
nueva_outbox as (
  insert into public.alanube_emit_outbox (fiscal_document_id, business_id, settings_id)
  select e.id, p.bid, s.id
  from elegidos e
  cross join params p
  join public.business_alanube_settings s on s.business_id = p.bid
  where e.motivo = 'sin encolar'
  on conflict (fiscal_document_id) do nothing
  returning fiscal_document_id
),
eventos as (
  insert into public.fiscal_document_status_events (fiscal_document_id, previous_status, new_status, source, note)
  select e.id,
         case when e.motivo = 'branchOffice' then 'rejected' else 'pending' end,
         'pending', 'manual',
         'Reencolado 2026-11-03: rechazo Alanube por sender.branchOffice > 20 (corregido en ecf-payload)'
  from elegidos e
  returning fiscal_document_id
)
select 'reencolado' as que, e.ncf_number as detalle, e.motivo,
       e.issued_at,
       (select count(*) from reset_doc)    as docs,
       (select count(*) from reset_outbox) + (select count(*) from nueva_outbox) as outbox,
       (select count(*) from candidatos)   as quedan_candidatos_antes
from elegidos e
union all
-- ¿Hay cron que drene la cola? Si no sale ninguna fila 'cron', nadie los manda solo.
select 'cron', j.schedule || ' | activo=' || j.active, left(j.command, 120), null, null, null, null
from cron.job j
where j.command ilike '%emit-document%'
order by 1 desc, 4 desc nulls last;
