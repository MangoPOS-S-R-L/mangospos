#!/usr/bin/env bash
# =============================================================================
# Prueba LOCAL de los avisos de cortesías y descuentos (20261020_0003) y del
# arreglo de avisos falsos al dividir la cuenta.
# Postgres 15 DESECHABLE con el esquema mínimo; corre los archivos REALES del
# repo (20261007_0001, 20261020_0003 y su ROLLBACK). Las RPC del POS son
# stubs con el MISMO nombre (el trigger las reconoce por la pila) y pg_net es
# un stub que anota las llamadas. No toca ninguna base real.
#
#   bash supabase/tests/notification_events_discounts_local_test.sh [carpeta_trabajo]
# Variables: PG_BIN (default homebrew postgresql@15), PG_PORT (default 55449).
# =============================================================================
set -u
REPO=$(cd "$(dirname "$0")/../.." && pwd)
M=$REPO/supabase/migrations
PG=${PG_BIN:-/opt/homebrew/opt/postgresql@15/bin}
PORT=${PG_PORT:-55449}
WORK=${1:-$(mktemp -d)}
D=$WORK/pg_notification_discounts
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
TABLET=a0000000-0000-0000-0000-000000000002
EMP_JUAN=e0000000-0000-0000-0000-000000000001
TBL=d0000000-0000-0000-0000-000000000001

# Contexto de la petición, como lo deja PostgREST. $1 = path.
ctx() {
  echo "select set_config('request.jwt.claims', '{\"role\":\"authenticated\",\"sub\":\"$TABLET\"}', false), set_config('request.path', '$1', false);"
}
EDIT=/rest/v1/rpc/fn_apply_order_edit

