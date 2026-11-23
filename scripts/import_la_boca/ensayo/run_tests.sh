#!/bin/bash
# Ensayo de la carga de LA BOCA (45f7b538) contra el Postgres 15 local con stub.
# La salida de psql va a archivos: NUNCA por `head` (SIGPIPE mata psql antes
# del commit y parece un bug del SQL).
# Al final regenera los .sql SIN impresora (lo que va a prod hasta que se decida).
set -u
B=/opt/homebrew/opt/postgresql@15/bin
S="$(cd "$(dirname "$0")" && pwd)"
R="$(cd "$S/.." && pwd)"
OUT="${TMPDIR:-/tmp}/ensayo_la_boca"
BIZ=45f7b538-b511-4a43-a7f8-0a965e81e0c1
export PGHOST="${PGHOST:-/tmp}" PGPORT="${PGPORT:-5432}" PGCLIENTENCODING=UTF8
PSQL="$B/psql -X -q -v ON_ERROR_STOP=1"
mkdir -p "$OUT"

fresh()  { $B/dropdb --if-exists "$1" 2>/dev/null; $B/createdb "$1"; $PSQL -d "$1" -f "$S/stub.sql" >/dev/null; }
sql()    { $PSQL -d "$1" -Atc "$2"; }
corre()  { $PSQL -d "$1" -f "$R/$2" > "$OUT/$3.log" 2>&1; echo "   exit=$?"; grep -E "NOTICE|ERROR" "$OUT/$3.log" | sed 's/^/   /' | cut -c1-260; }
counts() { echo "   $(sql "$1" "select 'productos='||(select count(*) from menu_items)
  ||' activos='||(select count(*) from menu_items where is_active)
  ||' cat='||(select count(*) from categories)
  ||' insumos='||(select count(*) from inventory_items)
  ||' stock_filas='||(select count(*) from inventory_stock)
  ||' recetas='||(select count(*) from recipes)
  ||' lineas='||(select count(*) from recipe_ingredients)
  ||' taxes='||(select count(*) from menu_item_taxes)
  ||' nm='||(select count(*) from menu_item_print_areas)
  ||' links='||(select count(*) from menu_item_links)
  ||' areas='||(select count(*) from print_areas)
  ||' impr_barra='||(select count(*) from print_area_printers x join print_areas a on a.id=x.area_id where a.code='bar')
  ||' mode='||(select inventory_mode from business_settings)")"; }
report() { echo "   reporte: $(grep -c '✓' "$OUT/$1.log") ✓ / $(grep -c '✗' "$OUT/$1.log") ✗"; grep '✗' "$OUT/$1.log" | sed 's/^/     /'; }

( cd "$R" && python3 -I build_import.py >/dev/null ) || exit 1

echo "== S0 diagnóstico (solo lee)"
fresh s0; corre s0 00_diagnostico.sql s0_diag; counts s0; sed 's/^/     /' "$OUT/s0_diag.log" | cut -c1-200

echo "== S1 carga sobre el negocio como está hoy"
fresh s1; corre s1 IMPORT_COMPLETO.sql s1; counts s1; report s1
echo "   menú viejo: $(sql s1 "select string_agg(name||'='||case when is_active then 'activo' else 'apagado' end, ', ') from menu_items where sku is null")"
echo "   muestras:"
sql s1 "select '   '||rpad(mi.name,46)||' | \$'||mi.price||' | sku='||mi.sku||' | bc='||coalesce(mi.barcode,'—')
        ||' | '||c.name||' | insumo='||coalesce(ii.name||' ('||coalesce(ii.purchase_unit,'—')||' x'||ii.pack_size||')','—')
        ||' | receta='||coalesce((select string_agg(b.name||' x'||ri.quantity, '+') from recipes r join recipe_ingredients ri on ri.recipe_id=r.id
                                   join inventory_items b on b.id=ri.inventory_item_id where r.menu_item_id=mi.id),'—')
        from menu_items mi join categories c on c.id=mi.category_id left join inventory_items ii on ii.id=mi.inventory_item_id
        where mi.sku in ('81','81-C24','77','77-C16','291','308','63','63-C12') or mi.sku like 'MA-%' and mi.name like 'DORITOS%'
        order by mi.sku"
echo "   ¿una venta de 2 cajas de Presidente Light 12oz descuenta 48 botellas? $(sql s1 "select ri.quantity*2 from menu_items mi join recipes r on r.menu_item_id=mi.id join recipe_ingredients ri on ri.recipe_id=r.id where mi.sku='81-C24'")"

