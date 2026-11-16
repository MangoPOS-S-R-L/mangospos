-- ECOBAR AND LOUNGE (fc3065c8-cb40-45ad-bec1-aecb388001c1): reenviar los e-CF que
-- Alanube rechazó con
--   "instance.sender.rnc does not match pattern "^[0-9]+$""
-- porque fiscal_settings.rnc estaba guardado como '132-96997-9'. 95 fallidos al
-- 11-nov-2026 (E320000000095 a las 19:33).
--
-- ESCRIBE en prod. Pegar completo en el SQL Editor. Son DOS sentencias: la tabla que
-- sale es la de la segunda.
--
-- 1) Limpia el RNC de ECOBAR (solo números) y su razón social (sin espacios ni
--    saltos de línea a los lados). Solo toca la fila si todavía está mal: correrlo
--    dos veces no cambia nada. RIQA FOOD (guiones), EL RINCON DE ADDA y PEPPER'S SITE
--    ('\r' al final) también lo tienen mal, pero no usan facturación electrónica
--    (dueño, 11-nov): no se tocan.
-- 2) Reencola los e-CF de ECOBAR rechazados por ese RNC: doc -> ecf_status 'pending';
--    outbox -> 'pending', attempts 0.
--
-- Por qué se puede reenviar con el MISMO e-NCF: Alanube los rechazó en la validación
-- del esquema (400), antes de firmarlos. La DGII nunca los recibió
-- (alanube_document_id sigue NULL). Mismo caso que 007 el 03-nov
-- (reencolar_007_ecf_branchoffice_20261103.sql).
-- Solo documentos ACTIVOS (los anulados no se mandan) y sin alanube_document_id.
--
-- EMPEZAR POR UNO: con solo_uno = true se reencola solo el más reciente. Mandarlo con
--   ./scripts/diagnostics/enviar_ecf_por_id.sh <id>
-- y, si queda aceptado, correr de nuevo con solo_uno = false para el resto.
-- No hay cron que vacíe la cola: los reencolados solo salen mandándolos por id.
-- Si vuelve el MISMO 400 con el RNC ya corregido: es la Idempotency-Key de Alanube.
-- Parar y avisar; NO tocar idempotency_key a mano.

update public.fiscal_settings fs
   set rnc = regexp_replace(fs.rnc, '\D', '', 'g'),
       business_legal_name = btrim(fs.business_legal_name, E' \t\r\n')
 where fs.business_id = 'fc3065c8-cb40-45ad-bec1-aecb388001c1'  -- ECOBAR AND LOUNGE
   and (fs.rnc !~ '^[0-9]+$'
        or fs.business_legal_name is distinct from btrim(fs.business_legal_name, E' \t\r\n'));

with params as (
  select 'fc3065c8-cb40-45ad-bec1-aecb388001c1'::uuid as bid,
         false as solo_uno         -- 11-nov: la prueba con uno (E320000000095) quedó sent
),
candidatos as (
  select fd.id, fd.ncf_number, fd.issued_at
  from public.fiscal_documents fd
  join public.alanube_emit_outbox ob on ob.fiscal_document_id = fd.id
  cross join params p
  where fd.business_id = p.bid
    and fd.is_electronic = true
    and fd.status = 'active'
    and fd.alanube_document_id is null
    and fd.ecf_status = 'rejected'
    and ob.status = 'failed'
    and coalesce(fd.last_error, ob.error) like '%sender.rnc does not match pattern%'
    -- Sin el RNC ya limpio volverían a rebotar igual.
    and exists (select 1 from public.fiscal_settings s
                where s.business_id = p.bid and s.rnc ~ '^[0-9]{9}$|^[0-9]{11}$')
),
elegidos as (
  select c.*
  from candidatos c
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
         -- Sin last_http_status/last_outcome a propósito: son de 20261010_0009 y el
         -- emit-document vivo puede ser anterior a esa migración.
    from elegidos e
   where o.fiscal_document_id = e.id
  returning o.fiscal_document_id
),
eventos as (
  insert into public.fiscal_document_status_events (fiscal_document_id, previous_status, new_status, source, note)
  select e.id, 'rejected', 'pending', 'manual',
         'Reencolado 2026-11-11: rechazo Alanube por sender.rnc con guiones (fiscal_settings corregido)'
  from elegidos e
  returning fiscal_document_id
)
select (select count(*) from reset_doc)    as reencolados,
       (select count(*) from reset_outbox) as outbox,
       (select count(*) from candidatos)   as candidatos_antes,
       (select min(issued_at) from candidatos) as el_mas_viejo,
       (select max(issued_at) from candidatos) as el_mas_nuevo,
       (select s.rnc from public.fiscal_settings s, params p where s.business_id = p.bid) as rnc_ecobar_ahora,
       -- Otros motivos de falla de ECOBAR que este script NO reencola.
       (select string_agg(distinct left(coalesce(fd.last_error, ob.error), 120), ' | ')
          from public.fiscal_documents fd
          join public.alanube_emit_outbox ob on ob.fiscal_document_id = fd.id, params p
         where fd.business_id = p.bid and ob.status = 'failed'
           and coalesce(fd.last_error, ob.error) not like '%sender.rnc does not match pattern%') as otros_errores,
       -- Pegar esto detrás de ./scripts/diagnostics/enviar_ecf_por_id.sh
       (select string_agg(e.id::text, ' ' order by e.issued_at) from elegidos e) as ids_para_enviar;
