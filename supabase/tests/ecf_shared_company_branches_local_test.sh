#!/usr/bin/env bash
# Postgres local desechable; no toca ninguna base remota.
# Prueba 20261116_0001: dos sucursales con el mismo RNC comparten la empresa de
# Alanube, y el candado de rangos e-NCF entre ellas.
set -euo pipefail
REPO=$(cd "$(dirname "$0")/../.." && pwd)
M=$REPO/supabase/migrations
PG=${PG_BIN:-/opt/homebrew/opt/postgresql@15/bin}
PORT=${PG_PORT:-55461}
WORK=${1:-$(mktemp -d)}
D=$WORK/pg_ecf_shared_company
rm -rf "$D"; mkdir -p "$D"
"$PG/initdb" -D "$D/data" -U postgres --auth=trust >/dev/null
"$PG/pg_ctl" -D "$D/data" -o "-p $PORT -c listen_addresses=127.0.0.1 -c unix_socket_directories=''" -l "$D/log" start -w >/dev/null
trap '"$PG/pg_ctl" -D "$D/data" stop -m fast >/dev/null 2>&1' EXIT
Q() { "$PG/psql" -h 127.0.0.1 -p "$PORT" -U postgres -X -q -v ON_ERROR_STOP=1 "$@"; }

# Esquema mínimo, con los UNIQUE como en prod.
Q <<'SQL'
create role anon; create role authenticated; create role service_role;
create type public.ncf_type as enum ('B01','B02','B14','B15','B16','E31','E32','E33','E34','E44','E45');
create table public.businesses(id uuid primary key, business_name text, branch_name text);
create table public.fiscal_settings(business_id uuid primary key references businesses(id), rnc text);
create table public.business_alanube_settings(
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references businesses(id),
  alanube_company_id text unique not null,
  environment text not null default 'production',
  mode text not null default 'hybrid',
  unique (business_id, environment)
);
create table public.ecf_onboarding(
  id uuid primary key default gen_random_uuid(),
  business_id uuid references businesses(id),
  external_request_id uuid,
  alanube_company_id text unique
);
create table public.ncf_sequences(
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references businesses(id),
  ncf_type public.ncf_type not null,
  serie text not null,
  prefix text not null,
  range_start bigint not null,
  range_end bigint not null,
  current_number bigint not null,
  expiration_date date,
  authorized_by text,
  is_active boolean default true,
  device_id text,
  created_at timestamptz default now(),
  unique (business_id, ncf_type, serie)
);
create table public.fiscal_documents(
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references businesses(id),
  ncf_type public.ncf_type not null,
  ncf_number text not null,
  status text default 'active',
  unique (business_id, ncf_number)
);
create function public.test_assert(ok boolean, message text) returns void language plpgsql as $$
begin
  if not coalesce(ok,false) then raise exception 'FAIL: %',message; end if;
  raise notice 'ok: %',message;
end $$;

-- A y B: sucursales del RNC 132969979 (B lo guardó con guiones). C: otro RNC.
insert into businesses values
  ('00000000-0000-0000-0000-0000000000a1', 'PIZZERIA', 'Centro'),
  ('00000000-0000-0000-0000-0000000000b1', 'PIZZERIA', 'Naco'),
  ('00000000-0000-0000-0000-0000000000c1', 'OTRO', null),
  ('00000000-0000-0000-0000-0000000000d1', 'SIN RNC', null);
insert into fiscal_settings values
  ('00000000-0000-0000-0000-0000000000a1', '132969979'),
  ('00000000-0000-0000-0000-0000000000b1', '132-96997-9'),
  ('00000000-0000-0000-0000-0000000000c1', '101010101'),
  ('00000000-0000-0000-0000-0000000000d1', null);
insert into business_alanube_settings(business_id, alanube_company_id)
  values ('00000000-0000-0000-0000-0000000000a1', 'ULID-PIZZA');
insert into ecf_onboarding(business_id, alanube_company_id)
  values ('00000000-0000-0000-0000-0000000000a1', 'ULID-PIZZA');
-- A ya emite: E32 1–5000, va por el 120 (emitidos 1..120).
insert into ncf_sequences(business_id, ncf_type, serie, prefix, range_start, range_end, current_number)
  values ('00000000-0000-0000-0000-0000000000a1', 'E32', 'E', 'E32', 1, 5000, 120);
insert into fiscal_documents(business_id, ncf_type, ncf_number)
  select '00000000-0000-0000-0000-0000000000a1', 'E32', 'E32' || lpad(g::text, 10, '0')
  from generate_series(1, 120) g;
SQL

# Dos veces: idempotente.
Q -f "$M/20261116_0001_ecf_shared_company_branches.sql"
Q -f "$M/20261116_0001_ecf_shared_company_branches.sql"

