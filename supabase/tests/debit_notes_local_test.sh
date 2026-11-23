#!/usr/bin/env bash
# Postgres local desechable; no toca ninguna base remota.
# Prueba 20261116_0003: fn_issue_debit_note (E33 / B03).
set -euo pipefail
REPO=$(cd "$(dirname "$0")/../.." && pwd)
M=$REPO/supabase/migrations
PG=${PG_BIN:-/opt/homebrew/opt/postgresql@15/bin}
PORT=${PG_PORT:-55469}
WORK=${1:-$(mktemp -d)}
D=$WORK/pg_debit_notes
rm -rf "$D"; mkdir -p "$D"
"$PG/initdb" -D "$D/data" -U postgres --auth=trust >/dev/null
"$PG/pg_ctl" -D "$D/data" -o "-p $PORT -c listen_addresses=127.0.0.1 -c unix_socket_directories=''" -l "$D/log" start -w >/dev/null
trap '"$PG/pg_ctl" -D "$D/data" stop -m fast >/dev/null 2>&1' EXIT
Q() { "$PG/psql" -h 127.0.0.1 -p "$PORT" -U postgres -X -q -v ON_ERROR_STOP=1 "$@"; }

Q <<'SQL'
create role anon; create role authenticated; create role service_role;
create schema auth;
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('test.uid', true), '')::uuid $$;
create function public.user_has_business_access(uuid, uuid) returns boolean language sql stable as $$
  select coalesce(current_setting('test.access', true), 'on') = 'on' $$;
create type public.ncf_type as enum ('B01','B02','B03','B04','B14','B15','B16','E31','E32','E33','E34','E44','E45');
create table public.businesses(id uuid primary key);
create table public.fiscal_documents(
  id uuid primary key default gen_random_uuid(), business_id uuid not null, order_id uuid, check_id uuid,
  payment_id uuid, customer_id uuid, ncf_type public.ncf_type not null, ncf_number text not null,
  ncf_sequence_id uuid, customer_rnc text, customer_name text, customer_address text,
  subtotal numeric, discount numeric, tax_exempt numeric, taxable_amount numeric, itbis_amount numeric,
  service_fee numeric, tip numeric, total numeric, status text default 'active',
  is_electronic boolean default false, ecf_status text default 'pending', alanube_document_id text,
  related_document_id uuid, modification_code smallint, modification_reason text,
  issued_by uuid, idempotency_key text, issued_at timestamptz default now(),
  constraint fiscal_documents_business_id_ncf_number_key unique (business_id, ncf_number));
-- Como en prod (20260513_0002): un solo comprobante activo por orden/subcuenta.
create unique index idx_fd_unique_active_per_scope
  on public.fiscal_documents (order_id, coalesce(check_id, '00000000-0000-0000-0000-000000000000'::uuid))
  where status = 'active';
create unique index idx_fiscal_docs_idempotency on public.fiscal_documents (business_id, idempotency_key)
  where idempotency_key is not null;
create table public.fiscal_document_items(
  id uuid primary key default gen_random_uuid(), document_id uuid not null, order_item_id uuid,
  product_name text not null, quantity numeric not null, unit_price numeric not null, discount numeric default 0,
  is_tax_exempt boolean default false, tax_rate numeric default 18, tax_amount numeric default 0, total numeric not null);
create table public.ncf_sequences(id uuid primary key default gen_random_uuid(), business_id uuid,
  ncf_type public.ncf_type, current_number bigint default 0, range_end bigint default 100,
  is_active boolean default true, expiration_date date, created_at timestamptz default now());
create function public.generate_ncf(p_business_id uuid, p_type public.ncf_type) returns text
language plpgsql as $$
declare v bigint;
begin
  update public.ncf_sequences set current_number = current_number + 1
   where business_id = p_business_id and ncf_type = p_type and is_active returning current_number into v;
  return p_type::text || lpad(v::text, 10, '0');
end $$;
create function public.test_assert(ok boolean, msg text) returns void language plpgsql as $$
begin if not coalesce(ok, false) then raise exception 'FAIL: %', msg; end if; raise notice 'ok: %', msg; end $$;

