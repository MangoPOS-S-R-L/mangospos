#!/usr/bin/env bash
# Postgres 15 desechable; no toca ninguna base remota ni Alanube.
# Prueba 20261116_0004: el cron de e-CF encola los comprobantes «sin cola»
# (emitidos antes de activar el negocio) y luego los manda por id.
# Outbox y disparador de encolado REALES (20260506_0002 + 20261010_0009),
# cron REAL (20261111_0001) y net.http_post falso que solo anota la llamada.
set -euo pipefail
REPO=$(cd "$(dirname "$0")/../.." && pwd)
M=$REPO/supabase/migrations
PG=${PG_BIN:-/opt/homebrew/opt/postgresql@15/bin}
PORT=${PG_PORT:-55476}
WORK=${1:-$(mktemp -d)}
D=$WORK/pg_ecf_cron_enqueue
mkdir -p "$D"
"$PG/initdb" -D "$D/data" -U postgres --auth=trust >/dev/null
"$PG/pg_ctl" -D "$D/data" -o "-p $PORT -c listen_addresses=127.0.0.1 -c unix_socket_directories=''" -l "$D/log" start -w >/dev/null
trap '"$PG/pg_ctl" -D "$D/data" stop -m fast >/dev/null 2>&1' EXIT
Q() { "$PG/psql" -h 127.0.0.1 -p "$PORT" -U postgres -X -q -v ON_ERROR_STOP=1 "$@"; }

Q <<'SQL'
create role anon; create role authenticated; create role service_role;
create schema auth;
create function auth.uid() returns uuid language sql stable as $$ select null::uuid $$;
create function auth.role() returns text language sql stable as $$ select null::text $$;
create schema private;
create schema net;
create table net.calls(id bigserial primary key, url text, body jsonb, headers jsonb);
create function net.http_post(url text, body jsonb, params jsonb, headers jsonb, timeout_milliseconds integer)
returns bigint language sql as $$
  insert into net.calls(url, body, headers) values (url, body, headers) returning id
$$;
create table private.azul_cron_config(id boolean primary key default true, functions_base_url text, service_role_key text);
insert into private.azul_cron_config values (true, 'https://example.test/functions/v1/', 'llave');

create type public.ncf_type as enum ('B02','E31','E32','E34');
create table public.businesses(id uuid primary key, owner_id uuid);
create table public.user_businesses(user_id uuid, business_id uuid, role text);
create function public.user_business_role(_user_id uuid, _business_id uuid) returns text
  language sql stable security definer set search_path = public as $$
  select role from public.user_businesses where user_id = _user_id and business_id = _business_id
$$;
create function public.trigger_set_updated_at() returns trigger language plpgsql as $$
begin new.updated_at := now(); return new; end $$;
create table public.business_alanube_settings(id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id), environment text default 'production',
  mode text default 'hybrid',
  constraint business_alanube_settings_business_id_environment_key unique (business_id, environment));
create table public.fiscal_documents(id uuid primary key default gen_random_uuid(),
  business_id uuid not null, order_id uuid, payment_id uuid, ncf_type public.ncf_type not null,
  ncf_number text not null, is_electronic boolean, ecf_status text default 'pending',
  status text default 'active', alanube_document_id text, submitted_at timestamptz,
  last_error text, issued_at timestamptz default now(), created_at timestamptz default now(),
  constraint fiscal_documents_ecf_status_check check (ecf_status = any (array['pending','sent','accepted','rejected'])),
  constraint fiscal_documents_status_check check (status = any (array['active','cancelled','modified'])),
  constraint fiscal_documents_business_id_ncf_number_key unique (business_id, ncf_number));
create table public.fiscal_document_status_events(id uuid primary key default gen_random_uuid(),
  fiscal_document_id uuid, previous_status text, new_status text,
  source text not null check (source in ('api_response', 'webhook', 'manual', 'retry_job', 'reconciliation')),
  note text, created_at timestamptz default now());
create function public.test_assert(ok boolean, message text) returns void language plpgsql as $$
begin
  if not coalesce(ok, false) then raise exception 'FAIL: %', message; end if;
  raise notice 'ok: %', message;
end $$;

