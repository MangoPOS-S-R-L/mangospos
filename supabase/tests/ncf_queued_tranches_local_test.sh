#!/usr/bin/env bash
# Postgres local desechable; no toca ninguna base remota.
# Prueba 20261116_0007: tramos e-NCF en cola (generate_ncf pasa solo al
# siguiente), el candado contra tramos en cola y el reparto entre sucursales.
set -euo pipefail
REPO=$(cd "$(dirname "$0")/../.." && pwd)
M=$REPO/supabase/migrations
PRE=$REPO/scripts/diagnostics/precheck_tramos_ncf_20261116.sql
PG=${PG_BIN:-/opt/homebrew/opt/postgresql@15/bin}
PORT=${PG_PORT:-55467}
WORK=${1:-$(mktemp -d)}
D=$WORK/pg_ncf_tranches
rm -rf "$D"; mkdir -p "$D"
"$PG/initdb" -D "$D/data" -U postgres --auth=trust >/dev/null
"$PG/pg_ctl" -D "$D/data" -o "-p $PORT -c listen_addresses=127.0.0.1 -c unix_socket_directories=''" -l "$D/log" start -w >/dev/null
trap '"$PG/pg_ctl" -D "$D/data" stop -m fast >/dev/null 2>&1' EXIT
Q() { "$PG/psql" -h 127.0.0.1 -p "$PORT" -U postgres -X -q -v ON_ERROR_STOP=1 "$@"; }
fp() { Q -At -c "select md5(prosrc) from pg_proc where proname = '$1'"; }

# Esquema mínimo como en prod.
Q <<'SQL'
create role anon; create role authenticated; create role service_role;
create type public.ncf_type as enum ('B01','B02','B14','B15','B16','E31','E32','E33','E34','E44','E45');
create table public.businesses(id uuid primary key, business_name text not null, branch_name text,
  status text not null default 'active');
create table public.fiscal_settings(business_id uuid primary key references businesses(id), rnc text,
  ecf_enabled boolean default false);
create table public.business_alanube_settings(
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references businesses(id),
  alanube_company_id text unique not null,
  environment text not null default 'production',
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
  device_id uuid,
  created_at timestamptz default now(),
  unique (business_id, ncf_type, serie)
);
create table public.fiscal_documents(
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references businesses(id),
  ncf_type public.ncf_type not null,
  ncf_number text not null,
  status text default 'active',
  issued_at timestamptz default now(),
  unique (business_id, ncf_number)
);
create function public.test_assert(ok boolean, message text) returns void language plpgsql as $$
begin
  if not coalesce(ok,false) then raise exception 'FAIL: %',message; end if;
  raise notice 'ok: %',message;
end $$;

-- A, B, C: el mismo RNC (B con guiones). D: otro RNC.
insert into businesses(id, business_name, branch_name) values
  ('00000000-0000-0000-0000-0000000000a1', 'LA COCINA', 'Agora'),
  ('00000000-0000-0000-0000-0000000000b1', 'LA COCINA', 'Centro'),
  ('00000000-0000-0000-0000-0000000000c1', 'LA COCINA', 'Norte'),
  ('00000000-0000-0000-0000-0000000000d1', 'OTRO', null);
insert into fiscal_settings values
  ('00000000-0000-0000-0000-0000000000a1', '133788993', true),
  ('00000000-0000-0000-0000-0000000000b1', '1-33-78899-3', true),
  ('00000000-0000-0000-0000-0000000000c1', '133788993', false),
  ('00000000-0000-0000-0000-0000000000d1', '101010101', true);
SQL

# Como prod hoy: el generate_ncf vivo (el mismo texto que restaura la reversa;
# huella f0ab85c7…) + 20261116_0001.
Q <<SQL
begin;
$(awk '/^CREATE OR REPLACE FUNCTION public.generate_ncf/,/^\$function\$;/' "$M/20261116_0007_ncf_queued_tranches_ROLLBACK.sql")
commit;
SQL
Q -f "$M/20261116_0001_ecf_shared_company_branches.sql" >/dev/null
echo "huellas antes: generate_ncf $(fp generate_ncf) · candado $(fp fn_ncf_sequences_e_branch_overlap)"
GEN_OLD=$(fp generate_ncf); TRIG_OLD=$(fp fn_ncf_sequences_e_branch_overlap)

