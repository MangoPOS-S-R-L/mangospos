#!/bin/bash
# Ensayo de la carga de 5e5b2fb6 contra un Postgres 15 local con stub.
# La salida de psql va a archivos: NUNCA por `head` (SIGPIPE mata psql antes
# del commit y parece un bug del SQL).
set -u
B=/opt/homebrew/opt/postgresql@15/bin
S="$(cd "$(dirname "$0")" && pwd)"
# Postgres 15 local por TCP (un socket bajo una ruta larga pasa de 103 bytes).
# Arrancar antes:  initdb -D <dir> -U postgres --auth=trust
#   pg_ctl -D <dir> -o "-p 5461 -c listen_addresses=127.0.0.1 -c unix_socket_directories=''" -w start
OUT="${TMPDIR:-/tmp}/ensayo_5e5b2fb6"
R="$(cd "$S/.." && pwd)"
BIZ=5e5b2fb6-04cf-482c-adbf-4fa6418977c6
export PGHOST=127.0.0.1 PGPORT="${PGPORT:-5461}" PGUSER=postgres PGCLIENTENCODING=UTF8
PSQL="$B/psql -X -q -v ON_ERROR_STOP=1"
mkdir -p "$OUT"

fresh()  { $B/dropdb --if-exists "$1" 2>/dev/null; $B/createdb "$1"; $PSQL -d "$1" -f "$S/stub.sql" >/dev/null; }
sql()    { $PSQL -d "$1" -Atc "$2"; }
diag()   { $PSQL -d "$1" -f "$R/00_diagnostico.sql" > "$OUT/$2.log" 2>&1; echo "   exit=$?"; }
imp()    { $PSQL -d "$1" -f "$R/IMPORT_COMPLETO.sql" > "$OUT/$2.log" 2>&1; echo "   exit=$?"; grep -E "NOTICE|ERROR" "$OUT/$2.log" | sed 's/^/   /'; }
rb()     { $PSQL -d "$1" -f "$R/99_rollback.sql" > "$OUT/$2.log" 2>&1; echo "   exit=$?"; grep -E "NOTICE|ERROR" "$OUT/$2.log" | sed 's/^/   /'; }
counts() { echo "   $(sql "$1" "select 'productos='||(select count(*) from menu_items)
  ||' activos='||(select count(*) from menu_items where is_active)
  ||' cat='||(select count(*) from categories)
  ||' insumos='||(select count(*) from inventory_items)
  ||' movs='||(select count(*) from inventory_movements)
  ||' stock='||coalesce((select sum(quantity) from inventory_stock),0)
  ||' min='||(select count(*) from inventory_items where min_stock > 0)
  ||' taxes='||(select count(*) from menu_item_taxes)
  ||' nm='||(select count(*) from menu_item_print_areas)
  ||' legacy='||(select count(*) from menu_items where print_area_code is not null)
  ||' links='||(select count(*) from menu_item_links)
  ||' menus='||(select count(*) from menus)
  ||' mode='||(select inventory_mode from business_settings)
  ||' tracked='||(select count(*) from menu_items where is_inventory_tracked)")"; }
report() { echo "   reporte: $(grep -c '✓' "$OUT/$1.log") ✓ / $(grep -c '✗' "$OUT/$1.log") ✗"; grep '✗' "$OUT/$1.log" | sed 's/^/     /'; }

echo "== S0 diagnóstico sobre el negocio vacío (solo lee)"
fresh s0; diag s0 s0_diag; counts s0; sed 's/^/     /' "$OUT/s0_diag.log"

echo "== S1 negocio vacío, tienda (cocina apagada)"
fresh s1; imp s1 s1_import; counts s1; report s1_import
echo "   muestras:"
sql s1 "select '   '||rpad(mi.name,34)||' | \$'||mi.price||' | '||mi.tax_mode||' | sku='||mi.sku||' | bc='||coalesce(mi.barcode,'—')
        ||' | stock='||coalesce(st.quantity,0)||' | min='||ii.min_stock||' | costo='||ii.cost||' | '||c.name
        from menu_items mi join categories c on c.id=mi.category_id
        join inventory_items ii on ii.id=mi.inventory_item_id
        left join inventory_stock st on st.item_id=ii.id
        where mi.sku in ('74621767','74601325','74601325-CUBETAZO','BARCELO-QR-1','ENIQUILLO',
                         '658325189155','658325189155-B','760573080730','07478341','7460855233498-OFERTA')
        order by mi.sku"
