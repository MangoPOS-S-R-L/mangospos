-- Reversa de 20261116_0005_ecf_status_sync_cron.sql: quita el cron y su
-- función. La columna fiscal_documents.ecf_status_checked_at se queda (es
-- nula y nadie más la lee; borrarla reescribiría el catálogo de una tabla
-- grande sin ganancia). Los estados ya guardados no se tocan.

begin;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'alanube_status_sync';
  end if;
end $$;

drop function if exists private.fn_alanube_status_sync();

commit;
