#!/usr/bin/env bash
# Postgres local desechable; no toca ninguna base remota.
# Prueba 20261118_0001: notas de crédito E34 (motivo 3) por lo que un e-CF de
# subcuenta declaró de más (las líneas de las otras subcuentas de la mesa).
set -euo pipefail
REPO=$(cd "$(dirname "$0")/../.." && pwd)
M=$REPO/supabase/migrations
PG=${PG_BIN:-/opt/homebrew/opt/postgresql@15/bin}
PORT=${PG_PORT:-55469}
WORK=${1:-$(mktemp -d)}
D=$WORK/pg_split_excess
rm -rf "$D"; mkdir -p "$D"
"$PG/initdb" -D "$D/data" -U postgres --auth=trust >/dev/null
"$PG/pg_ctl" -D "$D/data" -o "-p $PORT -c listen_addresses=127.0.0.1 -c unix_socket_directories=''" -l "$D/log" start -w >/dev/null
trap '"$PG/pg_ctl" -D "$D/data" stop -m fast >/dev/null 2>&1' EXIT
Q() { "$PG/psql" -h 127.0.0.1 -p "$PORT" -U postgres -X -q -v ON_ERROR_STOP=1 "$@"; }

Q <<'SQL'
create role anon; create role authenticated; create role service_role;
create type public.ncf_type as enum ('B01','B02','E31','E32','E33','E34');
create table public.businesses(id uuid primary key, business_name text not null, branch_name text);
create table public.taxes(id uuid primary key, name text, rate numeric, include_in_ecf boolean);
create table public.ncf_sequences(
  id uuid primary key default gen_random_uuid(), business_id uuid not null, ncf_type public.ncf_type not null,
  serie text not null, prefix text not null, range_start bigint not null, range_end bigint not null,
  current_number bigint not null, expiration_date date, is_active boolean default true,
  created_at timestamptz default now());
create table public.order_items(
  id uuid primary key default gen_random_uuid(), order_id uuid not null, check_id uuid,
  product_name text, quantity numeric default 1, unit_price numeric, subtotal numeric,
  discounts numeric default 0, tax numeric default 0, status text default 'paid');
create table public.order_item_tax_lines(
  id uuid primary key default gen_random_uuid(), order_item_id uuid not null, tax_id uuid,
  tax_name text, tax_rate numeric, amount numeric);
create table public.fiscal_documents(
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null, order_id uuid, check_id uuid, payment_id uuid, customer_id uuid,
  ncf_type public.ncf_type not null, ncf_number text not null, ncf_sequence_id uuid,
  customer_rnc text, customer_name text, customer_address text,
  subtotal numeric, discount numeric, tax_exempt numeric, taxable_amount numeric,
  itbis_amount numeric, service_fee numeric, tip numeric, total numeric,
  is_electronic boolean default false, ecf_status text default 'pending', status text default 'active',
  alanube_document_id text, related_document_id uuid, modification_code smallint,
  modification_reason text, issued_by uuid, issued_at timestamptz default now(),
  created_at timestamptz default now(),
  constraint fiscal_documents_business_id_ncf_number_key unique (business_id, ncf_number));
-- Como en prod (20260513_0002): un solo comprobante activo por subcuenta.
create unique index idx_fd_unique_active_per_scope
  on public.fiscal_documents (order_id, coalesce(check_id, '00000000-0000-0000-0000-000000000000'::uuid))
  where status = 'active';
create function public.test_assert(ok boolean, message text) returns void language plpgsql as $$
begin
  if not coalesce(ok,false) then raise exception 'FAIL: %',message; end if;
  raise notice 'ok: %',message;
end $$;

-- Impuestos: ITBIS 18, Ley 10 (por nombre, sin marcar), y uno marcado fuera del e-CF.
insert into taxes values
  ('00000000-0000-0000-0000-00000000aa18', 'ITBIS', 18, true),
  ('00000000-0000-0000-0000-00000000aa10', 'Propina Legal', 10, null),
  ('00000000-0000-0000-0000-00000000aa05', 'Impuesto municipal', 5, false);

