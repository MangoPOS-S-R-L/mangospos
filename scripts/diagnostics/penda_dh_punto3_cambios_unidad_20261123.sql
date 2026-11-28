-- =============================================================================
-- La Penda Express (35c5076a) · DH puntos 1-3 · insumos a los que YA se les
-- cambió la unidad base a mano (historial de cambios, desde el 13-oct)
-- SOLO LECTURA. Una sola tabla (una fila por cambio de unidad).
--
-- HECHO (app): cambiar la unidad del insumo NO convierte nada: ni el stock
-- (62 lb pasan a leerse 62 oz), ni el costo (219 por lb pasa a ser 219 por
-- oz), ni las compras pasadas, ni las recetas (el motor descuenta el número
-- de la receta en la unidad NUEVA). Esto explica el punto 1 (recetas) y el
-- «factor desigual» del punto 2 (compras viejas 1:1, nuevas x16).
--
-- Por cada cambio: quién y cuándo, antes → después, empaque y costo en ese
-- mismo cambio, costo y existencia de hoy, cuántas líneas de receta lo usan
-- y cuántas quedaron en otra unidad, y lo comprado ANTES del cambio (lo que
-- quedó sin convertir).
-- =============================================================================
with ch as materialized (
  select h.row_id, h.changed_at, h.actor_name, h.changes
    from public.change_history h
   where h.business_id = '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'
     and h.table_name  = 'inventory_items'
     and h.action      = 'update'
     and h.changes ? 'unit'
)
select
  i.name                                                              as insumo,
  (ch.changed_at at time zone 'America/Santo_Domingo')::timestamp(0)  as cuando,
  coalesce(nullif(ch.actor_name, ''), '?')                            as quien,
  coalesce(ch.changes->'unit'->>0, '-') || ' -> ' || coalesce(ch.changes->'unit'->>1, '-')
                                                                      as unidad,
  case when ch.changes ?| array['purchase_unit', 'pack_size']
       then coalesce(ch.changes->'purchase_unit'->>1, i.purchase_unit, '-')
            || ' x' || coalesce(ch.changes->'pack_size'->>1, round(i.pack_size, 2)::text, '1')
  end                                                                 as empaque_puesto,
  case when ch.changes ? 'cost'
       then coalesce(ch.changes->'cost'->>0, '-') || ' -> ' || coalesce(ch.changes->'cost'->>1, '-')
  end                                                                 as costo_en_el_cambio,
  i.unit                                                              as unidad_hoy,
  round(i.cost, 4)                                                    as costo_hoy,
  (select string_agg(w.name || ': ' || round(s.quantity, 2)::text, ' | ' order by w.name)
     from public.inventory_stock s
     join public.warehouses w on w.id = s.warehouse_id
    where s.item_id = i.id and s.quantity <> 0)                       as existencia_hoy,
  (select count(*) from public.recipe_ingredients ri
    where ri.inventory_item_id = i.id)                                as lineas_receta,
  (select count(*) from public.recipe_ingredients ri
    where ri.inventory_item_id = i.id
      and lower(trim(ri.unit)) is distinct from lower(trim(i.unit)))  as lineas_en_otra_unidad,
  (select round(sum(m.quantity), 2) from public.inventory_movements m
    where m.business_id = i.business_id and m.item_id = i.id
      and m.movement_type::text = 'purchase'
      and m.created_at < ch.changed_at)                               as comprado_antes_del_cambio,
  i.id                                                                as item_id
from ch
join public.inventory_items i on i.id::text = ch.row_id
where i.business_id = '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'
order by ch.changed_at, i.name;