Q <<'SQL'
do $$
declare
  a uuid := '00000000-0000-0000-0000-0000000000a1';
  b uuid := '00000000-0000-0000-0000-0000000000b1';
  c uuid := '00000000-0000-0000-0000-0000000000c1';
  d uuid := '00000000-0000-0000-0000-0000000000d1';
  failed boolean;
  msg text;
  sid uuid;
begin
  -- 1. Los UNIQUE ya no están; los índices normales sí.
  perform test_assert(not exists (
      select 1 from pg_constraint where contype = 'u'
        and conrelid in ('business_alanube_settings'::regclass, 'ecf_onboarding'::regclass)
        and conname like '%alanube_company_id%'),
    'UNIQUE on alanube_company_id removed from both tables');
  perform test_assert(to_regclass('public.idx_business_alanube_settings_company') is not null
      and to_regclass('public.idx_ecf_onboarding_company') is not null,
    'plain lookup indexes exist');
  perform test_assert(exists (select 1 from pg_constraint
      where conrelid = 'business_alanube_settings'::regclass and contype = 'u'),
    'UNIQUE (business_id, environment) is kept');

  -- 2. La segunda sucursal vincula la misma empresa.
  insert into business_alanube_settings(business_id, alanube_company_id) values (b, 'ULID-PIZZA');
  insert into ecf_onboarding(business_id, alanube_company_id) values (b, 'ULID-PIZZA');
  perform test_assert((select count(*) from business_alanube_settings where alanube_company_id = 'ULID-PIZZA') = 2,
    'two branches share the Alanube company');

  -- 3. B carga el MISMO rango que A, al estilo POS (desde 1, último 0) → bloqueado.
  failed := false;
  begin
    insert into ncf_sequences(business_id, ncf_type, serie, prefix, range_start, range_end, current_number)
      values (b, 'E32', 'E', 'E32', 1, 5000, 0);
  exception when exclusion_violation then failed := true; get stacked diagnostics msg = message_text; end;
  perform test_assert(failed, 'same E32 range in sibling branch is rejected');
  perform test_assert(msg like '%«PIZZERIA — Centro»%' and msg like '%121–5000%', 'message names the branch and its pending range: ' || msg);

  -- 4. B con su propio tramo (5001–10000), cargado como en el panel → pasa.
  insert into ncf_sequences(business_id, ncf_type, serie, prefix, range_start, range_end, current_number)
    values (b, 'E32', 'E', 'E32', 5001, 10000, 5000) returning id into sid;
  perform test_assert(sid is not null, 'disjoint sub-range in sibling branch is accepted (panel style)');

  -- 5. Lo mismo al estilo POS: desde 1 con «último usado» 5000 → pasa
  --    (por emitir 5001–10000, no se cruza con 121–5000 de A).
  update ncf_sequences set range_start = 1, range_end = 10000, current_number = 5000 where id = sid;
  perform test_assert(true, 'POS-style save (start 1, last used 5000) is accepted');

  -- 6. B baja su «último usado» a 3000 → por emitir 3001–10000 se cruza con A.
  failed := false;
  begin
    update ncf_sequences set range_start = 1, range_end = 10000, current_number = 3000 where id = sid;
  exception when exclusion_violation then failed := true; end;
  perform test_assert(failed, 'lowering last-used into the sibling range is rejected (POS re-save)');

  -- 7. A amplía su rango hasta 6000 → se cruza con 5001–10000 de B.
  failed := false;
  begin
    update ncf_sequences set range_end = 6000 where business_id = a and ncf_type = 'E32';
  exception when exclusion_violation then failed := true; end;
  perform test_assert(failed, 'extending a branch range into the sibling one is rejected');

  -- 8. Cobrar (subir current_number) no dispara el candado, aunque haya cruce viejo.
  alter table ncf_sequences disable trigger tg_ncf_sequences_e_branch_overlap;
  update ncf_sequences set range_end = 6000 where business_id = a and ncf_type = 'E32';  -- cruce viejo
  alter table ncf_sequences enable trigger tg_ncf_sequences_e_branch_overlap;
  update ncf_sequences set current_number = current_number + 1 where business_id = a and ncf_type = 'E32';
  perform test_assert((select current_number from ncf_sequences where business_id = a and ncf_type = 'E32') = 121,
    'sale (current_number bump only) never fires the check');
  update ncf_sequences set current_number = 120 where business_id = a and ncf_type = 'E32';
  alter table ncf_sequences disable trigger tg_ncf_sequences_e_branch_overlap;
  update ncf_sequences set range_end = 5000 where business_id = a and ncf_type = 'E32';
  alter table ncf_sequences enable trigger tg_ncf_sequences_e_branch_overlap;

  -- 9. A desactiva su serie; B intenta tomar 100–10000 → choca con E320000000100 ya emitido por A.
  update ncf_sequences set is_active = false where business_id = a and ncf_type = 'E32';
  failed := false;
  begin
    update ncf_sequences set range_start = 100, current_number = 99 where id = sid;
  exception when exclusion_violation then failed := true; get stacked diagnostics msg = message_text; end;
  perform test_assert(failed and msg like '%E320000000100%', 'range over numbers the sibling already issued is rejected: ' || coalesce(msg, ''));

  -- 10. Con A inactiva, B puede empezar justo después de lo emitido (121).
  update ncf_sequences set range_start = 121, current_number = 120 where id = sid;
  perform test_assert(true, 'range right after the sibling issued numbers is accepted');
  -- Reactivar A (por emitir 121–5000) la cruzaría con B (121–10000).
  failed := false;
  begin
    update ncf_sequences set is_active = true where business_id = a and ncf_type = 'E32';
  exception when exclusion_violation then failed := true; end;
  perform test_assert(failed, 're-activating a series that now overlaps the sibling is rejected');
  update ncf_sequences set range_start = 5001, current_number = 5000 where id = sid;
  update ncf_sequences set is_active = true where business_id = a and ncf_type = 'E32';
  perform test_assert(true, 'after splitting again, A can be re-activated');

  -- 11. Otro tipo (E31) con el mismo rango: tipos distintos no chocan.
  insert into ncf_sequences(business_id, ncf_type, serie, prefix, range_start, range_end, current_number)
    values (a, 'E31', 'E', 'E31', 1, 1000, 0);
  insert into ncf_sequences(business_id, ncf_type, serie, prefix, range_start, range_end, current_number)
    values (c, 'E31', 'E', 'E31', 1, 1000, 0);
  perform test_assert(true, 'same range in a business with another RNC is accepted');
  failed := false;
  begin
    insert into ncf_sequences(business_id, ncf_type, serie, prefix, range_start, range_end, current_number)
      values (b, 'E31', 'E', 'E31', 500, 2000, 499);
  exception when exclusion_violation then failed := true; end;
  perform test_assert(failed, 'E31 overlap between siblings is rejected too');

  -- 12. Serie B (papel) no se toca; series por dispositivo del MISMO negocio no se comparan.
  insert into ncf_sequences(business_id, ncf_type, serie, prefix, range_start, range_end, current_number)
    values (b, 'B02', 'B', 'B02', 1, 5000, 0), (a, 'B02', 'B', 'B02', 1, 5000, 0);
  insert into ncf_sequences(business_id, ncf_type, serie, prefix, range_start, range_end, current_number, device_id)
    values (a, 'E32', 'D1', 'E32', 4001, 5000, 4000, 'dev-1');
  perform test_assert(true, 'paper series and same-business device series are not checked');

  -- 13. Sin RNC, inactiva o agotada: no se revisa.
  insert into ncf_sequences(business_id, ncf_type, serie, prefix, range_start, range_end, current_number)
    values (d, 'E32', 'E', 'E32', 1, 5000, 0);
  insert into ncf_sequences(business_id, ncf_type, serie, prefix, range_start, range_end, current_number, is_active)
    values (b, 'E34', 'E', 'E34', 1, 10, 0, false);
  insert into ncf_sequences(business_id, ncf_type, serie, prefix, range_start, range_end, current_number)
    values (b, 'E33', 'E', 'E33', 1, 10, 10);
  perform test_assert(true, 'no RNC / inactive / exhausted series are skipped');
