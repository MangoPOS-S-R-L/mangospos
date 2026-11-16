-- e-CF que se quedaron en 'sent' (Alanube los tiene, nunca se guardó la
-- respuesta de la DGII). Solo lee. 16-nov-2026: 20 (007 ×17, ECOBAR ×2,
-- Los Jardines ×1).
--
-- Sospecha: carrera. emit-document guarda alanube_document_id DESPUÉS de que
-- Alanube responde; si el aviso (webhook) llega antes, alanube-webhook no
-- encuentra la factura por ese id, lo anota como procesado y lo descarta.
--
-- Una fila por factura y aviso recibido para su id:
--   aviso_llego < id_guardado   → carrera confirmada (el aviso trae el estado)
--   sin aviso                   → Alanube nunca avisó (hay que preguntarle)

select b.business_name || coalesce(' — ' || nullif(btrim(b.branch_name), ''), '') as negocio,
       fd.ncf_number,
       to_char(fd.submitted_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS') as id_guardado,
       to_char(w.received_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS') as aviso_llego,
       case
         when w.id is null then 'sin aviso'
         when w.received_at < fd.submitted_at then 'aviso ANTES del id (carrera)'
         else 'aviso despues del id'
       end as orden,
       w.processed as aviso_procesado,
       left(w.error, 120) as error_aviso,
       coalesce(w.payload->>'legalStatus', w.payload->'data'->>'legalStatus') as estado_dgii_en_aviso,
       fd.alanube_document_id
from public.fiscal_documents fd
join public.businesses b on b.id = fd.business_id
left join public.alanube_webhook_inbox w
  on coalesce(w.payload->>'id', w.payload->'data'->>'id') = fd.alanube_document_id
 and w.received_at >= now() - interval '35 days'
where fd.is_electronic
  and fd.status = 'active'
  and fd.ecf_status = 'sent'
  and fd.issued_at >= now() - interval '30 days'
  and fd.business_id not in (
    '4d068df7-a5bf-4f55-bea1-70a84d08d662',  -- cristian (prueba)
    '59301a9b-4959-4d6f-bbfb-78e98e221aec',  -- Restaurante Vistamar (prueba)
    '27ad8a05-d26d-4461-ab2c-b0926b986600'   -- Prueba
  )
order by negocio, fd.ncf_number, w.received_at;
