#!/usr/bin/env bash
# =============================================================================
# Prueba LOCAL de 20261020_0004: el historial dice quién AUTORIZÓ con su PIN
# un producto quitado o una mesa anulada / liberada.
# Postgres 15 DESECHABLE con el esquema de change_history_operations_local_test
# y los archivos REALES del repo: 20260709_0001, 20260919_0002, 20261005_0003,
# 20261013_0001, 20261013_0002 y 20261020_0004 (+ su ROLLBACK).
# order_item_removal_approvals se crea como en 20261020_0002 (esa migración
# parcha funciones vivas que aquí no existen); fn_verify_employee_pin y
# user_business_role son stubs. No toca ninguna base real.
#
#   bash supabase/tests/change_history_pin_approvers_local_test.sh [carpeta]
# Variables: PG_BIN (default homebrew postgresql@15), PG_PORT (default 55483).
# =============================================================================
set -u
REPO=$(cd "$(dirname "$0")/../.." && pwd)
M=$REPO/supabase/migrations
PG=${PG_BIN:-/opt/homebrew/opt/postgresql@15/bin}
PORT=${PG_PORT:-55483}
WORK=${1:-$(mktemp -d)}
D=$WORK/pg_change_history_pin
rm -rf "$D"; mkdir -p "$D"
"$PG/initdb" -D "$D/data" -U postgres --auth=trust >/dev/null || exit 1
"$PG/pg_ctl" -D "$D/data" -o "-p $PORT -c listen_addresses=127.0.0.1 -c unix_socket_directories=''" \
  -l "$D/log" start -w >/dev/null || { cat "$D/log"; exit 1; }
trap '"$PG/pg_ctl" -D "$D/data" stop -m fast >/dev/null 2>&1' EXIT
Q() { "$PG/psql" -h 127.0.0.1 -p "$PORT" -U postgres -X -q -v ON_ERROR_STOP=1 "$@"; }
FAIL=0
ok()  { echo "  ok     $1"; }
bad() { echo "  FALLA  $1"; FAIL=1; }
run() {
  local label=$1; shift
  if OUT=$(Q "$@" 2>&1); then ok "$label";
  else echo "$OUT" | grep -E "ERROR|FALLA" | sed 's/^psql:[^:]*:[0-9]*: //'; bad "$label"; fi
}
expect() { # label, obtenido, esperado
  if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1 — obtuve [$2], esperaba [$3]"; fi
}

BIZ=b0000000-0000-0000-0000-000000000001
OWNER=a0000000-0000-0000-0000-000000000001
TABLET=a0000000-0000-0000-0000-000000000002
ADMIN=a0000000-0000-0000-0000-000000000003
EMP_JUAN=e0000000-0000-0000-0000-000000000002
EMP_MARIA=e0000000-0000-0000-0000-000000000003
ZONE=d1000000-0000-0000-0000-000000000001
T1=d0000000-0000-0000-0000-000000000001
T2=d0000000-0000-0000-0000-000000000002
T3=d0000000-0000-0000-0000-000000000003
REG=c1000000-0000-0000-0000-000000000001
PM_CASH=92000000-0000-0000-0000-000000000001
PM_CARD=92000000-0000-0000-0000-000000000002
WH=93000000-0000-0000-0000-000000000001
WH2=93000000-0000-0000-0000-000000000002
SUP=94000000-0000-0000-0000-000000000001
CUST=95000000-0000-0000-0000-000000000001
EMP_LUIS=e0000000-0000-0000-0000-000000000004

ctx() {
  if [[ -z "$1" ]]; then
    echo "select set_config('request.jwt.claims', '', false), set_config('request.path', '', false);"
  else
    echo "select set_config('request.jwt.claims', '{\"role\":\"authenticated\",\"sub\":\"${2:-$OWNER}\"}', false), set_config('request.path', '$1', false);"
  fi
}
H() { Q -At -c "select $1 from public.change_history where ${2:-true} order by id desc limit 1"; }
N() { Q -At -c "select count(*) from public.change_history where ${1:-true}"; }