echo "== Esquema mínimo"
Q <<SQL || { bad "esquema"; exit 1; }
create role authenticated; create role anon; create role service_role;
create schema auth;
create function auth.uid() returns uuid language sql stable as \$\$
  select nullif(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub', '')::uuid
\$\$;
grant usage on schema public, auth to anon, authenticated, service_role;
grant execute on function auth.uid() to anon, authenticated, service_role;
alter default privileges in schema public grant all on tables to anon, authenticated;
alter default privileges in schema public grant execute on functions to anon, authenticated;

create type public.order_status as enum ('open','sent_to_kitchen','partially_paid','paid','void');
create type public.item_status as enum ('pending','preparing','ready','served','void','draft','paid');
create type public.order_origin as enum ('dine_in','manual','quick','delivery','self_service');
create table public.businesses (id uuid primary key);
create table public.user_businesses (user_id uuid, business_id uuid);
create function public.current_user_business_ids() returns setof uuid
language sql stable security definer set search_path = public as \$\$
  select ub.business_id from public.user_businesses ub where ub.user_id = auth.uid()
\$\$;
create table public.employees (id uuid primary key, business_id uuid, user_id uuid,
  first_name text not null, last_name text not null);
create table public.profiles (id uuid primary key, full_name text);
create table public.dining_tables (id uuid primary key, code text not null, label text);
create table public.table_sessions (id uuid primary key, business_id uuid, table_id uuid,
  origin public.order_origin not null default 'dine_in', customer_name text, note text);
create table public.orders (id uuid primary key, session_id uuid not null, business_id uuid,
  status_ext public.order_status not null default 'open',
  total numeric(12,2) not null default 0, closed_at timestamptz);
create table public.order_items (
  id uuid primary key default gen_random_uuid(), order_id uuid not null, business_id uuid,
  check_id uuid, product_id uuid, product_name text, qty numeric(10,3) default 1,
  quantity integer not null default 1, unit_price numeric(10,2) default 0,
  subtotal numeric(12,2) default 0, tax numeric(12,2) default 0,
  discounts numeric(12,2) not null default 0, notes text,
  status public.item_status not null default 'draft', is_takeout boolean default false,
  kitchen_sent_at timestamptz, created_at timestamptz default now());
create table public.order_checks (id uuid primary key, order_id uuid, label text);
create table public.fiscal_documents (id uuid primary key, business_id uuid, order_id uuid,
  ncf_number text, cancellation_reason text, cancelled_by uuid, status text default 'active');
create table public.payments (id uuid primary key default gen_random_uuid(),
  business_id uuid not null, order_id uuid, check_id uuid, fiscal_document_id uuid,
  amount numeric not null, change_amount numeric default 0,
  status text default 'completed', created_at timestamptz default now());
create table public.sales_notes (order_id uuid, cancellation_reason text);

create schema private;
create table private.dashboard_cron_config (id boolean primary key default true,
  functions_base_url text, service_role_key text);
insert into private.dashboard_cron_config values (true, 'https://x.test/functions/v1/', 'SRK');
create schema net;
create table net.calls (id bigserial primary key, url text, body jsonb, headers jsonb, timeout int);
create function net.http_post(url text, body jsonb default '{}', params jsonb default '{}',
  headers jsonb default '{}', timeout_milliseconds int default 5000) returns bigint
language sql as \$\$
  insert into net.calls (url, body, headers, timeout)
  values (url, body, headers, timeout_milliseconds) returning id
\$\$;

-- Stubs de las RPC del POS: mismo nombre, cuerpo mínimo.
create function public.fn_update_item_discount_and_notes(p_item_id uuid, p_discounts numeric,
  p_notes text, p_promotion_id uuid default null) returns void
language plpgsql security definer set search_path = public as \$\$
begin
  update public.order_items
     set discounts = round(greatest(coalesce(p_discounts, 0), 0), 2),
         notes = nullif(trim(coalesce(p_notes, '')), '')
   where id = p_item_id;
end \$\$;
create function public.fn_update_item_details(p_item_id uuid, p_product_name text, p_qty numeric,
  p_is_takeout boolean, p_discounts numeric, p_notes text) returns void
language plpgsql security definer set search_path = public as \$\$
begin
  update public.order_items
     set qty = p_qty, quantity = greatest(round(p_qty), 1),
         subtotal = round(p_qty * unit_price, 2), tax = round(p_qty * unit_price * 0.18, 2),
         discounts = round(greatest(coalesce(p_discounts, 0), 0), 2),
         notes = nullif(trim(coalesce(p_notes, '')), '')
   where id = p_item_id;
end \$\$;
create function public.fn_delete_item(p_item_id uuid) returns void
language plpgsql security definer set search_path = public as \$\$
begin delete from public.order_items where id = p_item_id; end \$\$;
create function public.fn_update_item_qty(p_item_id uuid, p_qty numeric) returns void
language plpgsql security definer set search_path = public as \$\$
begin update public.order_items set qty = p_qty, quantity = greatest(round(p_qty), 1) where id = p_item_id; end \$\$;
create function public.fn_consolidate_keeper_atomic(p_keeper uuid) returns void
language plpgsql security definer set search_path = public as \$\$
declare v_order uuid; v_name text; v_sum numeric;
begin
  select order_id, product_name into v_order, v_name from public.order_items where id = p_keeper;
  select sum(qty) into v_sum from public.order_items where order_id = v_order and product_name = v_name;
  delete from public.order_items where order_id = v_order and product_name = v_name and id <> p_keeper;
  update public.order_items set qty = v_sum, quantity = ceil(v_sum)::int where id = p_keeper;
end \$\$;
create function public.fn_split_items_equally(p_item uuid, p_parts int) returns void
language plpgsql security definer set search_path = public as \$\$
declare r public.order_items;
begin
  select * into r from public.order_items where id = p_item;
  update public.order_items set qty = r.qty / p_parts, quantity = 1 where id = p_item;
  for i in 2..p_parts loop
    insert into public.order_items (order_id, business_id, product_name, qty, quantity, status,
                                    kitchen_sent_at, unit_price)
    values (r.order_id, r.business_id, r.product_name, r.qty / p_parts, 1, r.status,
            r.kitchen_sent_at, r.unit_price);
  end loop;
end \$\$;
create function public.fn_apply_bill_split(p_item uuid) returns void
language plpgsql security definer set search_path = public as \$\$
begin perform public.fn_split_items_equally(p_item, 2); end \$\$;
-- La real es un wrapper SQL: no deja rastro reconocible en la pila.
create function public.fn_explode_items_for_split(p_item uuid) returns void
language sql security definer set search_path = public as \$\$
  update public.order_items set qty = 1, quantity = 1 where id = p_item;
\$\$;
create function public.fn_apply_order_edit(p_kind text, p_item uuid, p_args jsonb default '{}')
returns void language plpgsql security definer set search_path = public as \$\$
begin
  case p_kind
    when 'discount_notes' then
      perform public.fn_update_item_discount_and_notes(p_item, (p_args ->> 'discounts')::numeric, p_args ->> 'notes');
    when 'details' then
      perform public.fn_update_item_details(p_item, null, (p_args ->> 'qty')::numeric, false,
                                            (p_args ->> 'discounts')::numeric, p_args ->> 'notes');
    when 'delete' then perform public.fn_delete_item(p_item);
    when 'qty' then perform public.fn_update_item_qty(p_item, (p_args ->> 'qty')::numeric);
    when 'consolidate_check' then perform public.fn_consolidate_keeper_atomic(p_item);
  end case;
end \$\$;
create function public.fn_apply_order_item_group(p_actions jsonb) returns void
language plpgsql security definer set search_path = public as \$\$
declare a jsonb;
begin
  for a in select * from jsonb_array_elements(p_actions) loop
    perform public.fn_apply_order_edit(a ->> 'kind', (a ->> 'item')::uuid, a -> 'args');
  end loop;
end \$\$;

insert into public.businesses values ('$BIZ');
insert into public.employees values ('$EMP_JUAN', '$BIZ', '$TABLET', 'Juan', 'Pérez');
insert into public.profiles values ('$TABLET', 'Caja Principal');
insert into public.dining_tables values ('$TBL', 'M5', 'Mesa 5');
SQL
ok "esquema"

mk_order() {
  Q -At -c "with s as (
              insert into public.table_sessions (id, business_id, table_id)
              values (gen_random_uuid(), '$BIZ', '$TBL') returning id)
            insert into public.orders (id, session_id, business_id, total)
            select gen_random_uuid(), s.id, '$BIZ', 1000 from s returning id;" | head -1
}
# Ítem a 18 % de impuesto; imprime el id. $1 orden, $2 nombre, $3 qty, $4 precio, $5 estado.
mk_item() {
  Q -At -c "insert into public.order_items (order_id, business_id, product_name, qty, quantity,
              unit_price, subtotal, tax, status)
            values ('$1', '$BIZ', '$2', $3, ceil($3)::int, $4, round($3 * $4, 2),
                    round($3 * $4 * 0.18, 2), '${5:-pending}') returning id;" | head -1
}
edit() { # $1 path, $2 kind, $3 item, $4 args
  Q -c "$(ctx "$1") select public.fn_apply_order_edit('$2', '$3', '$4'::jsonb);" >/dev/null
}
count_kind() { Q -At -c "select count(*) from public.notification_events where order_id = '$1' and kind = '$2'"; }
text_of() {
  Q -At -c "select title || ' | ' || body from public.notification_events
            where order_id = '$1' and kind = '$2' order by created_at limit 1"
}