out=$(Q -At -F ' | ' -f "$PRE")
grep -q "^1 | generate_ncf vivo | la de prod revisada el 17-nov .*: se puede aplicar" <<<"$out" || { echo "FAIL precheck antes: $out"; exit 1; }
[ "$GEN_OLD" = "f0ab85c7a0302fbe23e6abae509162ee" ] || { echo "FAIL: el generate_ncf de prueba no es el de prod ($GEN_OLD)"; exit 1; }
grep -q "^2 | candado de rangos | 20261116_0001" <<<"$out" || { echo "FAIL precheck antes (2): $out"; exit 1; }
grep -q "^6 | tabla de tramos | no existe (se crea)" <<<"$out" || { echo "FAIL precheck antes (6): $out"; exit 1; }
echo "ok: precheck antes: igual al repo"

Q -f "$M/20261116_0007_ncf_queued_tranches.sql" >/dev/null
Q -f "$M/20261116_0007_ncf_queued_tranches.sql" >/dev/null   # idempotente
echo "huellas con 0007: generate_ncf $(fp generate_ncf) · candado $(fp fn_ncf_sequences_e_branch_overlap)"
out=$(Q -At -F ' | ' -f "$PRE")
grep -q "^1 | generate_ncf vivo | YA APLICADA" <<<"$out" || { echo "FAIL precheck después: $out"; exit 1; }
grep -q "^2 | candado de rangos | 20261116_0007" <<<"$out" || { echo "FAIL precheck después (2): $out"; exit 1; }
echo "ok: precheck después: YA APLICADA"

Q <<'SQL'
-- ── generate_ncf con una sola fila (como siempre) ───────────────────────────
insert into ncf_sequences(business_id, ncf_type, serie, prefix, range_start, range_end, current_number, expiration_date)
values ('00000000-0000-0000-0000-0000000000d1', 'E32', 'E', 'E32', 1, 5000, 4997, '2026-12-31');
select test_assert(generate_ncf('00000000-0000-0000-0000-0000000000d1', 'E32') = 'E320000004998', 'sin cola: igual que antes (4998)');
select test_assert(generate_ncf('00000000-0000-0000-0000-0000000000d1', 'E32') = 'E320000004999', 'sin cola: 4999');
select test_assert(generate_ncf('00000000-0000-0000-0000-0000000000d1', 'E32') = 'E320000005000', 'sin cola: 5000');
do $$ begin
  perform generate_ncf('00000000-0000-0000-0000-0000000000d1', 'E32');
  raise exception 'FAIL: sin cola y agotada debió fallar';
exception when others then
  perform test_assert(sqlerrm = 'No hay secuencia NCF disponible para tipo E32',
                      'agotada y sin cola: el mismo texto de siempre (la POS lo reconoce)');
end $$;

-- ── Con un tramo en cola: pasa solo ─────────────────────────────────────────
insert into ncf_sequence_tranches(business_id, ncf_type, range_start, range_end, expiration_date, authorized_by)
values ('00000000-0000-0000-0000-0000000000d1', 'E32', 10001, 10003, '2027-12-31', 'AUT-2');
select test_assert(generate_ncf('00000000-0000-0000-0000-0000000000d1', 'E32') = 'E320000010001', 'agotada: pasa sola al tramo en cola (10001)');
select test_assert((select count(*) = 1 and bool_and(serie = 'E' and range_start = 10001 and range_end = 10003
                           and expiration_date = '2027-12-31' and authorized_by = 'AUT-2')
                    from ncf_sequences where business_id = '00000000-0000-0000-0000-0000000000d1' and ncf_type = 'E32'),
                   'sigue UNA fila por tipo, serie E (las POS viejas no notan nada), con el tramo y vencimiento nuevos');
select test_assert(exists (select 1 from ncf_sequence_tranches where business_id = '00000000-0000-0000-0000-0000000000d1'
                             and status = 'retired' and range_start = 1 and range_end = 5000 and expiration_date = '2026-12-31')
                   and exists (select 1 from ncf_sequence_tranches where business_id = '00000000-0000-0000-0000-0000000000d1'
                             and status = 'promoted' and range_start = 10001 and sequence_id is not null),
                   'historial: el viejo queda retired con SU vencimiento (para los e-CF viejos), el nuevo promoted');