echo "== Esquema mínimo"
Q <<SQL || { bad "esquema"; exit 1; }
create role authenticated; create role anon; create role service_role;
create schema auth;
create table auth.users (id uuid primary key, email text);
create function auth.uid() returns uuid language sql stable as \$\$
  select nullif(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub', '')::uuid
\$\$;
grant usage on schema public, auth to anon, authenticated, service_role;
grant execute on function auth.uid() to anon, authenticated, service_role;
alter default privileges in schema public grant all on tables to anon, authenticated;
alter default privileges in schema public grant all on sequences to anon, authenticated;
alter default privileges in schema public grant execute on functions to anon, authenticated;

create type public.order_status as enum ('open','sent_to_kitchen','partially_paid','paid','void');
create type public.item_status as enum ('pending','preparing','ready','served','void','draft','paid');
create type public.order_origin as enum ('dine_in','manual','quick','delivery','self_service');
create type public.movement_type as enum ('purchase','sale','adjustment','transfer_in','transfer_out',
  'waste','return','production_in','production_out');
create type public.purchase_status as enum ('draft','sent','partial','received','cancelled');

create table public.businesses (id uuid primary key, owner_id uuid, business_name text, branch_name text);
create table public.memberships (user_id uuid, business_id uuid, role text);
create table public.user_businesses (id uuid primary key default gen_random_uuid(),
  user_id uuid, business_id uuid, role text);
create table public.roles (id uuid primary key, business_id uuid, name text, level text);
create table public.employees (id uuid primary key, business_id uuid, user_id uuid,
  first_name text not null, last_name text not null, created_at timestamptz default now());
create table public.employee_roles (employee_id uuid, role_id uuid, primary key (employee_id, role_id));
create table public.profiles (id uuid primary key, full_name text);
create table public.permissions (id uuid primary key, code text, name text);
create table public.menus (id uuid primary key default gen_random_uuid(), business_id uuid, name text);
create table public.menu_items (id uuid primary key default gen_random_uuid(), business_id uuid not null,
  name text not null, price numeric default 0, is_active boolean default true, auto_disabled boolean default false);
create table public.menu_item_links (menu_id uuid, item_id uuid, position int default 0,
  primary key (menu_id, item_id));
create table public.zones (id uuid primary key, business_id uuid not null, name text);
create table public.dining_tables (id uuid primary key, zone_id uuid, code text not null, label text,
  state text default 'available');
create table public.payment_methods (id uuid primary key, business_id uuid, name text, code text);
create table public.customers (id uuid primary key, business_id uuid, name text);
create table public.suppliers (id uuid primary key, business_id uuid, name text);
create table public.warehouses (id uuid primary key, business_id uuid, name text);
create table public.inventory_items (id uuid primary key default gen_random_uuid(), business_id uuid, name text);

create table public.table_sessions (id uuid primary key, business_id uuid, table_id uuid,
  origin public.order_origin not null default 'dine_in', note text, closed_at timestamptz);
create table public.orders (id uuid primary key, session_id uuid not null, business_id uuid,
  status_ext public.order_status not null default 'open',
  total numeric(12,2) not null default 0, closed_at timestamptz);
create table public.order_items (
  id uuid primary key default gen_random_uuid(), order_id uuid not null, business_id uuid,
  check_id uuid, product_id uuid, product_name text, qty numeric(10,3) default 1,
  quantity integer not null default 1, unit_price numeric(10,2) default 0, notes text,
  discounts numeric(12,2) not null default 0,
  status public.item_status not null default 'draft', is_takeout boolean default false,
  kitchen_sent_at timestamptz, print_area_code text, created_by_employee_id uuid,
  created_at timestamptz default now());
create table public.order_item_modifiers (item_id uuid, name text, qty numeric);
create table public.order_checks (id uuid primary key, order_id uuid, label text);
create table public.fiscal_documents (id uuid primary key default gen_random_uuid(), business_id uuid,
  order_id uuid, ncf_number text, total numeric, status text default 'active',
  related_document_id uuid, modification_reason text, issued_by uuid, customer_name text);
create table public.payments (id uuid primary key default gen_random_uuid(),
  business_id uuid not null, order_id uuid, check_id uuid, fiscal_document_id uuid,
  payment_method_id uuid, amount numeric not null, change_amount numeric default 0,
  reference text, status text default 'completed', created_at timestamptz default now());

create table public.cash_registers (id uuid primary key, business_id uuid, name text);
create table public.cash_register_sessions (id uuid primary key default gen_random_uuid(),
  cash_register_id uuid, user_id uuid, opened_at timestamptz default now(), closed_at timestamptz,
  start_amount numeric, end_amount numeric, difference numeric, status text default 'open',
  notes text, device_id text, device_name text, variance_flagged boolean default false);
create table public.cash_transaction_reasons (id uuid primary key default gen_random_uuid(),
  business_id uuid, code text, label text);
create table public.cash_transactions (id uuid primary key default gen_random_uuid(),
  session_id uuid not null, amount numeric, type text, description text, related_order_id uuid,
  reason_code text, reason_id uuid, created_by uuid, approved_by uuid,
  approval_pin_used boolean default false, created_at timestamptz default now());
create table public.audit_logs (id uuid primary key default gen_random_uuid(), business_id uuid,
  user_id uuid, action text, reason text, ref_table text, ref_id uuid, created_at timestamptz default now());
create table public.table_session_waiter_changes (id uuid primary key default gen_random_uuid(),
  business_id uuid, session_id uuid, table_id uuid, from_employee_id uuid, to_employee_id uuid,
  changed_by uuid, reason text, items_frozen int, created_at timestamptz default now());
create table public.sales_notes (id uuid primary key default gen_random_uuid(), business_id uuid,
  note_number text, customer_name text, total numeric, status text default 'active',
  cancelled_at timestamptz, cancelled_by uuid, cancellation_reason text);
create table public.customer_credits (id uuid primary key default gen_random_uuid(), business_id uuid,
  customer_id uuid, original_amount numeric, balance numeric, status text default 'pending', notes text,
  cancelled_by uuid);
create table public.credit_payments (id uuid primary key default gen_random_uuid(), credit_id uuid,
  amount numeric, payment_method_id uuid, reference text, received_by uuid, code text, business_id uuid,
  created_at timestamptz default now());
create table public.supplier_credits (id uuid primary key default gen_random_uuid(), business_id uuid,
  supplier_id uuid, invoice_number text, original_amount numeric, balance numeric, due_date date,
  status text default 'pending', notes text, created_by uuid, ncf text);
create table public.supplier_credit_payments (id uuid primary key default gen_random_uuid(),
  supplier_credit_id uuid, amount numeric, payment_method_code text, reference text, paid_by uuid,
  created_at timestamptz default now());
create table public.table_deposit_movements (id uuid primary key default gen_random_uuid(),
  business_id uuid, table_id uuid, type text, amount numeric, balance_after numeric,
  payment_method_id uuid, related_table_id uuid, reference text, note text, created_by uuid,
  created_at timestamptz default now());
create table public.inventory_movements (id uuid primary key default gen_random_uuid(), business_id uuid,
  warehouse_id uuid, item_id uuid, movement_type public.movement_type, quantity numeric,
  cost_per_unit numeric, reference_id uuid, reference_type text, notes text, created_by uuid,
  reason_code text, destination text, created_at timestamptz default now());
create table public.purchase_orders (id uuid primary key default gen_random_uuid(), business_id uuid,
  supplier_id uuid, warehouse_id uuid, order_number text, status public.purchase_status default 'draft',
  subtotal numeric, tax numeric, total numeric, notes text, created_by uuid,
  created_at timestamptz default now(), idempotency_key text);
create table public.fixed_assets (id uuid primary key default gen_random_uuid(), business_id uuid,
  code text, name text);
create table public.fixed_asset_movements (id uuid primary key default gen_random_uuid(), asset_id uuid,
  business_id uuid, event_type text, from_warehouse_name text, to_warehouse_name text,
  from_location_note text, to_location_note text, from_employee_name text, to_employee_name text,
  from_status text, to_status text, changes jsonb, notes text, created_by uuid,
  created_at timestamptz default now());
create table public.device_sessions (id uuid primary key default gen_random_uuid(), business_id uuid,
  device_id text, label text, device_name text, hostname text, user_name text, user_email text,
  employee_name text, revoked_at timestamptz, revoked_by uuid, last_seen_at timestamptz default now());
create table public.loyalty_stamp_programs (id uuid primary key default gen_random_uuid(),
  business_id uuid, name text);
create table public.loyalty_stamp_adjustments (id uuid primary key default gen_random_uuid(),
  business_id uuid, program_id uuid, customer_id uuid, stamps int, reason text, created_by uuid,
  created_at timestamptz default now());

insert into public.businesses values ('$BIZ', '$OWNER', 'Prodigio', 'Piantini');
insert into public.user_businesses (user_id, business_id, role) values
  ('$TABLET', '$BIZ', 'cashier'), ('$ADMIN', '$BIZ', 'admin');
insert into public.employees (id, business_id, user_id, first_name, last_name) values
  ('e0000000-0000-0000-0000-000000000001', '$BIZ', '$OWNER', 'Ana', 'Dueña'),
  ('$EMP_JUAN', '$BIZ', '$TABLET', 'Juan', 'Pérez'),
  ('$EMP_MARIA', '$BIZ', null, 'María', 'Gómez');
insert into public.profiles values ('$ADMIN', 'Luis Admin');
insert into public.zones values ('$ZONE', '$BIZ', 'Terraza');
insert into public.dining_tables (id, zone_id, code, label) values
  ('$T1', '$ZONE', 'M1', 'Mesa 1'), ('$T2', '$ZONE', 'M2', 'Mesa 2'), ('$T3', '$ZONE', 'M3', 'Mesa 3');
insert into public.payment_methods values ('$PM_CASH', '$BIZ', 'Efectivo', 'cash'),
                                          ('$PM_CARD', '$BIZ', 'Tarjeta', 'card');
insert into public.cash_registers values ('$REG', '$BIZ', 'Caja 1');
insert into public.cash_transaction_reasons (business_id, code, label) values
  ('$BIZ', 'change_bank', 'Fondo para cambio'), ('$BIZ', 'petty_cash', 'Caja chica');
insert into public.customers values ('$CUST', '$BIZ', 'Pedro Cliente');
insert into public.suppliers values ('$SUP', '$BIZ', 'Distribuidora Vocatus');
insert into public.warehouses values ('$WH', '$BIZ', 'Bar'), ('$WH2', '$BIZ', 'Principal');

-- Stubs con el nombre real: lo que importa es la pila de llamadas.
create function public.fn_transfer_table_session(p_source_session_id uuid, p_target_table_id uuid,
  p_item_ids uuid[] default null) returns jsonb language plpgsql security definer
  set search_path = public as \$\$
declare
  v_src_order uuid; v_tgt_session uuid; v_tgt_order uuid;
begin
  select id into v_src_order from public.orders where session_id = p_source_session_id
    and status_ext <> 'void' limit 1;
  select s.id, o.id into v_tgt_session, v_tgt_order from public.table_sessions s
    join public.orders o on o.session_id = s.id
    where s.table_id = p_target_table_id and s.closed_at is null and o.status_ext <> 'void' limit 1;
  if p_item_ids is not null then
    update public.order_items set order_id = v_tgt_order where id = any(p_item_ids);
    return '{"mode":"partial"}';
  end if;
  if v_tgt_session is null then
    update public.table_sessions set table_id = p_target_table_id where id = p_source_session_id;
    return '{"mode":"full"}';
  end if;
  update public.order_items set order_id = v_tgt_order where order_id = v_src_order;
  update public.orders set closed_at = now(), status_ext = 'void' where id = v_src_order;
  update public.table_sessions set closed_at = now() where id = p_source_session_id;
  return '{"mode":"full","merged_with_existing":true}';
end \$\$;
create function public.fn_update_item_discount(p_item uuid, p_discount numeric) returns void
  language plpgsql security definer set search_path = public as \$\$
begin update public.order_items set discounts = p_discount where id = p_item; end \$\$;
create function public.fn_confirm_order_to_kitchen(p_order_id uuid) returns void
  language plpgsql security definer set search_path = public as \$\$
begin update public.order_items set status = 'pending'
  where order_id = p_order_id and status in ('draft', 'pending'); end \$\$;
create function public.fn_confirm_order_items_to_kitchen(p_order_id uuid, p_item_ids uuid[]) returns void
  language plpgsql security definer set search_path = public as \$\$
begin update public.order_items set status = 'pending'
  where order_id = p_order_id and id = any(p_item_ids) and status = 'draft'; end \$\$;
-- Cobrar una venta rápida también saca los borradores de 'draft': no es un envío.
create function public.fn_close_order_and_table(p_order_id uuid) returns void
  language plpgsql security definer set search_path = public as \$\$
begin update public.order_items set status = 'paid' where order_id = p_order_id; end \$\$;
create function public.fn_apply_order_edit(p_item uuid, p_discount numeric) returns void
  language plpgsql security definer set search_path = public as \$\$
begin perform public.fn_update_item_discount(p_item, p_discount); end \$\$;
-- Para 20261005_0003 / 20261020_0004: PIN, rol y aprobaciones.
alter table public.employees add column pin text;
create function public.user_business_role(p_user uuid, p_business uuid) returns text
  language sql stable security definer set search_path = public as \$\$
  select coalesce(
    (select 'owner' from public.businesses b where b.id = p_business and b.owner_id = p_user),
    (select ub.role from public.user_businesses ub
      where ub.user_id = p_user and ub.business_id = p_business limit 1))
\$\$;
create function public.fn_verify_employee_pin(p_business_id uuid, p_pin text) returns jsonb
  language sql stable security definer set search_path = public as \$\$
  select jsonb_build_object('employee_id', e.id, 'user_id', e.user_id,
                            'first_name', e.first_name, 'last_name', e.last_name)
  from public.employees e
  where e.business_id = p_business_id and e.pin = trim(p_pin)
  limit 1
\$\$;
create table public.order_item_removal_approvals (
  token                   uuid primary key default gen_random_uuid(),
  business_id             uuid not null,
  order_id                uuid not null,
  item_ids                uuid[] not null,
  approved_by_employee_id uuid,
  approved_by_user_id     uuid,
  requested_by            uuid,
  created_at              timestamptz not null default now(),
  expires_at              timestamptz not null default now() + interval '2 hours'
);

insert into public.employees (id, business_id, user_id, first_name, last_name) values
  ('$EMP_LUIS', '$BIZ', '$ADMIN', 'Luis', 'Admin');
update public.employees set pin = '1111' where first_name = 'Ana';
update public.employees set pin = '2222' where first_name = 'Juan';
update public.employees set pin = '3333' where first_name = 'María';
update public.employees set pin = '4321' where first_name = 'Luis';
SQL
ok "esquema"

run "migración 20260709_0001 (real)" -f "$M/20260709_0001_shared_user_across_branches.sql"
run "migración 20260919_0002 (real)" -f "$M/20260919_0002_order_item_removals.sql"
run "migración 20261005_0003 (real)" -f "$M/20261005_0003_removal_approved_by.sql"
run "migración 20261013_0001" -f "$M/20261013_0001_change_history.sql"
run "migración 20261013_0002" -f "$M/20261013_0002_change_history_operations.sql"

mk_order() { # mesa
  Q -At -c "with s as (insert into public.table_sessions (id, business_id, table_id)
              values (gen_random_uuid(), '$BIZ', '${1:-$T1}') returning id)
            insert into public.orders (id, session_id, business_id, total)
            select gen_random_uuid(), s.id, '$BIZ', 900 from s returning id;" | head -1
}
mk_item() { # orden, nombre, estado, qty
  Q -At -c "insert into public.order_items (order_id, business_id, product_name, qty, quantity, unit_price, status, kitchen_sent_at)
            values ('$1', '$BIZ', '$2', ${4:-1}, ceil(${4:-1})::int, 300, '$3', case when '$3' <> 'draft' then now() end)
            returning id;" | head -1
}
approve_removal() { # orden, ítem, empleado aprobador, usuario aprobador
  Q -c "insert into public.order_item_removal_approvals (business_id, order_id, item_ids, approved_by_employee_id, approved_by_user_id, requested_by)
        values ('$BIZ', '$1', array['$2']::uuid[], '$3', '$4', '$TABLET');" >/dev/null
}
issue_void() { # orden, PIN, operador
  Q -At -c "$(ctx /rpc/fn_issue_order_void_approval $TABLET)
            select public.fn_issue_order_void_approval('$1', '$2', ${3:-null});" | tail -1
}

