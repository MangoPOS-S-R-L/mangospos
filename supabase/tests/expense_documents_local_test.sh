#!/usr/bin/env bash
# Postgres local desechable; no toca ninguna base remota.
# Prueba 20261116_0006: fn_issue_expense_document (E41/B11 compras, E43/B13 gastos menores).
set -euo pipefail
REPO=$(cd "$(dirname "$0")/../.." && pwd)
M=$REPO/supabase/migrations
PG=${PG_BIN:-/opt/homebrew/opt/postgresql@15/bin}
PORT=${PG_PORT:-55471}
WORK=${1:-$(mktemp -d)}
D=$WORK/pg_expense_docs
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
create type public.ncf_type as enum ('B01','B02','B03','B04','B11','B13','B14','B15','B16',
  'E31','E32','E33','E34','E41','E43','E44','E45');
create type public.purchase_status as enum ('draft','sent','partial','received','cancelled');
create table public.businesses(id uuid primary key);
create table public.fiscal_settings(business_id uuid primary key, ecf_enabled boolean default false);
create table public.purchase_orders(id uuid primary key, business_id uuid not null,
  status public.purchase_status default 'received', ncf varchar(20));
create table public.supplier_credits(id uuid primary key default gen_random_uuid(),
  purchase_order_id uuid references public.purchase_orders(id), ncf varchar(20));
create table public.fiscal_documents(
  id uuid primary key default gen_random_uuid(), business_id uuid not null, order_id uuid, check_id uuid,
  payment_id uuid, customer_id uuid, ncf_type public.ncf_type not null, ncf_number text not null,
  ncf_sequence_id uuid, customer_rnc text, customer_name text not null, customer_address text,
  subtotal numeric, discount numeric, tax_exempt numeric, taxable_amount numeric, itbis_amount numeric,
  service_fee numeric, tip numeric, total numeric, status text default 'active',
  is_electronic boolean default false, ecf_status text default 'pending', alanube_document_id text,
  related_document_id uuid, issued_by uuid, idempotency_key text, issued_at timestamptz default now(),
  constraint fiscal_documents_business_id_ncf_number_key unique (business_id, ncf_number));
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
  return p_type::text || lpad(v::text, case when p_type::text like 'E%' then 10 else 8 end, '0');
end $$;
create function public.test_assert(ok boolean, msg text) returns void language plpgsql as $$
begin if not coalesce(ok, false) then raise exception 'FAIL: %', msg; end if; raise notice 'ok: %', msg; end $$;

-- b1 con e-CF, b2 en papel.
insert into businesses values ('b0000000-0000-0000-0000-000000000001'), ('b0000000-0000-0000-0000-000000000002');
insert into fiscal_settings values ('b0000000-0000-0000-0000-000000000001', true), ('b0000000-0000-0000-0000-000000000002', false);
insert into purchase_orders(id, business_id, status, ncf) values
 ('c0000000-0000-0000-0000-000000000001','b0000000-0000-0000-0000-000000000001','received',null),
 ('c0000000-0000-0000-0000-000000000002','b0000000-0000-0000-0000-000000000001','sent',null),
 ('c0000000-0000-0000-0000-000000000003','b0000000-0000-0000-0000-000000000001','received','B0100000099'),
 ('c0000000-0000-0000-0000-000000000004','b0000000-0000-0000-0000-000000000002','received',' ');
insert into supplier_credits(purchase_order_id, ncf) values ('c0000000-0000-0000-0000-000000000001', null);
SQL

Q -f "$M/20261116_0006_purchase_minor_expense_documents.sql" >/dev/null
Q -f "$M/20261116_0006_purchase_minor_expense_documents.sql" >/dev/null

Q <<'SQL'
do $$
declare
  b1 uuid := 'b0000000-0000-0000-0000-000000000001';
  b2 uuid := 'b0000000-0000-0000-0000-000000000002';
  po uuid := 'c0000000-0000-0000-0000-000000000001';
  r jsonb; r2 jsonb; n uuid; failed boolean;
  -- Servicio gravado 1,000 + pescado (bien) 2.5 lb × 300 exento.
  lines jsonb := '[{"concept":"Mantenimiento de nevera","quantity":1,"unit_price":"1000","itbis_rate":18,"good_service":2},
                   {"concept":"Pescado","quantity":"2.5","unit_price":300,"itbis_rate":0,"good_service":1}]';
  f fiscal_documents%rowtype;