-- A: se activa DESPUÉS de emitir (el caso de La Penda / Agora).
-- B: nunca se activa.   C: activado en modo physical.   D: ya activo desde antes.
insert into businesses(id) values
  ('b0000000-0000-0000-0000-00000000000a'),
  ('b0000000-0000-0000-0000-00000000000b'),
  ('b0000000-0000-0000-0000-00000000000c'),
  ('b0000000-0000-0000-0000-00000000000d');
SQL

Q -f "$M/20260506_0002_alanube_emit_hook.sql" >/dev/null
Q -f "$M/20261010_0009_ecf_emission_uncertain_state.sql" >/dev/null
Q -f "$M/20261111_0001_emit_document_retry_cron.sql" >/dev/null 2>&1

Q <<'SQL'
-- D ya activo: su e-CF lo encola el trigger, como siempre.
insert into business_alanube_settings(business_id) values ('b0000000-0000-0000-0000-00000000000d');
insert into business_alanube_settings(business_id, mode) values ('b0000000-0000-0000-0000-00000000000c', 'physical');

-- Emitidos SIN settings: el trigger no los encola.
insert into fiscal_documents(business_id, ncf_type, ncf_number, is_electronic) values
  ('b0000000-0000-0000-0000-00000000000a', 'E31', 'E310000000001', true),
  ('b0000000-0000-0000-0000-00000000000a', 'E31', 'E310000000002', true),
  ('b0000000-0000-0000-0000-00000000000b', 'E32', 'E320000000001', true);
-- A: uno anulado, uno viejo (>30 días), uno ya en Alanube, uno de papel.
insert into fiscal_documents(business_id, ncf_type, ncf_number, is_electronic, status) values
  ('b0000000-0000-0000-0000-00000000000a', 'E31', 'E310000000003', true, 'cancelled');
insert into fiscal_documents(business_id, ncf_type, ncf_number, is_electronic, issued_at) values
  ('b0000000-0000-0000-0000-00000000000a', 'E31', 'E310000000004', true, now() - interval '40 days');
insert into fiscal_documents(business_id, ncf_type, ncf_number, is_electronic, alanube_document_id, ecf_status) values
  ('b0000000-0000-0000-0000-00000000000a', 'E31', 'E310000000005', true, '01ALANUBE', 'pending');
insert into fiscal_documents(business_id, ncf_type, ncf_number, is_electronic) values
  ('b0000000-0000-0000-0000-00000000000a', 'B02', 'B0200000001', false);
-- C (physical): su e-CF tampoco se encola (el trigger lo salta).
insert into fiscal_documents(business_id, ncf_type, ncf_number, is_electronic) values
  ('b0000000-0000-0000-0000-00000000000c', 'E32', 'E320000000009', true);
-- D: el trigger SÍ lo encola.
insert into fiscal_documents(business_id, ncf_type, ncf_number, is_electronic) values
  ('b0000000-0000-0000-0000-00000000000d', 'E32', 'E320000000050', true);

select test_assert((select count(*) from alanube_emit_outbox) = 1,
  'antes de activar A: solo el e-CF de D está en cola');
select test_assert((select last_error from fiscal_documents where ncf_number = 'E310000000001')
  like 'business_alanube_settings missing%', 'A quedó con el aviso de falta de settings');
SQL

echo "== Antes: 20261111_0001 no encola los «sin cola» de A aunque ya esté activo =="
Q <<'SQL'
insert into business_alanube_settings(business_id) values ('b0000000-0000-0000-0000-00000000000a');
select private.fn_alanube_retry_stuck_emissions();
select test_assert((select count(*) from alanube_emit_outbox
                    where business_id = 'b0000000-0000-0000-0000-00000000000a') = 0,
  'sin 20261116_0004 los e-CF de A siguen sin cola (el bug)');
SQL

echo "== Aplica 20261116_0004 =="
Q -f "$M/20261116_0004_ecf_cron_enqueue_without_queue.sql" >/dev/null
Q -f "$M/20261116_0004_ecf_cron_enqueue_without_queue.sql" >/dev/null   # idempotente

Q <<'SQL'
truncate net.calls;
select private.fn_alanube_retry_stuck_emissions();

select test_assert((select count(*) from alanube_emit_outbox ob
                      join fiscal_documents fd on fd.id = ob.fiscal_document_id
                    where fd.ncf_number in ('E310000000001','E310000000002')
                      and ob.status = 'pending' and ob.attempts = 0) = 2,
  'los 2 e-CF activos de A entraron a la cola');
