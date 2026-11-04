#!/usr/bin/env bash
# =============================================================================
# Prueba LOCAL de 20261104_0003_receive_purchase_order_lock.
# Postgres 15 DESECHABLE con el esquema mínimo; corre los archivos REALES del
# repo (función original 20260308_0018, migración y rollback). No toca ninguna
# base real.
#
#   bash supabase/tests/receive_purchase_order_lock_local_test.sh [carpeta_trabajo]
# Variables: PG_BIN (default homebrew postgresql@15), PG_PORT (default 55439).
#
# Qué demuestra:
#   1. SIN el candado, dos recepciones a la vez de la misma orden meten el
#      stock DOBLE (el bug).
#   2. CON el candado, la segunda espera y sale por 'already_received'.
#   3. La migración es idempotente y el rollback la deshace.
#   4. Si la función viva no tiene la lectura esperada, no toca nada.
# =============================================================================
set -u
REPO=$(cd "$(dirname "$0")/../.." && pwd)
M=$REPO/supabase/migrations
PG=${PG_BIN:-/opt/homebrew/opt/postgresql@15/bin}
PORT=${PG_PORT:-55439}
WORK=${1:-$(mktemp -d)}
D=$WORK/pg_receive_lock
rm -rf "$D"; mkdir -p "$D"
"$PG/initdb" -D "$D/data" -U postgres --auth=trust >/dev/null || exit 1
"$PG/pg_ctl" -D "$D/data" -o "-p $PORT -c listen_addresses=127.0.0.1 -c unix_socket_directories=''" \
  -l "$D/log" start -w >/dev/null || { cat "$D/log"; exit 1; }
trap '"$PG/pg_ctl" -D "$D/data" stop -m fast >/dev/null 2>&1' EXIT
Q() { "$PG/psql" -h 127.0.0.1 -p "$PORT" -U postgres -X -q -v ON_ERROR_STOP=1 "$@"; }
V() { Q -At -c "$1"; }
FAIL=0
ok()  { echo "  ok     $1"; }
bad() { echo "  FALLA  $1"; FAIL=1; }
expect_eq() { if [ "$2" = "$3" ]; then ok "$1 ($2)"; else bad "$1: esperado $3, salió $2"; fi; }

ORDER=c0000000-0000-0000-0000-000000000001

echo "== Esquema mínimo + función original"
Q <<'SQL' || { bad "esquema"; exit 1; }
create role authenticated; create role anon;
create schema auth;
create function auth.uid() returns uuid language sql stable as $$ select '99999999-9999-9999-9999-999999999999'::uuid $$;
create function public.user_business_role(uuid, uuid) returns text language sql stable as $$ select 'owner'::text $$;
create type public.purchase_status as enum ('draft','sent','partial','received','cancelled');
create type public.movement_type as enum ('purchase','sale','adjustment','transfer_in','transfer_out','waste','return');
create table public.inventory_items (id uuid primary key, business_id uuid, name text);
create table public.purchase_orders (id uuid primary key, business_id uuid not null, warehouse_id uuid,
  order_number text not null, status public.purchase_status default 'draft', received_date date);
create table public.purchase_order_items (id uuid primary key default gen_random_uuid(),
  purchase_order_id uuid not null references public.purchase_orders(id), inventory_item_id uuid,
  description text, quantity_ordered numeric not null, quantity_received numeric default 0, unit_cost numeric not null);
alter table public.purchase_order_items enable row level security;
create table public.inventory_movements (id bigserial primary key, business_id uuid, warehouse_id uuid, item_id uuid,
  movement_type public.movement_type, quantity numeric, cost_per_unit numeric, reference_id uuid, reference_type text,
  notes text, created_by uuid, created_at timestamptz default now());
SQL
Q -f "$M/20260308_0018_purchase_receiving_inventory.sql" >/dev/null || { bad "función original"; exit 1; }

reset_order() {
  Q <<SQL
delete from public.inventory_movements;
delete from public.purchase_order_items;
delete from public.purchase_orders;
delete from public.inventory_items;
insert into public.inventory_items values
  ('d0000000-0000-0000-0000-000000000001','b0000000-0000-0000-0000-000000000001','Harina'),
  ('d0000000-0000-0000-0000-000000000002','b0000000-0000-0000-0000-000000000001','Queso');
insert into public.purchase_orders (id, business_id, warehouse_id, order_number, status) values
  ('$ORDER','b0000000-0000-0000-0000-000000000001','a0000000-0000-0000-0000-000000000001','PO-00180','sent');
insert into public.purchase_order_items (purchase_order_id, inventory_item_id, quantity_ordered, unit_cost) values
  ('$ORDER','d0000000-0000-0000-0000-000000000001',10,50),
  ('$ORDER','d0000000-0000-0000-0000-000000000002',4,200);
SQL
}