begin
  -- Sin secuencia E41: no emite nada.
  r := fn_issue_expense_document(b1, 'purchase', lines, 'Juan Pérez', '001-1234567-8', null, 1::smallint, 100, 10, gen_random_uuid());
  perform test_assert(r->>'status' = 'no_sequence' and r->>'ncf_type' = 'E41', 'e-CF sin secuencia E41: no_sequence');
  insert into ncf_sequences(business_id, ncf_type) values (b1, 'E41'), (b1, 'E43');
  r := fn_issue_expense_document(b1, 'purchase', lines, 'Juan Pérez', '00112345678', null, 1::smallint, 100, 10, gen_random_uuid());
  perform test_assert(r->>'status' = 'no_sequence_due_date'
    and (select current_number = 0 from ncf_sequences where ncf_type = 'E41'), 'E41 sin vencimiento: no quema número');
  update ncf_sequences set expiration_date = current_date + 365 where business_id = b1;

  -- Validaciones.
  perform test_assert(fn_issue_expense_document(b1, 'purchase', lines, ' ', '00112345678', null, 1::smallint, 100, 10, gen_random_uuid())->>'reason' = 'sin_proveedor', 'proveedor obligatorio');
  perform test_assert(fn_issue_expense_document(b1, 'purchase', lines, 'Juan', '1234', null, 1::smallint, 100, 10, gen_random_uuid())->>'reason' = 'rnc_invalido', 'RNC/cédula de 9 u 11 dígitos');
  perform test_assert(fn_issue_expense_document(b1, 'purchase', lines, 'Juan', '00112345678', null, 1::smallint, 120, 10, gen_random_uuid())->>'reason' = 'retencion_invalida', 'retención > 100 %');
  perform test_assert(fn_issue_expense_document(b1, 'purchase', lines, 'Juan', '00112345678', null, 3::smallint, 100, 10, gen_random_uuid())->>'reason' = 'tipo_pago_invalido', 'tipo de pago 1 o 2');
  perform test_assert(fn_issue_expense_document(b1, 'purchase', '[]', 'Juan', '00112345678', null, 1::smallint, 100, 10, gen_random_uuid())->>'reason' = 'sin_lineas', 'al menos una línea');
  perform test_assert(fn_issue_expense_document(b1, 'purchase', '[{"concept":"x","unit_price":"-5"}]', 'Juan', '00112345678', null, 1::smallint, 0, 0, gen_random_uuid())->>'reason' = 'linea_invalida', 'precio negativo');
  perform test_assert(fn_issue_expense_document(b1, 'purchase', '[{"concept":"x","unit_price":5,"itbis_rate":16}]', 'Juan', '00112345678', null, 1::smallint, 0, 0, gen_random_uuid())->>'reason' = 'linea_invalida', 'tasa distinta de 18/0');
  perform test_assert(fn_issue_expense_document(b1, 'purchase', '[{"concept":"x","unit_price":5,"good_service":3}]', 'Juan', '00112345678', null, 1::smallint, 0, 0, gen_random_uuid())->>'reason' = 'linea_invalida', 'bien/servicio 1 o 2');
  perform test_assert(fn_issue_expense_document(b1, 'purchase', '[{"concept":"x","quantity":"0.001","unit_price":1}]', 'Juan', '00112345678', null, 1::smallint, 0, 0, gen_random_uuid())->>'reason' = 'linea_invalida', 'monto que redondea a 0');
  perform test_assert(fn_issue_expense_document(b1, 'minor_expense', '[{"concept":"Parqueo","unit_price":100,"itbis_rate":18}]', null, null, null, 1::smallint, 0, 0, gen_random_uuid())->>'reason' = 'gasto_con_itbis', 'gasto menor: todo exento');
  perform test_assert(fn_issue_expense_document(b1, 'minor_expense', '[{"concept":"Parqueo","unit_price":100}]', null, null, po, 1::smallint, 0, 0, gen_random_uuid())->>'reason' = 'gasto_con_compra', 'gasto menor no se liga a una compra');
  perform test_assert(fn_issue_expense_document(b1, 'purchase', lines, 'Juan', '00112345678', 'c0000000-0000-0000-0000-000000000002', 1::smallint, 100, 10, gen_random_uuid())->>'reason' = 'compra_no_recibida', 'compra sin recibir: no');
  perform test_assert(fn_issue_expense_document(b1, 'purchase', lines, 'Juan', '00112345678', 'c0000000-0000-0000-0000-000000000003', 1::smallint, 100, 10, gen_random_uuid())->>'reason' = 'compra_con_ncf', 'compra que ya trae NCF: no');
  perform test_assert(fn_issue_expense_document(b1, 'purchase', lines, 'Juan', '00112345678', 'c0000000-0000-0000-0000-000000000004', 1::smallint, 100, 10, gen_random_uuid())->>'status' = 'not_found', 'compra de otro negocio: no');
  failed := false;
  begin perform fn_issue_expense_document(b1, 'venta', lines, 'Juan', '00112345678', null, 1::smallint, 0, 0, gen_random_uuid());
  exception when invalid_parameter_value then failed := true; end;
  perform test_assert(failed, 'p_kind desconocido: 22023');
  perform test_assert((select current_number = 0 from ncf_sequences where ncf_type = 'E41'), 'ninguna validación gastó número');

  -- Emisión desde la compra: E41, retenciones solo al servicio.
  n := gen_random_uuid();
  r := fn_issue_expense_document(b1, 'purchase', lines, '  Juan Pérez ', '001-1234567-8', po, 2::smallint, 100, 10, n);
  perform test_assert(r->>'status' = 'issued' and r->>'ncf_number' = 'E410000000001' and r->>'ncf_type' = 'E41'
    and (r->>'is_electronic')::boolean, 'emite E41');
  -- 1,000 + 180 ITBIS + 750 exento = 1,930; retiene 180 ITBIS y 100 ISR (solo el servicio).
  perform test_assert((r->>'total')::numeric = 1930 and (r->>'itbis_withheld')::numeric = 180
    and (r->>'isr_withheld')::numeric = 100, 'total 1,930 y retenciones 180 + 100');
  select * into f from fiscal_documents where id = (r->>'document_id')::uuid;
  perform test_assert(f.customer_name = 'Juan Pérez' and f.customer_rnc = '00112345678' and f.order_id is null
    and f.payment_id is null and f.taxable_amount = 1000 and f.tax_exempt = 750 and f.itbis_amount = 180
    and f.subtotal = 1750 and f.total = 1930 and f.payment_type = 2 and f.itbis_withheld = 180
    and f.isr_withheld = 100 and f.purchase_order_id = po and f.status = 'active', 'documento: proveedor, montos, crédito y compra');
  perform test_assert((select count(*) = 2
       and count(*) filter (where good_service = 2 and tax_rate = 18 and tax_amount = 180 and itbis_withheld = 180
                                 and isr_withheld = 100 and quantity = 1 and unit_price = 1000 and total = 1180) = 1
       and count(*) filter (where good_service = 1 and is_tax_exempt and itbis_withheld = 0 and isr_withheld = 0
                                 and quantity = 2.5 and unit_price = 300 and total = 750) = 1
       from fiscal_document_items where document_id = f.id), 'líneas con bien/servicio y retención por línea');
  perform test_assert((select ncf = 'E410000000001' from purchase_orders where id = po)
    and (select ncf = 'E410000000001' from supplier_credits where purchase_order_id = po), 'la compra y su CxP quedan con el NCF');

  -- Doble toque: mismo documento, sin gastar número.
  r2 := fn_issue_expense_document(b1, 'purchase', lines, 'Juan Pérez', '00112345678', po, 2::smallint, 100, 10, n);
  perform test_assert(r2->>'status' = 'already_issued' and r2->>'document_id' = r->>'document_id'
    and (select current_number = 1 from ncf_sequences where ncf_type = 'E41'), 'idempotente por request_id');
  -- Otra solicitud sobre la misma compra: ya tiene NCF.
  perform test_assert(fn_issue_expense_document(b1, 'purchase', lines, 'Juan', '00112345678', po, 1::smallint, 100, 10, gen_random_uuid())->>'reason' = 'compra_con_ncf', 'segunda vez sobre la compra: no');

  -- Cantidad con más de 2 decimales: 1 unidad por el monto.
  r := fn_issue_expense_document(b1, 'purchase', '[{"concept":"Queso","quantity":"0.125","unit_price":"480"}]',
                                 'Ana', '131999999', null, 1::smallint, 100, 10, gen_random_uuid());
  perform test_assert(r->>'ncf_number' = 'E410000000002' and (r->>'itbis_withheld')::numeric = 0
    and (select quantity = 1 and unit_price = 60 and total = 60 from fiscal_document_items
         where document_id = (r->>'document_id')::uuid), 'suelto, bien sin retención, 0.125 × 480 = 1 × 60');

  -- Gasto menor electrónico: E43, sin comprador, todo exento.
  r := fn_issue_expense_document(b1, 'minor_expense', '[{"concept":"Parqueo","unit_price":150,"good_service":2},
                                                        {"concept":"Peaje","quantity":2,"unit_price":"60"}]',
                                 null, '00112345678', null, null, 100, 10, gen_random_uuid());
  perform test_assert(r->>'ncf_number' = 'E430000000001' and (r->>'total')::numeric = 270
    and (r->>'itbis_withheld')::numeric = 0 and (r->>'isr_withheld')::numeric = 0, 'E43: 150 + 120 = 270, sin retenciones');
  perform test_assert((select customer_name = 'Gastos menores' and customer_rnc is null and tax_exempt = 270
       and taxable_amount = 0 and itbis_amount = 0 and payment_type = 1 from fiscal_documents
       where id = (r->>'document_id')::uuid), 'E43 guardado exento y sin RNC');

  -- Papel: B11 / B13.
  insert into ncf_sequences(business_id, ncf_type) values (b2, 'B11'), (b2, 'B13');
  r := fn_issue_expense_document(b2, 'purchase', lines, 'Pedro', '00112345678', 'c0000000-0000-0000-0000-000000000004', 1::smallint, 0, 0, gen_random_uuid());
  perform test_assert(r->>'ncf_type' = 'B11' and not (r->>'is_electronic')::boolean and r->>'ncf_number' = 'B1100000001'
    and (select ncf = 'B1100000001' from purchase_orders where id = 'c0000000-0000-0000-0000-000000000004'),
    'papel: B11 sin vencimiento; compra con NCF en blanco se llena');
  r := fn_issue_expense_document(b2, 'minor_expense', '[{"concept":"Taxi","unit_price":300}]', 'Taxi Ágora', null, null, 1::smallint, 0, 0, gen_random_uuid());
  perform test_assert(r->>'ncf_type' = 'B13' and (select customer_name = 'Taxi Ágora' from fiscal_documents
    where id = (r->>'document_id')::uuid), 'papel: B13 con referencia libre');

  -- Una compra, un comprobante activo (índice), aunque se borre el NCF a mano.
  update purchase_orders set ncf = null where id = po;
  perform test_assert(fn_issue_expense_document(b1, 'purchase', lines, 'Juan', '00112345678', po, 1::smallint, 100, 10, gen_random_uuid())->>'reason' = 'compra_con_comprobante', 'compra con E41 activo: no otro');

  -- Sin acceso al negocio: error.
  perform set_config('test.uid', 'c0000000-0000-0000-0000-0000000000ff', true);
  perform set_config('test.access', 'off', true);
  failed := false;
  begin perform fn_issue_expense_document(b1, 'minor_expense', '[{"concept":"x","unit_price":1}]', null, null, null, 1::smallint, 0, 0, gen_random_uuid());
  exception when insufficient_privilege then failed := true; end;
  perform test_assert(failed, 'sin acceso al negocio: 42501');
end $$;
SQL

Q -f "$M/20261116_0006_purchase_minor_expense_documents_ROLLBACK.sql" >/dev/null
Q -c "select test_assert(to_regprocedure('public.fn_issue_expense_document(uuid,text,jsonb,text,text,uuid,smallint,numeric,numeric,uuid)') is null
  and to_regclass('public.uq_fiscal_documents_purchase_order') is null
  and (select count(*) = 5 from fiscal_documents where ncf_type in ('E41','E43','B11','B13')), 'rollback quita función e índice y deja los documentos')"
echo "ALL OK"
