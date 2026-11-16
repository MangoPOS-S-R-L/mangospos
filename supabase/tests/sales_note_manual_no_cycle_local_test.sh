#!/usr/bin/env bash
# Postgres 15 desechable. Prueba 20261116_0002 (nota de venta sin ciclo) sobre los
# emisores y triggers REALES de 20261008_0002; generate_ncf usa una secuencia local.
# bash supabase/tests/sales_note_manual_no_cycle_local_test.sh [carpeta_trabajo]
set -euo pipefail
REPO=$(cd "$(dirname "$0")/../.." && pwd)
M=$REPO/supabase/migrations
PG=${PG_BIN:-/opt/homebrew/opt/postgresql@15/bin}
PORT=${PG_PORT:-55466}
WORK=${1:-$(mktemp -d)}
D=$WORK/pg_sales_note_no_cycle
mkdir -p "$D"
"$PG/initdb" -D "$D/data" -U postgres --auth=trust >/dev/null
"$PG/pg_ctl" -D "$D/data" -o "-p $PORT -c listen_addresses=127.0.0.1 -c unix_socket_directories=''" \
  -l "$D/log" start -w >/dev/null
trap '"$PG/pg_ctl" -D "$D/data" stop -m fast >/dev/null 2>&1' EXIT
Q() { "$PG/psql" -h 127.0.0.1 -p "$PORT" -U postgres -X -q -v ON_ERROR_STOP=1 "$@"; }

Q <<'SQL'
create role authenticated; create role anon; create role service_role;
create schema auth;
create function auth.role() returns text language sql stable as $$
  select case when current_setting('test.role', true) = 'sql-admin' then null
              else coalesce(nullif(current_setting('test.role', true), ''), 'authenticated') end
$$;
create function auth.uid() returns uuid language sql stable as $$
  select 'a0000000-0000-0000-0000-000000000001'::uuid
$$;
create function public.is_member_of_business(uuid) returns boolean language sql stable as $$
  select coalesce(nullif(current_setting('test.authorized', true), ''), 'on') = 'on'
$$;
create function public.user_has_business_access(uuid,uuid) returns boolean language sql as $$select true$$;
create function public.user_business_role(uuid,uuid) returns text language sql as $$select 'owner'$$;
alter default privileges in schema public grant all on tables to anon, authenticated;
alter default privileges in schema public grant execute on functions to anon, authenticated;
grant usage on schema public, auth to anon, authenticated, service_role;
create type public.ncf_type as enum ('B01','B02','B04','E31','E32');
create table public.businesses(id uuid primary key);
create table public.business_settings(id uuid default gen_random_uuid(), business_id uuid unique not null);
create table public.customers(id uuid primary key, tax_id text, name text);
create table public.zones(id uuid primary key default gen_random_uuid(), business_id uuid);
create table public.dining_tables(id uuid primary key default gen_random_uuid(), zone_id uuid);
create table public.table_sessions(id uuid primary key, business_id uuid, table_id uuid, customer_id uuid, customer_name text);
create table public.orders(id uuid primary key default gen_random_uuid(), session_id uuid,
  closed_at timestamptz, subtotal numeric default 100, tax numeric default 0,
  service_fee numeric default 0, discounts numeric default 0, total numeric default 100);
create table public.order_checks(id uuid primary key default gen_random_uuid(), order_id uuid,
  position integer default 1, is_closed boolean default false, closed_at timestamptz,
  requested_ncf_type public.ncf_type, subtotal numeric default 100, tax numeric default 0,
  service_fee numeric default 0, discounts numeric default 0, total numeric default 100);
create table public.payment_methods(id uuid primary key default gen_random_uuid(), business_id uuid, code text);
create table public.payments(id uuid primary key default gen_random_uuid(), business_id uuid,
  order_id uuid, check_id uuid, payment_method_id uuid, amount numeric default 100,
  change_amount numeric default 0, status text default 'completed',
  customer_id uuid, customer_rnc text, processed_by uuid, requested_ncf_type public.ncf_type,
  fiscal_document_id uuid, offline_ncf text, created_at timestamptz default clock_timestamp());
create table public.fiscal_settings(business_id uuid primary key, default_ncf_type public.ncf_type default 'B02',
  ecf_enabled boolean default false);
