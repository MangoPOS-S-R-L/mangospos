#!/usr/bin/env bash
# Postgres local desechable; no toca ninguna base remota.
# Prueba 20261118_0002: negocio en e-CF, un pago que pide papel sale electrónico.
set -euo pipefail
REPO=$(cd "$(dirname "$0")/../.." && pwd)
M=$REPO/supabase/migrations
PG=${PG_BIN:-/opt/homebrew/opt/postgresql@15/bin}
PORT=${PG_PORT:-55470}
WORK=${1:-$(mktemp -d)}
D=$WORK/pg_paper_to_ecf
rm -rf "$D"; mkdir -p "$D"
"$PG/initdb" -D "$D/data" -U postgres --auth=trust >/dev/null
"$PG/pg_ctl" -D "$D/data" -o "-p $PORT -c listen_addresses=127.0.0.1 -c unix_socket_directories=''" -l "$D/log" start -w >/dev/null
trap '"$PG/pg_ctl" -D "$D/data" stop -m fast >/dev/null 2>&1' EXIT
Q() { "$PG/psql" -h 127.0.0.1 -p "$PORT" -U postgres -X -q -v ON_ERROR_STOP=1 "$@"; }

Q <<'SQL'
create role anon; create role authenticated; create role service_role;
create type public.ncf_type as enum ('B01','B02','B04','B14','B15','B16','E31','E32','E34','E44','E45');
create table public.fiscal_settings(business_id uuid primary key, ecf_enabled boolean);
create table public.ncf_sequences(
  id uuid primary key default gen_random_uuid(), business_id uuid not null, ncf_type public.ncf_type not null,
  range_end bigint not null, current_number bigint not null, expiration_date date, is_active boolean default true);
create table public.payments(
  id uuid primary key default gen_random_uuid(), business_id uuid not null, order_id uuid,
  requested_ncf_type public.ncf_type, offline_ncf text);
-- El AFTER INSERT de prod (emite el NCF) ve el tipo ya corregido.
create table public.seen(t text);
create function public.fake_issue() returns trigger language plpgsql as $$
begin insert into public.seen values (NEW.requested_ncf_type::text); return NEW; end $$;
create trigger trg_issue_fiscal after insert on public.payments for each row execute function public.fake_issue();
create function public.test_assert(ok boolean, message text) returns void language plpgsql as $$
begin
  if not coalesce(ok,false) then raise exception 'FAIL: %',message; end if;
  raise notice 'ok: %',message;
end $$;

-- A: e-CF con E31/E32 (E44 agotada, E45 vencida). B: sin e-CF. C: e-CF sin E32, con E32 en cola.
insert into fiscal_settings values
  ('00000000-0000-0000-0000-0000000000a1', true),
  ('00000000-0000-0000-0000-0000000000b1', false),
  ('00000000-0000-0000-0000-0000000000c1', true);
insert into ncf_sequences(business_id, ncf_type, range_end, current_number, expiration_date) values
  ('00000000-0000-0000-0000-0000000000a1', 'E31', 100, 5, current_date + 300),
  ('00000000-0000-0000-0000-0000000000a1', 'E32', 100, 5, null),
  ('00000000-0000-0000-0000-0000000000a1', 'E44', 100, 100, current_date + 300),
  ('00000000-0000-0000-0000-0000000000a1', 'E45', 100, 5, current_date - 1),
  ('00000000-0000-0000-0000-0000000000b1', 'E32', 100, 5, null);
SQL

Q -f "$M/20261118_0002_ecf_paper_sale_type_to_electronic.sql" >/dev/null
Q -f "$M/20261118_0002_ecf_paper_sale_type_to_electronic.sql" >/dev/null   # idempotente

Q <<'SQL'
create function pay(b uuid, t text, off text default null) returns text language sql as $$
  insert into payments(business_id, requested_ncf_type, offline_ncf) values (b, t::public.ncf_type, off)
  returning requested_ncf_type::text $$;
select test_assert(pay('00000000-0000-0000-0000-0000000000a1', 'B02') = 'E32', 'e-CF: B02 sale E32 (el caso de la subcuenta de LA PENDA)');
select test_assert(pay('00000000-0000-0000-0000-0000000000a1', 'B01') = 'E31', 'e-CF: B01 sale E31 (AGORA, ECOBAR, MEDIO TIEMPO)');
select test_assert((select t from seen order by ctid desc limit 1) = 'E31', 'el AFTER INSERT que emite ve E31, no B01');
select test_assert(pay('00000000-0000-0000-0000-0000000000a1', 'B14') = 'B14', 'E44 agotada: sigue B14 (no frena el cobro)');
select test_assert(pay('00000000-0000-0000-0000-0000000000a1', 'B15') = 'B15', 'E45 vencida: sigue B15');
select test_assert(pay('00000000-0000-0000-0000-0000000000a1', 'E32') = 'E32', 'un tipo E no se toca');
select test_assert(pay('00000000-0000-0000-0000-0000000000a1', 'B04') = 'B04', 'nota de papel no se toca');
select test_assert(pay('00000000-0000-0000-0000-0000000000a1', 'B16') = 'B16', 'exportación (sin E46 todavía) no se toca');
select test_assert(pay('00000000-0000-0000-0000-0000000000a1', 'B02', 'B0200000099') = 'B02', 'cobro offline con su NCF impreso: no se toca');
select test_assert(pay('00000000-0000-0000-0000-0000000000a1', null) is null, 'sin tipo pedido: queda null (decide el predefinido)');
select test_assert(pay('00000000-0000-0000-0000-0000000000b1', 'B02') = 'B02', 'negocio sin e-CF: sigue en papel');
select test_assert(pay('00000000-0000-0000-0000-0000000000c1', 'B02') = 'B02', 'e-CF sin secuencia E32: sigue B02 (no frena)');
-- Tramo en cola (20261116_0007): cuenta como número disponible.
create table public.ncf_sequence_tranches(business_id uuid, ncf_type public.ncf_type, status text, expiration_date date);
insert into ncf_sequence_tranches values ('00000000-0000-0000-0000-0000000000c1', 'E32', 'queued', null);
select test_assert(pay('00000000-0000-0000-0000-0000000000c1', 'B02') = 'E32', 'con un tramo E32 en cola: sale E32');
-- UPDATE del tipo también se corrige.
insert into payments(id, business_id, requested_ncf_type) values
  ('00000000-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-0000000000a1', 'E32');
update payments set requested_ncf_type = 'B01' where id = '00000000-0000-0000-0000-0000000000f1';
select test_assert((select requested_ncf_type::text from payments where id = '00000000-0000-0000-0000-0000000000f1') = 'E31',
                   'cambiar el tipo a B01 después: queda E31');
SQL

out=$(Q -c "set role authenticated; select public.fn_payments_paper_sale_type_to_electronic()" 2>&1 || true)
grep -q "permission denied\|trigger functions can only be called as triggers" <<<"$out" || { echo "FAIL: $out"; exit 1; }
echo "ok: la función no se llama a mano"

Q -f "$M/20261118_0002_ecf_paper_sale_type_to_electronic_ROLLBACK.sql" >/dev/null
Q -c "select test_assert(pay('00000000-0000-0000-0000-0000000000a1', 'B02') = 'B02', 'reversa: vuelve a respetar lo que pide la POS')" >/dev/null
echo "ok: reversa"
echo "TODO OK"