select test_assert((select ob.settings_id from alanube_emit_outbox ob
                      join fiscal_documents fd on fd.id = ob.fiscal_document_id
                    where fd.ncf_number = 'E310000000001')
                   = (select id from business_alanube_settings
                      where business_id = 'b0000000-0000-0000-0000-00000000000a'),
  'con el settings_id del negocio');
select test_assert(not exists (select 1 from alanube_emit_outbox ob
                      join fiscal_documents fd on fd.id = ob.fiscal_document_id
                    where fd.ncf_number in ('E310000000003','E310000000004','E310000000005','B0200000001')),
  'anulado, viejo (>30 días), ya enviado y papel NO se encolan');
select test_assert(not exists (select 1 from alanube_emit_outbox
                    where business_id in ('b0000000-0000-0000-0000-00000000000b',
                                          'b0000000-0000-0000-0000-00000000000c')),
  'negocio sin activar y negocio physical NO se encolan');
select test_assert((select count(*) from fiscal_document_status_events
                    where source = 'retry_job' and note like '%20261116_0004%') = 2,
  'un evento retry_job por cada encolado');
select test_assert((select count(*) from net.calls) = 0,
  'recién encolados: esperan los 2 minutos, no se mandan en la misma vuelta');

-- Segunda vuelta: no duplica nada.
select private.fn_alanube_retry_stuck_emissions();
select test_assert((select count(*) from alanube_emit_outbox
                    where business_id = 'b0000000-0000-0000-0000-00000000000a') = 2,
  'correrlo otra vez no duplica la cola');
select test_assert((select count(*) from fiscal_document_status_events where source = 'retry_job') = 2,
  'ni los eventos');

-- Pasan 3 minutos: se mandan por id a emit-document (A y D).
update alanube_emit_outbox set created_at = now() - interval '3 minutes', next_attempt_at = now() - interval '3 minutes';
select test_assert(private.fn_alanube_retry_stuck_emissions() = 3, 'la vuelta siguiente manda 3 (2 de A + 1 de D)');
select test_assert((select count(*) from net.calls
                    where url = 'https://example.test/functions/v1/emit-document'
                      and body ? 'fiscal_document_id'
                      and headers->>'Authorization' = 'Bearer llave') = 3,
  'por id, a emit-document, con la llave del cron');
SQL

echo "== Sin pg_net igual encola =="
Q <<'SQL'
insert into businesses(id) values ('b0000000-0000-0000-0000-00000000000e');
insert into fiscal_documents(business_id, ncf_type, ncf_number, is_electronic) values
  ('b0000000-0000-0000-0000-00000000000e', 'E32', 'E320000000077', true);
insert into business_alanube_settings(business_id) values ('b0000000-0000-0000-0000-00000000000e');
alter function net.http_post(text, jsonb, jsonb, jsonb, integer) rename to http_post_off;
select test_assert(private.fn_alanube_retry_stuck_emissions() = 0, 'sin pg_net no manda nada');
select test_assert(exists (select 1 from alanube_emit_outbox
                    where business_id = 'b0000000-0000-0000-0000-00000000000e'),
  'pero el e-CF sin cola sí quedó en la cola');
alter function net.http_post_off(text, jsonb, jsonb, jsonb, integer) rename to http_post;
SQL

echo "== Reversa =="
Q -f "$M/20261116_0004_ecf_cron_enqueue_without_queue_ROLLBACK.sql" >/dev/null
Q <<'SQL'
insert into businesses(id) values ('b0000000-0000-0000-0000-00000000000f');
insert into fiscal_documents(business_id, ncf_type, ncf_number, is_electronic) values
  ('b0000000-0000-0000-0000-00000000000f', 'E32', 'E320000000088', true);
insert into business_alanube_settings(business_id) values ('b0000000-0000-0000-0000-00000000000f');
select private.fn_alanube_retry_stuck_emissions();
select test_assert(not exists (select 1 from alanube_emit_outbox
                    where business_id = 'b0000000-0000-0000-0000-00000000000f'),
  'tras la reversa vuelve a 20261111_0001: no encola sin cola');
select test_assert((select count(*) from alanube_emit_outbox) = 4,
  'lo ya encolado (A x2, D, E) se queda en la cola');
SQL

echo "OK: 20261116_0004 probada"