create table public.fiscal_documents(id uuid primary key default gen_random_uuid(), business_id uuid,
  order_id uuid, payment_id uuid, customer_id uuid, ncf_type public.ncf_type, ncf_number text,
  ncf_sequence_id uuid, customer_name text, customer_rnc text, subtotal numeric, taxable_amount numeric,
  itbis_amount numeric, service_fee numeric, total numeric, status text default 'active',
  ecf_status text, is_electronic boolean, offline_issued boolean default false,
  created_at timestamptz default clock_timestamp(),
  constraint fiscal_documents_business_id_ncf_number_key unique(business_id,ncf_number));
create table public.ncf_sequences(id uuid default gen_random_uuid(), business_id uuid,
  ncf_type public.ncf_type, prefix text, current_number bigint default 0, range_end bigint default 10000,
  is_active boolean default true, expiration_date date, created_at timestamptz default now());
create function public.generate_ncf(p_business_id uuid,p_type public.ncf_type) returns text
language plpgsql as $$
declare v_num bigint;
begin
  update public.ncf_sequences set current_number = current_number + 1
  where business_id = p_business_id and ncf_type = p_type returning current_number into v_num;
  return p_type::text || lpad(v_num::text,8,'0');
end $$;
insert into public.businesses values
  ('b0000000-0000-0000-0000-000000000001'), ('b0000000-0000-0000-0000-000000000002');
insert into public.business_settings(business_id) select id from public.businesses;
insert into public.table_sessions(id,business_id) select id,id from public.businesses;
insert into public.fiscal_settings(business_id) select id from public.businesses;
insert into public.payment_methods(business_id,code)
  select b.id,m.code from public.businesses b cross join (values ('cash'),('card'),('transfer')) m(code);
insert into public.ncf_sequences(business_id,ncf_type,prefix)
  select b.id,t.kind::public.ncf_type,t.kind from public.businesses b
  cross join (values ('B01'),('B02'),('E31'),('E32')) t(kind);
SQL

Q -f "$M/20260513_0002_fd_per_container.sql" >/dev/null
Q -f "$M/20260620_0003_fix_fiscal_document_per_check_reuse.sql" >/dev/null
Q -f "$M/20260910_0001_sales_notes.sql" >/dev/null
Q -f "$M/20261008_0002_sales_note_cash_cycle.sql" >/dev/null
Q -f "$M/20261008_0002_sales_note_cash_cycle.sql" >/dev/null

Q <<'SQL'
update public.business_settings set sales_note_enabled = true;
create function public.test_assert(p_ok boolean,p_message text) returns void language plpgsql as $$
begin
  if not coalesce(p_ok,false) then raise exception 'FAIL: %',p_message; end if;
  raise notice 'ok: %',p_message;
end $$;
create function public.test_open_sale(p_method text default 'cash',p_type public.ncf_type default 'B02',
  p_note boolean default true,p_business uuid default 'b0000000-0000-0000-0000-000000000001')
returns uuid language plpgsql as $$
declare v_order uuid;
begin
  insert into public.orders(session_id,is_sales_note) values (p_business,p_note) returning id into v_order;
  insert into public.order_checks(order_id,position) values (v_order,1);
  insert into public.payments(business_id,order_id,payment_method_id,requested_ncf_type)
    select p_business,v_order,pm.id,p_type from public.payment_methods pm
    where pm.business_id=p_business and pm.code=p_method;
  return v_order;
end $$;
create function public.test_sale(p_method text default 'cash',p_type public.ncf_type default 'B02',
  p_note boolean default true,p_business uuid default 'b0000000-0000-0000-0000-000000000001')
returns uuid language plpgsql as $$
declare v_order uuid;
begin
  v_order := public.test_open_sale(p_method,p_type,p_note,p_business);
  update public.orders set closed_at=clock_timestamp() where id=v_order;
  return v_order;
end $$;

SQL

B=b0000000-0000-0000-0000-000000000001

