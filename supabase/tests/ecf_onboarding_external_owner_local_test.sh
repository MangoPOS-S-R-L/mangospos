#!/usr/bin/env bash
# Postgres local desechable; no toca ninguna base remota.
# Prueba 20261101_0002: el alta e-CF y el set de pruebas con dos dueños
# (negocio de MangoPOS o solicitud de otra app), sin romper a los negocios.
set -euo pipefail
REPO=$(cd "$(dirname "$0")/../.." && pwd)
M=$REPO/supabase/migrations
PG=${PG_BIN:-/opt/homebrew/opt/postgresql@15/bin}
PORT=${PG_PORT:-55453}
WORK=${1:-$(mktemp -d)}
D=$WORK/pg_ecf_external_owner
mkdir -p "$D"
"$PG/initdb" -D "$D/data" -U postgres --auth=trust >/dev/null
"$PG/pg_ctl" -D "$D/data" -o "-p $PORT -c listen_addresses=127.0.0.1 -c unix_socket_directories=''" -l "$D/log" start -w >/dev/null
trap '"$PG/pg_ctl" -D "$D/data" stop -m fast >/dev/null 2>&1' EXIT
Q() { "$PG/psql" -h 127.0.0.1 -p "$PORT" -U postgres -X -q -v ON_ERROR_STOP=1 "$@"; }

Q <<'SQL'
create role anon; create role authenticated; create role service_role;
create table public.businesses(id uuid primary key);
create table public.external_ecf_requests(id uuid primary key);
create table public.ecf_onboarding(
  business_id uuid primary key references public.businesses(id) on delete cascade,
  rnc text,
  alanube_company_id text unique,
  updated_by uuid
);
create function public.test_assert(ok boolean, message text) returns void language plpgsql as $$
begin
  if not coalesce(ok,false) then raise exception 'FAIL: %',message; end if;
  raise notice 'ok: %',message;
end $$;
insert into businesses values ('00000000-0000-0000-0000-0000000000b1');
insert into external_ecf_requests values ('00000000-0000-0000-0000-0000000000e1');
insert into ecf_onboarding(business_id, rnc, alanube_company_id) values ('00000000-0000-0000-0000-0000000000b1', '131831151', 'ULID-B1');
SQL
Q -f "$M/20261008_0003_ecf_test_set.sql"
Q -f "$M/20261009_0002_ecf_test_set_approvals.sql"
Q -f "$M/20261009_0003_ecf_simulation_set.sql"
Q -f "$M/20261009_0006_ecf_test_set_atomic_replace.sql"
Q <<'SQL'
create function public.test_case(pos int, encf text, via text default 'ecf', issuer text default null)
returns jsonb language sql as $$
  select jsonb_build_object('position', pos, 'case_id', encf, 'ecf_type', substr(encf, 2, 2), 'encf', encf,
    'total', 100, 'via', via, 'modifies', null, 'fields', '[["eNCF","x"]]'::jsonb, 'summary_fields', null,
    'issuer_rnc', issuer)
$$;
-- Un set del negocio cargado antes de la migración.
select fn_ecf_replace_test_set_cases('00000000-0000-0000-0000-0000000000b1', 'ecf',
  jsonb_build_array(test_case(1,'E310000000001')));
SQL
Q -f "$M/20261101_0002_ecf_onboarding_external_owner.sql"
Q -f "$M/20261101_0002_ecf_onboarding_external_owner.sql"

Q <<'SQL'
do $$
declare
  b uuid := '00000000-0000-0000-0000-0000000000b1';
  e uuid := '00000000-0000-0000-0000-0000000000e1';
  n integer;
  failed boolean;