run "migración 20261007_0001 (real)" -f "$M/20261007_0001_notification_events.sql"

echo "== Antes del arreglo: dividir la cuenta avisaba «Cantidad reducida» (el bug)"
O=$(mk_order); I=$(mk_item "$O" Pizza 2 100)
Q -c "$(ctx /rest/v1/rpc/fn_apply_bill_split) select public.fn_apply_bill_split('$I');" >/dev/null
expect "fn_apply_bill_split sin arreglo: 1 aviso falso" "$(count_kind "$O" items_removed)" "1"

run "migración 20261020_0003" -f "$M/20261020_0003_notification_events_discounts.sql"
run "migración 20261020_0003 otra vez (idempotente)" -f "$M/20261020_0003_notification_events_discounts.sql"

echo "== Descuento de una persona avisa"
O=$(mk_order); I=$(mk_item "$O" Pizza 2 100)
edit $EDIT discount_notes "$I" '{"discounts": 23.6}'
expect "1 aviso de descuento" "$(count_kind "$O" items_discounted)" "1"
expect "clave item_discount" \
  "$(Q -At -c "select event_type from public.notification_events where order_id = '$O'")" "item_discount"
expect "texto" "$(text_of "$O" items_discounted)" \
  "Descuento aplicado | Mesa 5 · RD$ 23.60 (10%) de descuento en 2 x Pizza. Por: Juan Pérez."
expect "push encolado" \
  "$(Q -At -c "select count(*) from net.calls c join public.notification_events e on e.id = (c.body ->> 'event_id')::uuid where e.order_id = '$O'")" "1"
EV=$(Q -At -c "select id from public.notification_events where order_id = '$O'")
expect "refresh (como push-notify) da el mismo texto" \
  "$(Q -At -c "select set_config('request.jwt.claims', '{\"role\":\"service_role\"}', false);
               select title || ' | ' || body from public.fn_notification_event_refresh('$EV');" | tail -1)" \
  "Descuento aplicado | Mesa 5 · RD$ 23.60 (10%) de descuento en 2 x Pizza. Por: Juan Pérez."

echo "== Cortesía (con y sin motivo)"
O=$(mk_order); I=$(mk_item "$O" Flan 1 100)
edit $EDIT discount_notes "$I" '{"discounts": 118, "notes": "[CORTESIA:Cumpleaños]"}'
expect "cortesía con etiqueta" "$(text_of "$O" items_courtesy)" \
  "Cortesía | Mesa 5 · 1 x Flan · RD$ 118.00 regalados. Motivo: Cumpleaños. Por: Juan Pérez."
