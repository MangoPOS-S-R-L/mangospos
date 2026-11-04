#!/usr/bin/env bash
# Postgres local desechable; no toca ninguna base remota.
# Prueba 20261104_0001 (enum con todos los tipos DGII) y 20261104_0002 (nota de
# credito SOLO para credito fiscal B01/E31), sobre la cadena real
# 20260903_0001 -> 20260917_0005, y que el ROLLBACK de 0002 vuelve a 0917_0005.
set -euo pipefail
REPO=$(cd "$(dirname "$0")/../.." && pwd)
M=$REPO/supabase/migrations
PG=${PG_BIN:-/opt/homebrew/opt/postgresql@15/bin}
PORT=${PG_PORT:-55432}
WORK=${1:-$(mktemp -d)}
D=$WORK/pg_credit_note_cf_only
rm -rf "$D"; mkdir -p "$D"
"$PG/initdb" -D "$D/data" -U postgres --auth=trust >/dev/null
"$PG/pg_ctl" -D "$D/data" -o "-p $PORT -c listen_addresses=127.0.0.1 -c unix_socket_directories=''" -l "$D/log" start -w >/dev/null
trap '"$PG/pg_ctl" -D "$D/data" stop -m fast >/dev/null 2>&1' EXIT
Q() { "$PG/psql" -h 127.0.0.1 -p "$PORT" -U postgres -X -q -v ON_ERROR_STOP=1 "$@"; }

# Roles y auth.uid() de Supabase; schema.sql los da por existentes.
Q <<'SQL'
create role anon; create role authenticated; create role service_role;
create schema auth;
create function auth.uid() returns uuid language sql stable as
  $$ select nullif(current_setting('test.uid', true), '')::uuid $$;
SQL

# Esquema del repo: trae ncf_type, ncf_sequences, fiscal_documents y
# generate_ncf reales. Muchos errores esperados (extensiones, storage, etc.).
"$PG/psql" -h 127.0.0.1 -p "$PORT" -U postgres -X -q -v ON_ERROR_STOP=0 \
  -f "$REPO/supabase/schema.sql" >"$D/schema.log" 2>&1 || true

Q <<'SQL'
-- Lo que schema.sql no trae y la funcion usa (columnas de migraciones
-- posteriores y la llave de NCF por negocio de 20260426_0001).
alter table public.fiscal_documents add column if not exists check_id uuid;
alter table public.fiscal_documents add column if not exists alanube_document_id text;
alter table public.fiscal_documents drop constraint if exists fiscal_documents_ncf_number_key;
alter table public.fiscal_documents
  add constraint fiscal_documents_business_id_ncf_number_key unique (business_id, ncf_number);

-- Aislar la logica de la funcion: sin FKs ni triggers de emision/recalculo.
do $$
declare r record;
begin
  for r in select conrelid::regclass as t, conname from pg_constraint
           where contype = 'f'
             and conrelid in ('public.fiscal_documents'::regclass, 'public.ncf_sequences'::regclass)
  loop
    execute format('alter table %s drop constraint %I', r.t, r.conname);
  end loop;
  for r in select tgrelid::regclass as t, tgname from pg_trigger
           where not tgisinternal
             and tgrelid in ('public.fiscal_documents'::regclass, 'public.ncf_sequences'::regclass)
  loop
    execute format('drop trigger %I on %s', r.tgname, r.t);
  end loop;
end $$;

create or replace function public.user_has_business_access(_user_id uuid, _business_id uuid)
returns boolean language sql stable as $$ select true $$;

create function public.test_assert(ok boolean, message text) returns void language plpgsql as $$
begin
  if not coalesce(ok, false) then raise exception 'FAIL: %', message; end if;
  raise notice 'ok: %', message;
end $$;
SQL

Q -f "$M/20260903_0001_credit_note_annulment.sql"
Q -f "$M/20260917_0005_credit_note_only_when_needed.sql"
# Las dos nuevas, dos veces: tienen que ser idempotentes.
Q -f "$M/20261104_0001_ncf_type_all_dgii.sql"
Q -f "$M/20261104_0001_ncf_type_all_dgii.sql"
Q -f "$M/20261104_0002_credit_note_credito_fiscal_only.sql"
Q -f "$M/20261104_0002_credit_note_credito_fiscal_only.sql"

# Fixtures: un negocio, comprobantes anulados de varios tipos.
Q >/dev/null <<'SQL'
create function public.test_doc(p_id uuid, p_type text, p_electronic boolean,
  p_alanube text default 'ALN-1', p_status text default 'cancelled',
  p_ecf_status text default 'accepted', p_business uuid default '00000000-0000-0000-0000-0000000000b1')
