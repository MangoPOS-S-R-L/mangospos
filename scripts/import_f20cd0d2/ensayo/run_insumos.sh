#!/bin/bash
# Ensayo de la carga de INSUMOS del negocio f20cd0d2 contra un Postgres 15
# local (mismo arranque que run_tests.sh, puerto 5462). La salida de psql va a
# archivos: NUNCA por `head`.
set -u
B=/opt/homebrew/opt/postgresql@15/bin
S="$(cd "$(dirname "$0")" && pwd)"
R="$(cd "$S/.." && pwd)"
OUT="${TMPDIR:-/tmp}/ensayo_f20cd0d2_insumos"
BIZ=f20cd0d2-d8ba-49fc-aa8c-d7ca6cbe5971
export PGHOST=127.0.0.1 PGPORT=${PGPORT:-5462} PGUSER=postgres PGCLIENTENCODING=UTF8
PSQL="$B/psql -X -q -v ON_ERROR_STOP=1"
I="$R/IMPORT_INSUMOS_F20CD0D2.sql"; RB="$R/99_rollback_insumos.sql"
mkdir -p "$OUT"
sql() { $PSQL -d "$1" -Atc "$2"; }
run() { $PSQL -d "$1" -f "$2" > "$OUT/$3.log" 2>&1; local rc=$?; echo "   $(basename "$2") exit=$rc"; grep -E "NOTICE|ERROR" "$OUT/$3.log" | cut -c1-240 | sed 's/^/   /'; }
report() { echo "   reporte: $(grep -c '✓' "$OUT/$1.log") ✓ / $(grep -c '✗' "$OUT/$1.log") ✗"; grep '✗' "$OUT/$1.log" | sed 's/^/     /'; }
cuenta() { echo "   insumos=$(sql "$1" "select count(*) from inventory_items where business_id='$BIZ'") gastables=$(sql "$1" "select count(*) from inventory_items where business_id='$BIZ' and item_classification='supply'") en_principal=$(sql "$1" "select count(*) from inventory_stock st join warehouses w on w.id=st.warehouse_id where w.business_id='$BIZ' and w.is_main and st.quantity=0")"; }
# Negocio con almacén principal y la regla de clases de 20260930_0051.
base() { $B/dropdb --if-exists "$1" 2>/dev/null; $B/createdb "$1"; $PSQL -d "$1" -f "$S/stub.sql" >/dev/null
         sql "$1" "insert into businesses (id, business_name) values ('$BIZ', 'PIZZERIA');
                   insert into business_settings (business_id) values ('$BIZ');
                   alter table inventory_items add constraint inventory_items_item_classification_check
                     check (item_classification = any (array['simple','raw_material','finished_product','combo','service','supply','smallware']));
                   insert into warehouses (business_id, name, is_main) values ('$BIZ', 'Almacén Principal', true), ('$BIZ', 'Cocina', false);" >/dev/null; }

echo "== I0 diagnóstico: almacenes, un «POLLO» hecho a mano y la regla de clases"
base i1
sql i1 "insert into inventory_items (business_id, name, unit, cost) values ('$BIZ', 'POLLO', 'lb', 140)" >/dev/null
run i1 "$R/00_diagnostico.sql" i0; grep -E "\| 10 " "$OUT/i0.log" | cut -c1-230 | sed 's/^/  /'

echo "== I1 carga con el «POLLO» previo (no se toca)"
run i1 "$I" i1; cuenta i1; report i1
sql i1 "select '   '||name||' | '||coalesce(sku,'—')||' | '||unit||' | '||cost||' | '||item_classification from inventory_items
        where business_id='$BIZ' and name in ('POLLO','Queso Mozzarella Barra','Cajas Familiares #16','Salchicha Italiana') order by name"

echo "== I2 segunda corrida (no duplica)"
run i1 "$I" i2; cuenta i1

echo "== I3 base sin la clase gastable: los desechables quedan 'simple'"
base i3; sql i3 "alter table inventory_items drop constraint inventory_items_item_classification_check;
                 alter table inventory_items add constraint inventory_items_item_classification_check
                   check (item_classification = any (array['simple','raw_material','finished_product','combo','service']))" >/dev/null
run i3 "$I" i3; cuenta i3; report i3

echo "== I4 sin almacenes: crea los insumos sin existencia"
base i4; sql i4 "delete from warehouses" >/dev/null
run i4 "$I" i4; cuenta i4; report i4

echo "== I5 dos «Pollo» hechos a mano: aborta sin escribir"
base i5; sql i5 "insert into inventory_items (business_id, name) values ('$BIZ', 'Pollo'), ('$BIZ', 'pollo ')" >/dev/null
run i5 "$I" i5; cuenta i5

echo "== I6 un insumo de la carga con un movimiento: el rollback aborta"
sql i1 "insert into inventory_movements (business_id, warehouse_id, item_id, movement_type, quantity)
        select '$BIZ', w.id, x.id, 'purchase', 5 from inventory_items x, warehouses w
        where x.name='Pepperoni' and w.is_main" >/dev/null
run i1 "$RB" i6; cuenta i1

echo "== I7 sin uso: el rollback borra solo los de la carga (el «POLLO» previo queda)"
sql i1 "delete from inventory_movements; update inventory_stock set quantity = 0" >/dev/null
run i1 "$RB" i7; cuenta i1
sql i1 "select '   queda: '||string_agg(name, ', ') from inventory_items where business_id='$BIZ'"
