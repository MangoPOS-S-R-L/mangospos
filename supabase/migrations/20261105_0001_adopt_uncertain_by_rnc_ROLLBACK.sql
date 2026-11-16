-- Reversa de 20261105_0001: vuelve a fn_alanube_adopt_uncertain(text, text) de
-- 20261010_0009 (adopta por e-NCF sin mirar el RNC). Antes: volver a publicar
-- el alanube-webhook anterior (el nuevo manda p_company_rnc).
begin;

drop function if exists public.fn_alanube_adopt_uncertain(text, text, text);

create or replace function public.fn_alanube_adopt_uncertain(
  p_ncf_number          text,
  p_alanube_document_id text
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_ids uuid[];
begin
  if coalesce(trim(p_ncf_number), '') = '' or coalesce(trim(p_alanube_document_id), '') = '' then
    return null;
  end if;
  select array_agg(fd.id) into v_ids
    from public.fiscal_documents fd
   where fd.ncf_number = trim(p_ncf_number)
     and fd.ecf_status = 'uncertain'
     and fd.alanube_document_id is null;
  if coalesce(cardinality(v_ids), 0) <> 1 then
    return null;  -- ninguno, o ambiguo (mismo e-NCF en dos negocios)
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

revoke all on function public.fn_alanube_adopt_uncertain(text, text) from public, anon, authenticated;
grant execute on function public.fn_alanube_adopt_uncertain(text, text) to service_role;

commit;
