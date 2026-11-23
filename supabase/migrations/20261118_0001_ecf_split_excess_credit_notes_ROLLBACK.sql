-- Reversa de 20261118_0001. Quita la función. La columna ecf_line_scope solo
-- se borra si ninguna nota la usa: si ya salieron notas correctivas, se queda
-- (emit-document la necesita para reintentar esas notas con las líneas de más).
begin;

drop function if exists public.fn_ecf_split_excess_credit_notes(boolean, uuid);
drop function if exists public.fn_ecf_split_excess_credit_notes(boolean);

do $$
begin
  if exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'fiscal_documents'
               and column_name = 'ecf_line_scope') then
    if exists (select 1 from public.fiscal_documents where ecf_line_scope is not null) then
      raise notice 'Hay notas correctivas: la columna ecf_line_scope se conserva.';
    else
      alter table public.fiscal_documents drop constraint if exists fiscal_documents_ecf_line_scope_check;
      alter table public.fiscal_documents drop column ecf_line_scope;
    end if;
  end if;
end $$;

commit;