insert into fiscal_documents(business_id, ncf_type, ncf_number)
values ('00000000-0000-0000-0000-0000000000d1', 'E32', 'E320000010002');
select test_assert(generate_ncf('00000000-0000-0000-0000-0000000000d1', 'E32') = 'E320000010003', 'en el tramo nuevo salta lo ya emitido');

-- Llena solo por colisiones: queda marcada llena y pasa al siguiente.
insert into ncf_sequences(business_id, ncf_type, serie, prefix, range_start, range_end, current_number)
values ('00000000-0000-0000-0000-0000000000d1', 'E34', 'E', 'E34', 1, 2, 0);
insert into fiscal_documents(business_id, ncf_type, ncf_number)
values ('00000000-0000-0000-0000-0000000000d1', 'E34', 'E340000000001'),
       ('00000000-0000-0000-0000-0000000000d1', 'E34', 'E340000000002');
do $$ begin
  perform generate_ncf('00000000-0000-0000-0000-0000000000d1', 'E34');
  raise exception 'FAIL: debió decir agotada';
exception when others then
  perform test_assert(sqlerrm = 'Secuencia NCF agotada para tipo E34', 'llena por colisiones y sin cola: «agotada», mismo texto');
end $$;
insert into ncf_sequence_tranches(business_id, ncf_type, range_start, range_end)
values ('00000000-0000-0000-0000-0000000000d1', 'E34', 3, 5);
select test_assert(generate_ncf('00000000-0000-0000-0000-0000000000d1', 'E34') = 'E340000000003', 'llena por colisiones: pasa al tramo en cola');

-- Vencida: pasa al siguiente aunque le queden números.
insert into ncf_sequences(business_id, ncf_type, serie, prefix, range_start, range_end, current_number, expiration_date)
values ('00000000-0000-0000-0000-0000000000d1', 'E31', 'E', 'E31', 1, 100, 0, current_date - 1);
insert into ncf_sequence_tranches(business_id, ncf_type, range_start, range_end, expiration_date)
values ('00000000-0000-0000-0000-0000000000d1', 'E31', 201, 300, current_date + 400),
       ('00000000-0000-0000-0000-0000000000d1', 'E31', 101, 200, current_date + 300);
select test_assert(generate_ncf('00000000-0000-0000-0000-0000000000d1', 'E31') = 'E310000000101',
                   'vencida: pasa al tramo en cola de número más bajo (101, no 201)');

-- Tramo en cola vencido: no se usa.
insert into ncf_sequences(business_id, ncf_type, serie, prefix, range_start, range_end, current_number)
values ('00000000-0000-0000-0000-0000000000d1', 'E33', 'E', 'E33', 1, 10, 10);
insert into ncf_sequence_tranches(business_id, ncf_type, range_start, range_end, expiration_date)
values ('00000000-0000-0000-0000-0000000000d1', 'E33', 11, 20, current_date - 1);
do $$ begin
  perform generate_ncf('00000000-0000-0000-0000-0000000000d1', 'E33');
  raise exception 'FAIL';
exception when others then
  perform test_assert(sqlerrm = 'No hay secuencia NCF disponible para tipo E33', 'tramo en cola vencido: no se usa');
end $$;

-- Fila apagada a propósito: no se prende sola.
insert into ncf_sequences(business_id, ncf_type, serie, prefix, range_start, range_end, current_number, is_active)
values ('00000000-0000-0000-0000-0000000000d1', 'E44', 'E', 'E44', 1, 10, 10, false);
insert into ncf_sequence_tranches(business_id, ncf_type, range_start, range_end, expiration_date)
values ('00000000-0000-0000-0000-0000000000d1', 'E44', 11, 20, current_date + 300);
do $$ begin
  perform generate_ncf('00000000-0000-0000-0000-0000000000d1', 'E44');
  raise exception 'FAIL';
exception when others then
  perform test_assert(sqlerrm = 'No hay secuencia NCF disponible para tipo E44'
                      and (select status from ncf_sequence_tranches where ncf_type = 'E44') = 'queued',
                      'fila apagada: no la prende, el tramo sigue en cola');
end $$;