returns void language sql as $$
  insert into public.fiscal_documents(id, business_id, ncf_type, ncf_number, customer_name,
    subtotal, itbis_amount, total, is_electronic, ecf_status, status, alanube_document_id)
  values (p_id, p_business, p_type::public.ncf_type, p_type || right(p_id::text, 10), 'Cliente',
    100, 18, 118, p_electronic, p_ecf_status, p_status, case when p_electronic then p_alanube end)
$$;
select test_doc('00000000-0000-0000-0000-000000000031', 'E31', true);
select test_doc('00000000-0000-0000-0000-000000000032', 'E32', true);
select test_doc('00000000-0000-0000-0000-000000000045', 'E45', true);
select test_doc('00000000-0000-0000-0000-000000000b01', 'B01', false);
select test_doc('00000000-0000-0000-0000-000000000b02', 'B02', false);
select test_doc('00000000-0000-0000-0000-000000000b15', 'B15', false);
-- E31 rechazado y E31 nunca enviado: siguen diciendo por que no llevan nota.
select test_doc('00000000-0000-0000-0000-0000000031aa', 'E31', true, p_ecf_status => 'rejected');
select test_doc('00000000-0000-0000-0000-0000000031bb', 'E31', true, p_alanube => null);
SQL

Q <<'SQL'
do $$
declare
  b uuid := '00000000-0000-0000-0000-0000000000b1';
  e31 uuid := '00000000-0000-0000-0000-000000000031';
  e32 uuid := '00000000-0000-0000-0000-000000000032';
  e45 uuid := '00000000-0000-0000-0000-000000000045';
  b01 uuid := '00000000-0000-0000-0000-000000000b01';
  b02 uuid := '00000000-0000-0000-0000-000000000b02';
  b15 uuid := '00000000-0000-0000-0000-000000000b15';
  r jsonb;
  pending uuid[];
  codes text[];
