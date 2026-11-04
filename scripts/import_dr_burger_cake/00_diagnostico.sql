-- ============================================================================
-- Dr. Burger + Dr. Cake — DIAGNÓSTICO PREVIO A LA CARGA DE LOS MENÚS
-- Businesses f620f590-2f8d-455d-9365-618fab569bea (Dr. Burger)
--            f74d2f75-ae8f-4f63-bdd0-d9b5e287b626 (Dr. Cake)
--
-- CORRE ESTO PRIMERO Y PÉGAME EL RESULTADO. No escribe nada.
-- Es UNA sola consulta para los DOS negocios: el SQL Editor de Supabase solo
-- muestra la última. Por cada negocio sale:
--    0) el negocio
--    1) ajustes (Ley por orden, cocina, inventario)
--    2) impuestos: ITBIS 18% y, si cobran Ley, una Ley 10%
--    3) áreas de comanda y cuántas impresoras tiene cada una
--    4) menús
--    5) catálogo actual, categorías y grupos de modificadores
--    6) productos que YA existen con un nombre de la carta
--    7) el resto del catálogo actual (hasta 80)
--
-- Este archivo lo arma build.py. No lo edites a mano.
-- ============================================================================

with
biz(negocio, id) as (
  values ('Dr. Burger', 'f620f590-2f8d-455d-9365-618fab569bea'::uuid),
         ('Dr. Cake',   'f74d2f75-ae8f-4f63-bdd0-d9b5e287b626'::uuid)
),
lista(negocio, name, impreso) as (
  values
    ('Dr. Burger', 'Madura', 'Madura'),
    ('Dr. Burger', 'Spicy Burger', 'Spicy Burger'),
    ('Dr. Burger', 'Cheese Burger', 'Cheese Burger'),
    ('Dr. Burger', 'Epic Burger', 'Epic Burger'),
    ('Dr. Burger', 'Bacon Cheese Burger', 'Bacon Cheese Burger'),
    ('Dr. Burger', 'Dr. Burger', 'Dr. Burger'),
    ('Dr. Burger', 'Single Burger', 'Single Burger'),
    ('Dr. Burger', 'Etandal Burger', 'Etandal Burger'),
    ('Dr. Burger', 'Chicken Sandwich', 'Chicken Sandwich'),
    ('Dr. Burger', 'Empanada Dr. Burger', 'Empanada Dr. Burger'),
    ('Dr. Burger', 'Empanada Pulled Pork', 'Empanada Pulled Pork'),
    ('Dr. Burger', 'Clasic Dog', 'Clasic Dog'),
    ('Dr. Burger', 'Burritos', 'Burritos'),
    ('Dr. Burger', 'Tacos Pulled', 'Tacos Pulled'),
    ('Dr. Burger', 'Clasic Chimi', 'Clasic Chimi'),
    ('Dr. Burger', 'Full Chimi', 'Full Chimi'),
    ('Dr. Burger', 'Crispy Caesar Sandwich', 'Crispy Caesar Sandwich'),
    ('Dr. Burger', 'Caesar Wrap', 'Caesar Wrap'),
    ('Dr. Burger', 'Chipotle Wrap', 'Chipotle Wrap'),
    ('Dr. Burger', 'Burger Nachos', 'Burger Nachos'),
    ('Dr. Burger', 'Dr. Fries', 'Dr. Fries'),
    ('Dr. Burger', 'Pulled Pork Fries', 'Pulled Pork Fries'),
    ('Dr. Burger', 'Chicken Bites', 'Chicken Bites'),
    ('Dr. Burger', 'Burger Fries', 'Burger Fries'),
    ('Dr. Burger', 'Dr. Club', 'Dr. Club'),
    ('Dr. Burger', 'Papas Fritas', 'Papas Fritas'),
    ('Dr. Burger', 'Batatas Chips', 'Batatas Chips'),
    ('Dr. Burger', 'Onion Rings', 'Onion Rings'),
    ('Dr. Cake', 'Cookie Monster', 'Cookie Monster'),
    ('Dr. Cake', 'Brownie a la moda', 'Brownie a la moda'),
    ('Dr. Cake', '4 leche tradicional', '4 leche tradicional'),
    ('Dr. Cake', 'Tres Leche pistacho', 'Tres Leche pistacho'),
    ('Dr. Cake', 'Tres Leche brownie', 'Tres Leche brownie'),
    ('Dr. Cake', 'Vasito de Majarete', 'Vasito de Majarete'),
    ('Dr. Cake', 'Pecan Pie', 'Pecan Pie'),
    ('Dr. Cake', 'Flan de coco', 'Flan de coco'),
    ('Dr. Cake', 'Flan de dulce de leche', 'Flan de dulce de leche'),
    ('Dr. Cake', 'Pudín de pan de ciruela', 'Pudín de pan de ciruela'),
    ('Dr. Cake', 'Pudín de pan de guayaba', 'Pudín de pan de guayaba'),
    ('Dr. Cake', 'Pie de limón', 'Pie de limón'),
    ('Dr. Cake', 'Cheesecake dulce de leche', 'Cheesecake dulce de leche'),
    ('Dr. Cake', 'Cheesecake Oreo', 'Cheesecake Oreo'),
    ('Dr. Cake', 'Cheesecake Vasco', 'Cheesecake Vasco'),
    ('Dr. Cake', 'Topping adicional', 'Toppings adicionales (Nutella, dulce de leche, guayaba, fresa)'),
    ('Dr. Cake', 'Cheesecake Vasco Pistacho', 'Cheesecake Vasco Pistacho'),
    ('Dr. Cake', 'Cheesecake Guava Crumbl Limón', 'Cheesecake Guava Crumbl Limón'),
    ('Dr. Cake', 'Samoas Cookies (10 unds)', 'Samoas Cookies (10 unds)'),
    ('Dr. Cake', 'Muffin de zanahoria', 'Muffin de zanahoria'),
    ('Dr. Cake', 'Cortado de dulce de leche (vasito)', 'Cortado de dulce de leche (vasito)'),
    ('Dr. Cake', 'Cheesecake Vasco Dulce de leche', 'Cheesecake Vasco Dulce de leche'),
    ('Dr. Cake', 'Mousse de chinola', 'Mousse de chinola'),
    ('Dr. Cake', 'Tiramisú', 'Tiramisú'),
    ('Dr. Cake', 'Dubai chocolate cake', 'Dubai chocolate cake'),
    ('Dr. Cake', 'Fifty fifty', 'Fifty fifty'),
    ('Dr. Cake', 'Caramel Crunch', 'Caramel Crunch'),
    ('Dr. Cake', 'Orange Cake', 'Orange Cake'),
    ('Dr. Cake', 'Morir Soñando', 'Morir Soñando'),
    ('Dr. Cake', 'Ciruela y Caramelo', 'Ciruela y Caramelo'),
    ('Dr. Cake', 'Ciruela Cortado', 'Ciruela Cortado'),
    ('Dr. Cake', 'Zanahoria y Piña', 'Zanahoria y Piña'),
    ('Dr. Cake', 'Chocolate lovers', 'Chocolate lovers'),
    ('Dr. Cake', 'Red Velvet', 'Red Velvet'),
    ('Dr. Cake', 'Mármol Cake', 'Mármol Cake'),
    ('Dr. Cake', 'Guava cortada', 'Guava cortada'),
    ('Dr. Cake', 'Guayaba y caramelo', 'Guayaba y caramelo'),
    ('Dr. Cake', 'Caramel pistacho', 'Caramel pistacho'),
    ('Dr. Cake', 'Mármol cake bañado en crema de chocolate blanco y oreo', 'Mármol cake bañado en crema de chocolate blanco y oreo'),
    ('Dr. Cake', 'Chocolate lovers extra caramelo', 'Chocolate lovers extra caramelo'),
    ('Dr. Cake', 'Chocolate Lovers bañado en crema de chocolate blanco y oreo', 'Chocolate Lovers bañado en crema de chocolate blanco y oreo'),
    ('Dr. Cake', 'Beso de ángel vainilla', 'Beso de ángel vainilla'),
    ('Dr. Cake', 'Beso de ángel pistacho', 'Beso de ángel pistacho'),
    ('Dr. Cake', 'White caramel cortado', 'White caramel cortado'),
    ('Dr. Cake', 'Blondies de guayaba (unidad)', 'Blondies de guayaba (unidad)'),
    ('Dr. Cake', 'Blondies de guayaba (8 unidades)', 'Blondies de guayaba (8 unidades)'),
    ('Dr. Cake', 'Cuadritos de Brownies (unidad)', 'Cuadritos de Brownies (unidad)'),
    ('Dr. Cake', 'Cuadritos de Brownies (8 unidades)', 'Cuadritos de Brownies (8 unidades)'),
    ('Dr. Cake', 'Matagallegos (unidad)', 'Matagallegos (unidad)'),
    ('Dr. Cake', 'Matagallegos (6 unidades)', 'Matagallegos (6 unidades)'),
    ('Dr. Cake', 'Mármol Brownie', 'Mármol Brownie'),
    ('Dr. Cake', 'Sándwich de pierna', 'Sándwich de pierna'),
    ('Dr. Cake', 'Sándwich pesto', 'Sándwich pesto'),
    ('Dr. Cake', 'Sándwich Americano', 'Sándwich Americano'),
    ('Dr. Cake', 'Chimi', 'Chimi'),
    ('Dr. Cake', 'Chimi full', 'Chimi full'),
    ('Dr. Cake', 'Wrap caesar', 'Wrap caesar'),
    ('Dr. Cake', 'Wrap chipotle', 'Wrap chipotle'),
    ('Dr. Cake', 'Burrito pollo, queso y bacon', 'Burrito pollo, queso y bacon'),
    ('Dr. Cake', 'Burrito pierna, queso y bacon', 'Burrito pierna, queso y bacon'),
    ('Dr. Cake', 'Burrito mixto', 'Burrito mixto'),
    ('Dr. Cake', 'Dr. Club', 'Dr. Club'),
    ('Dr. Cake', 'Sándwich pastrami', 'Sándwich pastrami'),
    ('Dr. Cake', 'Sándwich de Olga', 'Sándwich de Olga'),
    ('Dr. Cake', 'Quesadilla de Olga', 'Quesadilla de Olga'),
    ('Dr. Cake', 'Tres golpes', 'Tres golpes'),
    ('Dr. Cake', 'Egg & Avocado toast', 'Egg & Avocado toast'),
    ('Dr. Cake', 'Dr Cake toast', 'Dr Cake toast'),
    ('Dr. Cake', 'Chicken pesto sándwich', 'Chicken pesto sándwich'),
    ('Dr. Cake', 'Chicken pesto wrap', 'Chicken pesto wrap'),
    ('Dr. Cake', 'Pastelitos de Queso', 'Pastelitos de Queso'),
    ('Dr. Cake', 'Pastelitos de Pollo', 'Pastelitos de Pollo'),
    ('Dr. Cake', 'Pastelitos de Ricotta y espinaca', 'Pastelitos de Ricotta y espinaca'),
    ('Dr. Cake', 'Quipes de Res', 'Quipes de Res'),
    ('Dr. Cake', 'Quipes de Pollo', 'Quipes de Pollo'),
    ('Dr. Cake', 'Quipes de Queso', 'Quipes de Queso'),
    ('Dr. Cake', 'Croquetas Pulled Pork', 'Croquetas Pulled Pork'),
    ('Dr. Cake', 'Croquetas de pollo', 'Croquetas de pollo'),
    ('Dr. Cake', 'Pizzitas', 'Pizzitas'),
    ('Dr. Cake', 'Pizza ball', 'Pizza ball'),
    ('Dr. Cake', 'Flauta de pollo', 'Flauta de pollo'),
    ('Dr. Cake', 'Muffins de pollo', 'Muffins de pollo'),
    ('Dr. Cake', 'Empanada Pollo y crema de queso', 'Empanada Pollo y crema de queso'),
    ('Dr. Cake', 'Empanada Pizza', 'Empanada Pizza'),
    ('Dr. Cake', 'Empanada Dr Burger', 'Empanada Dr Burger'),
    ('Dr. Cake', 'Empanada Pizza Pepperoni', 'Empanada Pizza Pepperoni'),
    ('Dr. Cake', 'Empanada Tres Quesos', 'Empanada Tres Quesos'),
    ('Dr. Cake', 'Empanada Ricotta y Espinaca', 'Empanada Ricotta y Espinaca'),
    ('Dr. Cake', 'Flauta mexicana', 'Flauta mexicana'),
    ('Dr. Cake', 'Quesadilla con pollo y queso', 'Quesadilla con pollo y queso'),
    ('Dr. Cake', 'Chimichanga', 'Chimichanga'),
    ('Dr. Cake', 'Nachos', 'Nachos (pollo o pierna)'),
    ('Dr. Cake', 'Nachos mixtos', 'Nachos mixtos'),
    ('Dr. Cake', 'Americano', 'Americano'),
    ('Dr. Cake', 'Cortado', 'Cortado'),
    ('Dr. Cake', 'Dominicano', 'Dominicano'),
    ('Dr. Cake', 'Espresso', 'Espresso'),
    ('Dr. Cake', 'Doble Espresso', 'Doble Espresso'),
    ('Dr. Cake', 'Café de greca', 'Café de greca'),
    ('Dr. Cake', 'Cappuccino en taza', 'Cappuccino en taza'),
    ('Dr. Cake', 'Cappuccino americano', 'Cappuccino americano'),
    ('Dr. Cake', 'Cappuccino italiano', 'Cappuccino italiano'),
    ('Dr. Cake', 'Frappe caramelo', 'Frappe caramelo'),
    ('Dr. Cake', 'Frappe chocolate', 'Frappe chocolate'),
    ('Dr. Cake', 'Iced Latte', 'Iced Latte'),
    ('Dr. Cake', 'Matcha Latte', 'Matcha Latte (Frío o Caliente)'),
    ('Dr. Cake', 'Agua Fontina', 'Agua Fontina'),
    ('Dr. Cake', 'Agua Perrier', 'Agua Perrier'),
    ('Dr. Cake', 'Coca Cola', 'Coca Cola'),
    ('Dr. Cake', 'Coca Cola zero', 'Coca Cola zero'),
    ('Dr. Cake', 'Morisoñando de chinola', 'Morisoñando de chinola'),
    ('Dr. Cake', 'Malteada', 'Malteadas (Oreo, Dulce de leche y Pistacho)'),
    ('Dr. Cake', 'Mojito de Limón', 'Mojitos de Limón'),
    ('Dr. Cake', 'Mojito de Coco', 'Mojitos de Coco'),
    ('Dr. Cake', 'Mojito de Chinola', 'Mojitos de Chinola'),
    ('Dr. Cake', 'Mojito de Coco passion', 'Mojitos de Coco passion')
),
nk as (
  select negocio,
         translate(lower(regexp_replace(btrim(name), '\s+', ' ', 'g')),
                   'áéíóúüñÁÉÍÓÚÜÑ', 'aeiouunaeiouun') as k1,
         translate(lower(regexp_replace(btrim(impreso), '\s+', ' ', 'g')),
                   'áéíóúüñÁÉÍÓÚÜÑ', 'aeiouunaeiouun') as k2
  from lista
),
prods as (
  select b.negocio, mi.*,
         translate(lower(regexp_replace(btrim(mi.name), '\s+', ' ', 'g')),
                   'áéíóúüñÁÉÍÓÚÜÑ', 'aeiouunaeiouun') as k,
         exists (select 1 from public.order_items oi
                 where oi.product_id = mi.id) as vendido
  from public.menu_items mi
  join biz b on mi.business_id = b.id
),
choca as (
  select p.id
  from prods p
  where exists (select 1 from nk where nk.negocio = p.negocio and p.k in (nk.k1, nk.k2))
),
tx as (
  select b.negocio, t.*, to_jsonb(t) as j
  from public.taxes t
  join biz b on t.business_id = b.id
),
r(negocio, orden, sub, seccion, detalle) as (
  select b.negocio, 0, 0, '0 Negocio',
         format('%s%s · tipo=%s · creado %s',
                coalesce(x.j->>'business_name', '—'),
                coalesce(' · ' || nullif(btrim(x.j->>'branch_name'), ''), ''),
                coalesce(x.j->>'business_type', '—'),
                coalesce(to_char((x.j->>'created_at')::timestamptz
                                 at time zone 'America/Santo_Domingo', 'DD/MM/YYYY'), '—'))
  from biz b
  join (select id, to_jsonb(bu) as j from public.businesses bu) x on x.id = b.id
  union all
  select b.negocio, 0, 0, '0 Negocio', 'NO EXISTE'
  from biz b
  where not exists (select 1 from public.businesses x where x.id = b.id)

  union all
  select b.negocio, 1, 1, '1 Ajustes',
         format('service_fee_enabled=%s · kitchen_enabled=%s · printerless_kitchen=%s · '
                'auto_print_order=%s · inventory_mode=%s · moneda=%s',
                coalesce(s.j->>'service_fee_enabled', '—'),
                coalesce(s.j->>'kitchen_enabled', '—'),
                coalesce(s.j->>'printerless_kitchen', '—'),
                coalesce(s.j->>'auto_print_order', '—'),
                coalesce(s.j->>'inventory_mode', '—'),
                coalesce(s.j->>'currency_code', '—'))
  from biz b
  join (select business_id, to_jsonb(bs) as j from public.business_settings bs) s
    on s.business_id = b.id
  union all
  select b.negocio, 1, 1, '1 Ajustes', 'sin fila en business_settings'
  from biz b
  where not exists (select 1 from public.business_settings bs where bs.business_id = b.id)

  union all
  select t.negocio, 2, 0, '2 Impuesto',
         format('%s %s%% · activo=%s · is_service_fee=%s · include_in_ecf=%s · '
                'zona=%s manual=%s rápida=%s llevar=%s delivery=%s · productos vinculados=%s',
                t.name, t.rate,
                coalesce(t.j->>'is_active', '—'), coalesce(t.j->>'is_service_fee', '—'),
                coalesce(t.j->>'include_in_ecf', '—'),
                coalesce(t.j->>'apply_on_zone', '—'), coalesce(t.j->>'apply_on_manual', '—'),
                coalesce(t.j->>'apply_on_quick', '—'),
                coalesce(t.j->>'apply_on_takeout', '—'),
                coalesce(t.j->>'apply_on_delivery', '—'),
                (select count(*) from public.menu_item_taxes x where x.tax_id = t.id))
  from tx t
  union all
  select b.negocio, 2, 0, '2 Impuesto', 'ninguno: crea el ITBIS 18% (y la Ley 10% si la cobran) en la app'
  from biz b
  where not exists (select 1 from tx where tx.negocio = b.negocio)

  union all
  select b.negocio, 3, 0, '3 Área de comanda',
         format('%s (code %s) · activa=%s · impresoras=%s · productos=%s',
                a.name, a.code, a.is_active,
                (select count(*) from public.print_area_printers p where p.area_id = a.id),
                (select count(*) from public.menu_item_print_areas x
                 where x.print_area_id = a.id))
  from public.print_areas a
  join biz b on a.business_id = b.id
  union all
  select b.negocio, 3, 0, '3 Área de comanda', 'ninguna'
  from biz b
  where not exists (select 1 from public.print_areas a where a.business_id = b.id)

  union all
  select b.negocio, 4, 0, '4 Menú',
         format('%s · activo=%s · productos enlazados=%s',
                m.name, m.is_active,
                (select count(*) from public.menu_item_links l where l.menu_id = m.id))
  from public.menus m
  join biz b on m.business_id = b.id
  union all
  select b.negocio, 4, 0, '4 Menú', 'ninguno (la carga crea «Menú Principal»)'
  from biz b
  where not exists (select 1 from public.menus m where m.business_id = b.id)

  union all
  select b.negocio, 5, 0, '5 Catálogo',
         format('categorías=%s · productos=%s (activos %s) · con ventas=%s · '
                'grupos de modificadores=%s · tax_mode: inclusive %s / exclusive %s',
                (select count(*) from public.categories c where c.business_id = b.id),
                (select count(*) from prods p where p.negocio = b.negocio),
                (select count(*) from prods p where p.negocio = b.negocio and p.is_active),
                (select count(*) from prods p where p.negocio = b.negocio and p.vendido),
                (select count(*) from public.modifier_groups g where g.business_id = b.id),
                (select count(*) from prods p where p.negocio = b.negocio
                                               and p.tax_mode = 'inclusive'),
                (select count(*) from prods p where p.negocio = b.negocio
                                               and p.tax_mode = 'exclusive'))
  from biz b
  union all
  select b.negocio, 5, 1, '5 Categoría',
         format('%s · posición %s · activa=%s · productos activos=%s',
                c.name, c.position, c.is_active,
                (select count(*) from prods p where p.category_id = c.id and p.is_active))
  from public.categories c
  join biz b on c.business_id = b.id
  union all
  select b.negocio, 5, 2, '5 Grupo de modificadores',
         format('%s · min %s / max %s · activo=%s · opciones=%s · productos=%s',
                g.name, g.min_select, g.max_select, g.is_active,
                (select count(*) from public.modifiers m where m.group_id = g.id),
                (select count(*) from public.menu_item_groups y where y.group_id = g.id))
  from public.modifier_groups g
  join biz b on g.business_id = b.id

  union all
  select p.negocio, 6, 0, '6 Ya existe (nombre de la carta)',
         format('%s · $%s %s · activo=%s · categoría %s · área %s · ventas=%s',
                p.name, p.price, p.tax_mode, p.is_active,
                coalesce((select c.name from public.categories c
                          where c.id = p.category_id), '—'),
                coalesce(p.print_area_code, '—'),
                case when p.vendido then 'sí' else 'no' end)
  from prods p
  where p.id in (select id from choca)
  union all
  select b.negocio, 6, 0, '6 Ya existe (nombre de la carta)', 'ninguno'
  from biz b
  where not exists (select 1 from prods p
                    where p.negocio = b.negocio and p.id in (select id from choca))

  union all
  select p.negocio, 7, 0, '7 Otro producto del catálogo',
         format('%s · $%s %s · activo=%s · categoría %s · área %s · ventas=%s',
                p.name, p.price, p.tax_mode, p.is_active,
                coalesce((select c.name from public.categories c
                          where c.id = p.category_id), '—'),
                coalesce(p.print_area_code, '—'),
                case when p.vendido then 'sí' else 'no' end)
  from (select *, row_number() over (partition by negocio order by name) as rn
        from prods
        where id not in (select id from choca)) p
  where p.rn <= 80
)
select negocio, seccion, detalle
from r
order by negocio, orden, sub, detalle;