-- Sin fila del tipo: el primer tramo crea la fila (serie E).
insert into ncf_sequence_tranches(business_id, ncf_type, range_start, range_end, expiration_date)
values ('00000000-0000-0000-0000-0000000000d1', 'E45', 1, 50, current_date + 300);
select test_assert(generate_ncf('00000000-0000-0000-0000-0000000000d1', 'E45') = 'E450000000001',
                   'sin fila: el tramo crea la fila y emite');
select test_assert((select serie from ncf_sequences where ncf_type = 'E45') = 'E', 'sin fila: la fila nueva lleva serie E');

-- Papel: 8 dígitos; un NCF viejo con basura no rompe el parseo.
insert into ncf_sequences(business_id, ncf_type, serie, prefix, range_start, range_end, current_number)
values ('00000000-0000-0000-0000-0000000000d1', 'B02', 'B', 'B02', 1, 1000, 7);
insert into fiscal_documents(business_id, ncf_type, ncf_number)
values ('00000000-0000-0000-0000-0000000000d1', 'B02', 'B0200000009'),
       ('00000000-0000-0000-0000-0000000000d1', 'B02', 'B02-ROTO');
select test_assert(generate_ncf('00000000-0000-0000-0000-0000000000d1', 'B02') = 'B0200000010', 'papel: 8 dígitos y salta lo ya emitido');

-- ── Reparto entre sucursales ───────────────────────────────────────────────
-- Hoy: Agora 1–5000 (va por 100), Centro 5001–7500 (estilo POS: desde 1),
-- Norte 8001–10000.
insert into ncf_sequences(business_id, ncf_type, serie, prefix, range_start, range_end, current_number, expiration_date)
values ('00000000-0000-0000-0000-0000000000a1', 'E32', 'E', 'E32', 1, 5000, 100, '2026-12-31'),
       ('00000000-0000-0000-0000-0000000000b1', 'E32', 'E', 'E32', 1, 7500, 5000, '2026-12-31'),
       ('00000000-0000-0000-0000-0000000000c1', 'E32', 'E', 'E32', 8001, 10000, 8000, '2026-12-31');
insert into fiscal_documents(business_id, ncf_type, ncf_number, issued_at)
select '00000000-0000-0000-0000-0000000000a1', 'E32', 'E32' || lpad(g::text, 10, '0'), now() - interval '1 day'
from generate_series(1, 100) g;
insert into fiscal_documents(business_id, ncf_type, ncf_number, issued_at)
values ('00000000-0000-0000-0000-0000000000b1', 'E32', 'E320000005000', now() - interval '40 days');

select fn_ecf_authorization_overview('00000000-0000-0000-0000-0000000000a1') as o \gset
select test_assert((:'o'::jsonb ->> 'rnc') = '133788993'
                   and jsonb_array_length(:'o'::jsonb -> 'branches') = 3
                   and (:'o'::jsonb -> 'branches' -> 0 ->> 'is_current')::boolean
                   and (:'o'::jsonb -> 'branches' -> 0 -> 'usage_30d' ->> 'E32')::int = 100
                   and (:'o'::jsonb -> 'branches' -> 1 -> 'usage_30d') = '{}'::jsonb
                   and (:'o'::jsonb -> 'max_authorized' ->> 'E32')::int = 10000,
                   'resumen: 3 sucursales (RNC con guiones también), la actual primero, consumo 30 días, hasta dónde va la DGII');

select fn_ecf_split_authorization(
  '00000000-0000-0000-0000-0000000000a1', 'e32', 10001, 20000, '2027-12-31', 'AUT-2026-99',
  '[{"business_id":"00000000-0000-0000-0000-0000000000a1","quantity":4000},
    {"business_id":"00000000-0000-0000-0000-0000000000b1","quantity":3000},
    {"business_id":"00000000-0000-0000-0000-0000000000c1","quantity":3000}]'::jsonb) as r \gset
select test_assert(jsonb_array_length(:'r'::jsonb -> 'created') = 3 and (:'r'::jsonb ->> 'unassigned')::int = 0
                   and (select count(*) from ncf_sequence_tranches where status = 'queued' and ncf_type = 'E32') = 3
                   and (select count(*) from ncf_sequences where ncf_type = 'E32' and business_id <> '00000000-0000-0000-0000-0000000000d1') = 3,
                   'reparte 10001–20000 en 3 tramos en cola; ncf_sequences no cambia');