insert into businesses values
  ('00000000-0000-0000-0000-0000000000a1', 'LA PENDA EXPRESS', 'LA PENDA EXPRESS'),
  ('00000000-0000-0000-0000-0000000000b1', 'SIN E34', null),
  ('4d068df7-a5bf-4f55-bea1-70a84d08d662', 'cristian', 'Admin');
insert into ncf_sequences(business_id, ncf_type, serie, prefix, range_start, range_end, current_number)
values ('00000000-0000-0000-0000-0000000000a1', 'E34', 'E', 'E34', 1, 100, 0),
       ('4d068df7-a5bf-4f55-bea1-70a84d08d662', 'E34', 'E', 'E34', 1, 100, 0);
SQL

# generate_ncf como en prod.
Q <<SQL
begin;
$(awk '/^CREATE OR REPLACE FUNCTION public.generate_ncf/,/^\$function\$;/' "$M/20261116_0007_ncf_queued_tranches_ROLLBACK.sql")
commit;
SQL

Q <<'SQL'
-- ── Caso Penda: orden 1, subcuenta c1 (E31) y c2 (consumidor final) ────────
-- c1: 2,772.00 + ITBIS 498.96 + Ley 277.20. c2: 2,846.71 + 512.41 + 284.67,
-- una línea anulada y una línea en 0 (oferta) que no se declaran.
insert into order_items(id, order_id, check_id, product_name, subtotal, tax, status) values
  ('00000000-0000-0000-0000-0000000001c1', '00000000-0000-0000-0000-00000000000a', '00000000-0000-0000-0000-0000000000c1', 'Combo', 2772.00, 776.16, 'paid'),
  ('00000000-0000-0000-0000-0000000001c2', '00000000-0000-0000-0000-00000000000a', '00000000-0000-0000-0000-0000000000c2', 'Bandeja', 2846.71, 797.08, 'paid'),
  ('00000000-0000-0000-0000-0000000002c2', '00000000-0000-0000-0000-00000000000a', '00000000-0000-0000-0000-0000000000c2', 'Anulado', 500, 140, 'void'),
  ('00000000-0000-0000-0000-0000000003c2', '00000000-0000-0000-0000-00000000000a', '00000000-0000-0000-0000-0000000000c2', 'Gratis', 0, 0, 'paid');
insert into order_item_tax_lines(order_item_id, tax_id, tax_rate, amount) values
  ('00000000-0000-0000-0000-0000000001c1', '00000000-0000-0000-0000-00000000aa18', 18, 498.96),
  ('00000000-0000-0000-0000-0000000001c1', '00000000-0000-0000-0000-00000000aa10', 10, 277.20),
  ('00000000-0000-0000-0000-0000000001c2', '00000000-0000-0000-0000-00000000aa18', 18, 512.41),
  ('00000000-0000-0000-0000-0000000001c2', '00000000-0000-0000-0000-00000000aa10', 10, 284.67),
  ('00000000-0000-0000-0000-0000000002c2', '00000000-0000-0000-0000-00000000aa18', 18, 90.00);
insert into fiscal_documents(id, business_id, order_id, check_id, ncf_type, ncf_number, customer_rnc, customer_name,
                             total, is_electronic, ecf_status, alanube_document_id, issued_at) values
  ('00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000000a',
   '00000000-0000-0000-0000-0000000000c1', 'E31', 'E310000000008', '132698894', 'SERVICIOS OPERATIVOS DEL CABO',
   3548.16, true, 'accepted', '01M7', '2026-11-15 20:42'),
  ('00000000-0000-0000-0000-0000000000d2', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000000a',
   '00000000-0000-0000-0000-0000000000c2', 'E32', 'E320000000109', null, 'Consumidor Final',
   3643.79, true, 'accepted', '01M9', '2026-11-15 20:43');

