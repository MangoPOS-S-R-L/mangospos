#!/usr/bin/env bash
# =============================================================================
# Prueba LOCAL de 20261110_0001: una orden cobrada completa de una mesa ya
# liberada queda pagada (y la limpieza del atrasado).
# Postgres 15 DESECHABLE con el esquema mínimo; corre los archivos REALES del
# repo (migración, ROLLBACK y scripts/CERRAR_cobradas_abiertas_sesion_cerrada.sql).
# No toca ninguna base real.
#
#   bash supabase/tests/settle_covered_orders_local_test.sh [carpeta_trabajo]
# Variables: PG_BIN (default homebrew postgresql@15), PG_PORT (default 55491).
# =============================================================================
set -u
REPO=$(cd "$(dirname "$0")/../.." && pwd)
M=$REPO/supabase/migrations
PG=${PG_BIN:-/opt/homebrew/opt/postgresql@15/bin}
PORT=${PG_PORT:-55491}
WORK=${1:-$(mktemp -d)}
D=$WORK/pg_settle_covered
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
BIZ2=b0000000-0000-0000-0000-000000000002

echo "== Esquema mínimo"
Q <<SQL || { bad "esquema"; exit 1; }
create role authenticated; create role anon; create role service_role;
create type public.order_status as enum ('open','sent_to_kitchen','partially_paid','paid','void');
create type public.item_status as enum ('pending','preparing','ready','served','void','draft','paid');
create table public.businesses (id uuid primary key, business_name text, branch_name text);
create table public.table_sessions (id uuid primary key default gen_random_uuid(),
  business_id uuid, closed_at timestamptz);
create table public.orders (id uuid primary key default gen_random_uuid(), session_id uuid not null,
  business_id uuid, status_ext public.order_status not null default 'sent_to_kitchen',
  status text default 'sent', closed_at timestamptz, review_reason text,
  created_at timestamptz default now());
create table public.order_items (id uuid primary key default gen_random_uuid(), order_id uuid,
  subtotal numeric(12,2), tax numeric(12,2), discounts numeric(12,2) default 0,
  status public.item_status default 'pending');
create table public.order_checks (id uuid primary key default gen_random_uuid(), order_id uuid,
  is_closed boolean default false, closed_at timestamptz);
create table public.payments (id uuid primary key default gen_random_uuid(), business_id uuid,
  order_id uuid, amount numeric, change_amount numeric default 0, status text default 'completed',
  created_at timestamptz default now());
insert into public.businesses values ('$BIZ', 'GFC', 'Sucursal Principal'), ('$BIZ2', 'Otro', null);
-- Como fn_close_order_and_table: cierra la orden y después la sesión.
create function public.fn_close_order_and_table(p_order_id uuid) returns void language plpgsql as \$\$
declare v_session uuid;
begin
  update public.orders set status_ext = 'paid', status = 'paid', closed_at = now() where id = p_order_id
  returning session_id into v_session;
  update public.table_sessions set closed_at = now() where id = v_session and closed_at is null;
end \$\$;
SQL
ok "esquema"

# Mesa con una orden de 590 (500 + 90). Imprime "sesión orden". $1 = business_id de la orden.
mk() {
  local S O
  S=$(Q -At -c "insert into public.table_sessions (business_id) values ('$BIZ') returning id;" | head -1)
  O=$(Q -At -c "insert into public.orders (session_id, business_id) values ('$S', ${1:-"'$BIZ'"}) returning id;" | head -1)
  Q -c "insert into public.order_items (order_id, subtotal, tax) values ('$O', 500, 90);
        insert into public.order_checks (order_id) values ('$O');" >/dev/null
  echo "$S $O"
}
pay() { # orden, monto, [hace cuánto]
  Q -c "insert into public.payments (business_id, order_id, amount, created_at)
        values ('$BIZ', '$1', $2, now() - interval '${3:-0 minutes}');" >/dev/null
}
close_session() { Q -c "update public.table_sessions set closed_at = now() where id = '$1';" >/dev/null; }
state() { Q -At -c "select status_ext || '|' || coalesce(status, '-') || '|' || (closed_at is not null)::text from public.orders where id = '$1'"; }

# Atrasado, ANTES de la migración (lo cierra el script).
read -r S_OLD O_OLD <<<"$(mk)"; pay "$O_OLD" 590 '3 days'; close_session "$S_OLD"
read -r S_OLD2 O_OLD2 <<<"$(mk)"; pay "$O_OLD2" 200 '3 days'; close_session "$S_OLD2"

run "migración 20261110_0001" -f "$M/20261110_0001_settle_covered_orders.sql"
run "migración 20261110_0001 otra vez (idempotente)" -f "$M/20261110_0001_settle_covered_orders.sql"
expect "la migración no toca lo atrasado" "$(state "$O_OLD")" "sent_to_kitchen|sent|false"