begin
  -- 20261104_0001: el enum trae las dos series completas.
  select array_agg(v order by v) into codes
  from unnest(enum_range(null::public.ncf_type)::text[]) v;
  perform test_assert(codes @> array['B01','B02','B03','B04','B11','B12','B13','B14','B15','B16','B17',
                                     'E31','E32','E33','E34','E41','E43','E44','E45','E46','E47'],
    'enum ncf_type has all 21 DGII codes');
  perform test_assert(array_length(codes, 1) = 21, 'enum has exactly 21 values (no extras)');

  -- Una secuencia de un tipo nuevo se puede guardar.
  insert into public.ncf_sequences(business_id, ncf_type, serie, prefix, range_start, range_end, current_number)
  values (b, 'B11', 'B', 'B11', 1, 100, 0);
  perform test_assert(true, 'ncf_sequences accepts a B11 sequence');

  -- Vista: solo credito fiscal anulado sin nota.
  select array_agg(id) into pending from public.v_fiscal_docs_pending_credit_note;
  perform test_assert(pending @> array[e31, b01], 'view lists cancelled E31 and B01 without note');
  perform test_assert(not (pending && array[e32, e45, b02, b15]), 'view does NOT list E32/E45/B02/B15');
  perform test_assert(not (pending && array['00000000-0000-0000-0000-0000000031aa'::uuid,
                                            '00000000-0000-0000-0000-0000000031bb'::uuid]),
    'view does NOT list rejected or never-sent E31');

  -- Sin credito fiscal: no lleva nota.
  r := fn_issue_credit_note(e32, 'prueba');
  perform test_assert(r->>'status' = 'not_applicable' and r->>'reason' = 'sin_credito_fiscal',
    'E32 accepted+sent -> not_applicable/sin_credito_fiscal: ' || r::text);
  r := fn_issue_credit_note(e45, 'prueba');
  perform test_assert(r->>'reason' = 'sin_credito_fiscal', 'E45 -> sin_credito_fiscal');
  r := fn_issue_credit_note(b02, 'prueba');
  perform test_assert(r->>'status' = 'not_applicable' and r->>'reason' = 'sin_credito_fiscal',
    'B02 -> not_applicable/sin_credito_fiscal: ' || r::text);
  r := fn_issue_credit_note(b15, 'prueba');
  perform test_assert(r->>'reason' = 'sin_credito_fiscal', 'B15 -> sin_credito_fiscal');

  -- Los motivos anteriores mandan sobre el nuevo.
  r := fn_issue_credit_note('00000000-0000-0000-0000-0000000031aa', 'prueba');
  perform test_assert(r->>'reason' = 'rechazado', 'rejected E31 -> rechazado');
  r := fn_issue_credit_note('00000000-0000-0000-0000-0000000031bb', 'prueba');
  perform test_assert(r->>'reason' = 'no_enviado', 'never-sent E31 -> no_enviado');

  -- Credito fiscal sin secuencia de nota: queda pendiente.
  r := fn_issue_credit_note(e31, 'prueba');
  perform test_assert(r->>'status' = 'no_sequence' and r->>'ncf_type' = 'E34',
    'E31 without E34 sequence -> no_sequence: ' || r::text);
  r := fn_issue_credit_note(b01, 'prueba');
  perform test_assert(r->>'status' = 'no_sequence' and r->>'ncf_type' = 'B04',
    'B01 without B04 sequence -> no_sequence');

  -- Con secuencias: se emite y es idempotente.
  insert into public.ncf_sequences(business_id, ncf_type, serie, prefix, range_start, range_end, current_number)
  values (b, 'E34', 'E', 'E34', 1, 100, 0), (b, 'B04', 'B', 'B04', 1, 100, 0);

  r := fn_issue_credit_note(e31, 'devolucion');
  perform test_assert(r->>'status' = 'issued' and r->>'ncf_type' = 'E34'
                      and r->>'ncf_number' = 'E3400000001' and (r->>'is_electronic')::boolean,
    'E31 with E34 sequence -> issued E3400000001: ' || r::text);
  perform test_assert((select total = 118 and related_document_id = e31 and modification_code = 1
                         and modification_reason = 'devolucion' and status = 'active'
                       from fiscal_documents where id = (r->>'credit_note_id')::uuid),
    'E34 copies exact total, links original, code 1, reason');
  perform test_assert((select related_document_id = (r->>'credit_note_id')::uuid and status = 'cancelled'
                       from fiscal_documents where id = e31),
    'original E31 points to its note');
  r := fn_issue_credit_note(e31, 'devolucion');
  perform test_assert(r->>'status' = 'already_issued', 'second call on E31 -> already_issued');

  r := fn_issue_credit_note(b01, 'devolucion');
  perform test_assert(r->>'status' = 'issued' and r->>'ncf_type' = 'B04'
                      and not (r->>'is_electronic')::boolean,
    'B01 with B04 sequence -> issued B04: ' || r::text);
  r := fn_issue_credit_note(b01, 'devolucion');
  perform test_assert(r->>'status' = 'already_issued', 'second call on B01 -> already_issued');

  -- Una nota no se anula con otra nota.
  r := fn_issue_credit_note((select id from fiscal_documents where ncf_type::text = 'E34' limit 1));
  perform test_assert(r->>'reason' = 'es_nota', 'credit note itself -> es_nota');

  select array_agg(id) into pending from public.v_fiscal_docs_pending_credit_note;
  perform test_assert(pending is null, 'view empty once E31/B01 have their notes');

  perform test_assert((select count(*) from fiscal_documents where ncf_type::text in ('E34','B04')) = 2,
    'exactly 2 notes issued in total');
end $$;
SQL

# ROLLBACK de 0002: vuelve a 0917_0005 (B02 -> papel_sin_credito_fiscal, E32 pide E34).
Q -f "$M/20261104_0002_credit_note_credito_fiscal_only_ROLLBACK.sql"
Q -f "$M/20261104_0001_ncf_type_all_dgii_ROLLBACK.sql" >/dev/null
Q <<'SQL'
do $$
declare
  r jsonb;
  pending uuid[];
begin
  r := fn_issue_credit_note('00000000-0000-0000-0000-000000000b02');
  perform test_assert(r->>'reason' = 'papel_sin_credito_fiscal',
    'after ROLLBACK: B02 -> papel_sin_credito_fiscal: ' || r::text);
  r := fn_issue_credit_note('00000000-0000-0000-0000-000000000032');
  perform test_assert(r->>'status' = 'issued' and r->>'ncf_type' = 'E34',
    'after ROLLBACK: accepted E32 gets an E34 again: ' || r::text);
  select array_agg(id) into pending from public.v_fiscal_docs_pending_credit_note;
  perform test_assert(pending @> array['00000000-0000-0000-0000-000000000045'::uuid],
    'after ROLLBACK: view lists cancelled E45 again');
  perform test_assert(not (pending && array['00000000-0000-0000-0000-000000000b15'::uuid]),
    'after ROLLBACK: view still skips B15 (paper non-B01)');
end $$;
SQL

echo "credit_note_credito_fiscal_only_local_test: OK"