echo "== Antes de 0004: el aprobador salía como autor"
O=$(mk_order); I_OLD=$(mk_item "$O" 'Old Parr' pending)
Q -c "$(ctx /rpc/fn_delete_item $TABLET) delete from public.order_items where id = '$I_OLD';" >/dev/null
Q -c "update public.order_item_removals set reason_employee_id = '$EMP_JUAN', approved_by_employee_id = '$EMP_LUIS', approved_by_user_id = '$ADMIN' where item_id = '$I_OLD';" >/dev/null
expect "0001: autor = el aprobador (el error)" "$(H "actor_name" "row_id = '$I_OLD'")" "Luis Admin"

run "migración 20261020_0004" -f "$M/20261020_0004_history_pin_approvers.sql"
run "migración 20261020_0004 otra vez (idempotente)" -f "$M/20261020_0004_history_pin_approvers.sql"
expect "la línea vieja se corrige: autor Juan, autorizó Luis" \
  "$(H "actor_name || '|' || (changes ->> 'approved_by')" "row_id = '$I_OLD'")" "Juan Pérez|Luis Admin"
expect "sigue siendo una sola línea" "$(N "row_id = '$I_OLD'")" "1"

echo "== Quitar lo enviado con la aprobación del PIN (token, en línea o en cola)"
O=$(mk_order); I=$(mk_item "$O" 'Pizza' pending)
approve_removal "$O" "$I" "$EMP_LUIS" "$ADMIN"
Q -c "$(ctx /rpc/fn_delete_item $TABLET) delete from public.order_items where id = '$I';" >/dev/null
expect "el registro del POS toma al aprobador" \
  "$(Q -At -c "select approved_by_employee_id from public.order_item_removals where item_id = '$I'")" "$EMP_LUIS"
