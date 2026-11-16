-- ============================================================================
-- Sophisticated Management — DESHACER 10_aplicar_limpieza.sql (CAMBIA DATOS)
--   FOOD SHOP  f054fbc2-3fb7-4e34-a020-11341ff11d84
--   GASTROBAR  af2ec2e7-2cdd-4583-bf5a-7e7476173b72
--
-- Usa public.zz_backup_catalogo_sophisticated_20261108:
--   1. borra los menu_item_print_areas que creó la limpieza;
--   2. devuelve a cada producto su name, category_id y print_area_code;
--   3. devuelve a cada categoría su name e is_active.
-- Solo esos campos y solo esas filas. Si después alguien editó a mano uno de
-- esos campos en la app, este script lo pisa con el valor de antes.
-- Si la limpieza corrió varias veces, se aplica de la más nueva a la más
-- vieja: queda el estado de antes de la PRIMERA corrida.
-- Las filas usadas quedan marcadas «_deshecho»: correrlo dos veces no hace
-- nada la segunda vez.
-- Con 12_igualar.sql: deshacer al revés de como se corrió. En prod (08-nov)
-- lo vigente es 10 y DESPUÉS 12, así que: primero 13_deshacer_igualar,
-- después ESTE (ver la diferencia conocida en el encabezado de 13).
-- Pegar TODO el archivo en el SQL Editor y ejecutar. Sale UNA tabla.
-- ============================================================================

do $undo$
declare
  r record;
begin
  delete from public.menu_item_print_areas x
  using public.zz_backup_catalogo_sophisticated_20261108 b
  where b.tipo = 'nm_insertado'
    and x.menu_item_id  = (b.datos->>'menu_item_id')::uuid
    and x.print_area_id = (b.datos->>'print_area_id')::uuid;

  for r in
    select * from public.zz_backup_catalogo_sophisticated_20261108
    where tipo = 'menu_item'
    order by corrida desc, id desc
  loop
    update public.menu_items
       set name            = r.datos->>'name',
           category_id     = (r.datos->>'category_id')::uuid,
           print_area_code = r.datos->>'print_area_code'
     where id = r.ref_id;
  end loop;

  for r in
    select * from public.zz_backup_catalogo_sophisticated_20261108
    where tipo = 'categoria'
    order by corrida desc, id desc
  loop
    update public.categories
       set name      = r.datos->>'name',
           is_active = (r.datos->>'is_active')::boolean
     where id = r.ref_id;
  end loop;

  update public.zz_backup_catalogo_sophisticated_20261108
     set tipo = tipo || '_deshecho'
   where tipo in ('menu_item', 'categoria', 'nm_insertado');
end
$undo$;

select tipo, negocio, count(*) as filas
from public.zz_backup_catalogo_sophisticated_20261108
where tipo <> 'corrida'
group by tipo, negocio
order by tipo, negocio;
