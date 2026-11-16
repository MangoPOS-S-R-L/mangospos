#!/usr/bin/env bash
# Postgres 15 desechable; no toca ninguna base remota ni Alanube.
# Prueba 20261116_0005: columna ecf_status_checked_at y cron que llama a
# ecf-status-sync solo cuando hay e-CF en 'sent' hace más de 15 minutos.
# net.http_post falso que solo anota la llamada.
set -euo pipefail
REPO=$(cd "$(dirname "$0")/../.." && pwd)
M=$REPO/supabase/migrations
PG=${PG_BIN:-/opt/homebrew/opt/postgresql@15/bin}
PORT=${PG_PORT:-55477}
WORK=${1:-$(mktemp -d)}
D=$WORK/pg_ecf_status_sync
mkdir -p "$D"
"$PG/initdb" -D "$D/data" -U postgres --auth=trust >/dev/null
"$PG/pg_ctl" -D "$D/data" -o "-p $PORT -c listen_addresses=127.0.0.1 -c unix_socket_directories=''" -l "$D/log" start -w >/dev/null
trap '"$PG/pg_ctl" -D "$D/data" stop -m fast >/dev/null 2>&1' EXIT
Q() { "$PG/psql" -h 127.0.0.1 -p "$PORT" -U postgres -X -q -v ON_ERROR_STOP=1 "$@"; }

Q <<'SQL'
create role anon; create role authenticated; create role service_role;
create schema private;
create schema net;
create table net.calls(id bigserial primary key, url text, body jsonb, headers jsonb, timeout int);
create function net.http_post(url text, body jsonb, params jsonb, headers jsonb, timeout_milliseconds integer)
returns bigint language sql as $$
  insert into net.calls(url, body, headers, timeout) values (url, body, headers, timeout_milliseconds) returning id
$$;
create table private.azul_cron_config(id boolean primary key default true, functions_base_url text, service_role_key text);
insert into private.azul_cron_config values (true, 'https://example.test/functions/v1', 'llave');
create table public.fiscal_documents(id uuid primary key default gen_random_uuid(),
  business_id uuid not null default gen_random_uuid(), ncf_number text, is_electronic boolean,
  ecf_status text default 'pending', status text default 'active', alanube_document_id text,
  submitted_at timestamptz, issued_at timestamptz default now());
create function public.test_assert(ok boolean, message text) returns void language plpgsql as $$
begin
  if not coalesce(ok, false) then raise exception 'FAIL: %', message; end if;
  raise notice 'ok: %', message;
end $$;
-- Recién enviado (5 min), viejo (60 días), aceptado y de papel: ninguno se consulta.
insert into fiscal_documents(ncf_number, is_electronic, ecf_status, alanube_document_id, submitted_at, issued_at) values
  ('E320000000001', true,  'sent',     '01A', now() - interval '5 minutes', now()),
  ('E320000000002', true,  'sent',     '01B', now() - interval '60 days',   now() - interval '60 days'),
  ('E320000000003', true,  'accepted', '01C', now() - interval '1 day',     now() - interval '1 day'),
  ('B0200000001',   false, 'sent',     null,  now() - interval '1 day',     now() - interval '1 day');
SQL

Q -f "$M/20261116_0005_ecf_status_sync_cron.sql" >/dev/null 2>&1
Q -f "$M/20261116_0005_ecf_status_sync_cron.sql" >/dev/null 2>&1   # idempotente

Q <<'SQL'
select test_assert(exists (select 1 from information_schema.columns
                    where table_name = 'fiscal_documents' and column_name = 'ecf_status_checked_at'
                      and data_type = 'timestamp with time zone' and is_nullable = 'YES'),
  'columna ecf_status_checked_at nula, timestamptz');
select test_assert(private.fn_alanube_status_sync() = 0, 'sin e-CF en sent hace >15 min: no llama');
select test_assert((select count(*) from net.calls) = 0, 'ninguna llamada');

-- Uno como los 20 de 007: en sent desde hace días.
insert into fiscal_documents(ncf_number, is_electronic, ecf_status, alanube_document_id, submitted_at, issued_at)
values ('E320000000020', true, 'sent', '01M6H0DA7BYCJK00A6P8MK6YJ2', now() - interval '13 days', now() - interval '13 days');
select test_assert(private.fn_alanube_status_sync() = 1, 'con uno varado: llama una vez');
select test_assert((select count(*) from net.calls
                    where url = 'https://example.test/functions/v1/ecf-status-sync'
                      and body = '{}'::jsonb
                      and headers->>'Authorization' = 'Bearer llave'
                      and timeout = 55000) = 1,
  'POST {} a ecf-status-sync con la llave service_role');

update private.azul_cron_config set service_role_key = null;
select test_assert(private.fn_alanube_status_sync() = 0, 'sin configuración no llama');
update private.azul_cron_config set service_role_key = 'llave';
SQL

Q -f "$M/20261116_0005_ecf_status_sync_cron_ROLLBACK.sql" >/dev/null 2>&1
Q <<'SQL'
select test_assert(to_regprocedure('private.fn_alanube_status_sync()') is null, 'la reversa quita la función');
select test_assert(exists (select 1 from information_schema.columns
                    where table_name = 'fiscal_documents' and column_name = 'ecf_status_checked_at'),
  'y deja la columna');
SQL

echo "OK: 20261116_0005 probada"
