-- Reversa de 20261116_0002_sales_note_manual_no_cycle.sql: vuelve a poner los
-- triggers del contador de 20261008_0002. El contador arranca en 0.
-- No toca la POS: la versión nueva igual deja que el cajero elija la nota.

begin;

do $$
begin
  if to_regprocedure('public.fn_account_sales_note_cycle()') is null then
    raise notice 'Sin fn_account_sales_note_cycle (20261008_0002 no aplicada): nada que restaurar.';
    return;
  end if;
  drop trigger if exists trg_account_sales_note_cycle on public.sales_notes;
  create trigger trg_account_sales_note_cycle after insert on public.sales_notes
    for each row execute function public.fn_account_sales_note_cycle();
  drop trigger if exists trg_account_sales_note_cycle on public.fiscal_documents;
  create trigger trg_account_sales_note_cycle after insert on public.fiscal_documents
    for each row execute function public.fn_account_sales_note_cycle();
end $$;

commit;
