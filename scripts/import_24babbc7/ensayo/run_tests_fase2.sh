#!/bin/bash
# Ensayo de la FASE 2 de RIQA FOOD (comida, bebidas y botellas) contra un
# Postgres 15 local. Mismo servidor que run_tests.sh:
#   initdb -D <dir> -U postgres --auth=trust
#   pg_ctl -D <dir> -o "-p 5453 -c listen_addresses=127.0.0.1 -c unix_socket_directories=''" -w start
set -u
B=/opt/homebrew/opt/postgresql@15/bin
S="$(cd "$(dirname "$0")" && pwd)"
R="$(cd "$S/.." && pwd)"
OUT="${TMPDIR:-/tmp}/ensayo_24babbc7_fase2"
BIZ=24babbc7-5d00-4c99-85d5-203825f8e33c
export PGHOST=127.0.0.1 PGPORT=${PGPORT:-5453} PGUSER=postgres PGCLIENTENCODING=UTF8
PSQL="$B/psql -X -q -v ON_ERROR_STOP=1"
mkdir -p "$OUT"

sql()  { $PSQL -d "$1" -Atc "$2"; }
run()  { $PSQL -d "$1" -f "$2" > "$OUT/$3.log" 2>&1; local rc=$?; echo "   $(basename "$2") exit=$rc"; grep -E "NOTICE|ERROR" "$OUT/$3.log" | grep -v skipping | cut -c1-300 | sed 's/^/   /'; }
# Réplica de prod según el diagnóstico del 22-oct: ITBIS 18 + 'Ley' 10.0 (no
# en llevar/delivery), BAR y COCINA con impresora, áreas de sistema, menú
# PRINCIPAL, CERVEZAS (pos 0) con HEINEKEN $250 inclusive (ITBIS+Ley, bar).
base() { $B/dropdb --if-exists "$1" 2>/dev/null; $B/createdb "$1"; $PSQL -d "$1" -f "$S/stub.sql" >/dev/null
         sql "$1" "insert into businesses (id, business_name, business_type) values ('$BIZ','RIQA FOOD','Restaurante');
                   insert into business_settings (business_id) values ('$BIZ');
                   insert into taxes (business_id, name, rate, apply_on_takeout, apply_on_delivery) values
                     ('$BIZ','ITBIS',18,true,true),('$BIZ','Ley',10.0,false,false);
                   insert into warehouses (business_id,name,is_main) values ('$BIZ','Principal',true);
                   insert into print_areas (business_id, name, code) values
                     ('$BIZ','Caja','cashier'),('$BIZ','Fiscal','fiscal'),('$BIZ','Cierre de caja','cash_close'),
                     ('$BIZ','BAR','bar'),('$BIZ','COCINA','cocina');
                   insert into print_area_printers select id, gen_random_uuid() from print_areas;
                   insert into menus (id,business_id,name) values (gen_random_uuid(),'$BIZ','PRINCIPAL');
                   insert into categories (id,business_id,name,position) values (gen_random_uuid(),'$BIZ','CERVEZAS',0);
                   insert into menu_items (business_id,category_id,name,price,tax_mode,print_area_code)
                     select '$BIZ', c.id, 'HEINEKEN', 250, 'inclusive', 'bar' from categories c;
                   insert into menu_item_taxes select mi.id, t.id from menu_items mi, taxes t;
                   insert into menu_item_print_areas select mi.id, a.id from menu_items mi join print_areas a on a.code='bar';
                   insert into menu_item_links (menu_id,item_id) select m.id, mi.id from menus m, menu_items mi;" >/dev/null; }
f1()   { run "$1" "$R/IMPORT_COMPLETO.sql" "$2"; }
f2()   { run "$1" "$R/IMPORT_FASE2.sql" "$2"; }
rb2()  { run "$1" "$R/99_rollback_fase2.sql" "$2"; }
counts() { echo "   $(sql "$1" "select 'productos='||(select count(*) from menu_items)
  ||' activos='||(select count(*) from menu_items where is_active)
  ||' cat='||(select count(*) from categories)
  ||' taxes='||(select count(*) from menu_item_taxes)
  ||' nm='||(select count(*) from menu_item_print_areas)
  ||' links='||(select count(*) from menu_item_links)
  ||' menus='||(select count(*) from menus)
  ||' areas='||(select count(*) from print_areas)")"; }
report() { echo "   reporte: $(grep -c '✓' "$OUT/$1.log") ✓ / $(grep -c '✗' "$OUT/$1.log") ✗"; grep '✗' "$OUT/$1.log" | sed 's/^/     /'; }
show() { sql "$1" "select '   '||coalesce(mi.sku,'—')||' '||mi.name||' \$'||mi.price||' '||mi.tax_mode||' costo='||coalesce(mi.cost::text,'null')
          ||' bebida='||mi.is_beverage||' cat='||coalesce(c.name,'—')||' área='||coalesce(mi.print_area_code,'—')
          ||' imp='||coalesce((select string_agg(t.name,'+' order by t.name) from menu_item_taxes x join taxes t on t.id=x.tax_id where x.item_id=mi.id),'—')
          ||' nm='||coalesce((select string_agg(a.code,',') from menu_item_print_areas x join print_areas a on a.id=x.print_area_id where x.menu_item_id=mi.id),'—')
          from menu_items mi left join categories c on c.id=mi.category_id where $2 order by mi.name"; }
cats() { sql "$1" "select '   '||c.name||'('||c.position||'): '||count(mi.id)||' → '||coalesce(string_agg(distinct mi.print_area_code, ','),'—')
          from categories c left join menu_items mi on mi.category_id=c.id group by c.name,c.position order by c.position, c.name"; }

echo "== F1 réplica de prod + fase 1 ya corrida → fase 2"
base f1; f1 f1 f1_fase1 >/dev/null; counts f1
run f1 "$R/00_diagnostico_fase2.sql" f1_diag; grep -E "Ya existe" "$OUT/f1_diag.log" | sed 's/^/     /'
f2 f1 f1_import; counts f1; report f1_import
cats f1
show f1 "mi.sku in ('ART00074','ART00168','ART00168B','ART00069','ART00148','ART00098','ART00289','ART00290','ART00007','ART00269','ART00238','ART00047') or mi.name ilike '%heineken%'"
tail -20 "$OUT/f1_import.log"

echo "== F2 re-corrida de la fase 2 (no duplica) y de la fase 1 después"
f2 f1 f2_rerun; counts f1; report f2_rerun
f1 f1 f2_fase1_rerun; counts f1; report f2_fase1_rerun

echo "== F3 rollback de la fase 2: quedan los 41 tragos y la HEINEKEN"
rb2 f1 f3_rb; counts f1; tail -3 "$OUT/f3_rb.log"
cats f1
show f1 "mi.name ilike '%heineken%'"
f2 f1 f3_reimp; counts f1; report f3_reimp

echo "== F4 una venta y el rollback de la fase 2 aborta"
sql f1 "insert into order_items (product_id) select id from menu_items where sku='ART00007'"
rb2 f1 f4_rb; counts f1

echo "== F5 réplica de prod SIN la fase 1 → fase 2, y la fase 1 después"
base f5; f2 f5 f5_import; counts f5; report f5_import
f1 f5 f5_fase1; counts f5; report f5_fase1
cats f5

echo "== F6 'Coca Cola' creada a mano (sin SKU, exclusive, solo ITBIS, en otra categoría): se actualiza"
base f6
sql f6 "insert into categories (id,business_id,name,position) values (gen_random_uuid(),'$BIZ','Refrescos',5);
        insert into menu_items (business_id,category_id,name,price,tax_mode,print_area_code,cost)
          select '$BIZ', c.id, 'Coca Cola', 60, 'exclusive', 'cocina', 30 from categories c where c.name='Refrescos';
        insert into menu_item_taxes select mi.id, t.id from menu_items mi, taxes t where mi.name='Coca Cola' and t.name='ITBIS';
        insert into menu_item_print_areas select mi.id, a.id from menu_items mi join print_areas a on a.code='cocina' where mi.name='Coca Cola';" >/dev/null
f2 f6 f6_import; counts f6; report f6_import
show f6 "mi.name ilike 'coca cola%'"

echo "== F7 dos 'Agua Dasani' en el catálogo: aborta"
base f7; sql f7 "insert into menu_items (business_id,name,price) values ('$BIZ','Agua Dasani',50),('$BIZ','AGUA DASANI',50)"
f2 f7 f7_import; counts f7

echo "== F8 'Heineken' duplicada a mano (dos HEINEKEN): aborta"
base f8; sql f8 "insert into menu_items (business_id,name,price) values ('$BIZ','Heineken',250)"
f2 f8 f8_import; counts f8
