-- =============================================================================
-- 20261122_0001 — Restaurar ciclo y límites de Nota de Venta
-- =============================================================================
-- Restaura los triggers trg_account_sales_note_cycle en public.sales_notes
-- y public.fiscal_documents para mantener el contador sales_note_count por negocio
-- y exigir factura con comprobante al alcanzar sales_note_limit.
--
-- La activación se gestiona desde la app dashboard; la POS respeta el ciclo
-- y la preselección para consumidor final en efectivo.
-- =============================================================================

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

  raise notice 'Triggers de ciclo de notas de venta restaurados con éxito.';
end $$;

commit;
