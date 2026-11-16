-- e-CF que NO quedaron aceptados por la DGII, factura por factura (solo lee).
-- 16-nov-2026. Todos los negocios menos los de PRUEBA (cristian, Vistamar,
-- Prueba). Activas (las anuladas no se mandan), últimos 30 días.
--
-- Cómo leer `donde_esta`:
--   sin cola              -> nunca se encoló (p. ej. falta business_alanube_settings).
--   cola pending          -> espera turno; el cron alanube_emit_retry (cada 5 min)
--                            la manda si next_attempt_at ya pasó.
--   cola processing       -> se está mandando o quedó a medias (ver lease_expires_at).
--   cola failed           -> Alanube la rechazó o se agotaron los reintentos. No sale sola.
--   en Alanube, sin DGII  -> Alanube la tiene (alanube_document_id) y la DGII no ha
--                            respondido, o respondió rechazo (ver ecf_status).

select b.business_name || coalesce(' — ' || nullif(btrim(b.branch_name), ''), '') as negocio,
       fd.ncf_number,
       to_char(fd.issued_at at time zone 'America/Santo_Domingo', 'DD/MM/YYYY HH24:MI') as emitida,
       fd.total,
       fd.ecf_status,
       case
         when fd.alanube_document_id is not null then 'en Alanube, sin DGII'
         when ob.id is null then 'sin cola'
         else 'cola ' || ob.status
       end as donde_esta,
       ob.attempts as intentos,
       to_char(ob.last_attempt_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI') as ultimo_intento,
       to_char(ob.next_attempt_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI') as proximo_intento,
       ob.last_http_status,
       left(coalesce(fd.last_error, ob.error, ob.last_outcome, '—'), 200) as motivo,
       fd.id as fiscal_document_id,
       fd.business_id
from public.fiscal_documents fd
join public.businesses b on b.id = fd.business_id
left join public.alanube_emit_outbox ob on ob.fiscal_document_id = fd.id
where fd.is_electronic
  and fd.status = 'active'
  and fd.ecf_status is distinct from 'accepted'
  and fd.issued_at >= now() - interval '30 days'
  and fd.business_id not in (
    '4d068df7-a5bf-4f55-bea1-70a84d08d662',  -- cristian (prueba)
    '59301a9b-4959-4d6f-bbfb-78e98e221aec',  -- Restaurante Vistamar (prueba)
    '27ad8a05-d26d-4461-ab2c-b0926b986600'   -- Prueba
  )
order by negocio, fd.issued_at;