-- ── Orden 2: E32 con la otra subcuenta EXENTA (sin línea de impuesto) y un
-- impuesto marcado fuera del e-CF; más un impuesto borrado (cuenta como ITBIS).
insert into order_items(id, order_id, check_id, product_name, subtotal, status) values
  ('00000000-0000-0000-0000-0000000004c3', '00000000-0000-0000-0000-00000000000b', '00000000-0000-0000-0000-0000000000c3', 'Cafe', 100, 'paid'),
  ('00000000-0000-0000-0000-0000000004c4', '00000000-0000-0000-0000-00000000000b', '00000000-0000-0000-0000-0000000000c4', 'Agua', 50, 'paid'),
  ('00000000-0000-0000-0000-0000000005c4', '00000000-0000-0000-0000-00000000000b', '00000000-0000-0000-0000-0000000000c4', 'Postre', 200, 'paid');
insert into order_item_tax_lines(order_item_id, tax_id, tax_rate, amount) values
  ('00000000-0000-0000-0000-0000000004c3', '00000000-0000-0000-0000-00000000aa18', 18, 18),
  ('00000000-0000-0000-0000-0000000005c4', '00000000-0000-0000-0000-00000000aa05', 5, 10),
  ('00000000-0000-0000-0000-0000000005c4', null, 18, 36);
insert into fiscal_documents(id, business_id, order_id, check_id, ncf_type, ncf_number, customer_name,
                             total, is_electronic, ecf_status, alanube_document_id, issued_at) values
  ('00000000-0000-0000-0000-0000000000d3', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000000b',
   '00000000-0000-0000-0000-0000000000c3', 'E32', 'E320000000500', 'Consumidor Final', 118, true, 'accepted', '01M8', '2026-11-16 15:00');

-- ── Los que NO llevan nota ─────────────────────────────────────────────────
-- Orden 3 sin desglose; orden 4 aún sin respuesta DGII; orden 5 anulado;
-- orden 6 negocio sin E34; orden 7 negocio de prueba; orden 8 sin otras subcuentas.
insert into order_items(order_id, check_id, subtotal, status) values
  ('00000000-0000-0000-0000-00000000000c', '00000000-0000-0000-0000-0000000000c5', 100, 'paid'),
  ('00000000-0000-0000-0000-00000000000c', '00000000-0000-0000-0000-0000000000c6', 100, 'paid'),
  ('00000000-0000-0000-0000-00000000000d', '00000000-0000-0000-0000-0000000000c7', 100, 'paid'),
  ('00000000-0000-0000-0000-00000000000d', '00000000-0000-0000-0000-0000000000c8', 100, 'paid'),
  ('00000000-0000-0000-0000-00000000000e', '00000000-0000-0000-0000-0000000000c9', 100, 'paid'),
  ('00000000-0000-0000-0000-00000000000e', '00000000-0000-0000-0000-0000000000d0', 100, 'paid'),
  ('00000000-0000-0000-0000-00000000000f', '00000000-0000-0000-0000-0000000000e1', 100, 'paid'),
  ('00000000-0000-0000-0000-00000000000f', '00000000-0000-0000-0000-0000000000e2', 100, 'paid'),
  ('00000000-0000-0000-0000-000000000010', '00000000-0000-0000-0000-0000000000e3', 100, 'paid'),
  ('00000000-0000-0000-0000-000000000010', '00000000-0000-0000-0000-0000000000e4', 100, 'paid'),
  ('00000000-0000-0000-0000-000000000011', '00000000-0000-0000-0000-0000000000e5', 100, 'paid');
insert into order_item_tax_lines(order_item_id, tax_id, tax_rate, amount)
select oi.id, '00000000-0000-0000-0000-00000000aa18', 18, 18 from order_items oi
where oi.order_id in ('00000000-0000-0000-0000-00000000000d', '00000000-0000-0000-0000-00000000000e',
                      '00000000-0000-0000-0000-00000000000f', '00000000-0000-0000-0000-000000000010',
                      '00000000-0000-0000-0000-000000000011');
