-- Reversa de 20261111_0001_emit_document_retry_cron.sql: quita el cron de respaldo
-- de e-CF y su función. No toca la cola ni los comprobantes.

begin;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'alanube_emit_retry';
  end if;
end $$;

drop function if exists private.fn_alanube_retry_stuck_emissions();

commit;
