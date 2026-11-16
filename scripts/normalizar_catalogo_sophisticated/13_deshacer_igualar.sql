-- ============================================================================
-- Sophisticated Management — DESHACER 12_igualar.sql (CAMBIA DATOS)
--   FOOD SHOP  f054fbc2-3fb7-4e34-a020-11341ff11d84
--   GASTROBAR  af2ec2e7-2cdd-4583-bf5a-7e7476173b72
--
-- Usa public.zz_backup_igualar_sophisticated_20261108: devuelve a cada
-- producto su name y category_id de antes. Solo esos campos y solo esas filas:
-- si después alguien los editó a mano en la app, este script lo pisa.
-- Si 12 corrió varias veces, se aplica de la más nueva a la más vieja.
-- ORDEN si se deshace todo: al revés de como se corrió. En prod (08-nov) lo
-- vigente es 10 (12:50 y 12:51) y DESPUÉS 12 (12:51:25), así que: primero
-- ESTE, después 11_deshacer_limpieza. Diferencia conocida: el respaldo de 10
-- de las 12:50 se tomó con el primer 12 ya aplicado, así que LEMON DROP
-- (GastroBar) quedaría en COCTELES y no en BEBIDAS ALCOHOLICAS.
-- Las filas usadas quedan marcadas «_deshecho»: correrlo dos veces no hace
-- nada la segunda vez.
-- Pegar TODO el archivo en el SQL Editor y ejecutar. Sale UNA tabla.
-- ============================================================================

do $undo$
declare
  r record;
begin
  for r in
    select * from public.zz_backup_igualar_sophisticated_20261108
    where tipo = 'menu_item'
    order by corrida desc, id desc
  loop
    update public.menu_items
       set name        = r.datos->>'name',
           category_id = (r.datos->>'category_id')::uuid
     where id = r.ref_id;
  end loop;

  update public.zz_backup_igualar_sophisticated_20261108
     set tipo = tipo || '_deshecho'
   where tipo = 'menu_item';
end
$undo$;

select tipo, negocio, count(*) as filas
from public.zz_backup_igualar_sophisticated_20261108
where tipo <> 'corrida'
group by tipo, negocio
order by tipo, negocio;