Q -c "update public.order_item_removals set reason = 'Se equivocó de mesa', reason_employee_id = '$EMP_MARIA' where item_id = '$I';" >/dev/null
expect "historial: lo hizo María, autorizó Luis, con su motivo" \
  "$(H "action || '|' || actor_name || '|' || (changes ->> 'approved_by') || '|' || (changes ->> 'reason')" "row_id = '$I'")" \
  "delete|María Gómez|Luis Admin|Se equivocó de mesa"
expect "la aprobación quedó usada para ese producto" \
  "$(Q -At -c "select '$I' = any(used_item_ids) from public.order_item_removal_approvals where order_id = '$O'")" "t"

echo "== Bajar la cantidad con aprobación; la aprobación sirve una vez"
O=$(mk_order); R=$(mk_item "$O" 'Mojito' pending 3)
approve_removal "$O" "$R" "$EMP_LUIS" "$ADMIN"
Q -c "$(ctx /order_items $TABLET) update public.order_items set qty = 2, quantity = 2, notes = '[REDUCCION:Cliente no quiso]' where id = '$R';" >/dev/null
expect "reducción: autorizó Luis" \
  "$(H "action || '|' || (changes ->> 'approved_by')" "row_id = '$R'")" "update|Luis Admin"
Q -c "$(ctx /order_items $TABLET) update public.order_items set qty = 1, quantity = 1, notes = '[REDUCCION:Cliente no quiso][REDUCCION:Otra vez]' where id = '$R';" >/dev/null
expect "segunda reducción sin PIN: sin aprobador" \
  "$(Q -At -c "select count(*) filter (where approved_by_employee_id is null) || '/' || count(*) from public.order_item_removals where item_id = '$R'")" "1/2"

