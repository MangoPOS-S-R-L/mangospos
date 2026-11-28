-- Reversa de 20261123_0006_credit_sale_change_ncf_type.sql. Quita la función.
-- Los cambios ya hechos se quedan (son comprobantes emitidos). La regla de
-- ecf_line_scope vuelve a la de 20261118_0001 solo si ninguna nota usa
-- 'all_of_related'.
begin;

drop function if exists public.fn_credit_change_ncf_type(uuid, text, text, text, text);

do $$
begin
  if exists (select 1 from public.fiscal_documents where ecf_line_scope = 'all_of_related') then
    raise notice 'Hay notas de cambio de comprobante: la regla de ecf_line_scope se conserva.';
  else
    alter table public.fiscal_documents drop constraint if exists fiscal_documents_ecf_line_scope_check;
    alter table public.fiscal_documents
      add constraint fiscal_documents_ecf_line_scope_check
      check (ecf_line_scope is null or ecf_line_scope = 'excess_of_related') not valid;
  end if;
end $$;

notify pgrst, 'reload schema';

commit;
