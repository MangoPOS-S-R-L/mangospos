#!/bin/bash
# Ensayo de la carga de bebidas de RIQA contra un Postgres 15 local.
# Arrancar antes: initdb -D <dir> -U postgres --auth=trust
#   pg_ctl -D <dir> -o "-p 5453 -c listen_addresses=127.0.0.1 -c unix_socket_directories=''" -w start
set -u
B=/opt/homebrew/opt/postgresql@15/bin
S="$(cd "$(dirname "$0")" && pwd)"
R="$(cd "$S/.." && pwd)"
OUT="${TMPDIR:-/tmp}/ensayo_24babbc7"
BIZ=24babbc7-5d00-4c99-85d5-203825f8e33c
export PGHOST=127.0.0.1 PGPORT=${PGPORT:-5453} PGUSER=postgres PGCLIENTENCODING=UTF8
PSQL="$B/psql -X -q -v ON_ERROR_STOP=1"
mkdir -p "$OUT"

sql()  { $PSQL -d "$1" -Atc "$2"; }
run()  { $PSQL -d "$1" -f "$2" > "$OUT/$3.log" 2>&1; local rc=$?; echo "   $(basename "$2") exit=$rc"; grep -E "NOTICE|ERROR" "$OUT/$3.log" | grep -v skipping | cut -c1-300 | sed 's/^/   /'; }
# Negocio nuevo: ITBIS 18% + LEY 10% y las áreas de sistema; sin menú ni catálogo.
base() { $B/dropdb --if-exists "$1" 2>/dev/null; $B/createdb "$1"; $PSQL -d "$1" -f "$S/stub.sql" >/dev/null
         sql "$1" "insert into businesses (id, business_name, business_type) values ('$BIZ','RIQA','Restaurante');
                   insert into business_settings (business_id) values ('$BIZ');
                   insert into taxes (business_id, name, rate) values ('$BIZ','ITBIS',18),('$BIZ','LEY',10);
                   insert into print_areas (business_id, name, code) values
                     ('$BIZ','Caja','cashier'),('$BIZ','Fiscal','fiscal'),('$BIZ','Cierre de caja','cash_close');" >/dev/null; }
imp()  { run "$1" "$R/IMPORT_COMPLETO.sql" "$2"; }
rb()   { run "$1" "$R/99_rollback.sql" "$2"; }
counts() { echo "   $(sql "$1" "select 'productos='||(select count(*) from menu_items)
  ||' activos='||(select count(*) from menu_items where is_active)
  ||' cat='||(select count(*) from categories)
  ||' taxes='||(select count(*) from menu_item_taxes)
  ||' nm='||(select count(*) from menu_item_print_areas)
  ||' links='||(select count(*) from menu_item_links)
  ||' menus='||(select count(*) from menus)
  ||' areas='||(select string_agg(code, ',' order by code) from print_areas)")"; }
report() { echo "   reporte: $(grep -c '✓' "$OUT/$1.log") ✓ / $(grep -c '✗' "$OUT/$1.log") ✗"; grep '✗' "$OUT/$1.log" | sed 's/^/     /'; }
show() { sql "$1" "select '   '||coalesce(mi.sku,'—')||' '||mi.name||' \$'||mi.price||' '||mi.tax_mode||' costo='||coalesce(mi.cost::text,'null')
          ||' activo='||mi.is_active||' bebida='||mi.is_beverage||' cat='||coalesce(c.name,'—')||' área='||coalesce(mi.print_area_code,'—')
          ||' imp='||coalesce((select string_agg(t.name,'+' order by t.name) from menu_item_taxes x join taxes t on t.id=x.tax_id where x.item_id=mi.id),'—')
          ||' nm='||coalesce((select string_agg(a.code,',') from menu_item_print_areas x join print_areas a on a.id=x.print_area_id where x.menu_item_id=mi.id),'—')
          from menu_items mi left join categories c on c.id=mi.category_id where $2 order by mi.name"; }

echo "== S1 negocio vacío: diagnóstico + carga (crea Bar sin impresora)"
base s1; counts s1
run s1 "$R/00_diagnostico.sql" s1_diag
imp s1 s1_import; counts s1; report s1_import
show s1 "mi.sku in ('ART00141','ART00225','ART00143','ART00212','ART00340','ART00261')"
sql s1 "select '   ART00338 cargado: '||count(*) from menu_items where sku='ART00338'"
tail -17 "$OUT/s1_import.log"

echo "== S2 segunda corrida (no duplica)"
imp s1 s2_rerun; counts s1; report s2_rerun

echo "== S3 rollback (sin ventas) y re-import"
rb s1 s3_rb; counts s1; tail -3 "$OUT/s3_rb.log"
imp s1 s3_reimp; counts s1; report s3_reimp

echo "== S4 una venta y el rollback aborta"
sql s1 "insert into order_items (product_id) select id from menu_items where sku='ART00222'"
rb s1 s4_rb; counts s1

echo "== S5 catálogo previo: BARRA (barra) con impresora, COCINA con impresora, MENU PRINCIPAL,"
echo "   'Bebidas' (pos 3) con 'Lond Islang' vendido (solo ITBIS, en COCTELES, área cocina),"
echo "   'Aperol' sin SKU con costo 120 y LEY+OTRO impuesto, 'Mojito' fuera de la lista"
base s5
sql s5 "insert into taxes (business_id,name,rate) values ('$BIZ','PROPINA VIEJA',5);
        insert into print_areas (business_id,name,code) values ('$BIZ','BARRA','barra'),('$BIZ','COCINA','cocina');
        insert into print_area_printers select id, gen_random_uuid() from print_areas where code in ('barra','cocina');
        insert into menus (id,business_id,name) values (gen_random_uuid(),'$BIZ','MENU PRINCIPAL');
        insert into categories (id,business_id,name,position) values
          (gen_random_uuid(),'$BIZ','Bebidas',3),(gen_random_uuid(),'$BIZ','COCTELES',4);
        insert into menu_items (business_id,category_id,name,price,tax_mode,print_area_code,cost)
          select '$BIZ', c.id, v.n, v.p, 'exclusive', v.a, v.k
          from (values ('Lond Islang',400,'COCTELES','cocina',null),('Aperol',379.66,'Bebidas','barra',120),
                       ('Mojito',350,'COCTELES','barra',null)) v(n,p,c,a,k)
          join categories c on c.name = v.c;
        insert into menu_item_taxes select mi.id, t.id from menu_items mi, taxes t
          where t.name='ITBIS' or (mi.name='Aperol' and t.name in ('LEY','PROPINA VIEJA'));
        insert into menu_item_print_areas select mi.id, a.id from menu_items mi join print_areas a on a.code=mi.print_area_code;
        insert into menu_item_links (menu_id,item_id) select m.id, mi.id from menus m, menu_items mi;
        insert into order_items (product_id) select id from menu_items where name='Lond Islang';" >/dev/null
counts s5
run s5 "$R/00_diagnostico.sql" s5_diag; grep -E "Ya existe|Impuesto|Área" "$OUT/s5_diag.log" | sed 's/^/     /'
imp s5 s5_import; counts s5; report s5_import
show s5 "mi.name in ('LONG ISLAND','Lond Islang','Aperol','APEROL','Mojito')"
sql s5 "select '   categorías: '||string_agg(name||'('||position||')', ', ' order by position) from categories"

echo "== S6 sin Ley: aborta"
base s6; sql s6 "delete from taxes where name='LEY'"
imp s6 s6_import; counts s6

echo "== S7 Ley con is_service_fee: aborta"
base s7; sql s7 "update taxes set is_service_fee=true where name='LEY'"
imp s7 s7_import; counts s7

echo "== S8 Ley por orden encendida: aborta"
base s8; sql s8 "update business_settings set service_fee_enabled=true"
imp s8 s8_import; counts s8

echo "== S9 dos menús: aborta"
base s9; sql s9 "insert into menus (id,business_id,name) values (gen_random_uuid(),'$BIZ','A'),(gen_random_uuid(),'$BIZ','B')"
imp s9 s9_import; counts s9

echo "== S10 dos 'Negroni' en el catálogo: aborta"
base s10; sql s10 "insert into menu_items (business_id,name,price) values ('$BIZ','Negroni',25),('$BIZ','NEGRONI',30)"
imp s10 s10_import; counts s10

echo "== S11 cocina apagada: sin áreas"
base s11; sql s11 "update business_settings set kitchen_enabled=false"
imp s11 s11_import; counts s11; report s11_import

echo "== S12 SKU de la lista usado por otro producto: aborta"
base s12; sql s12 "insert into menu_items (business_id,name,price,sku) values ('$BIZ','Hamburguesa',400,'ART00141')"
imp s12 s12_import; counts s12

echo "== S13 dos ITBIS: aborta"
base s13; sql s13 "insert into taxes (business_id,name,rate) values ('$BIZ','ITBIS 2',18)"
imp s13 s13_import; counts s13

echo "== S14 Bar apagado con impresora: lo reactiva y lo usa"
base s14; sql s14 "insert into print_areas (business_id,name,code,is_active) values ('$BIZ','Bar','bar',false);
                   insert into print_area_printers select id, gen_random_uuid() from print_areas where code='bar';"
imp s14 s14_import; counts s14; report s14_import

echo "== S15 RÉPLICA DE PROD (diagnóstico del 22-oct): ITBIS 18 + 'Ley' 10.0 (no en llevar/delivery),"
echo "   BAR (bar) y COCINA con 1 impresora, áreas de sistema con impresora, menú PRINCIPAL,"
echo "   CERVEZAS (pos 0) con HEINEKEN \$250 inclusive (ITBIS+Ley, área bar)"
base s15
sql s15 "update taxes set name='Ley', rate=10.0, apply_on_takeout=false, apply_on_delivery=false where name='LEY';
         insert into warehouses (business_id,name,is_main) values ('$BIZ','Principal',true);
         insert into print_areas (business_id,name,code) values ('$BIZ','BAR','bar'),('$BIZ','COCINA','cocina');
         insert into print_area_printers select id, gen_random_uuid() from print_areas;
         insert into menus (id,business_id,name) values (gen_random_uuid(),'$BIZ','PRINCIPAL');
         insert into categories (id,business_id,name,position) values (gen_random_uuid(),'$BIZ','CERVEZAS',0);
         insert into menu_items (business_id,category_id,name,price,tax_mode,print_area_code)
           select '$BIZ', c.id, 'HEINEKEN', 250, 'inclusive', 'bar' from categories c;
         insert into menu_item_taxes select mi.id, t.id from menu_items mi, taxes t;
         insert into menu_item_print_areas select mi.id, a.id from menu_items mi join print_areas a on a.code='bar';
         insert into menu_item_links (menu_id,item_id) select m.id, mi.id from menus m, menu_items mi;" >/dev/null
counts s15
run s15 "$R/00_diagnostico.sql" s15_diag; grep -E "Impuesto|Ya existe|Otro producto" "$OUT/s15_diag.log" | sed 's/^/     /'
imp s15 s15_import; counts s15; report s15_import
show s15 "mi.sku in ('ART00141','ART00225') or mi.name='HEINEKEN'"
sql s15 "select '   categorías: '||string_agg(name||'('||position||')', ', ' order by position) from categories"
tail -17 "$OUT/s15_import.log"
imp s15 s15_rerun; counts s15; report s15_rerun
rb s15 s15_rb; counts s15; show s15 "true"