echo "== Sello después (fn_approve_order_item_removal) y quien se autoriza a sí mismo"
O=$(mk_order); I=$(mk_item "$O" 'Nachos' pending)
Q -c "$(ctx /rpc/fn_delete_item $TABLET) delete from public.order_items where id = '$I';" >/dev/null
expect "sin aprobación: sin approved_by" "$(H "coalesce(changes ->> 'approved_by', '-')" "row_id = '$I'")" "-"
Q -c "update public.order_item_removals set approved_by_employee_id = '$EMP_LUIS', approved_by_user_id = '$ADMIN' where item_id = '$I';" >/dev/null
expect "el sello que llega después actualiza la línea" "$(H "changes ->> 'approved_by'" "row_id = '$I'")" "Luis Admin"
O=$(mk_order); I=$(mk_item "$O" 'Flan' pending)
Q -c "$(ctx /rpc/fn_delete_item $ADMIN) delete from public.order_items where id = '$I';" >/dev/null
Q -c "update public.order_item_removals set approved_by_employee_id = '$EMP_LUIS', approved_by_user_id = '$ADMIN' where item_id = '$I';" >/dev/null
expect "Luis lo quitó con su propio PIN: no se repite" \
  "$(H "actor_name || '|' || coalesce(changes ->> 'approved_by', '-')" "row_id = '$I'")" "Luis Admin|-"