insert into fiscal_documents(business_id, order_id, check_id, ncf_type, ncf_number, customer_name, total,
                             is_electronic, ecf_status, status, alanube_document_id) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000000c', '00000000-0000-0000-0000-0000000000c5', 'E32', 'E320000000601', 'CF', 100, true, 'accepted', 'active', 'x'),
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000000d', '00000000-0000-0000-0000-0000000000c7', 'E32', 'E320000000602', 'CF', 118, true, 'sent', 'active', 'x'),
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-00000000000e', '00000000-0000-0000-0000-0000000000c9', 'E32', 'E320000000603', 'CF', 118, true, 'accepted', 'cancelled', 'x'),
  ('00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-00000000000f', '00000000-0000-0000-0000-0000000000e1', 'E32', 'E320000000604', 'CF', 118, true, 'accepted', 'active', 'x'),
  ('4d068df7-a5bf-4f55-bea1-70a84d08d662', '00000000-0000-0000-0000-000000000010', '00000000-0000-0000-0000-0000000000e3', 'E32', 'E320000000605', 'CF', 118, true, 'accepted', 'active', 'x'),
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-000000000011', '00000000-0000-0000-0000-0000000000e5', 'E32', 'E320000000606', 'CF', 118, true, 'accepted', 'active', 'x');
SQL

Q -f "$M/20261118_0001_ecf_split_excess_credit_notes.sql" >/dev/null
Q -f "$M/20261118_0001_ecf_split_excess_credit_notes.sql" >/dev/null   # idempotente

Q <<'SQL'
create temp table dry as select * from fn_ecf_split_excess_credit_notes();
select test_assert((select count(*) from fiscal_documents where ncf_type = 'E34') = 0, 'sin true no crea nada');
select test_assert((select count(*) from dry) = 7, 'lista 7: sin la orden de prueba ni la que no tiene otras subcuentas');
select test_assert((select accion = 'emitir' and base_de_mas = 2772.00 and itbis_de_mas = 498.96 and ley_de_mas = 277.20
                    from dry where original = 'E320000000109'),
                   'la otra subcuenta de la misma mesa (también e-CF): resta lo del E31');
select test_assert(not exists (select 1 from dry where original in ('E320000000605', 'E320000000606')),
                   'excluye el negocio de prueba y el e-CF sin otras subcuentas');
select test_assert((select accion = 'emitir' and lineas_de_mas = 2 and base_de_mas = 2846.71 and itbis_de_mas = 512.41
                           and ley_de_mas = 284.67 and total_nota = 3643.79
                    from dry where original = 'E310000000008'),
                   'Penda: resta 2,846.71 + ITBIS 512.41 + Ley 284.67 = 3,643.79 (sin la anulada ni la línea en 0)');
select test_assert((select accion = 'emitir' and base_de_mas = 250 and itbis_de_mas = 36 and ley_de_mas = 10
                           and total_nota = 296
                    from dry where original = 'E320000000500'),
                   'E32: agua exenta + postre; el impuesto marcado fuera va como Ley; sin fila en taxes cuenta ITBIS');
select test_assert((select accion from dry where original = 'E320000000601') = 'sin_desglose_revisar', 'sin desglose: a revisar, sin nota');
select test_assert((select accion from dry where original = 'E320000000602') like 'esperando_dgii%', 'sin respuesta DGII: espera');
select test_assert((select accion from dry where original = 'E320000000603') = 'anulado_revisar', 'anulado: a revisar');
select test_assert((select accion from dry where original = 'E320000000604') = 'sin_secuencia_E34', 'sin secuencia E34: no sale');