echo "== S2 segunda corrida (no duplica)"
corre s1 IMPORT_COMPLETO.sql s2; counts s1; report s2

echo "== S3 rollback y re-carga"
corre s1 99_rollback.sql s3_rb; counts s1
echo "   menú viejo: $(sql s1 "select string_agg(name||'='||case when is_active then 'activo' else 'apagado' end, ', ') from menu_items")"
corre s1 IMPORT_COMPLETO.sql s3_re; counts s1; report s3_re

echo "== S4 dos ITBIS activos → aborta sin escribir"
fresh s4; sql s4 "insert into taxes (business_id,name,rate) values ('$BIZ','ITBIS copia',18)"
corre s4 IMPORT_COMPLETO.sql s4; counts s4

echo "== S5 rollback con una caja ya vendida → aborta"
fresh s5; corre s5 IMPORT_COMPLETO.sql s5_imp >/dev/null
sql s5 "insert into order_items (product_id) select id from menu_items where sku='81-C24'"
corre s5 99_rollback.sql s5_rb; counts s5

echo "== S6 --impresora caja: Barra imprime por «caja»"
( cd "$R" && python3 -I build_import.py --impresora caja >/dev/null )
fresh s6; corre s6 00_diagnostico.sql s6_diag >/dev/null; grep "Barra" "$OUT/s6_diag.log" | sed 's/^/   /'
corre s6 IMPORT_COMPLETO.sql s6; counts s6; report s6
corre s6 99_rollback.sql s6_rb; counts s6

echo "== S7 --impresora que no existe → aborta"
( cd "$R" && python3 -I build_import.py --impresora COMANDAS >/dev/null )
fresh s7; corre s7 IMPORT_COMPLETO.sql s7; counts s7

( cd "$R" && python3 -I build_import.py >/dev/null )
echo "== .sql regenerados sin impresora"

echo "== S8 borrar el menú viejo después de la carga (el 911 con ventas se queda)"
fresh s8; corre s8 IMPORT_COMPLETO.sql s8_imp >/dev/null
corre s8 02_borrar_menu_viejo.sql s8_borrar; counts s8
sed 's/^/     /' "$OUT/s8_borrar.log" | grep -v NOTICE | cut -c1-200
echo "   respaldo: $(sql s8 "select count(*)||' productos, '||(select count(*) from respaldo.la_boca_menu_viejo_links)||' enlaces' from respaldo.la_boca_menu_viejo_items")"
echo "   2ª corrida (no hay más que borrar):"; corre s8 02_borrar_menu_viejo.sql s8_borrar2; grep -E "borrados|Borrados" "$OUT/s8_borrar2.log" | sed 's/^/     /' | cut -c1-200
echo "   la carga sigue en verde:"; corre s8 IMPORT_COMPLETO.sql s8_re >/dev/null; report s8_re

echo "== S9 como en prod: 1ª carga con Perrier cruzada y un repetido; 2ª carga; borrado"
fresh s9; corre s9 IMPORT_COMPLETO.sql s9_a >/dev/null
sql s9 "update menu_items set name='AGUA PERRIER GRANDE', price=180 where sku='267';
        update inventory_items set name='AGUA PERRIER GRANDE' where sku='267';
        insert into inventory_items (business_id, sku, name) values ('$BIZ','MA-BB32CE','VINO CULITO MERLOT');
        insert into inventory_stock (warehouse_id, item_id, quantity) select w.id, ii.id, 0 from warehouses w, inventory_items ii where ii.sku='MA-BB32CE';
        insert into menu_items (business_id, name, price, sku, is_active, inventory_item_id, is_inventory_tracked)
        select '$BIZ','VINO CULITO MERLOT',1000,'MA-BB32CE',true, id, true from inventory_items where sku='MA-BB32CE'" >/dev/null
echo "   antes: $(sql s9 "select string_agg(sku||'='||name||' \$'||price||' '||case when is_active then 'activo' else 'apagado' end, ' | ') from menu_items where sku in ('267','MA-BB32CE')")"
corre s9 IMPORT_COMPLETO.sql s9_b; report s9_b
echo "   después: $(sql s9 "select string_agg(mi.sku||'='||mi.name||' \$'||mi.price||' '||case when mi.is_active then 'activo' else 'apagado' end||coalesce(' insumo='||ii.name,''), ' | ') from menu_items mi left join inventory_items ii on ii.id=mi.inventory_item_id where mi.sku in ('267','MA-BB32CE')")"
corre s9 02_borrar_menu_viejo.sql s9_c; counts s9
sed 's/^/     /' "$OUT/s9_c.log" | grep -E "^ +[0-9] \|" | cut -c1-200