echo "== Aprobación de anular: el PIN se valida en el servidor"
O=$(mk_order)
expect "PIN de cajero: rechazado" "$(issue_void "$O" 2222 | jq -r .error_code)" "APPROVAL_DENIED"
expect "empleado sin cuenta: rechazado" "$(issue_void "$O" 3333 | jq -r .error_code)" "APPROVAL_DENIED"
expect "PIN que no existe: rechazado" "$(issue_void "$O" 9999 | jq -r .error_code)" "APPROVAL_DENIED"
expect "sin PIN: rechazado" "$(issue_void "$O" '' | jq -r .error_code)" "APPROVAL_REQUIRED"
expect "PIN de admin: aprobado con su nombre" \
  "$(issue_void "$O" 4321 "'$EMP_JUAN'" | jq -r '"\(.approved)|\(.approver_name)"')" "true|Luis Admin"
expect "el PIN no se guarda" \
  "$(Q -At -c "select count(*) from information_schema.columns where table_name = 'order_void_approvals' and column_name ilike '%pin%'")" "0"
expect "anon no la ejecuta; la app no lee la tabla" \
  "$(Q -At -c "select has_function_privilege('anon', 'public.fn_issue_order_void_approval(uuid, text, uuid)', 'execute')::text
                  || has_function_privilege('authenticated', 'public.fn_issue_order_void_approval(uuid, text, uuid)', 'execute')::text
                  || has_table_privilege('authenticated', 'public.order_void_approvals', 'select')::text")" "falsetruefalse"

