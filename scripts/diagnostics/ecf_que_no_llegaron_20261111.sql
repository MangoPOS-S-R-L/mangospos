-- Facturas electrónicas que NO llegaron a Alanube, en TODOS los negocios (solo lee).
-- 11-nov-2026, después de ECOBAR (95 rechazadas por el RNC con guiones).
--
-- Una fila por negocio y motivo. Activas (las anuladas no se mandan) y sin
-- alanube_document_id, de los últimos 120 días. Pegar en el SQL Editor.
--
-- Cómo leer `cola`:
--   failed   -> Alanube la rechazó o se agotaron los reintentos. No sale sola.
--   pending  -> espera turno. Sin cron que vacíe la cola, solo sale por id
--               (scripts/diagnostics/enviar_ecf_por_id.sh).
--   sin cola -> nunca se encoló (p. ej. faltaba business_alanube_settings).

select b.business_name as negocio,
       coalesce(ob.status, 'sin cola') as cola,
       fd.ecf_status,
       left(coalesce(fd.last_error, ob.error, '—'), 160) as motivo,
       count(*) as facturas,
       min(fd.ncf_number) as primera,
       max(fd.ncf_number) as ultima,
       to_char(min(fd.issued_at) at time zone 'America/Santo_Domingo', 'DD/MM/YYYY HH24:MI') as desde,
       to_char(max(fd.issued_at) at time zone 'America/Santo_Domingo', 'DD/MM/YYYY HH24:MI') as hasta,
       fd.business_id
from public.fiscal_documents fd
join public.businesses b on b.id = fd.business_id
left join public.alanube_emit_outbox ob on ob.fiscal_document_id = fd.id
where fd.is_electronic
  and fd.status = 'active'
  and fd.alanube_document_id is null
  and fd.issued_at >= now() - interval '120 days'
group by b.business_name, 2, fd.ecf_status, 4, fd.business_id
order by facturas desc, negocio;
