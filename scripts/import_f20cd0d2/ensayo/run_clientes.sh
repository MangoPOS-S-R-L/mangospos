#!/bin/bash
# Ensayo de la carga de CLIENTES del negocio f20cd0d2 contra un Postgres 15
# local (mismo arranque que run_tests.sh, puerto 5462). La salida de psql va a
# archivos: NUNCA por `head`.
set -u
B=/opt/homebrew/opt/postgresql@15/bin
S="$(cd "$(dirname "$0")" && pwd)"
R="$(cd "$S/.." && pwd)"
OUT="${TMPDIR:-/tmp}/ensayo_f20cd0d2_clientes"
BIZ=f20cd0d2-d8ba-49fc-aa8c-d7ca6cbe5971
export PGHOST=127.0.0.1 PGPORT=${PGPORT:-5462} PGUSER=postgres PGCLIENTENCODING=UTF8
PSQL="$B/psql -X -q -v ON_ERROR_STOP=1"
mkdir -p "$OUT"
sql() { $PSQL -d cli -Atc "$1"; }
run() { $PSQL -d cli -f "$1" > "$OUT/$2.log" 2>&1; local rc=$?; echo "   $(basename "$1") exit=$rc"; grep -E "ERROR" "$OUT/$2.log" | cut -c1-240 | sed 's/^/   /'; }
partes() { for f in "$R"/IMPORT_CLIENTES_*_de_*.sql; do run "$f" "$1_$(basename "$f" .sql)"; done; }
cuenta() { echo "   clientes=$(sql "select count(*) from customers where business_id='$BIZ'") de_la_carga=$(sql "select count(*) from customers where business_id='$BIZ' and notes like 'Sistema anterior: cód. %'")"; }

$B/dropdb --if-exists cli 2>/dev/null; $B/createdb cli; $PSQL -d cli -f "$S/stub.sql" >/dev/null
sql "insert into businesses (id, business_name) values ('$BIZ', 'PIZZERIA');
     create table fiscal_documents (id uuid default gen_random_uuid(), customer_id uuid references customers(id));
     insert into customers (business_id, name, phone) values
       ('$BIZ', 'Malco La Antigua', '809-580-1597'),
       ('$BIZ', 'Otra Persona', '8092414776');" >/dev/null

echo "== C1 negocio con 2 clientes hechos a mano: uno es MALCO LA ANTIGUA (mismo tel. con guiones)"
partes c1; cuenta
grep -hE "^\s*(Parte|Clientes en|Cargados|Ya estaban|Teléfono|Del sistema)" "$OUT"/c1_IMPORT_CLIENTES_1_de_*.log | sed 's/^/     /'
echo "   la última parte:"; grep -hE "^\s*(Cargados|Clientes del negocio|Del sistema)" "$OUT"/c1_IMPORT_CLIENTES_5_de_*.log | sed 's/^/     /'

echo "== C2 segunda corrida: no duplica"
partes c2; cuenta
grep -hE "^\s*Cargados" "$OUT"/c2_*.log | sed 's/^/     /'

echo "== C3 muestra"
sql "select '   '||name||' | '||coalesce(phone,'—')||' | '||coalesce(tax_id,'—')||' | '||coalesce(legal_name,'—')||' | '||coalesce(address,'—')||' | '||notes
     from customers where business_id='$BIZ' and (tax_id is not null or address like '%Piso%') order by notes limit 4"

echo "== C4 un cliente de la carga ya usado: el rollback aborta"
sql "insert into fiscal_documents (customer_id) select id from customers where notes like 'Sistema anterior: cód. 101466%' limit 1" >/dev/null
run "$R/99_rollback_clientes.sql" c4; cuenta

echo "== C5 sin uso: el rollback borra solo los de la carga"
sql "delete from fiscal_documents" >/dev/null
run "$R/99_rollback_clientes.sql" c5; grep NOTICE "$OUT/c5.log" | sed 's/^/   /'; cuenta

echo "== C6 historial de cambios: un trigger como fn_change_history_record (ignora request.path /rpc/fn_seed_)"
sql "create table change_history (id bigserial, row_id uuid, path text);
     create function fn_hist() returns trigger language plpgsql as \$f\$
     begin
       if nullif(current_setting('request.path', true), '') like '%/rpc/fn_seed\_%' then return null; end if;
       insert into change_history (row_id, path) values (new.id, current_setting('request.path', true));
       return null;
     end \$f\$;
     create trigger trg_zz_change_history after insert on customers for each row execute function fn_hist();" >/dev/null
partes c6; cuenta
echo "   filas de historial por la carga: $(sql "select count(*) from change_history")"
sql "insert into customers (business_id, name) values ('$BIZ', 'Hecho en la app')" >/dev/null
echo "   un cliente creado fuera de la carga sí se anota: $(sql "select count(*) from change_history")"