echo "== Anular con algo enviado: lo pidió Juan, autorizó Luis"
O=$(mk_order); mk_item "$O" 'Mojito' pending >/dev/null
issue_void "$O" 4321 "'$EMP_JUAN'" >/dev/null
Q -c "$(ctx /rpc/fn_close_order_and_table $TABLET) update public.orders set status_ext = 'void' where id = '$O';" >/dev/null
expect "historial de la anulación" \
  "$(H "action || '|' || label || '|' || actor_name || '|' || (changes ->> 'approved_by') || '|' || (changes ->> 'items_count')" "row_id = '$O'")" \
  "void|Mesa 1|Juan Pérez|Luis Admin|1"
expect "la aprobación quedó usada" \
  "$(Q -At -c "select (used_at is not null)::text from public.order_void_approvals where order_id = '$O'")" "true"

echo "== Liberar una mesa vacía"
O=$(mk_order "$T2")
issue_void "$O" 1111 >/dev/null
Q -c "$(ctx /rpc/fn_close_order_and_table $TABLET) update public.orders set status_ext = 'void' where id = '$O';" >/dev/null
expect "con PIN: se anota (sin productos, autorizó Ana)" \
  "$(H "label || '|' || actor_name || '|' || (changes ->> 'approved_by') || '|' || (changes ->> 'items_count')" "row_id = '$O'")" \
  "Mesa 2|Juan Pérez|Ana Dueña|0"
