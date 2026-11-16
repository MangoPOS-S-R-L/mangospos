-- =============================================================================
-- 20261116_0005 — Preguntarle a Alanube por los e-CF que se quedan en 'sent'
-- =============================================================================
--
-- PROBLEMA (16-nov-2026):
--   El resultado de la DGII (aceptado / rechazado) llega solo por el aviso de
--   Alanube (alanube-webhook). A 20 facturas ese aviso nunca llegó (ni una fila
--   en alanube_webhook_inbox con su id): 007 BAR & SNACK ×17 desde el 03-nov,
--   ECOBAR ×2 y LA COCINA MEXICANA Los Jardines ×1. Se quedaron en 'sent' para
--   siempre y el negocio no sabe si la DGII las aceptó.
--
-- QUÉ HACE:
--   1) fiscal_documents.ecf_status_checked_at: cuándo se le preguntó a Alanube
--      por última vez. La función nueva ecf-status-sync consulta primero los
--      que hace más que no se consultan, así uno que la DGII tenga «en proceso»
--      días no tapa a los demás. Columna nula, sin default: no reescribe la
--      tabla. lock_timeout para no hacer cola detrás de una venta larga.
--   2) private.fn_alanube_status_sync(): llama a ecf-status-sync (POST {}),
--      que revisa hasta 20 e-CF en 'sent' enviados hace más de 15 minutos.
--   3) cron alanube_status_sync cada 15 minutos.
--
--   Usa la misma configuración que los otros crons (private.azul_cron_config:
--   URL de funciones + llave service_role). Sin pg_net, sin esa configuración
--   o sin pg_cron: no hace nada y lo avisa.
--
-- ORDEN: aplicar esta migración y LUEGO desplegar ecf-status-sync (la función
-- lee la columna nueva). Mientras no esté desplegada, el cron recibe 404 cada
-- 15 min y no pasa nada más.
--
-- IDEMPOTENTE. Reversa: 20261116_0005_ecf_status_sync_cron_ROLLBACK.sql
-- Probada en Postgres 15 local: supabase/tests/ecf_status_sync_cron_local_test.sh
-- =============================================================================

begin;

set local lock_timeout = '5s';

alter table public.fiscal_documents
  add column if not exists ecf_status_checked_at timestamptz;

comment on column public.fiscal_documents.ecf_status_checked_at is
  'Última vez que ecf-status-sync le preguntó a Alanube por este e-CF (aviso que '
  'no llegó). 20261116_0005.';

create or replace function private.fn_alanube_status_sync()
returns integer
language plpgsql
security definer
set search_path = public, private
as $$
declare
  v_url text;
  v_key text;
begin
  if to_regprocedure('net.http_post(text,jsonb,jsonb,jsonb,integer)') is null then
    raise notice 'pg_net no disponible: no se puede consultar el estado de los e-CF.';
    return 0;
  end if;
  if to_regclass('private.azul_cron_config') is null then
    raise notice 'private.azul_cron_config no existe: no se consulta el estado de los e-CF.';
    return 0;
  end if;

  execute 'select functions_base_url, service_role_key from private.azul_cron_config where id = true'
    into v_url, v_key;
  if v_url is null or v_key is null then
    raise notice 'private.azul_cron_config sin configurar: no se consulta el estado de los e-CF.';
    return 0;
  end if;

  -- Nada que consultar: no se llama a la función.
  if not exists (
    select 1 from public.fiscal_documents fd
    where fd.is_electronic
      and fd.ecf_status = 'sent'
      and fd.alanube_document_id is not null
      and fd.submitted_at < now() - interval '15 minutes'
      and fd.issued_at >= now() - interval '45 days'
  ) then
    return 0;
  end if;

  perform net.http_post(
    url := rtrim(v_url, '/') || '/ecf-status-sync',
    body := '{}'::jsonb,
    params := '{}'::jsonb,
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer ' || v_key
    ),
    timeout_milliseconds := 55000
  );
  return 1;
end;
$$;

alter function private.fn_alanube_status_sync() owner to postgres;
revoke all on function private.fn_alanube_status_sync() from public, anon, authenticated;

comment on function private.fn_alanube_status_sync() is
  'Cron (cada 15 min): si hay e-CF en sent hace más de 15 min, llama a ecf-status-sync '
  'para preguntarle a Alanube el resultado de la DGII. 20261116_0005.';

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'alanube_status_sync';
    perform cron.schedule(
      'alanube_status_sync',
      '*/15 * * * *',
      'select private.fn_alanube_status_sync();'
    );
  else
    raise notice 'pg_cron no disponible: la función quedó creada pero no se programó.';
  end if;
end $$;

commit;