# Antes: el ciclo de 20261008_0002 sigue activo (3 notas → la 4ª sale factura).
Q <<'SQL'
do $$
declare o uuid; n int; b uuid := 'b0000000-0000-0000-0000-000000000001';
begin
  for n in 1..3 loop perform public.test_sale(); end loop;
  o := public.test_sale();
  perform public.test_assert(exists(select 1 from fiscal_documents where order_id=o)
    and (select sales_note_count=0 from business_settings where business_id=b),
    'antes: con el ciclo, la 4ª nota pedida sale factura');
  for n in 1..2 loop perform public.test_sale(); end loop;
  perform public.test_assert((select sales_note_count=2 from business_settings where business_id=b),
    'antes: contador en 2 al aplicar la migración');
end $$;
SQL

Q -f "$M/20261116_0002_sales_note_manual_no_cycle.sql" >/dev/null
Q -f "$M/20261116_0002_sales_note_manual_no_cycle.sql" >/dev/null

Q <<'SQL'
do $$
declare o uuid; n int; failed boolean; b uuid := 'b0000000-0000-0000-0000-000000000001';
begin
  perform public.test_assert(not exists(select 1 from pg_trigger where tgname='trg_account_sales_note_cycle'),
    'sin triggers del contador (migración reejecutable)');
  perform public.test_assert((select bool_and(sales_note_count=0) from business_settings),
    'contador en 0 en todos los negocios');
  perform public.test_assert(exists(select 1 from pg_trigger where tgname='trg_guard_sales_note_counter' and tgenabled='O'),
    'el guardián del contador quedó encendido');

  -- Sin cupo: 10 notas seguidas pedidas por el cajero son 10 notas.
  for n in 1..10 loop
    o := public.test_sale();
    perform public.test_assert(exists(select 1 from sales_notes where order_id=o)
      and not exists(select 1 from fiscal_documents where order_id=o),
      'nota '||n||' sin tope');
  end loop;
  perform public.test_assert((select sales_note_count=0 from business_settings where business_id=b),
    'el contador ya no se mueve');

  -- Lo demás sigue igual: si el cajero no la pide, o no es efectivo/consumo, es factura.
  o := public.test_sale('cash','B02',false);
  perform public.test_assert(exists(select 1 from fiscal_documents where order_id=o and ncf_type='B02')
    and not exists(select 1 from sales_notes where order_id=o), 'sin pedir nota: factura B02');
  o := public.test_sale('card','B02',true);
  perform public.test_assert(exists(select 1 from fiscal_documents where order_id=o)
    and not exists(select 1 from sales_notes where order_id=o), 'tarjeta: factura aunque pida nota');
  o := public.test_sale('cash','B01',true);
  perform public.test_assert(exists(select 1 from fiscal_documents where order_id=o and ncf_type='B01')
    and not exists(select 1 from sales_notes where order_id=o), 'crédito fiscal: factura aunque pida nota');

  -- Negocio con la nota apagada: factura.
  update business_settings set sales_note_enabled=false where business_id=b;
  o := public.test_sale();
  perform public.test_assert(exists(select 1 from fiscal_documents where order_id=o)
    and not exists(select 1 from sales_notes where order_id=o), 'nota apagada: factura');
  update business_settings set sales_note_enabled=true where business_id=b;

  -- El cliente sigue sin poder escribir el contador.
  failed := false;
  begin update business_settings set sales_note_count=5 where business_id=b;
  exception when others then failed := sqlerrm like '%SALES_NOTE_COUNTER_READ_ONLY%'; end;
  perform public.test_assert(failed, 'el contador sigue siendo de solo lectura');
end $$;
SQL

# Reversa: el ciclo vuelve (contador desde 0).
Q -f "$M/20261116_0002_sales_note_manual_no_cycle_ROLLBACK.sql" >/dev/null
Q -f "$M/20261116_0002_sales_note_manual_no_cycle_ROLLBACK.sql" >/dev/null
Q <<'SQL'
do $$
declare o uuid; n int; b uuid := 'b0000000-0000-0000-0000-000000000001';
begin
  for n in 1..3 loop perform public.test_sale(); end loop;
  o := public.test_sale();
  perform public.test_assert(exists(select 1 from fiscal_documents where order_id=o),
    'reversa: el ciclo vuelve (la 4ª nota sale factura)');
end $$;
SQL
echo "ALL OK"