begin
  perform test_assert((select id is not null and rnc = '131831151' from ecf_onboarding where business_id = b),
    'existing business row keeps its data and gets an id');
  perform test_assert((select a.attname from pg_constraint c
      join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
      where c.conrelid = 'public.ecf_onboarding'::regclass and c.contype = 'p') = 'id',
    'primary key is id (migration applied twice)');
  perform test_assert((select count(*) from ecf_test_set_cases where business_id = b) = 1,
    'test cases loaded before the migration are kept');

  -- Un dueño, siempre exactamente uno.
  failed := false;
  begin insert into ecf_onboarding(business_id, external_request_id) values (null, null);
  exception when check_violation then failed := true; end;
  perform test_assert(failed, 'onboarding without owner is rejected');
  failed := false;
  begin insert into ecf_onboarding(business_id, external_request_id) values (b, e);
  exception when check_violation then failed := true; end;
  perform test_assert(failed, 'onboarding with two owners is rejected');
  failed := false;
  begin insert into ecf_onboarding(business_id) values (b);
  exception when unique_violation then failed := true; end;
  perform test_assert(failed, 'a business still has a single onboarding row');

  insert into ecf_onboarding(external_request_id, rnc) values (e, '131831151');
  failed := false;
  begin insert into ecf_onboarding(external_request_id) values (e);
  exception when unique_violation then failed := true; end;
  perform test_assert(failed, 'an external request has a single onboarding row');
  failed := false;
  begin update ecf_onboarding set alanube_company_id = 'ULID-B1' where external_request_id = e;
  exception when unique_violation then failed := true; end;
  perform test_assert(failed, 'an Alanube company cannot belong to a business and an external request');

  -- Llamada como la manda la versión anterior de ecf-onboarding (sin p_external_request_id).
  n := fn_ecf_replace_test_set_cases(p_business_id => b, p_kind => 'ecf',
    p_cases => jsonb_build_array(test_case(1,'E310000000001'), test_case(2,'E310000000002')));
  perform test_assert(n = 2, 'old call signature still replaces the business set');

  -- Mismo e-NCF en otro dueño: cada set es de su dueño.
  n := fn_ecf_replace_test_set_cases(p_business_id => null, p_kind => 'ecf',
    p_cases => jsonb_build_array(test_case(1,'E310000000001')), p_external_request_id => e);
  perform test_assert(n = 1, 'external request gets its own set');
  perform test_assert((select count(*) from ecf_test_set_cases where business_id = b and kind = 'ecf') = 2,
    'replacing the external set leaves the business set alone');

  failed := false;
  begin
    perform fn_ecf_replace_test_set_cases(null, 'ecf',
      jsonb_build_array(test_case(1,'E310000000009'), test_case(2,'E310000000009')), e);
  exception when unique_violation then failed := true; end;
  perform test_assert(failed, 'duplicate e-NCF in an external set is rejected');
  perform test_assert((select array_agg(encf) from ecf_test_set_cases where external_request_id = e)
    = array['E310000000001'], 'failed external import keeps the previous set');

  n := fn_ecf_replace_test_set_cases(null, 'acecf', jsonb_build_array(
    test_case(1,'E310000000006','acecf','131880681'), test_case(2,'E310000000006','acecf','101555555')), e);
  perform test_assert(n = 2, 'external approvals: same e-NCF from two issuers');
  failed := false;
  begin
    perform fn_ecf_replace_test_set_cases(null, 'acecf', jsonb_build_array(
      test_case(1,'E310000000007','acecf','131880681'), test_case(2,'E310000000007','acecf','131880681')), e);
  exception when unique_violation then failed := true; end;
  perform test_assert(failed, 'external approvals: same issuer and e-NCF twice is rejected');

  failed := false;
  begin perform fn_ecf_replace_test_set_cases(b, 'ecf', '[]'::jsonb, e);
  exception when others then failed := sqlerrm = 'OWNER_AND_KIND_REQUIRED'; end;
  perform test_assert(failed, 'replace with two owners is rejected');

  -- Simulación de la empresa externa: reserva en SU fila.
  perform fn_ecf_replace_simulation_set(null, null, '{}'::jsonb, '{"31": 5}'::jsonb,
    jsonb_build_array(test_case(1,'E310000000005')), e);
  perform test_assert((select simulation_sequences from ecf_onboarding where external_request_id = e) = '{"31": 5}'::jsonb
    and (select simulation_sequences = '{}'::jsonb from ecf_onboarding where business_id = b),
    'external simulation reserves numbers on its own row only');
  perform test_assert((select count(*) from ecf_test_set_cases where external_request_id = e and kind = 'sim') = 1
    and (select count(*) from ecf_test_set_cases where business_id = b and kind = 'sim') = 0,
    'external simulation cases belong to the external request');
  failed := false;
  begin
    perform fn_ecf_replace_simulation_set(null, null, '{}'::jsonb, '{"31": 5}'::jsonb, '[]'::jsonb, e);
  exception when others then failed := sqlerrm = 'SIMULATION_CONFLICT'; end;
  perform test_assert(failed, 'stale external simulation aborts with SIMULATION_CONFLICT');

  -- La del negocio, como antes.
  perform fn_ecf_replace_simulation_set(b, null, '{}'::jsonb, '{"31": 12}'::jsonb,
    jsonb_build_array(test_case(1,'E310000000012')));
  perform test_assert((select simulation_sequences from ecf_onboarding where business_id = b) = '{"31": 12}'::jsonb
    and (select simulation_sequences from ecf_onboarding where external_request_id = e) = '{"31": 5}'::jsonb,
    'business simulation keeps working and does not touch the external row');