select test_assert(exists (select 1 from ncf_sequence_tranches where business_id = '00000000-0000-0000-0000-0000000000b1'
                             and range_start = 14001 and range_end = 17000 and expiration_date = '2027-12-31'
                             and authorized_by = 'AUT-2026-99' and status = 'queued'),
                   'Centro: 14001–17000 en cola con su vencimiento');
select test_assert((fn_ecf_authorization_overview('00000000-0000-0000-0000-0000000000b1') -> 'branches' -> 0 -> 'queued' -> 0 ->> 'range_start')::int = 14001
                   and (fn_ecf_authorization_overview('00000000-0000-0000-0000-0000000000b1') -> 'max_authorized' ->> 'E32')::int = 20000,
                   'el resumen muestra la cola y lo autorizado hasta 20000');
select test_assert(generate_ncf('00000000-0000-0000-0000-0000000000a1', 'E32') = 'E320000000101',
                   'Agora sigue en su tramo actual (101)');
update ncf_sequences set current_number = 5000
 where business_id = '00000000-0000-0000-0000-0000000000a1' and ncf_type = 'E32';
select test_assert(generate_ncf('00000000-0000-0000-0000-0000000000a1', 'E32') = 'E320000010001',
                   'Agora agota el 5000 → el próximo es 10001 (el salto)');

-- Reintento idéntico: nada nuevo.
select fn_ecf_split_authorization(
  '00000000-0000-0000-0000-0000000000a1', 'E32', 10001, 20000, '2027-12-31', 'AUT-2026-99',
  '[{"business_id":"00000000-0000-0000-0000-0000000000a1","quantity":4000},
    {"business_id":"00000000-0000-0000-0000-0000000000b1","quantity":3000},
    {"business_id":"00000000-0000-0000-0000-0000000000c1","quantity":3000}]'::jsonb) as r2 \gset
select test_assert(jsonb_array_length(:'r2'::jsonb -> 'created') = 0 and jsonb_array_length(:'r2'::jsonb -> 'skipped') = 3,
                   'reintento idéntico: no crea nada (idempotente, aunque Agora ya lo usa)');

-- Sobrante y cantidad 0.
select fn_ecf_split_authorization(
  '00000000-0000-0000-0000-0000000000b1', 'E32', 20001, 20100, null, null,
  '[{"business_id":"00000000-0000-0000-0000-0000000000a1","quantity":0},
    {"business_id":"00000000-0000-0000-0000-0000000000c1","quantity":60}]'::jsonb) as r3 \gset
select test_assert((:'r3'::jsonb ->> 'unassigned')::int = 40
                   and exists (select 1 from ncf_sequence_tranches where business_id = '00000000-0000-0000-0000-0000000000c1'
                                 and range_start = 20001 and range_end = 20060),
                   'E32 sin vencimiento vale; 40 sin asignar; cantidad 0 se salta');
SQL

reject() {  # $1 = texto esperado, $2 = nombre de la prueba, $3 = SQL
  local out
  if out=$(Q -c "$3" 2>&1); then echo "FAIL: $2 (no falló)"; exit 1; fi
  if ! grep -q "$1" <<<"$out"; then echo "FAIL: $2 → $out"; exit 1; fi
  echo "ok: $2"
}
A=00000000-0000-0000-0000-0000000000a1; B=00000000-0000-0000-0000-0000000000b1; C=00000000-0000-0000-0000-0000000000c1
SPLIT="select fn_ecf_split_authorization('$A'"
one() { echo "'[{\"business_id\":\"$1\",\"quantity\":$2}]'"; }

# Candado (trigger): nadie edita su rango encima de un tramo en cola.
reject "tramo en cola 14001–17000 de «LA COCINA — Centro»" "candado: Norte no puede poner su rango sobre la cola de Centro" \
  "update ncf_sequences set range_start = 14500, range_end = 14600, current_number = 14499 where business_id = '$C' and ncf_type = 'E32'"
reject "tramo en cola 14001–17000 de «LA COCINA — Centro»" "candado: Centro tampoco sobre su propia cola" \
  "update ncf_sequences set range_start = 16000, range_end = 16100, current_number = 15999 where business_id = '$B' and ncf_type = 'E32'"