sql s1 "select '   categorías: '||string_agg(name||'('||position||')', ', ' order by position) from categories"
sql s1 "select '   ITBIS: base '||round(120/1.18,2)||' + '||round(120-120/1.18,2)||' (Presidente pequeña \$120)'"

echo "== S2 segunda corrida sobre S1 (no duplica, no vuelve a sumar existencia)"
imp s1 s2_rerun; counts s1; report s2_rerun

echo "== S3 rollback sobre S1, y re-import"
rb s1 s3_rollback; counts s1
imp s1 s3_reimport; counts s1; report s3_reimport

echo "== S4 cocina ENCENDIDA y sin áreas → aborta sin escribir"
fresh s4; sql s4 "update business_settings set kitchen_enabled=true"
imp s4 s4; counts s4

echo "== S5 cocina encendida + áreas bar y cocina → todo a bar"
fresh s5; sql s5 "update business_settings set kitchen_enabled=true;
  insert into print_areas (business_id,name,code) values ('$BIZ','Barra','bar'),('$BIZ','Cocina','cocina')"
imp s5 s5; counts s5; report s5
sql s5 "select '   áreas usadas: '||string_agg(distinct a.code, ',') from menu_item_print_areas x join print_areas a on a.id=x.print_area_id"

echo "== S6 sin ITBIS → aborta"
fresh s6; sql s6 "delete from taxes"; imp s6 s6; counts s6

echo "== S7 service_fee_enabled → aborta"
fresh s7; sql s7 "update business_settings set service_fee_enabled=true"; imp s7 s7; counts s7

echo "== S8 dos menús activos → aborta"
fresh s8; sql s8 "insert into menus (id,business_id,name) values (gen_random_uuid(),'$BIZ','A'),(gen_random_uuid(),'$BIZ','B')"
imp s8 s8; counts s8

echo "== S9 sin bodega → aborta"
fresh s9; sql s9 "delete from warehouses"; imp s9 s9; counts s9

echo "== S10 catálogo previo: Presidente a mano (barcode, Ley, insumo con 50 u y una venta) y Dasani (sku, sin movimientos)"
fresh s10
sql s10 "insert into taxes (business_id,name,rate) values ('$BIZ','Ley',10);
  insert into categories (id,business_id,name,position) values (gen_random_uuid(),'$BIZ','BEBIDAS',0);
  insert into inventory_items (business_id,sku,name,cost,min_stock) values ('$BIZ','P-1','Presidente insumo',50,24);
  insert into inventory_items (business_id,sku,name,cost) values ('$BIZ','049000409772','Dasani insumo',15);
  insert into inventory_movements (business_id,warehouse_id,item_id,movement_type,quantity,cost_per_unit,reference_type,notes)
    select '$BIZ',w.id,ii.id,'purchase',50,50,'initial_stock','Existencia inicial' from warehouses w, inventory_items ii where ii.sku='P-1';
  insert into inventory_movements (business_id,warehouse_id,item_id,movement_type,quantity,reference_type)
    select '$BIZ',w.id,ii.id,'sale',-1,'order' from warehouses w, inventory_items ii where ii.sku='P-1';
  insert into menu_items (business_id,category_id,name,price,barcode,cost,is_inventory_tracked,inventory_item_id)
    select '$BIZ',c.id,'Presidente chiquita (mía)',100,'74621767',50,true,ii.id from categories c, inventory_items ii where ii.sku='P-1';
  insert into menu_items (business_id,category_id,name,price,sku)
    select '$BIZ',id,'Agua Dasani (mía)',25,'049000409772' from categories;
  insert into menu_item_taxes select mi.id,t.id from menu_items mi, taxes t;
  insert into order_items (product_id) select id from menu_items where barcode='74621767'"