# Dos recepciones a la vez: la primera retiene su transacción 2 s, la segunda
# llega mientras tanto (como el reintento tras perder la respuesta).
race() {
  Q -c "begin; select public.fn_receive_purchase_order('$ORDER'); select pg_sleep(2); commit;" >/dev/null &
  local first=$!
  sleep 0.5
  SECOND=$(V "select public.fn_receive_purchase_order('$ORDER')->>'already_received'")
  wait $first
  MOVES=$(V "select count(*) from public.inventory_movements where reference_id = '$ORDER'")
  STOCK=$(V "select coalesce(sum(quantity),0)::int from public.inventory_movements where reference_id = '$ORDER'")
}

echo "== 1. Sin candado: el bug"
reset_order
race
expect_eq "movimientos sin candado (bug: doble)" "$MOVES" "4"
expect_eq "unidades sin candado (bug: doble)" "$STOCK" "28"

echo "== 2. Migración"
OUT=$(Q -f "$M/20261104_0003_receive_purchase_order_lock.sql" 2>&1) && ok "aplica" || { bad "aplica: $OUT"; }
expect_eq "la función quedó con for update" \
  "$(V "select pg_get_functiondef('public.fn_receive_purchase_order(uuid,text)'::regprocedure) ~* 'p_order_id\s+for\s+update'")" "t"
expect_eq "sigue siendo security definer" \
  "$(V "select prosecdef from pg_proc where oid = 'public.fn_receive_purchase_order(uuid,text)'::regprocedure")" "t"
expect_eq "authenticated sigue pudiendo ejecutarla" \
  "$(V "select has_function_privilege('authenticated','public.fn_receive_purchase_order(uuid,text)','execute')")" "t"

echo "== 3. Con candado: una sola entrada"
reset_order
race
expect_eq "la segunda llamada sale como ya recibida" "$SECOND" "true"
expect_eq "movimientos con candado" "$MOVES" "2"
expect_eq "unidades con candado" "$STOCK" "14"
expect_eq "orden recibida" "$(V "select status from public.purchase_orders where id = '$ORDER'")" "received"

echo "== 4. Recepción normal (una sola llamada) igual que antes"
reset_order
R=$(V "select public.fn_receive_purchase_order('$ORDER')->>'movements_created'")
expect_eq "movimientos creados" "$R" "2"
R=$(V "select public.fn_receive_purchase_order('$ORDER')->>'already_received'")
expect_eq "segunda llamada en serie: ya recibida" "$R" "true"

echo "== 5. Idempotente"
OUT=$(Q -f "$M/20261104_0003_receive_purchase_order_lock.sql" 2>&1)
if [ $? -eq 0 ] && echo "$OUT" | grep -q "ya bloquea la orden"; then ok "segunda pasada no cambia nada"; else bad "segunda pasada: $OUT"; fi

echo "== 6. Rollback"
Q -f "$M/20261104_0003_receive_purchase_order_lock_ROLLBACK.sql" >/dev/null 2>&1 && ok "rollback aplica" || bad "rollback aplica"
expect_eq "sin for update tras rollback" \
  "$(V "select pg_get_functiondef('public.fn_receive_purchase_order(uuid,text)'::regprocedure) ~* 'for\s+update'")" "f"

echo "== 7. Función viva distinta: no toca nada"
Q <<'SQL' >/dev/null
create or replace function public.fn_receive_purchase_order(p_order_id uuid, p_notes text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  return jsonb_build_object('order_id', p_order_id, 'version', 'distinta');
end $$;
SQL
OUT=$(Q -f "$M/20261104_0003_receive_purchase_order_lock.sql" 2>&1)
if [ $? -ne 0 ] && echo "$OUT" | grep -q "no tiene la lectura esperada"; then ok "rechaza con motivo"; else bad "no rechazó: $OUT"; fi
expect_eq "la función distinta quedó intacta" \
  "$(V "select public.fn_receive_purchase_order('$ORDER')->>'version'")" "distinta"

echo
if [ $FAIL -eq 0 ]; then echo "TODO OK"; else echo "HAY FALLAS"; fi
exit $FAIL