insert into businesses values ('b0000000-0000-0000-0000-000000000001'), ('b0000000-0000-0000-0000-000000000002');
-- e-CF aceptado, e-CF pendiente, papel B02, nota de crédito, anulado.
insert into fiscal_documents(id, business_id, order_id, ncf_type, ncf_number, customer_rnc, customer_name, total,
                             is_electronic, ecf_status, alanube_document_id, status) values
 ('d0000000-0000-0000-0000-000000000001','b0000000-0000-0000-0000-000000000001','a0000000-0000-0000-0000-000000000001','E31','E310000000010','131999999','CLIENTE SRL',1180,true,'accepted','01ALANUBE','active'),
 ('d0000000-0000-0000-0000-000000000002','b0000000-0000-0000-0000-000000000001',null,'E32','E320000000020',null,'Consumidor Final',500,true,'pending',null,'active'),
 ('d0000000-0000-0000-0000-000000000003','b0000000-0000-0000-0000-000000000002',null,'B02','B0200000030',null,'Consumidor Final',300,false,'pending',null,'active'),
 ('d0000000-0000-0000-0000-000000000004','b0000000-0000-0000-0000-000000000001',null,'E34','E340000000001',null,null,100,true,'accepted','01X','active'),
 ('d0000000-0000-0000-0000-000000000005','b0000000-0000-0000-0000-000000000001',null,'E32','E320000000021',null,null,100,true,'accepted','01Y','cancelled');
SQL

Q -f "$M/20261116_0003_debit_notes.sql" >/dev/null
Q -f "$M/20261116_0003_debit_notes.sql" >/dev/null

Q <<'SQL'
do $$
declare
  r jsonb; r2 jsonb; n uuid; failed boolean;
  e31 uuid := 'd0000000-0000-0000-0000-000000000001';
  lines jsonb := '[{"concept":"Cargo por servicio adicional","amount":"100","itbis_rate":18},
                   {"concept":"Agua (exenta)","amount":50.5,"itbis_rate":0}]';