diag s10 s10_diag; grep -E '^ 3\.|YA existe' "$OUT/s10_diag.log" | sed 's/^/     /'
imp s10 s10; counts s10; report s10
sql s10 "select '   '||mi.name||' | \$'||mi.price||' | '||c.name||' | sku='||mi.sku||' | impuestos='||(select string_agg(t.name,',') from menu_item_taxes x join taxes t on t.id=x.tax_id where x.item_id=mi.id)
         ||' | insumo='||ii.name||' stock='||coalesce((select sum(quantity) from inventory_stock where item_id=ii.id),0)||' min='||ii.min_stock
         from menu_items mi join categories c on c.id=mi.category_id join inventory_items ii on ii.id=mi.inventory_item_id
         where mi.sku in ('74621767','049000409772') order by mi.sku"
echo "   rollback con venta:"; rb s10 s10_rb; counts s10

echo "== S11 dos productos previos con el mismo código de barras → aborta"
fresh s11
sql s11 "insert into menu_items (business_id,name,price,barcode) values ('$BIZ','A',1,'74621767'),('$BIZ','B',1,'74621767')"
imp s11 s11; counts s11

echo "== S12 rollback con un movimiento de venta en un insumo → aborta"
fresh s12; imp s12 s12 >/dev/null
sql s12 "insert into inventory_movements (business_id,warehouse_id,item_id,movement_type,quantity,reference_type)
  select '$BIZ', w.id, ii.id, 'sale', -1, 'order' from warehouses w, inventory_items ii where ii.sku='74621767'"
rb s12 s12_rb; counts s12
echo "   re-corrida con esa venta (no debe avisar ni volver a sumar):"
imp s12 s12_rerun; counts s12; report s12_rerun

echo "== S13 inventory_mode advanced se respeta"
fresh s13; sql s13 "update business_settings set inventory_mode='advanced'"; imp s13 s13; counts s13

# Réplica del diagnóstico de prod (28-oct): BOSS LIQUOR con Cocina encendida y
# sin áreas, inventory_mode basic, menú PRINCIPAL y PALICHIP (barcode
# 7462810126043, con ventas) en PICADERA, posición 1.
prod() {
  fresh "$1"
  sql "$1" "update businesses set business_name='BOSS LIQUOR', business_type=null;
    update business_settings set kitchen_enabled=true, inventory_mode='basic';
    insert into menus (id,business_id,name) values (gen_random_uuid(),'$BIZ','PRINCIPAL');
    insert into categories (id,business_id,name,position) values (gen_random_uuid(),'$BIZ','PICADERA',1);
    insert into menu_items (business_id,category_id,name,price,barcode)
      select '$BIZ',id,'PALICHIP',25,'7462810126043' from categories;
    insert into menu_item_taxes select mi.id,t.id from menu_items mi, taxes t;
    insert into menu_item_links (menu_id,item_id) select m.id,mi.id from menus m, menu_items mi;
    insert into order_items (product_id) select id from menu_items"
}

echo "== S14 réplica de prod tal cual (Cocina encendida, sin áreas) → aborta sin escribir"
prod s14; imp s14 s14; counts s14

echo "== S15 réplica de prod con Cocina APAGADA en la app"
prod s15; sql s15 "update business_settings set kitchen_enabled=false"
imp s15 s15; counts s15; report s15
sql s15 "select '   '||mi.name||' | \$'||mi.price||' | '||mi.tax_mode||' | '||c.name||' (pos '||c.position||') | sku='||mi.sku||' | bc='||mi.barcode
         ||' | insumo='||ii.name||' | menú='||(select string_agg(m.name,',') from menu_item_links l join menus m on m.id=l.menu_id where l.item_id=mi.id)
         from menu_items mi join categories c on c.id=mi.category_id join inventory_items ii on ii.id=mi.inventory_item_id
         where mi.barcode='7462810126043'"
sql s15 "select '   PICADERA: '||count(*)||' productos' from menu_items mi join categories c on c.id=mi.category_id where c.name='PICADERA'"
sql s15 "select '   categorías: '||string_agg(name||'('||position||')', ', ' order by position) from categories"
echo "   rollback (PALICHIP queda):"; rb s15 s15_rb; counts s15
sql s15 "select '   queda: '||string_agg(mi.name||' en '||c.name, ', ') from menu_items mi join categories c on c.id=mi.category_id"

echo "== S16 réplica de prod con área Barra creada (Cocina encendida)"
prod s16; sql s16 "insert into print_areas (business_id,name,code) values ('$BIZ','Barra','bar')"
imp s16 s16; counts s16; report s16
