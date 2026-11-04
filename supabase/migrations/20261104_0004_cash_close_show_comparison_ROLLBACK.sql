-- ROLLBACK de 20261104_0004_cash_close_show_comparison.sql
-- Quita la columna del toggle. Flutter cae a `true` sin ella: el cierre vuelve
-- a mostrar la comparación a todos.

begin;

alter table public.business_settings
  drop column if exists cash_close_show_comparison;

commit;