echo "== Cobrada completa y la mesa se libera: queda pagada"
read -r S O <<<"$(mk null)"; pay "$O" 300 '40 minutes'; pay "$O" 290 '25 minutes'
close_session "$S"
expect "pagada y cerrada" "$(state "$O")" "paid|paid|true"
expect "closed_at = la hora del último cobro" \
  "$(Q -At -c "select (o.closed_at = (select max(created_at) from public.payments where order_id = o.id))::text from public.orders o where o.id = '$O'")" "true"
expect "subcuentas cerradas" "$(Q -At -c "select bool_and(is_closed)::text from public.order_checks where order_id = '$O'")" "true"
expect "business_id vacío se toma de la sesión" "$(Q -At -c "select business_id from public.orders where id = '$O'")" "$BIZ"

echo "== Lo que NO se toca"
read -r S O <<<"$(mk)"; pay "$O" 590
expect "mesa en uso (sesión abierta) aunque esté cobrada" "$(state "$O")" "sent_to_kitchen|sent|false"
read -r S O <<<"$(mk)"; pay "$O" 300; close_session "$S"
expect "cobrada a medias" "$(state "$O")" "sent_to_kitchen|sent|false"
read -r S O <<<"$(mk)"; Q -c "update public.orders set review_reason = 'offline_conflict' where id = '$O';" >/dev/null
pay "$O" 590; close_session "$S"
expect "cuenta en revisión" "$(state "$O")" "sent_to_kitchen|sent|false"
read -r S O <<<"$(mk)"; Q -c "update public.orders set status_ext = 'void', status = 'canceled' where id = '$O';" >/dev/null
pay "$O" 590; close_session "$S"
expect "anulada" "$(state "$O")" "void|canceled|false"
read -r S O <<<"$(mk)"; close_session "$S"
expect "sin cobro" "$(state "$O")" "sent_to_kitchen|sent|false"

echo "== Tolerancia de RD\$ 1 y cobro que llega después"
read -r S O <<<"$(mk)"; pay "$O" 589.50; close_session "$S"
expect "589.50 de 590: cuenta como cubierta" "$(state "$O")" "paid|paid|true"
read -r S O <<<"$(mk)"; pay "$O" 300; close_session "$S"
pay "$O" 290
expect "cobro offline que llega con la mesa ya liberada: se cierra" "$(state "$O")" "paid|paid|true"

echo "== El cobro normal del POS no cambia"
read -r S O <<<"$(mk)"; pay "$O" 590 '2 hours'
Q -c "select public.fn_close_order_and_table('$O');" >/dev/null
expect "closed_at = el cierre del POS, no el del pago" \
  "$(Q -At -c "select (closed_at > now() - interval '1 minute')::text from public.orders where id = '$O'")" "true"

echo "== Un error nunca frena al POS"
read -r S O <<<"$(mk)"; pay "$O" 590
Q -c "alter function private.fn_settle_order_if_covered(uuid) rename to fn_settle_x;" >/dev/null
run "liberar la mesa con la regla rota: el UPDATE sigue" -c "update public.table_sessions set closed_at = now() where id = '$S';"
run "cobrar con la regla rota: el INSERT sigue" -c "insert into public.payments (business_id, order_id, amount) values ('$BIZ', '$O', 1);"
Q -c "alter function private.fn_settle_x(uuid) rename to fn_settle_order_if_covered;" >/dev/null

echo "== Limpieza del atrasado (scripts/CERRAR_cobradas_abiertas_sesion_cerrada.sql)"
SCRIPT=$REPO/scripts/CERRAR_cobradas_abiertas_sesion_cerrada.sql
PREVIEW=$(Q -At -F '|' -f "$SCRIPT")
expect "vista previa: SE CIERRAN 2 (la vieja y la que se liberó con la regla rota)" \
  "$(echo "$PREVIEW" | grep 'SE CIERRA' | cut -d'|' -f2-3)" "SE CIERRA|2"
APPLY=$(sed -n '/^\/\*$/,/^\*\/$/p' "$SCRIPT" | sed '1d;$d')
expect "aplicar: cierra las mismas" "$(Q -At -c "$APPLY" | grep -E '^[0-9]+$')" "2"
expect "la vieja: pagada, con la fecha de su cobro (hace 3 días)" \
  "$(Q -At -c "select status_ext || '|' || (closed_at < now() - interval '2 days')::text from public.orders where id = '$O_OLD'")" "paid|true"
expect "la cobrada a medias sigue abierta" "$(state "$O_OLD2")" "sent_to_kitchen|sent|false"

echo "== ROLLBACK"
run "rollback" -f "$M/20261110_0001_settle_covered_orders_ROLLBACK.sql"
expect "rollback: sin triggers ni función" \
  "$(Q -At -c "select (select count(*) from pg_trigger where tgname like 'trg_zz_settle_%') || '|' || (to_regprocedure('private.fn_settle_order_if_covered(uuid)') is null)::text")" "0|true"
run "re-aplicar tras rollback" -f "$M/20261110_0001_settle_covered_orders.sql"

echo
if [[ $FAIL -eq 0 ]]; then echo "TODO OK"; else echo "HAY FALLAS"; fi
exit $FAIL