end $$;

do $$ begin
  perform test_assert(not has_function_privilege('authenticated', 'public.fn_ecf_replace_test_set_cases(uuid,text,jsonb,uuid)', 'execute')
    and not has_function_privilege('anon', 'public.fn_ecf_replace_simulation_set(uuid,uuid,jsonb,jsonb,jsonb,uuid)', 'execute')
    and has_function_privilege('service_role', 'public.fn_ecf_replace_simulation_set(uuid,uuid,jsonb,jsonb,jsonb,uuid)', 'execute'),
    'only service_role can replace test sets');
  perform test_assert(to_regprocedure('public.fn_ecf_replace_test_set_cases(uuid,text,jsonb)') is null,
    'no ambiguous overload left behind');
end $$;

-- Borrar la solicitud se lleva su alta y sus casos.
delete from external_ecf_requests where id = '00000000-0000-0000-0000-0000000000e1';
do $$ begin
  perform test_assert(not exists (select 1 from ecf_onboarding where external_request_id is not null)
    and not exists (select 1 from ecf_test_set_cases where external_request_id is not null),
    'deleting the external request cascades');
end $$;
insert into external_ecf_requests values ('00000000-0000-0000-0000-0000000000e2');
insert into ecf_onboarding(external_request_id) values ('00000000-0000-0000-0000-0000000000e2');
SQL

Q -f "$M/20261101_0002_ecf_onboarding_external_owner_ROLLBACK.sql"
Q <<'SQL'
do $$ begin
  perform test_assert((select a.attname from pg_constraint c
      join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
      where c.conrelid = 'public.ecf_onboarding'::regclass and c.contype = 'p') = 'business_id'
    and not exists (select 1 from information_schema.columns
      where table_name in ('ecf_onboarding','ecf_test_set_cases') and column_name = 'external_request_id')
    and to_regprocedure('public.fn_ecf_replace_test_set_cases(uuid,text,jsonb)') is not null
    and to_regprocedure('public.fn_ecf_replace_simulation_set(uuid,uuid,jsonb,jsonb,jsonb)') is not null,
    'rollback restores the business-only schema');
  perform test_assert((select count(*) from ecf_onboarding) = 1
    and (select count(*) from ecf_test_set_cases where kind = 'ecf') = 2,
    'rollback keeps the business data');
end $$;
SQL
Q -f "$M/20261101_0002_ecf_onboarding_external_owner.sql"
echo "ECF onboarding external owner: OK"
