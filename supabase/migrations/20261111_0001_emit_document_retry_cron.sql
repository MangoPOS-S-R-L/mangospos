-- =============================================================================
-- 20261111_0001 — Cron de respaldo para los e-CF que se quedan en cola
-- =============================================================================
--
-- PROBLEMA (visto el 11-nov-2026):
--   La venta crea el comprobante y el trigger lo deja en alanube_emit_outbox
--   ('pending'). Quien lo manda a Alanube es la CAJA: llama a emit-document con
--   el fiscal_document_id y espera 8 s (payment_viewmodel, payment_split_viewmodel).
--   Si esa llamada no termina (internet lento o caído, app cerrada), la app lo
--   trata como contingencia: «el cron de respaldo y el webhook reenvían el
--   documento». Ese cron NO EXISTÍA en producción (cron.job sin nada de emit).
--   Además las ventas hechas sin internet que se suben después nunca llaman a
--   emit-document. Resultado: la factura queda en cola para siempre, sin error.
--   007 BAR & SNACK: 13 E32 del 05-06/11 que la DGII nunca recibió.
--
-- QUÉ HACE:
--   private.fn_alanube_retry_stuck_emissions(): cada 5 minutos busca los e-CF en
--   cola ('pending') que ya tocaba mandar y llevan más de 2 minutos sin intento
--   (la caja tiene su oportunidad primero), y los manda UNO POR UNO por id a
--   emit-document: el mismo camino que scripts/diagnostics/enviar_ecf_por_id.sh.
--   Hasta 10 por vuelta.
--   - Solo comprobantes ACTIVOS y sin alanube_document_id: un anulado nunca se
--     manda (emit-document también lo frena: cancelledBeforeSendError).
--   - emit-document toma la fila de forma atómica ('pending' → 'processing'):
--     la caja y el cron no pueden mandar la misma dos veces.
--   - Reintentos y tope (5 intentos, con espera creciente) los maneja
--     emit-document: al fallar vuelve a 'pending' con next_attempt_at, o queda
--     'failed'. Este cron respeta next_attempt_at.
--   - NO usa el modo lote de emit-document (sin id barre la cola de todos).
--   - Las filas 'processing' (función cortada a la mitad) no las toca: eso es de
--     20261010_0009 (estado incierto), todavía sin publicar.
--
-- Usa la misma configuración que el cron de cobro de Azul
-- (private.azul_cron_config: URL de funciones + llave service_role).
-- Sin pg_net, sin esa configuración o sin pg_cron: no hace nada y lo avisa.
--
-- IDEMPOTENTE. Reversa: 20261111_0001_emit_document_retry_cron_ROLLBACK.sql
-- =============================================================================

begin;

create schema if not exists private;

create or replace function private.fn_alanube_retry_stuck_emissions()
returns integer
language plpgsql
security definer
set search_path = public, private
as $$
declare
  v_url   text;
  v_key   text;
  v_count int := 0;
  r       record;
begin
  if to_regprocedure('net.http_post(text,jsonb,jsonb,jsonb,integer)') is null then
    raise notice 'pg_net no disponible: el cron de respaldo de e-CF no puede llamar a emit-document.';
    return 0;
  end if;
  if to_regclass('private.azul_cron_config') is null then
    raise notice 'private.azul_cron_config no existe: el cron de respaldo de e-CF no hace nada.';
    return 0;
  end if;

  execute 'select functions_base_url, service_role_key from private.azul_cron_config where id = true'
    into v_url, v_key;
  if v_url is null or v_key is null then
    raise notice 'private.azul_cron_config sin configurar: el cron de respaldo de e-CF no hace nada.';
    return 0;
  end if;

  for r in
    select ob.fiscal_document_id
    from public.alanube_emit_outbox ob
    join public.fiscal_documents fd on fd.id = ob.fiscal_document_id
    where ob.status = 'pending'
      and coalesce(ob.next_attempt_at, ob.created_at) <= now()
      and coalesce(ob.last_attempt_at, ob.created_at) < now() - interval '2 minutes'
      and fd.is_electronic
      and fd.status = 'active'
      and fd.alanube_document_id is null
    order by ob.created_at
    limit 10
  loop
    perform net.http_post(
      url := rtrim(v_url, '/') || '/emit-document',
      body := jsonb_build_object('fiscal_document_id', r.fiscal_document_id),
      params := '{}'::jsonb,
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'Authorization', 'Bearer ' || v_key
      ),
      timeout_milliseconds := 30000
    );
    v_count := v_count + 1;
  end loop;

  return v_count;
end;
$$;

alter function private.fn_alanube_retry_stuck_emissions() owner to postgres;
revoke all on function private.fn_alanube_retry_stuck_emissions() from public, anon, authenticated;

comment on function private.fn_alanube_retry_stuck_emissions() is
  'Cron de respaldo (cada 5 min): manda por id a emit-document los e-CF activos que '
  'llevan más de 2 min en cola sin intento. 20261111_0001.';

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'alanube_emit_retry';
    perform cron.schedule(
      'alanube_emit_retry',
      '*/5 * * * *',
      'select private.fn_alanube_retry_stuck_emissions();'
    );
  else
    raise notice 'pg_cron no disponible: la función quedó creada pero no se programó.';
  end if;
end $$;

commit;