O=$(mk_order "$T3")
Q -c "$(ctx /rpc/fn_release_empty_tables '') update public.orders set status_ext = 'void' where id = '$O';" >/dev/null
expect "sin PIN (se libera sola): no se anota" "$(N "row_id = '$O'")" "0"
O=$(mk_order "$T3")
Q -c "insert into public.order_void_approvals (business_id, order_id, approved_by_employee_id, created_at, expires_at)
      values ('$BIZ', '$O', '$EMP_LUIS', now() - interval '1 hour', now() - interval '30 minutes');" >/dev/null
Q -c "$(ctx /rpc/fn_close_order_and_table $TABLET) update public.orders set status_ext = 'void' where id = '$O';" >/dev/null
expect "aprobación vencida: no cuenta" "$(N "row_id = '$O'")" "0"

echo "== Un error nunca bloquea la venta"
O=$(mk_order); I=$(mk_item "$O" 'Agua' pending)
approve_removal "$O" "$I" "$EMP_LUIS" "$ADMIN"
Q -c "alter table public.order_item_removal_approvals rename column used_item_ids to used_x;" >/dev/null
run "quitar con la tabla de aprobaciones rota: el DELETE sigue" -c "$(ctx /rpc/fn_delete_item $TABLET) delete from public.order_items where id = '$I';"
expect "el producto se quitó y quedó registrado" \
  "$(Q -At -c "select count(*) from public.order_items where id = '$I'")|$(Q -At -c "select count(*) from public.order_item_removals where item_id = '$I'")" "0|1"
Q -c "alter table public.order_item_removal_approvals rename column used_x to used_item_ids;" >/dev/null

echo "== ROLLBACK"
run "rollback" -f "$M/20261020_0004_history_pin_approvers_ROLLBACK.sql"
expect "rollback: sin trigger, sin tabla, sin función" \
  "$(Q -At -c "select (select count(*) from pg_trigger where tgname = 'trg_removal_take_approval')
                  || '|' || (to_regclass('public.order_void_approvals') is null)::text
                  || '|' || (to_regprocedure('public.fn_issue_order_void_approval(uuid, text, uuid)') is null)::text")" \
  "0|true|true"
expect "rollback: la línea vuelve a como la escribía 0001" "$(H "actor_name" "row_id = '$I_OLD'")" "Luis Admin"
run "re-aplicar tras rollback" -f "$M/20261020_0004_history_pin_approvers.sql"
expect "re-aplicado: corregida otra vez" \
  "$(H "actor_name || '|' || (changes ->> 'approved_by')" "row_id = '$I_OLD'")" "Juan Pérez|Luis Admin"

echo
if [[ $FAIL -eq 0 ]]; then echo "TODO OK"; else echo "HAY FALLAS"; fi
exit $FAIL
