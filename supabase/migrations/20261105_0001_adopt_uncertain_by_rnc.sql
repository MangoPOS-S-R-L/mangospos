-- =============================================================================
-- 20261105_0001 — El webhook solo adopta un e-CF incierto del MISMO RNC
-- =============================================================================
--
-- `fn_alanube_adopt_uncertain(e-NCF, id)` (20261010_0009) adopta el aviso de
-- Alanube si hay UN solo documento incierto con ese e-NCF, sin mirar de qué
-- contribuyente es. Cada empresa numera desde E310000000001, así que un aviso
-- de OTRA empresa con el mismo número podía pegarse a un documento de MangoPOS.
--
-- Pasó de verdad el 5 nov 2026: una empresa de Busi Pos Web (Maranatha, RNC
-- 132941519) quedó con sus webhooks de Alanube apuntando a este servidor
-- (`ALANUBE_WEBHOOK_URL` copiada de MangoPOS). Se corrige del lado de Busi Pos
-- Web, pero esto cierra el resquicio aquí.
--
-- Ahora la función recibe además el RNC del emisor (`companyIdentification`
-- del aviso) y solo cuenta documentos de negocios con ese RNC
-- (`fiscal_settings.rnc`). Sin RNC se comporta igual que antes, para que el
-- webhook publicado siga funcionando hasta que se publique el nuevo.
--
-- Orden: esta migración → alanube-webhook (pasa p_company_rnc).
-- Rollback: 20261105_0001_adopt_uncertain_by_rnc_ROLLBACK.sql
-- =============================================================================

begin;

-- Mismo nombre con otro número de parámetros sería OTRA función, y la llamada
-- con dos parámetros quedaría ambigua: se reemplaza la de dos por la de tres.
drop function if exists public.fn_alanube_adopt_uncertain(text, text);

create or replace function public.fn_alanube_adopt_uncertain(
  p_ncf_number          text,
  p_alanube_document_id text,
  p_company_rnc         text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_ids uuid[];
  v_rnc text := nullif(regexp_replace(coalesce(p_company_rnc, ''), '\D', '', 'g'), '');
begin
  if coalesce(trim(p_ncf_number), '') = '' or coalesce(trim(p_alanube_document_id), '') = '' then
    return null;
  end if;
  select array_agg(fd.id) into v_ids
    from public.fiscal_documents fd
   where fd.ncf_number = trim(p_ncf_number)
     and fd.ecf_status = 'uncertain'
     and fd.alanube_document_id is null
     -- Con RNC: solo documentos de un negocio de ese contribuyente.
     and (
       v_rnc is null
       or exists (
         select 1 from public.fiscal_settings fs
          where fs.business_id = fd.business_id
            and regexp_replace(coalesce(fs.rnc, ''), '\D', '', 'g') = v_rnc
       )
     );
  if coalesce(cardinality(v_ids), 0) <> 1 then
    return null;  -- ninguno, o ambiguo (mismo e-NCF en dos negocios del mismo RNC)
  end if;
  update public.fiscal_documents
     set alanube_document_id = trim(p_alanube_document_id),
         ecf_status = 'sent',
         submitted_at = coalesce(submitted_at, now()),
         last_error = null
   where id = v_ids[1];
  update public.alanube_emit_outbox
     set status = 'done', next_attempt_at = null, error = null,
         resolution = 'webhook_match', resolved_at = now()
   where fiscal_document_id = v_ids[1];
  return v_ids[1];
end;
$$;

revoke all on function public.fn_alanube_adopt_uncertain(text, text, text) from public, anon, authenticated;
grant execute on function public.fn_alanube_adopt_uncertain(text, text, text) to service_role;

commit;