expect "clave item_courtesy" \
  "$(Q -At -c "select event_type from public.notification_events where order_id = '$O'")" "item_courtesy"
O=$(mk_order); I=$(mk_item "$O" Flan 1 100)
edit $EDIT discount_notes "$I" '{"discounts": 118}'
expect "cortesía sin motivo (descuento = bruto)" "$(text_of "$O" items_courtesy)" \
  "Cortesía | Mesa 5 · 1 x Flan · RD$ 118.00 regalados. Por: Juan Pérez."

echo "== Desde el modal del producto (fn_apply_order_item_group → details)"
O=$(mk_order); I=$(mk_item "$O" Pizza 1 100)
Q -c "$(ctx /rest/v1/rpc/fn_apply_order_item_group)
      select public.fn_apply_order_item_group(jsonb_build_array(jsonb_build_object(
        'kind', 'details', 'item', '$I', 'args', '{\"qty\": 1, \"discounts\": 118, \"notes\": \"[CORTESIA:Cliente frecuente]\"}'::jsonb)));" >/dev/null
expect "cortesía desde el modal" "$(count_kind "$O" items_courtesy)" "1"

echo "== Descuento repartido en la cuenta = UN aviso"
O=$(mk_order)
A=$(mk_item "$O" Pizza 1 100); B=$(mk_item "$O" Flan 1 100); C=$(mk_item "$O" Refresco 1 50)
edit $EDIT discount_notes "$A" '{"discounts": 11.8}'
edit $EDIT discount_notes "$B" '{"discounts": 11.8}'
edit $EDIT discount_notes "$C" '{"discounts": 5.9}'
expect "1 aviso con 3 productos" \
  "$(Q -At -c "select count(*) || '|' || max(jsonb_array_length(items)) from public.notification_events where order_id = '$O'")" "1|3"
expect "texto agrupado" "$(text_of "$O" items_discounted)" \
  "Descuento aplicado | Mesa 5 · RD$ 29.50 (10%) de descuento en 1 x Pizza, 1 x Flan, 1 x Refresco. Por: Juan Pérez."

echo "== El mismo producto dos veces = una línea"
O=$(mk_order); I=$(mk_item "$O" Pizza 1 100)
edit $EDIT discount_notes "$I" '{"discounts": 11.8}'
edit $EDIT discount_notes "$I" '{"discounts": 23.6}'
expect "1 línea, antes 0 y después 23.6" \
  "$(Q -At -c "select jsonb_array_length(items) || '|' || (items -> 0 ->> 'before') || '|' || (items -> 0 ->> 'after') from public.notification_events where order_id = '$O'")" \
  "1|0.00|23.60"

echo "== Lo que NO avisa"
O=$(mk_order); I=$(mk_item "$O" Pizza 1 100)
Q -c "$(ctx /rest/v1/order_items) update public.order_items set discounts = 10 where id = '$I';" >/dev/null
edit $EDIT discount_notes "$I" '{"discounts": 20, "notes": "[PROMO_AUTO:p1]"}'
edit $EDIT discount_notes "$I" '{"discounts": 30, "notes": "[DEAL:d1]"}'
expect "REST directo, promo automática y oferta: 0 avisos" \
  "$(Q -At -c "select count(*) from public.notification_events where order_id = '$O'")" "0"
O=$(mk_order); I=$(mk_item "$O" Pizza 1 100)
edit $EDIT discount_notes "$I" '{"discounts": 11.8}'
edit $EDIT discount_notes "$I" '{"discounts": 0}'
Q -c "update public.notification_events set pushed_at = now() where order_id = '$O';" >/dev/null
edit $EDIT details "$I" '{"qty": 2, "discounts": 0}'
expect "quitar el descuento: sin aviso nuevo" \
  "$(Q -At -c "select count(*) from public.notification_events where order_id = '$O'")" "1"
O=$(mk_order); I=$(mk_item "$O" Pizza 1 100)
edit $EDIT discount_notes "$I" '{"discounts": 11.8}'
Q -c "update public.notification_events set pushed_at = now() where order_id = '$O';" >/dev/null
edit $EDIT details "$I" '{"qty": 2, "discounts": 23.6}'
expect "subir la cantidad con el mismo 10 %: sin aviso nuevo" \
  "$(Q -At -c "select count(*) from public.notification_events where order_id = '$O'")" "1"
