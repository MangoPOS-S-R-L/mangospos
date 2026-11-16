#!/bin/bash
# Ensayo de la carga del negocio f20cd0d2 contra un Postgres 15 local.
# Arrancar antes: initdb -D <dir> -U postgres --auth=trust
#   pg_ctl -D <dir> -o "-p 5462 -c listen_addresses=127.0.0.1 -c unix_socket_directories=''" -w start
# La salida de psql va a archivos: NUNCA por `head` (SIGPIPE mata psql antes
# del commit y parece un bug del SQL).
set -u
B=/opt/homebrew/opt/postgresql@15/bin
S="$(cd "$(dirname "$0")" && pwd)"
R="$(cd "$S/.." && pwd)"
OUT="${TMPDIR:-/tmp}/ensayo_f20cd0d2"
BIZ=f20cd0d2-d8ba-49fc-aa8c-d7ca6cbe5971
export PGHOST=127.0.0.1 PGPORT=${PGPORT:-5462} PGUSER=postgres PGCLIENTENCODING=UTF8
PSQL="$B/psql -X -q -v ON_ERROR_STOP=1"
mkdir -p "$OUT"

sql()  { $PSQL -d "$1" -Atc "$2"; }
run()  { $PSQL -d "$1" -f "$2" > "$OUT/$3.log" 2>&1; local rc=$?; echo "   $(basename "$2") exit=$rc"; grep -E "NOTICE|ERROR" "$OUT/$3.log" | grep -v skipping | cut -c1-300 | sed 's/^/   /'; }
# Negocio nuevo: ITBIS 18% + LEY 10% y las áreas de sistema; sin menú ni catálogo.
base() { $B/dropdb --if-exists "$1" 2>/dev/null; $B/createdb "$1"; $PSQL -d "$1" -f "$S/stub.sql" >/dev/null
         sql "$1" "insert into businesses (id, business_name, business_type) values ('$BIZ', 'PIZZERIA', 'Restaurante');
                   insert into business_settings (business_id) values ('$BIZ');
                   insert into taxes (business_id, name, rate) values ('$BIZ','ITBIS',18),('$BIZ','LEY',10);
                   insert into print_areas (business_id, name, code) values
                     ('$BIZ','Caja','cashier'),('$BIZ','Fiscal','fiscal'),('$BIZ','Cierre de caja','cash_close');" >/dev/null; }
# Cocina y Barra con impresora.
areas() { sql "$1" "insert into print_areas (business_id, name, code) values ('$BIZ','Cocina','cocina'),('$BIZ','Barra','bar');
                    insert into print_area_printers (area_id, printer_id) select id, gen_random_uuid() from print_areas
                      where business_id='$BIZ' and code in ('cocina','bar');" >/dev/null; }
counts() { echo "   $(sql "$1" "select 'productos='||(select count(*) from menu_items where business_id='$BIZ')
  ||' activos='||(select count(*) from menu_items where business_id='$BIZ' and is_active)
  ||' cat='||(select count(*) from categories where business_id='$BIZ')
  ||' taxes='||(select count(*) from menu_item_taxes x join menu_items mi on mi.id=x.item_id where mi.business_id='$BIZ')
  ||' nm='||(select count(*) from menu_item_print_areas x join menu_items mi on mi.id=x.menu_item_id where mi.business_id='$BIZ')
  ||' links='||(select count(*) from menu_item_links l join menu_items mi on mi.id=l.item_id where mi.business_id='$BIZ')
  ||' grupos='||(select count(*) from modifier_groups where business_id='$BIZ')
  ||' mig='||(select count(*) from menu_item_groups y join menu_items mi on mi.id=y.menu_item_id where mi.business_id='$BIZ')
  ||' menus='||(select count(*) from menus where business_id='$BIZ')
  ||' areas='||coalesce((select string_agg(code, ',' order by code) from print_areas where business_id='$BIZ'
                         and code not in ('cashier','fiscal','cash_close')),'—')")"; }
report() { echo "   reporte: $(grep -c '✓' "$OUT/$1.log") ✓ / $(grep -c '✗' "$OUT/$1.log") ✗"; grep '✗' "$OUT/$1.log" | sed 's/^/     /'; }
# Los .sql del repo van SIN Ley. La variante CON Ley se arma en una copia y no
# toca los .sql del repo.
V="$OUT/con_ley"; rm -rf "$V"; mkdir -p "$V"; cp "$R"/*.py "$R"/_tpl_*.sql "$V"/
sed -i '' 's/con_ley=False/con_ley=True/' "$V/catalogo.py"
(cd "$V" && python3 build.py >/dev/null)
I="$R/IMPORT_F20CD0D2.sql"; RB="$R/99_rollback.sql"

echo "== S0 diagnóstico del negocio vacío"
base s0; run s0 "$R/00_diagnostico.sql" s0_diag; sed 's/^/     /' "$OUT/s0_diag.log"

echo "== S1 negocio vacío (con LEY, que la carga no usa), con Cocina y Barra con impresora"
base s1; areas s1
run s1 "$I" s1; counts s1; report s1
sql s1 "select '   '||c.name||'('||c.position||'): '||count(*)||' → '||string_agg(distinct mi.print_area_code, ',')||' bebida='||bool_and(mi.is_beverage)
        from menu_items mi join categories c on c.id=mi.category_id where mi.business_id='$BIZ' group by c.name,c.position order by c.position"
sql s1 "select '   '||mi.name||' \$'||mi.price||' '||mi.tax_mode||' imp='||(select string_agg(t.name,'+' order by t.name) from menu_item_taxes x join taxes t on t.id=x.tax_id where x.item_id=mi.id)
        from menu_items mi where mi.business_id='$BIZ' and mi.name in ('Grande Pepperoni','Personal Queso','Coca-Cola 2 L','Paleta Uva','Delivery 5') order by mi.name"
tail -21 "$OUT/s1.log" | sed 's/^/     /'

echo "== S2 segunda corrida (no duplica)"
run s1 "$I" s2; counts s1; report s2

echo "== S3 rollback (sin ventas) y re-import"
run s1 "$RB" s3_rb; counts s1
run s1 "$I" s3_reimp; counts s1; report s3_reimp

echo "== S4 una venta y el rollback aborta"
sql s1 "insert into order_items (product_id) select id from menu_items where name='Pedazo Queso'"
run s1 "$RB" s4_rb; counts s1

echo "== S5 catálogo previo: «GRANDE PEPPERONNY» a mano (vendida, \$500, con otro impuesto) y «coca cola 2l»"
base s5; areas s5
sql s5 "insert into taxes (business_id,name,rate) values ('$BIZ','Otro',5);
  insert into categories (id,business_id,name,position) values (gen_random_uuid(),'$BIZ','COMIDA',0);
  insert into menu_items (business_id,category_id,name,price) select '$BIZ',id,'GRANDE PEPPERONNY',500 from categories where business_id='$BIZ';
  insert into menu_items (business_id,category_id,name,price) select '$BIZ',id,'coca cola 2l',90 from categories where business_id='$BIZ';
  insert into menu_item_taxes select mi.id,t.id from menu_items mi join taxes t on t.business_id=mi.business_id where mi.business_id='$BIZ';
  insert into order_items (product_id) select id from menu_items where name='GRANDE PEPPERONNY'" >/dev/null
run s5 "$R/00_diagnostico.sql" s5_diag; grep -E "Ya existe" "$OUT/s5_diag.log" | sed 's/^/     /'
run s5 "$I" s5; counts s5; report s5
sql s5 "select '   '||mi.name||' \$'||mi.price||' '||c.name||' imp='||(select string_agg(t.name,'+' order by t.name) from menu_item_taxes x join taxes t on t.id=x.tax_id where x.item_id=mi.id)
        from menu_items mi join categories c on c.id=mi.category_id where mi.business_id='$BIZ' and lower(mi.name) in ('grande pepperoni','coca-cola 2 l') order by mi.name"

echo "== S6 variante CON Ley y el negocio sin Ley → aborta sin escribir"
base s6; sql s6 "delete from taxes where business_id='$BIZ' and name='LEY'"
run s6 "$V/IMPORT_F20CD0D2.sql" s6; counts s6

echo "== S7 Cocina apagada → sin áreas"
base s7; sql s7 "update business_settings set kitchen_enabled=false where business_id='$BIZ'"
run s7 "$I" s7; counts s7; report s7

echo "== S8 variante CON Ley y la Ley por orden encendida → aborta"
base s8; sql s8 "update business_settings set service_fee_enabled=true where business_id='$BIZ'"
run s8 "$V/IMPORT_F20CD0D2.sql" s8; counts s8

echo "== S9 variante CON Ley (ITBIS + Ley incluidos), con la Ley en el negocio"
base s9; areas s9
run s9 "$V/IMPORT_F20CD0D2.sql" s9; counts s9; report s9
grep -E "Ejemplo|Juego" "$OUT/s9.log" | sed 's/^/     /'
echo "   y después, la carga SIN Ley encima: les quita la Ley a los mismos productos"
run s9 "$I" s9b; counts s9; report s9b

echo "== S10 negocio sin ninguna área ni Ley (solo ITBIS): crea Cocina sin impresora, no crea Bar"
$B/dropdb --if-exists s10 2>/dev/null; $B/createdb s10; $PSQL -d s10 -f "$S/stub.sql" >/dev/null
sql s10 "insert into businesses (id, business_name) values ('$BIZ', 'PIZZERIA');
         insert into business_settings (business_id, kitchen_enabled, service_fee_enabled) values ('$BIZ', true, false);
         insert into taxes (business_id, name, rate) values ('$BIZ','ITBIS',18);" >/dev/null
run s10 "$R/00_diagnostico.sql" s10_diag; grep -cE "f20cd0d2" "$OUT/s10_diag.log" | sed 's/^/   filas del diagnóstico: /'
run s10 "$I" s10; counts s10; report s10
echo "   se vincula la impresora en la app y se vuelve a correr:"
sql s10 "insert into print_area_printers (area_id, printer_id) select id, gen_random_uuid() from print_areas" >/dev/null
run s10 "$I" s10b; report s10b

echo "== S11 negocio sin ITBIS → aborta sin escribir"
base s11; sql s11 "delete from taxes where business_id='$BIZ'"
run s11 "$I" s11; counts s11

echo "== S12 COPIA DE PROD (diagnóstico 10-nov): solo ITBIS, Cocina sin impresora + printerless_kitchen,"
echo "   menú «Principal», categorías Familiar(1)/Bebidas(2), «Coca Cola 1.25» vendida y «Familiar Pepperonni»"
echo "   \$600 con el grupo «Ingredietes» (4 opciones)"
$B/dropdb --if-exists s12 2>/dev/null; $B/createdb s12; $PSQL -d s12 -f "$S/stub.sql" >/dev/null
sql s12 "insert into businesses (id, business_name, branch_name, business_type) values ('$BIZ', 'Pizza Fornaretto', 'Sucursal Principal', 'Restaurante');
  insert into business_settings (business_id, service_fee_enabled, kitchen_enabled, printerless_kitchen, inventory_mode)
    values ('$BIZ', false, true, true, 'advanced');
  insert into taxes (business_id, name, rate) values ('$BIZ','ITBIS',18);
  insert into print_areas (business_id, name, code) values ('$BIZ','Cocina','cocina');
  insert into menus (id, business_id, name) values (gen_random_uuid(), '$BIZ', 'Principal');
  insert into categories (id, business_id, name, position) values
    (gen_random_uuid(), '$BIZ', 'Familiar', 1), (gen_random_uuid(), '$BIZ', 'Bebidas', 2);
  insert into menu_items (business_id, category_id, name, price, tax_mode, print_area_code)
    select '$BIZ', c.id, v.n, v.p, 'inclusive', 'cocina'
    from (values ('Coca Cola 1.25', 80, 'Bebidas'), ('Familiar Pepperonni', 600, 'Familiar')) v(n, p, cat)
    join categories c on c.name = v.cat;
  insert into menu_item_taxes select mi.id, t.id from menu_items mi, taxes t where mi.business_id = '$BIZ';
  insert into menu_item_links (menu_id, item_id) select m.id, mi.id from menus m, menu_items mi;
  insert into menu_item_print_areas (menu_item_id, print_area_id) select mi.id, a.id from menu_items mi, print_areas a;
  insert into modifier_groups (id, business_id, name, min_select, max_select) values (gen_random_uuid(), '$BIZ', 'Ingredietes', 0, 8);
  insert into modifiers (id, business_id, group_id, name)
    select gen_random_uuid(), '$BIZ', g.id, 'Extra ' || n from modifier_groups g, generate_series(1, 4) n;
  insert into menu_item_groups (menu_item_id, group_id)
    select mi.id, g.id from menu_items mi, modifier_groups g where mi.name = 'Familiar Pepperonni';
  insert into order_items (product_id) select id from menu_items where name = 'Coca Cola 1.25';" >/dev/null
run s12 "$R/00_diagnostico.sql" s12_diag; grep -E "Ya existe" "$OUT/s12_diag.log" | sed 's/^/     /'
run s12 "$I" s12; counts s12; report s12
grep -E "Impresoras en el área de la cocina" "$OUT/s12.log" | sed 's/^/     /'
sql s12 "select '   cat '||c.name||'(pos '||c.position||'): '||count(mi.id) from categories c left join menu_items mi on mi.category_id=c.id
         where c.business_id='$BIZ' group by c.name, c.position order by c.position, c.name"
sql s12 "select '   '||mi.name||' \$'||mi.price||' · '||c.name||' · grupos: '||coalesce((select string_agg(g.name, ',') from menu_item_groups y join modifier_groups g on g.id=y.group_id where y.menu_item_id=mi.id),'—')
         ||' · menú: '||(select string_agg(m.name, ',') from menu_item_links l join menus m on m.id=l.menu_id where l.item_id=mi.id)
         from menu_items mi join categories c on c.id=mi.category_id where mi.business_id='$BIZ'
         and mi.name in ('Coca-Cola 1.25 L','Familiar Pepperoni') order by mi.name"
echo "   menús: $(sql s12 "select string_agg(name, ',') from menus where business_id='$BIZ'")"
echo "   rollback: borra los 61 de la carga y deja los 2 hechos a mano"
run s12 "$RB" s12_rb; counts s12
sql s12 "select '   queda: '||string_agg(name, ', ') from menu_items where business_id='$BIZ'"