end $$;
SQL

# Rollback: con dos sucursales compartiendo, vuelve a poner el UNIQUE → falla
# entero (no deja a medias).
set +e
Q -f "$M/20261116_0001_ecf_shared_company_branches_ROLLBACK.sql" 2>"$D/rollback.err"
RC=$?
set -e
[ $RC -ne 0 ] && grep -q "could not create unique index" "$D/rollback.err" || { echo "FAIL: rollback with shared company should fail"; cat "$D/rollback.err"; exit 1; }
Q -c "select test_assert(exists (select 1 from pg_trigger where tgname = 'tg_ncf_sequences_e_branch_overlap'), 'failed rollback leaves everything as it was')"

# Sin compartir, el rollback deja todo como antes.
Q -c "delete from business_alanube_settings where business_id = '00000000-0000-0000-0000-0000000000b1'; delete from ecf_onboarding where business_id = '00000000-0000-0000-0000-0000000000b1';"
Q -f "$M/20261116_0001_ecf_shared_company_branches_ROLLBACK.sql"
Q <<'SQL'
select test_assert(not exists (select 1 from pg_trigger where tgname = 'tg_ncf_sequences_e_branch_overlap'), 'rollback drops the trigger');
select test_assert(exists (select 1 from pg_constraint where conname = 'business_alanube_settings_alanube_company_id_key')
   and exists (select 1 from pg_constraint where conname = 'ecf_onboarding_alanube_company_id_key'), 'rollback restores both UNIQUE');
SQL
echo "ALL OK"