create temp table one as select * from fn_ecf_split_excess_credit_notes(true, '00000000-0000-0000-0000-0000000000d1');
select test_assert((select count(*) from one) = 1 and (select accion from one) = 'emitida'
                   and (select count(*) from fiscal_documents where ncf_type = 'E34') = 1,
                   'con p_only: emite SOLO ese (la prueba con una)');
create temp table run as select * from fn_ecf_split_excess_credit_notes(true);
select test_assert((select count(*) from run where accion = 'emitida') = 2
                   and (select accion from run where original = 'E310000000008') = 'ya_tiene_nota'
                   and (select count(*) from fiscal_documents where ncf_type = 'E34') = 3,
                   'luego con true: emite las otras 2 (dos notas de la MISMA mesa no chocan); la de la prueba no se repite');
select test_assert((select bool_and(order_id is null and check_id is null) from fiscal_documents where ncf_type = 'E34'),
                   'las notas no guardan orden ni subcuenta (el original sigue activo en su subcuenta)');
select test_assert((select nota from run where original = 'E310000000008') = 'E340000000001', 'la nota lleva su e-NCF');
select test_assert((select n.related_document_id = '00000000-0000-0000-0000-0000000000d1'
                           and n.check_id is null and n.order_id is null
                           and n.modification_code = 3 and n.ecf_line_scope = 'excess_of_related'
                           and n.is_electronic and n.payment_id is null
                           and n.customer_rnc = '132698894' and n.customer_name = 'SERVICIOS OPERATIVOS DEL CABO'
                           and n.taxable_amount = 2846.71 and n.tax_exempt = 0 and n.itbis_amount = 512.41
                           and n.service_fee = 284.67 and n.total = 3643.79
                           and n.modification_reason like 'Corrige montos:%' and length(n.modification_reason) <= 90
                    from fiscal_documents n where n.ncf_number = 'E340000000001'),
                   'la nota: motivo 3, marca de exceso, mismo cliente, montos de lo de más');
select test_assert((select status = 'active' and related_document_id is null
                    from fiscal_documents where id = '00000000-0000-0000-0000-0000000000d1'),
                   'el original NO se anula ni se toca');
select test_assert((select tax_exempt = 50 and taxable_amount = 200 from fiscal_documents
                    where related_document_id = '00000000-0000-0000-0000-0000000000d3'),
                   'E32: gravado 200 y exento 50 por separado');

create temp table again as select * from fn_ecf_split_excess_credit_notes(true);
select test_assert((select count(*) from fiscal_documents where ncf_type = 'E34') = 3
                   and (select accion from again where original = 'E310000000008') = 'ya_tiene_nota',
                   'otra vez con true: no repite (idempotente)');
SQL

out=$(Q -c "set role authenticated; select * from fn_ecf_split_excess_credit_notes()" 2>&1 || true)
grep -q "permission denied" <<<"$out" || { echo "FAIL: authenticated pudo correrla: $out"; exit 1; }
echo "ok: authenticated no la puede correr"

Q -f "$M/20261118_0001_ecf_split_excess_credit_notes_ROLLBACK.sql" 2>&1 | grep -q "se conserva" \
  || { echo "FAIL: la reversa debió avisar que conserva la columna"; exit 1; }
Q <<'SQL'
select test_assert(to_regprocedure('public.fn_ecf_split_excess_credit_notes(boolean, uuid)') is null, 'reversa: quita la función');
select test_assert(exists (select 1 from information_schema.columns where table_name = 'fiscal_documents'
                           and column_name = 'ecf_line_scope'), 'reversa: con notas emitidas, la columna se queda');
delete from fiscal_documents where ecf_line_scope is not null;
SQL
Q -f "$M/20261118_0001_ecf_split_excess_credit_notes_ROLLBACK.sql" >/dev/null
Q -c "select test_assert(not exists (select 1 from information_schema.columns where table_name = 'fiscal_documents' and column_name = 'ecf_line_scope'), 'reversa: sin notas, quita la columna')" >/dev/null
echo "ok: reversa sin notas quita la columna"
echo "TODO OK"
