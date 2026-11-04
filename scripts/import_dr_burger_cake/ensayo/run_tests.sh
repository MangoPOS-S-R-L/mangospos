#!/bin/bash
# Ensayo de las cargas de Dr. Burger y Dr. Cake contra un Postgres 15 local.
# Arrancar antes: initdb -D <dir> -U postgres --auth=trust
#   pg_ctl -D <dir> -o "-p 5462 -c listen_addresses=127.0.0.1 -c unix_socket_directories=''" -w start
# La salida de psql va a archivos: NUNCA por `head` (SIGPIPE mata psql antes
# del commit y parece un bug del SQL).
set -u
B=/opt/homebrew/opt/postgresql@15/bin
S="$(cd "$(dirname "$0")" && pwd)"
R="$(cd "$S/.." && pwd)"
OUT="${TMPDIR:-/tmp}/ensayo_dr_burger_cake"
BUR=f620f590-2f8d-455d-9365-618fab569bea
CAK=f74d2f75-ae8f-4f63-bdd0-d9b5e287b626
export PGHOST=127.0.0.1 PGPORT=${PGPORT:-5462} PGUSER=postgres PGCLIENTENCODING=UTF8
PSQL="$B/psql -X -q -v ON_ERROR_STOP=1"
mkdir -p "$OUT"

sql()  { $PSQL -d "$1" -Atc "$2"; }
run()  { $PSQL -d "$1" -f "$2" > "$OUT/$3.log" 2>&1; local rc=$?; echo "   $(basename "$2") exit=$rc"; grep -E "NOTICE|ERROR" "$OUT/$3.log" | grep -v skipping | cut -c1-300 | sed 's/^/   /'; }
# Los dos negocios, nuevos: ITBIS 18% + LEY 10% y las áreas de sistema; sin menú ni catálogo.
base() { $B/dropdb --if-exists "$1" 2>/dev/null; $B/createdb "$1"; $PSQL -d "$1" -f "$S/stub.sql" >/dev/null
         for X in $BUR $CAK; do
           sql "$1" "insert into businesses (id, business_name, business_type) values ('$X', case when '$X'='$BUR' then 'Dr. Burger' else 'Dr. Cake' end, 'Restaurante');
                     insert into business_settings (business_id) values ('$X');
                     insert into taxes (business_id, name, rate) values ('$X','ITBIS',18),('$X','LEY',10);
                     insert into print_areas (business_id, name, code) values
                       ('$X','Caja','cashier'),('$X','Fiscal','fiscal'),('$X','Cierre de caja','cash_close');" >/dev/null
         done; }