edit $EDIT details "$I" '{"qty": 2, "discounts": 47.2}'
expect "subir el porcentaje (10 % → 20 %): aviso nuevo" \
  "$(Q -At -c "select count(*) from public.notification_events where order_id = '$O'")" "2"

echo "== Arreglo: dividir / consolidar NO avisa; quitar de verdad SÍ"
O=$(mk_order); I=$(mk_item "$O" Pizza 2 100)
Q -c "$(ctx /rest/v1/rpc/fn_apply_bill_split) select public.fn_apply_bill_split('$I');" >/dev/null
expect "fn_apply_bill_split: 0 avisos" "$(count_kind "$O" items_removed)" "0"
O=$(mk_order); I=$(mk_item "$O" Pizza 3 100)
Q -c "$(ctx /rest/v1/rpc/fn_explode_items_for_split) select public.fn_explode_items_for_split('$I');" >/dev/null
expect "fn_explode_items_for_split: 0 avisos" "$(count_kind "$O" items_removed)" "0"
O=$(mk_order); K=$(mk_item "$O" Pizza 1 100); X=$(mk_item "$O" Pizza 1 100)
edit $EDIT consolidate_check "$K" '{}'
expect "fn_apply_order_edit consolidate_check: 0 avisos" "$(count_kind "$O" items_removed)" "0"
O=$(mk_order); I=$(mk_item "$O" Pizza 1 100)
edit $EDIT delete "$I" '{}'
expect "fn_apply_order_edit delete: 1 aviso" "$(text_of "$O" items_removed)" \
  "Producto eliminado | Mesa 5 · 1 x Pizza. Por: Juan Pérez."
O=$(mk_order); I=$(mk_item "$O" Pizza 3 100)
edit $EDIT qty "$I" '{"qty": 1}'
expect "fn_apply_order_edit qty: Cantidad reducida" "$(text_of "$O" items_removed)" \
  "Cantidad reducida | Mesa 5 · Pizza (3 → 1). Por: Juan Pérez."

echo "== Un error del aviso NUNCA bloquea al POS"
O=$(mk_order); I=$(mk_item "$O" Pizza 1 100)
Q -c "alter function private.fn_notif_discount_text(text, uuid, uuid, jsonb, uuid) rename to fn_notif_discount_text_x;" >/dev/null
run "descuento con el texto roto: el UPDATE sigue" -c "$(ctx $EDIT) select public.fn_apply_order_edit('discount_notes', '$I', '{\"discounts\": 11.8}');"
expect "el descuento quedó guardado" "$(Q -At -c "select discounts from public.order_items where id = '$I'")" "11.80"
Q -c "alter function private.fn_notif_discount_text_x(text, uuid, uuid, jsonb, uuid) rename to fn_notif_discount_text;" >/dev/null

echo "== Permisos"
expect "authenticated no ejecuta el trigger ni los ayudantes" \
  "$(Q -At -c "select has_function_privilege('authenticated', 'public.fn_notif_on_item_discount()', 'execute')::text
                  || has_function_privilege('authenticated', 'private.fn_notif_add_discounted_item(uuid, uuid, text, jsonb, uuid)', 'execute')::text")" \
  "falsefalse"

echo "== ROLLBACK"
run "rollback" -f "$M/20261020_0003_notification_events_discounts_ROLLBACK.sql"
expect "rollback: sin trigger, sin avisos nuevos, is_rewrite en SQL" \
  "$(Q -At -c "select (select count(*) from pg_trigger where tgname = 'trg_zz_notif_item_discount')
                  || '|' || (select count(*) from public.notification_events where kind in ('items_courtesy', 'items_discounted'))
                  || '|' || (select l.lanname from pg_proc p join pg_language l on l.oid = p.prolang
                             where p.oid = 'private.fn_notif_is_rewrite()'::regprocedure)")" "0|0|sql"
O=$(mk_order); I=$(mk_item "$O" Pizza 1 100)
edit $EDIT discount_notes "$I" '{"discounts": 11.8}'
expect "rollback: descuento ya no avisa" "$(count_kind "$O" items_discounted)" "0"
O=$(mk_order); I=$(mk_item "$O" Pizza 1 100)
edit $EDIT delete "$I" '{}'
expect "rollback: borrar sigue avisando (20261007_0001 intacta)" "$(count_kind "$O" items_removed)" "1"
run "re-aplicar tras rollback" -f "$M/20261020_0003_notification_events_discounts.sql"

echo
if [[ $FAIL -eq 0 ]]; then echo "TODO OK"; else echo "HAY FALLAS"; fi
exit $FAIL