# Reparto: cruces y validaciones.
reject "que «LA COCINA — Agora» tiene por emitir" "reparto: cruce con lo que otra sucursal tiene por emitir" \
  "$SPLIT, 'E32', 12001, 12010, '2027-12-31', null, $(one $C 10))"
reject "tramo en cola 14001–17000" "reparto: cruce con un tramo ya en cola" \
  "$SPLIT, 'E32', 15001, 15010, '2027-12-31', null, $(one $A 10))"
reject "ya emitió" "reparto: incluye un e-NCF que otra sucursal ya emitió" \
  "insert into fiscal_documents(business_id, ncf_type, ncf_number) values ('$B', 'E33', 'E330000000015');
   $SPLIT, 'E33', 11, 20, '2027-12-31', null, $(one $A 10))"
reject "no tiene el mismo RNC" "reparto: sucursal de otro RNC" \
  "$SPLIT, 'E31', 1, 10, '2027-12-31', null, $(one 00000000-0000-0000-0000-0000000000d1 10))"
reject "suma 11" "reparto: pasa del rango" \
  "$SPLIT, 'E31', 1, 10, '2027-12-31', null, '[{\"business_id\":\"$A\",\"quantity\":6},{\"business_id\":\"$B\",\"quantity\":5}]')"
reject "dos veces" "reparto: sucursal repetida" \
  "$SPLIT, 'E31', 1, 10, '2027-12-31', null, '[{\"business_id\":\"$A\",\"quantity\":1},{\"business_id\":\"$A\",\"quantity\":1}]')"
reject "código 145" "reparto: E31 sin vencimiento" "$SPLIT, 'E31', 1, 10, null, null, $(one $A 10))"
reject "venció" "reparto: autorización vencida" "$SPLIT, 'E31', 1, 10, current_date - 1, null, $(one $A 10))"
reject "no válido" "reparto: tipo de papel" "$SPLIT, 'B02', 1, 10, null, null, $(one $A 10))"
reject "ninguna sucursal" "reparto: todo en 0" "$SPLIT, 'E31', 1, 10, '2027-12-31', null, $(one $A 0))"
reject "permission denied" "authenticated no reparte" \
  "set role authenticated; $SPLIT, 'E31', 1, 10, '2027-12-31', null, $(one $A 10))"
reject "permission denied" "authenticated no ve el resumen" \
  "set role authenticated; select fn_ecf_authorization_overview('$A')"
reject "permission denied" "authenticated no promueve a mano" \
  "set role authenticated; select fn_ncf_promote_next_tranche('$A', 'E32')"
reject "permission denied" "authenticated no lee la tabla de tramos" \
  "set role authenticated; select count(*) from ncf_sequence_tranches"

Q <<'SQL'
select test_assert((select count(*) from ncf_sequence_tranches where ncf_type = 'E31' and business_id <> '00000000-0000-0000-0000-0000000000d1') = 0,
                   'los rechazos no dejaron tramos');
select test_assert((select count(*) from ncf_sequences s group by s.business_id, s.ncf_type order by 1 desc limit 1) = 1,
                   'al final: UNA fila por negocio y tipo, como siempre');
select test_assert(
  (select count(distinct n) from (select generate_ncf('00000000-0000-0000-0000-0000000000c1', 'E32') n
                                  from generate_series(1, 5)) x) = 5,
  'cinco seguidos: cinco números distintos');
SQL

Q -f "$M/20261116_0007_ncf_queued_tranches_ROLLBACK.sql" >/dev/null
[ "$(fp generate_ncf)" = "$GEN_OLD" ] || { echo "FAIL: la reversa no dejó generate_ncf como antes"; exit 1; }
[ "$(fp fn_ncf_sequences_e_branch_overlap)" = "$TRIG_OLD" ] || { echo "FAIL: la reversa no dejó el candado como antes"; exit 1; }
Q <<'SQL'
select test_assert(not exists (select 1 from pg_proc where proname in
                     ('fn_ecf_split_authorization', 'fn_ecf_authorization_overview', 'fn_ncf_promote_next_tranche')),
                   'reversa: quita las funciones; generate_ncf y el candado quedan como antes');
select test_assert(to_regclass('public.ncf_sequence_tranches') is not null, 'reversa: la tabla de tramos queda (datos)');
SQL
echo "TODO OK"