begin
  -- Sin secuencia E33: no emite nada.
  r := fn_issue_debit_note(e31, lines, 'Faltó cobrar', gen_random_uuid());
  perform test_assert(r->>'status' = 'no_sequence', 'sin secuencia E33: no_sequence');
  -- Secuencia E33 sin vencimiento: no quema número.
  insert into ncf_sequences(business_id, ncf_type) values ('b0000000-0000-0000-0000-000000000001','E33');
  r := fn_issue_debit_note(e31, lines, 'Faltó cobrar', gen_random_uuid());
  perform test_assert(r->>'status' = 'no_sequence_due_date'
    and (select current_number = 0 from ncf_sequences where ncf_type = 'E33'), 'E33 sin vencimiento: no quema número');
  update ncf_sequences set expiration_date = current_date + 365 where ncf_type = 'E33';

  -- Validaciones.
  perform test_assert(fn_issue_debit_note(e31, lines, '  ', gen_random_uuid())->>'reason' = 'sin_motivo', 'motivo obligatorio');
  perform test_assert(fn_issue_debit_note(e31, '[]', 'x', gen_random_uuid())->>'reason' = 'sin_lineas', 'al menos una línea');
  perform test_assert(fn_issue_debit_note(e31, '[{"concept":"x","amount":"-5"}]', 'x', gen_random_uuid())->>'reason' = 'linea_invalida', 'monto negativo');
  perform test_assert(fn_issue_debit_note(e31, '[{"concept":"x","amount":"abc"}]', 'x', gen_random_uuid())->>'reason' = 'linea_invalida', 'monto no numérico');
  perform test_assert(fn_issue_debit_note(e31, '[{"concept":"x","amount":10,"itbis_rate":16}]', 'x', gen_random_uuid())->>'reason' = 'linea_invalida', 'tasa distinta de 18/0');
  perform test_assert(fn_issue_debit_note(e31, '[{"concept":"","amount":10}]', 'x', gen_random_uuid())->>'reason' = 'linea_invalida', 'concepto vacío');
  perform test_assert(fn_issue_debit_note('d0000000-0000-0000-0000-000000000002', lines, 'x', gen_random_uuid())->>'reason' = 'no_aceptado', 'e-CF no aceptado: no');
  perform test_assert(fn_issue_debit_note('d0000000-0000-0000-0000-000000000004', lines, 'x', gen_random_uuid())->>'reason' = 'es_nota', 'sobre una nota: no');
  perform test_assert(fn_issue_debit_note('d0000000-0000-0000-0000-000000000005', lines, 'x', gen_random_uuid())->>'reason' = 'anulado', 'original anulado: no');
  perform test_assert(fn_issue_debit_note(gen_random_uuid(), lines, 'x', gen_random_uuid())->>'status' = 'not_found', 'original inexistente');

  -- Emisión.
  n := gen_random_uuid();
  r := fn_issue_debit_note(e31, lines, 'Faltó cobrar el servicio', n);
  perform test_assert(r->>'status' = 'issued' and r->>'ncf_number' = 'E330000000001' and r->>'ncf_type' = 'E33'
    and (r->>'is_electronic')::boolean and (r->>'total')::numeric = 168.50, 'emite E33 con total 100 + 18 + 50.50 = 168.50');
  perform test_assert((select taxable_amount = 100 and tax_exempt = 50.50 and itbis_amount = 18 and subtotal = 150.50
       and total = 168.50 and related_document_id = e31 and modification_code = 3 and modification_reason = 'Faltó cobrar el servicio'
       and customer_rnc = '131999999' and customer_name = 'CLIENTE SRL' and payment_id is null
       and order_id is null and check_id is null and is_electronic and status = 'active'
       from fiscal_documents where id = (r->>'debit_note_id')::uuid), 'montos, cliente y referencia guardados');
  perform test_assert((select count(*) = 2 and sum(total) = 168.50 and bool_and(quantity = 1)
       and count(*) filter (where is_tax_exempt and tax_rate = 0 and tax_amount = 0 and unit_price = 50.50) = 1
       and count(*) filter (where tax_rate = 18 and tax_amount = 18 and unit_price = 100) = 1
       from fiscal_document_items where document_id = (r->>'debit_note_id')::uuid), 'líneas guardadas con ITBIS por línea');
  perform test_assert((select status = 'active' and related_document_id is null from fiscal_documents where id = e31),
    'el original sigue activo y sin tocar');

  -- Doble toque: la misma solicitud devuelve la misma nota, sin gastar número.
  r2 := fn_issue_debit_note(e31, lines, 'Faltó cobrar el servicio', n);
  perform test_assert(r2->>'status' = 'already_issued' and r2->>'debit_note_id' = r->>'debit_note_id'
    and (select current_number = 1 from ncf_sequences where ncf_type = 'E33'), 'idempotente por request_id');

  -- Otra nota de débito al mismo original: permitido.
  r2 := fn_issue_debit_note(e31, '[{"concept":"Recargo","amount":10}]', 'Recargo', gen_random_uuid());
  perform test_assert(r2->>'ncf_number' = 'E330000000002' and (r2->>'total')::numeric = 11.80, 'segunda nota al mismo original');

  -- Papel: B02 → B03.
  insert into ncf_sequences(business_id, ncf_type) values ('b0000000-0000-0000-0000-000000000002','B03');
  r := fn_issue_debit_note('d0000000-0000-0000-0000-000000000003', '[{"concept":"Cargo","amount":20}]', 'Cargo', gen_random_uuid());
  perform test_assert(r->>'ncf_type' = 'B03' and not (r->>'is_electronic')::boolean, 'papel: B03 sin vencimiento');

  -- Sin acceso al negocio: error.
  perform set_config('test.uid', 'c0000000-0000-0000-0000-000000000001', true);
  perform set_config('test.access', 'off', true);
  failed := false;
  begin perform fn_issue_debit_note(e31, lines, 'x', gen_random_uuid());
  exception when insufficient_privilege then failed := true; end;
  perform test_assert(failed, 'sin acceso al negocio: 42501');
end $$;
SQL

Q -f "$M/20261116_0003_debit_notes_ROLLBACK.sql" >/dev/null
Q -c "select test_assert(to_regprocedure('public.fn_issue_debit_note(uuid,jsonb,text,uuid)') is null and (select count(*) = 3 from fiscal_documents where ncf_type in ('E33','B03')), 'rollback quita la función y deja las notas')"
echo "ALL OK"