# Cocina y Bar con impresora en un negocio.
areas() { sql "$1" "insert into print_areas (business_id, name, code) values ('$2','Cocina','cocina'),('$2','Barra','bar');
                    insert into print_area_printers (area_id, printer_id) select id, gen_random_uuid() from print_areas
                      where business_id='$2' and code in ('cocina','bar');" >/dev/null; }
counts() { echo "   $(sql "$1" "select 'productos='||(select count(*) from menu_items where business_id='$2')
  ||' activos='||(select count(*) from menu_items where business_id='$2' and is_active)
  ||' cat='||(select count(*) from categories where business_id='$2')
  ||' taxes='||(select count(*) from menu_item_taxes x join menu_items mi on mi.id=x.item_id where mi.business_id='$2')
  ||' nm='||(select count(*) from menu_item_print_areas x join menu_items mi on mi.id=x.menu_item_id where mi.business_id='$2')
  ||' links='||(select count(*) from menu_item_links l join menu_items mi on mi.id=l.item_id where mi.business_id='$2')
  ||' grupos='||(select count(*) from modifier_groups where business_id='$2')
  ||' opciones='||(select count(*) from modifiers where business_id='$2' and is_active)
  ||' mig='||(select count(*) from menu_item_groups y join menu_items mi on mi.id=y.menu_item_id where mi.business_id='$2')
  ||' menus='||(select count(*) from menus where business_id='$2')
  ||' areas='||coalesce((select string_agg(code, ',' order by code) from print_areas where business_id='$2'
                         and code not in ('cashier','fiscal','cash_close')),'—')")"; }
report() { echo "   reporte: $(grep -c '✓' "$OUT/$1.log") ✓ / $(grep -c '✗' "$OUT/$1.log") ✗"; grep '✗' "$OUT/$1.log" | sed 's/^/     /'; }
# Los .sql del repo van SIN Ley (diagnóstico de prod del 31-oct). La variante
# CON Ley se arma en una copia y no toca los .sql del repo.
V="$OUT/con_ley"; rm -rf "$V"; mkdir -p "$V"; cp "$R"/*.py "$R"/_tpl_*.sql "$V"/
sed -i '' 's/con_ley=False/con_ley=True/' "$V/catalogo_dr_burger.py" "$V/catalogo_dr_cake.py"
(cd "$V" && python3 build.py >/dev/null)
IB="$R/IMPORT_DR_BURGER.sql"; IC="$R/IMPORT_DR_CAKE.sql"
RBB="$R/99_rollback_dr_burger.sql"; RBC="$R/99_rollback_dr_cake.sql"

echo "== S0 diagnóstico de los dos negocios vacíos (una sola consulta)"
base s0; run s0 "$R/00_diagnostico.sql" s0_diag; sed 's/^/     /' "$OUT/s0_diag.log"

echo "== S1 Dr. Burger vacío (con LEY en el negocio, que la carga no usa), con Cocina y Barra con impresora"
base s1; areas s1 $BUR
run s1 "$IB" s1_bur; counts s1 $BUR; report s1_bur
sql s1 "select '   '||c.name||'('||c.position||'): '||count(*)||' → '||string_agg(distinct mi.print_area_code, ',')||' bebida='||bool_and(mi.is_beverage)
        from menu_items mi join categories c on c.id=mi.category_id where mi.business_id='$BUR' group by c.name,c.position order by c.position"
sql s1 "select '   '||mi.name||' \$'||mi.price||' '||mi.tax_mode||' imp='||(select string_agg(t.name,'+' order by t.name) from menu_item_taxes x join taxes t on t.id=x.tax_id where x.item_id=mi.id)
        ||' grupos='||coalesce((select string_agg(g.name||': '||(select string_agg(m.name||'+'||m.price_delta, ', ' order by m.sort_order) from modifiers m where m.group_id=g.id), '; ') from menu_item_groups y join modifier_groups g on g.id=y.group_id where y.menu_item_id=mi.id),'—')
        ||' desc='||left(coalesce(mi.description,'—'),30)
        from menu_items mi where mi.business_id='$BUR' and mi.name in ('Cheese Burger','Chicken Sandwich','Burritos','Onion Rings','Empanada Dr. Burger') order by mi.name"
tail -21 "$OUT/s1_bur.log" | sed 's/^/     /'

echo "== S2 segunda corrida (no duplica)"
run s1 "$IB" s2_rerun; counts s1 $BUR; report s2_rerun

echo "== S3 rollback (sin ventas) y re-import"
run s1 "$RBB" s3_rb; counts s1 $BUR
run s1 "$IB" s3_reimp; counts s1 $BUR; report s3_reimp

echo "== S4 una venta y el rollback aborta"
sql s1 "insert into order_items (product_id) select id from menu_items where name='Madura'"
run s1 "$RBB" s4_rb; counts s1 $BUR

echo "== S5 Dr. Cake vacío, con Cocina y Barra con impresora (mismo Postgres que S1: no se pisan)"
areas s1 $CAK
run s1 "$IC" s5_cak; counts s1 $CAK; report s5_cak
sql s1 "select '   '||c.name||'('||c.position||'): '||count(*)||' → '||string_agg(distinct mi.print_area_code, ',')||' bebida='||bool_and(mi.is_beverage)
        from menu_items mi join categories c on c.id=mi.category_id where mi.business_id='$CAK' group by c.name,c.position order by c.position"
sql s1 "select '   '||mi.name||' \$'||mi.price||' grupos='||coalesce((select string_agg(g.name||': '||(select string_agg(m.name, ', ' order by m.sort_order) from modifiers m where m.group_id=g.id), '; ') from menu_item_groups y join modifier_groups g on g.id=y.group_id where y.menu_item_id=mi.id),'—')
        from menu_items mi where mi.business_id='$CAK' and mi.name in ('Topping adicional','Nachos','Matcha Latte','Malteada','Croquetas de pollo','Mojito de Coco passion') order by mi.name"
counts s1 $BUR
echo "   rollback de Dr. Cake (no toca Dr. Burger):"
run s1 "$RBC" s5_rb; counts s1 $CAK; counts s1 $BUR

echo "== S6 Dr. Cake con un catálogo previo: «Coca Cola» a mano (vendida, \$90, con un impuesto extra) y «MOJITOS DE COCO» (nombre de la carta)"
base s6; areas s6 $CAK
sql s6 "insert into taxes (business_id,name,rate) values ('$CAK','Otro',5);
  insert into categories (id,business_id,name,position) values (gen_random_uuid(),'$CAK','REFRESCOS',0);
  insert into menu_items (business_id,category_id,name,price) select '$CAK',id,'Coca Cola',90 from categories where business_id='$CAK';
  insert into menu_items (business_id,category_id,name,price) select '$CAK',id,'MOJITOS DE COCO',300 from categories where business_id='$CAK';
  insert into menu_item_taxes select mi.id,t.id from menu_items mi join taxes t on t.business_id=mi.business_id where mi.business_id='$CAK';
  insert into order_items (product_id) select id from menu_items where name='Coca Cola'" >/dev/null
run s6 "$R/00_diagnostico.sql" s6_diag; grep -E "Ya existe" "$OUT/s6_diag.log" | sed 's/^/     /'
run s6 "$IC" s6_cak; counts s6 $CAK; report s6_cak
sql s6 "select '   '||mi.name||' \$'||mi.price||' '||c.name||' imp='||(select string_agg(t.name,'+' order by t.name) from menu_item_taxes x join taxes t on t.id=x.tax_id where x.item_id=mi.id)
        from menu_items mi join categories c on c.id=mi.category_id where mi.business_id='$CAK' and mi.name in ('Coca Cola','Mojito de Coco') order by mi.name"

echo "== S7 variante CON Ley y el negocio sin Ley → aborta sin escribir"
base s7; sql s7 "delete from taxes where business_id='$BUR' and name='LEY'"
run s7 "$V/IMPORT_DR_BURGER.sql" s7; counts s7 $BUR

echo "== S8 Dr. Cake con Cocina apagada → sin áreas"
base s8; sql s8 "update business_settings set kitchen_enabled=false where business_id='$CAK'"
run s8 "$IC" s8; counts s8 $CAK; report s8

echo "== S9 Dr. Burger sin áreas (crea Cocina sin impresora; no crea Bar)"
base s9; run s9 "$IB" s9; counts s9 $BUR; report s9

echo "== S10 variante CON Ley y la Ley por orden encendida → aborta"
base s10; sql s10 "update business_settings set service_fee_enabled=true where business_id='$BUR'"
run s10 "$V/IMPORT_DR_BURGER.sql" s10; counts s10 $BUR

echo "== S11 variante CON Ley (ITBIS + Ley incluidos), con la Ley en el negocio"
base s11; areas s11 $BUR; areas s11 $CAK
run s11 "$V/IMPORT_DR_BURGER.sql" s11_bur; counts s11 $BUR; report s11_bur
run s11 "$V/IMPORT_DR_CAKE.sql" s11_cak; counts s11 $CAK; report s11_cak
grep -E "Ejemplo|Juego" "$OUT/s11_cak.log" | sed 's/^/     /'
echo "   y después, la carga SIN Ley encima: les quita la Ley a los mismos productos"
run s11 "$IC" s11_cak2; counts s11 $CAK; report s11_cak2

# Réplica del diagnóstico de prod (31-oct): los dos negocios con SOLO ITBIS 18%,
# SIN ninguna área de comanda (ni las de sistema), sin menú ni catálogo, Cocina
# encendida, sin Ley por orden.
prod() { $B/dropdb --if-exists "$1" 2>/dev/null; $B/createdb "$1"; $PSQL -d "$1" -f "$S/stub.sql" >/dev/null
         for X in $BUR $CAK; do
           sql "$1" "insert into businesses (id, business_name, branch_name, business_type) values ('$X',
                       case when '$X'='$BUR' then 'DR. BURGER' else 'DR. CAKE' end,
                       case when '$X'='$BUR' then 'DR. BURGER' else 'DR.CAKE' end,
                       case when '$X'='$BUR' then 'Restaurante' end);
                     insert into business_settings (business_id, kitchen_enabled, service_fee_enabled) values ('$X', true, false);
                     insert into taxes (business_id, name, rate) values ('$X','ITBIS',18);" >/dev/null
         done; }
echo "== S12 réplica de prod tal cual: diagnóstico + las dos cargas"
prod s12; run s12 "$R/00_diagnostico.sql" s12_diag; grep -cE "^ Dr\." "$OUT/s12_diag.log" | sed 's/^/   filas del diagnóstico: /'
run s12 "$IB" s12_bur; counts s12 $BUR; report s12_bur
run s12 "$IC" s12_cak; counts s12 $CAK; report s12_cak
echo "   se vinculan las impresoras en la app y se vuelve a correr:"
sql s12 "insert into print_area_printers (area_id, printer_id) select id, gen_random_uuid() from print_areas" >/dev/null
run s12 "$IB" s12_bur2; report s12_bur2
run s12 "$IC" s12_cak2; report s12_cak2
