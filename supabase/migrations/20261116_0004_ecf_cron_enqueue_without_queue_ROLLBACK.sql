-- Reversa de 20261116_0004_ecf_cron_enqueue_without_queue.sql: la función del
-- cron vuelve a ser la de 20261111_0001 (solo manda lo que ya está en cola).
-- Lo que el cron ya encoló se queda en alanube_emit_outbox y se manda igual.
-- El cron (job alanube_emit_retry) no se toca.

begin;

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

commit;
