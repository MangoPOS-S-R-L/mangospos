-- =============================================================================
-- 20261116_0002 — Nota de venta sin ciclo: elección manual del cajero
-- =============================================================================
--
-- ANTES (20261008_0002): «N notas de venta por factura». El contador
-- business_settings.sales_note_count subía con cada nota y volvía a 0 con
-- cada factura de consumo en efectivo; con sales_note_count >= sales_note_limit
-- el servidor convertía la nota pedida en factura (fn_issue_sale_document) o
-- la rechazaba (fn_guard_sales_note_policy). La POS además preseleccionaba la
-- nota en cada cobro en efectivo hasta llegar al cupo.
--
-- AHORA (dueño, 16-nov-2026): la nota de venta es una opción que el cajero
-- elige a mano en cada cobro (la POS ya no la preselecciona ni muestra
-- contador), y el switch se maneja desde el dashboard. Sin cupo.
--
-- QUÉ HACE, sin reescribir las funciones que emiten comprobantes:
--   1) Quita los dos triggers trg_account_sales_note_cycle (sales_notes y
--      fiscal_documents): solo llevaban el contador.
--   2) Deja sales_note_count en 0 en todos los negocios. Como ya nada lo sube,
--      la condición «sales_note_count < sales_note_limit» de
--      fn_issue_sale_document y fn_guard_sales_note_policy queda siempre
--      cumplida (sales_note_limit > 0 por CHECK): ya no hay tope.
--   Las reglas que siguen igual: solo consumidor final (B02/E32) pagado
--   completo en efectivo, el negocio con sales_note_enabled, y un documento
--   por cobro. Las columnas sales_note_limit/sales_note_count quedan (sin uso)
--   para que la reversa sea simple.
--
-- IDEMPOTENTE. Sin 20261008_0002 aplicada no hace nada.
-- Reversa: 20261116_0002_sales_note_manual_no_cycle_ROLLBACK.sql
-- =============================================================================

begin;

drop trigger if exists trg_account_sales_note_cycle on public.sales_notes;
drop trigger if exists trg_account_sales_note_cycle on public.fiscal_documents;

do $$
declare
  v_guard boolean;
begin
  if not exists (select 1 from information_schema.columns
                 where table_schema = 'public' and table_name = 'business_settings'
                   and column_name = 'sales_note_count') then
    raise notice 'Sin sales_note_count (20261008_0002 no aplicada): nada que reiniciar.';
    return;
  end if;

  -- trg_guard_sales_note_counter no deja tocar el contador fuera de los
  -- triggers de documentos: se apaga solo para este UPDATE.
  v_guard := exists (select 1 from pg_trigger
                     where tgrelid = 'public.business_settings'::regclass
                       and tgname = 'trg_guard_sales_note_counter'
                       and not tgisinternal);
  if v_guard then
    alter table public.business_settings disable trigger trg_guard_sales_note_counter;
  end if;

  update public.business_settings set sales_note_count = 0 where sales_note_count <> 0;

  if v_guard then
    alter table public.business_settings enable trigger trg_guard_sales_note_counter;
  end if;
end $$;

do $$
begin
  if exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'business_settings'
               and column_name = 'sales_note_count') then
    comment on column public.business_settings.sales_note_count is
      'SIN USO desde 20261116_0002: queda en 0 (la nota de venta ya no tiene ciclo ni cupo).';
    comment on column public.business_settings.sales_note_limit is
      'SIN USO desde 20261116_0002: con sales_note_count fijo en 0 no limita nada.';
  end if;
end $$;

comment on column public.business_settings.sales_note_enabled is
  'Habilita "Nota de venta" como documento que el cajero puede ELEGIR en el cobro '
  '(consumidor final, efectivo). Se maneja desde el dashboard; la POS solo lo lee. '
  'En false todo cobro emite NCF.';

commit;
