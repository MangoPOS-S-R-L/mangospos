-- =============================================================================
-- 20261116_0004 — El cron de e-CF encola solo los comprobantes «sin cola»
-- =============================================================================
--
-- PROBLEMA (16-nov-2026):
--   El trigger tg_alanube_enqueue_emission (20260506_0002) encola el e-CF al
--   crearse SOLO si el negocio ya tiene business_alanube_settings. Si no la
--   tiene, deja last_error «business_alanube_settings missing» y NO encola.
--   El cron de respaldo (20261111_0001) solo mira alanube_emit_outbox, así que
--   ese comprobante queda en 'pending' para siempre, aunque después se active
--   el negocio. Pasa cuando la POS emite serie E antes de «Activar» en el panel
--   (switch e-CF de la POS encendido antes, o secuencias E ya cargadas).
--   16-nov: LA PENDA (9 E31 del 13-15 nov), AGORA (6 E32), GFC y EL RINCÓN DE
--   ADDA (1 E32 cada uno). Hubo que encolarlos a mano.
--
-- QUÉ HACE:
--   private.fn_alanube_retry_stuck_emissions() ahora, antes de mandar, mete en
--   la cola (igual que el trigger) los e-CF que:
--     - son electrónicos, ACTIVOS, en 'pending' y sin alanube_document_id;
--     - no tienen fila en alanube_emit_outbox;
--     - son de un negocio que HOY tiene business_alanube_settings con
--       mode <> 'physical' (ya activado);
--     - se emitieron en los últimos 30 días (lo más viejo se revisa a mano).
--   Hasta 50 por vuelta, los más viejos primero. Deja un evento 'retry_job'.
--   Los encolados se mandan en la vuelta siguiente (la regla de 2 minutos en
--   cola no cambia). Si el encolado falla, avisa y sigue con el envío normal.
--   El resto de la función es IGUAL a 20261111_0001.
--
--   Un negocio sin activar no se toca: sus comprobantes siguen esperando
--   (no hay a qué empresa de Alanube mandarlos). Salen solos al activarlo.
--
-- IDEMPOTENTE. Reversa: 20261116_0004_ecf_cron_enqueue_without_queue_ROLLBACK.sql
-- (vuelve a la función de 20261111_0001; lo ya encolado se queda en la cola).
-- Probada en Postgres 15 local: supabase/tests/ecf_cron_enqueue_without_queue_local_test.sh
-- =============================================================================

begin;

create or replace function private.fn_alanube_retry_stuck_emissions()
returns integer
language plpgsql
security definer
set search_path = public, private
as $$
declare
  v_url      text;
  v_key      text;
  v_count    int := 0;
  v_enqueued int := 0;
  r          record;
begin
  -- 0) e-CF «sin cola» de negocios ya activados (20261116_0004). No necesita
  --    pg_net: aunque el envío no se pueda hacer, quedan en la cola.
  begin
    with pendientes as (
      select fd.id, fd.business_id, s.id as settings_id
      from public.fiscal_documents fd
      join public.business_alanube_settings s
        on s.business_id = fd.business_id
       and s.mode <> 'physical'
      where fd.is_electronic
        and fd.status = 'active'
        and fd.ecf_status = 'pending'
        and fd.alanube_document_id is null
        and fd.issued_at >= now() - interval '30 days'
        and not exists (
          select 1 from public.alanube_emit_outbox ob where ob.fiscal_document_id = fd.id
        )
      order by fd.issued_at
      limit 50
    ),
    encoladas as (
      insert into public.alanube_emit_outbox (fiscal_document_id, business_id, settings_id)
      select id, business_id, settings_id from pendientes
      on conflict (fiscal_document_id) do nothing
      returning fiscal_document_id
    ),
    eventos as (
      insert into public.fiscal_document_status_events (
        fiscal_document_id, previous_status, new_status, source, note
      )
      select fiscal_document_id, 'pending', 'pending', 'retry_job',
             'encolado por el cron: se emitió antes de activar el negocio (20261116_0004)'
      from encoladas
      returning 1
    )
    select count(*) into v_enqueued from eventos;

    if v_enqueued > 0 then
      raise notice 'e-CF sin cola encolados: %', v_enqueued;
    end if;
  exception when others then
    raise warning 'No se pudieron encolar los e-CF sin cola: % (%)', sqlerrm, sqlstate;
  end;

  -- 1) Envío por id: igual que 20261111_0001.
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
  'Cron de respaldo (cada 5 min): encola los e-CF «sin cola» de negocios ya activados '
  '(20261116_0004) y manda por id a emit-document los e-CF activos que llevan más de '
  '2 min en cola sin intento (20261111_0001).';

commit;
