-- =============================================================================
-- LA PENDA EXPRESS · DH PUNTO 1 · RECETAS EN UNA UNIDAD DISTINTA A LA DEL INSUMO
-- business_id = 35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6
--
-- ESCRIBE (solo recipe_ingredients). Una sola transacción, con respaldo y
-- DESHACER. Cada cambio queda además en el Historial de cambios de la app.
--
-- Causa (script D + historial): a estos insumos les cambiaron la unidad base a
-- mano DESPUÉS de cargar las recetas, y el motor de consumo descuenta el número
-- de la receta en la unidad NUEVA del insumo, sin convertir.
--   · QUESO DE FREIR BLANCO lb → oz (07-nov): 18 líneas en lb; desde entonces
--     descuenta 16 veces MENOS (0.088 oz en vez de 1.41 oz).
--   · COCINA · Panko g → oz (13-nov): 60 g se descuentan como 60 oz (x28).
--   · COCINA · Queso parmesano g → oz: 14 g como 14 oz (los RD$6,090 de DH).
--   · Puré de guineo 8 onza y Chicharrón guarnición bolsa 12 onza, g → unidad:
--     se convierte con el tamaño que dice el nombre (envase de 8 oz = 226.8 g,
--     bolsa de 12 oz = 340.2 g). Sus 3 platos están inactivos.
--
-- Cada línea pasa a la unidad del insumo con la MISMA cantidad física:
--   40 g de queso = 0.088185 lb  →  1.410960 oz
-- NO toca: PAPAS (180 g contra «unidad»: falta saber cuánto pesa la unidad) ni
-- COCINA · Cebolla morada libras (45 g contra «unidad»). Tampoco costos ni
-- existencias: eso va aparte (costos + conteo de esos insumos).
--
-- Guarda: cada línea tiene que estar EXACTAMENTE como la mostró el script D
-- (insumo, cantidad, unidad, y unidad actual del insumo). Si una sola cambió,
-- no se toca nada.
-- =============================================================================

do $$
declare
  v_biz uuid := '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6';
  v_n   int;
  v_mal text;
