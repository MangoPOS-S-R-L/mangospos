-- 007 BAR & SNACK (3c5c3b8e): e-CF que no llegaron a Alanube (revisión de todos
-- los negocios, 11-nov-2026). 13 E32 en cola `pending` desde el 05-06/11, sin
-- error: la llamada a emit-document al emitirlas no terminó y no hay cron que vacíe
-- la cola. Ya están `pending`: solo hay que mandarlas por id.
--
-- Tropella (E320000000002, AP1016 del 29/08): el dueño dijo «todo bien» (11-nov),
-- no se reencola.
--
-- Se pueden mandar con el MISMO e-NCF: ninguna tiene alanube_document_id. Si alguna
-- ya hubiera llegado a Alanube sin que se guardara la respuesta, la
-- Idempotency-Key de Alanube devuelve el mismo documento: no se duplica.
--
-- SOLO LEE. Pegar en el SQL Editor: devuelve UNA fila con los ids para
--   ./scripts/diagnostics/enviar_ecf_por_id.sh <ids>

select count(*) as de_007,
       string_agg(fd.ncf_number, ' ' order by fd.issued_at) as ncf,
       -- Pegar esto detrás de ./scripts/diagnostics/enviar_ecf_por_id.sh
       string_agg(fd.id::text, ' ' order by fd.issued_at) as ids_para_enviar
from public.fiscal_documents fd
join public.alanube_emit_outbox ob on ob.fiscal_document_id = fd.id
where fd.business_id = '3c5c3b8e-28e6-45f0-8dc7-85e3efe8d30c'
  and fd.is_electronic
  and fd.status = 'active'
  and fd.alanube_document_id is null
  and ob.status = 'pending';