begin
  if to_regclass('public._penda_p1_bk_recetas') is not null then
    raise exception 'Ya existe _penda_p1_bk_recetas: este arreglo ya se corrió. No se repite.';
  end if;

  create temp table _fix (line_id uuid primary key, item_id uuid, qty_antes numeric,
                          unidad_antes text, factor numeric, unidad_insumo text) on commit drop;
  insert into _fix values
    -- QUESO DE FREIR BLANCO: lb → oz (x16)
    ('784f0bbb-7207-4b38-a4c8-dcae2764f06e', 'e27e130e-9506-452e-b837-dd145981fda0', 0.088185, 'lb', 16, 'oz'), -- CLUB SANDWICH
    ('b1fde91c-0b3a-4b0e-a697-465107111bf1', 'e27e130e-9506-452e-b837-dd145981fda0', 0.077162, 'lb', 16, 'oz'), -- OMELETTE CON BEICON
    ('4d299e20-0233-4aa0-8262-0daad6e99ab3', 'e27e130e-9506-452e-b837-dd145981fda0', 0.077162, 'lb', 16, 'oz'), -- OMELETTE CON VEGETALES
    ('5040dd0e-d478-49cb-a78b-84bbc9df45c2', 'e27e130e-9506-452e-b837-dd145981fda0', 0.077162, 'lb', 16, 'oz'), -- OMELETTE CON PAN TOSTADO
    ('5e6050f1-765b-4c03-83ca-07de7ff8a486', 'e27e130e-9506-452e-b837-dd145981fda0', 0.094799, 'lb', 16, 'oz'), -- SANDWICH COMPLETO
    ('42f97dcd-6d72-4ab9-95bd-75665449761a', 'e27e130e-9506-452e-b837-dd145981fda0', 0.121254, 'lb', 16, 'oz'), -- LOS 3 GOLPES
    ('126f089b-700e-4875-9965-58b655a66400', 'e27e130e-9506-452e-b837-dd145981fda0', 0.077162, 'lb', 16, 'oz'), -- OMELETTE DE PASTRAMI
    ('f79f0638-bd94-44d1-baf0-2757a1e42f77', 'e27e130e-9506-452e-b837-dd145981fda0', 0.088185, 'lb', 16, 'oz'), -- SANDWICH ITALIANO
    ('8b821cec-15ac-42d8-b257-bafea9750bba', 'e27e130e-9506-452e-b837-dd145981fda0', 0.088185, 'lb', 16, 'oz'), -- SANDWICH JAMON QUESO
    ('b9cf46b6-1d89-4f66-b40c-c4789a865c77', 'e27e130e-9506-452e-b837-dd145981fda0', 0.132277, 'lb', 16, 'oz'), -- CROISSANT DE QUESO PEQUEÑO
    ('bf6830c7-81ed-4700-98d2-a5e05324f801', 'e27e130e-9506-452e-b837-dd145981fda0', 0.099208, 'lb', 16, 'oz'), -- CROISSANT DE JAMON Y QUESO
    ('02eaad48-34b4-419d-ac53-e5939999c20d', 'e27e130e-9506-452e-b837-dd145981fda0', 0.088185, 'lb', 16, 'oz'), -- SANDWICH PENDA
    ('682cb6ba-b3c6-4c52-ae70-2a2a0f35ec35', 'e27e130e-9506-452e-b837-dd145981fda0', 0.077162, 'lb', 16, 'oz'), -- WRAP CLUB
    ('11ece02b-6ed1-4eb6-9300-20ac31cd84ab', 'e27e130e-9506-452e-b837-dd145981fda0', 0.077162, 'lb', 16, 'oz'), -- WRAP DE PAVO
    ('9230ab8b-1b97-45d0-90e9-debd909fa9ad', 'e27e130e-9506-452e-b837-dd145981fda0', 0.077162, 'lb', 16, 'oz'), -- WRAP ITALIANO
    ('f7144dfb-1955-4a3c-943b-827da6bf67eb', 'e27e130e-9506-452e-b837-dd145981fda0', 0.077162, 'lb', 16, 'oz'), -- WRAP POLLO BBQ
    ('f3e0f218-a035-470b-b3cc-402e5b29ddc6', 'e27e130e-9506-452e-b837-dd145981fda0', 0.077162, 'lb', 16, 'oz'), -- WRAP POLLO CESAR
    ('31db1f1d-acf7-49da-a3c1-0c2e18fac719', 'e27e130e-9506-452e-b837-dd145981fda0', 0.077162, 'lb', 16, 'oz'), -- WRAP VEGGIE
    -- COCINA · Panko: g → oz
    ('1200a775-d77f-493d-b371-92d3b139c072', '46e70d7a-0434-414c-a3b4-c05f8397ad6e', 60, 'g', 1 / 28.349523125, 'oz'), -- DEDITOS DE MOZZARELLA
    -- COCINA · Queso parmesano libras: g → oz
    ('7a99c9b6-c0f8-4bf6-80cb-24f8bbb833ab', '6b08a316-fdca-4122-acd6-ff4b1d4ac0d9', 14, 'g', 1 / 28.349523125, 'oz'), -- PECHUGA A LA PARMESANA
    -- pure de guineo 8 onza: g → envase de 8 oz (226.796185 g)
    ('a8b0189a-94e5-4fb8-97da-46f717ff6f50', 'f0aa3927-76a8-4002-ab60-b8de30bc4c22', 220, 'g', 1 / 226.796185, 'unidad'), -- LOS 3 GOLPES
    -- COCINA · Chicharron guarnicion bolsa 12 onza: g → bolsa de 12 oz (340.1942775 g)
    ('1d940206-0499-48b5-b6f9-1658f3b7700e', '65eb0d93-4663-44b3-8a0b-65623fd1bb82', 70, 'g', 1 / 340.1942775, 'unidad'), -- MOFONGO CLASICO DE CHICHARRON
    ('e9084275-6cec-45f8-8c2f-e6a7ad92fdb2', '65eb0d93-4663-44b3-8a0b-65623fd1bb82', 70, 'g', 1 / 340.1942775, 'unidad'); -- MOFONGO DE CAMARONES

  select count(*),
         string_agg(f.line_id::text, ', ') filter (
           where ri.id is null
              or ri.inventory_item_id <> f.item_id
              or round(ri.quantity, 6) <> f.qty_antes
              or ri.unit <> f.unidad_antes
              or i.unit is distinct from f.unidad_insumo
              or i.business_id is distinct from v_biz)
    into v_n, v_mal
    from _fix f
    left join public.recipe_ingredients ri on ri.id = f.line_id
    left join public.inventory_items i     on i.id = ri.inventory_item_id;
  if v_n <> 23 or v_mal is not null then
    raise exception 'Estas líneas ya no están como las mostró el script D: %. No se tocó nada.', v_mal;
  end if;

  create table public._penda_p1_bk_recetas as
  select ri.id, ri.quantity, ri.unit, now() as respaldado_en
    from public.recipe_ingredients ri
   where ri.id in (select line_id from _fix);

  update public.recipe_ingredients ri
     set quantity = round(f.qty_antes * f.factor, 6),
         unit     = f.unidad_insumo
    from _fix f
   where ri.id = f.line_id;
end $$;

-- Antes / después (para la respuesta a DH).
select m.name                                                   as plato,
       m.is_active                                              as plato_activo,
       m.is_inventory_tracked                                   as plato_descuenta,
       i.name                                                   as insumo,
       b.quantity::text || ' ' || b.unit                        as receta_antes,
       round(b.quantity, 6)::text || ' ' || i.unit              as se_descontaba,
       ri.quantity::text || ' ' || ri.unit                      as receta_ahora,
       round(ri.quantity * i.cost, 2)                           as costo_linea_ahora
  from public._penda_p1_bk_recetas b
  join public.recipe_ingredients ri on ri.id = b.id
  join public.recipes r             on r.id = ri.recipe_id
  join public.menu_items m          on m.id = r.menu_item_id
  join public.inventory_items i     on i.id = ri.inventory_item_id
 order by i.name, m.is_active desc, m.name;


-- ═══ DESHACER ═══════════════════════════════════════════════════════════════
/*
update public.recipe_ingredients ri
   set quantity = b.quantity, unit = b.unit
  from public._penda_p1_bk_recetas b
 where b.id = ri.id;
drop table public._penda_p1_bk_recetas;
*/
