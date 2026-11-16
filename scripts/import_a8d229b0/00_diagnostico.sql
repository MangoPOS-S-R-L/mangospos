-- ============================================================================
-- Edgar's — DIAGNÓSTICO PREVIO A LA CARGA DEL MENÚ
-- Business a8d229b0-5d7d-441a-8869-a41fbd98b394
--
-- CORRE ESTO PRIMERO Y PÉGAME EL RESULTADO. No escribe nada.
-- Es UNA sola consulta: el SQL Editor de Supabase solo muestra la última.
-- Sale:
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
  values ('Edgar''s', 'a8d229b0-5d7d-441a-8869-a41fbd98b394'::uuid)
),
lista(negocio, name, impreso) as (
  values
    ('Edgar''s', 'Hamburguer', 'Hamburguer'),
    ('Edgar''s', 'Cheese Burguer', 'Cheese Burguer'),
    ('Edgar''s', 'Bacon Cheeseburguer', 'Bacon Cheeseburguer'),
    ('Edgar''s', 'Bacon Burguer', 'Bacon burguer'),
    ('Edgar''s', 'Doble Burguer', 'Doble Burguer'),
    ('Edgar''s', 'Doble Cheeseburguer', 'Doble Cheeseburguer'),
    ('Edgar''s', 'Doble Bacon Cheeseburguer', 'Doble Bacon Cheeseburguer'),
    ('Edgar''s', 'Bacon Full 26', 'Bacon Full 26'),
    ('Edgar''s', 'Riki Pechuga Regular', 'Riki Pechuga Regular'),
    ('Edgar''s', 'Riki Pechuga Queso', 'Riki Pechuga Queso'),
    ('Edgar''s', 'Riki Pechuga Queso Tocineta', 'Riki Pechuga Queso Tocineta'),
    ('Edgar''s', 'Riki Res Regular', 'Riki Res Regular'),
    ('Edgar''s', 'Riki Res Queso', 'Riki Res Queso'),
    ('Edgar''s', 'Riki Res Queso Tocineta', 'Riki Res Queso Tocineta'),
    ('Edgar''s', 'Riki Mixto Regular', 'Riki Mixto Regular'),
    ('Edgar''s', 'Riki Mixto Queso', 'Riki Mixto Queso'),
    ('Edgar''s', 'Riki Mixto Queso Tocineta', 'Riki Mixto Queso Tocineta'),
    ('Edgar''s', 'Sandwich Pechuga Queso', 'Sandwich Pechuga Queso'),
    ('Edgar''s', 'Sandwich Pechuga Queso Tocineta', 'Sandwich Pechuga Queso Tocineta'),
    ('Edgar''s', 'Sandwich Res Queso', 'Sandwich Res Queso'),
    ('Edgar''s', 'Sandwich Res Queso Tocineta', 'Sandwich Res Queso Tocineta'),
    ('Edgar''s', 'Sandwich Mixto Queso', 'Sandwich Mixto Queso'),
    ('Edgar''s', 'Sandwich Mixto Queso Tocineta', 'Sandwich Mixto Queso Tocineta'),
    ('Edgar''s', 'Sandwich Queso', 'Sandwich Queso'),
    ('Edgar''s', 'Hot Dog Regular', 'Hot Dog Regular'),
    ('Edgar''s', 'Hot Dog Queso', 'Hot Dog Queso'),
    ('Edgar''s', 'Hot Dog Queso Tocineta', 'Hot Dog Queso Tocineta'),
    ('Edgar''s', 'Hot Dog Pechuga Queso', 'Hot Dog Pechuga Queso'),
    ('Edgar''s', 'Hot Dog Pechuga Queso Tocineta', 'Hot Dog Pechuga Queso Tocineta'),
    ('Edgar''s', 'Hot Dog Res Queso', 'Hot Dog Res Queso'),
    ('Edgar''s', 'Hot Dog Res Queso Tocineta', 'Hot Dog Res Queso Tocineta'),
    ('Edgar''s', 'Frances Pechuga Queso', 'Frances Pechuga Queso'),
    ('Edgar''s', 'Frances Res Queso', 'Frances Res Queso'),
    ('Edgar''s', 'Frances Mixto Queso', 'Frances Mixto Queso'),
    ('Edgar''s', 'Frances Doble Queso', 'Frances Doble Queso'),
    ('Edgar''s', 'Taco Duro de Pechuga', 'Taco Duro de Pechuga'),
    ('Edgar''s', 'Taco Suave de Pechuga', 'Taco Suave de Pechuga'),
    ('Edgar''s', 'Taco Doble de Pechuga', 'Taco Doble de Pechuga'),
    ('Edgar''s', 'Taco Duro de Res', 'Taco Duro de Res'),
    ('Edgar''s', 'Taco Suave de Res', 'Taco Suave de Res'),
    ('Edgar''s', 'Taco Doble de Res', 'Taco Doble de Res'),
    ('Edgar''s', 'Taco Suave de Queso', 'Taco Suave de Queso'),
    ('Edgar''s', 'Taco Duro de Queso', 'Taco Duro de Queso'),
    ('Edgar''s', 'Burrito Pechuga Queso', 'Burrito Pechuga Queso'),
    ('Edgar''s', 'Burrito Pechuga Queso Tocineta', 'Burrito Pechuga Queso Tocineta'),
    ('Edgar''s', 'Burrito Res Queso', 'Burrito Res Queso'),
    ('Edgar''s', 'Burrito Res Queso Tocineta', 'Burrito Res Queso Tocineta'),
    ('Edgar''s', 'Burrito Mixto Queso', 'Burrito Mixto Queso'),
    ('Edgar''s', 'Burrito Mixto Queso Tocineta', 'Burrito Mixto Queso Tocineta'),
    ('Edgar''s', 'Quesadilla Pechuga Queso', 'Quesadilla Pechuga Queso'),
    ('Edgar''s', 'Quesadilla Pechuga Queso Tocineta', 'Quesadilla Pechuga Queso Tocineta'),
    ('Edgar''s', 'Quesadilla Res Queso', 'Quesadilla Res Queso'),
    ('Edgar''s', 'Quesadilla Res Queso Tocineta', 'Quesadilla Res Queso Tocineta'),
    ('Edgar''s', 'Quesadilla Mixta Queso', 'Quesadilla Mixta Queso'),
    ('Edgar''s', 'Quesadilla Mixta Queso Tocineta', 'Quesadilla Mixta Queso Tocineta'),
    ('Edgar''s', 'Quesadilla Queso', 'Quesadilla Queso'),
    ('Edgar''s', 'Queso Adicional', 'Queso Adicional'),
    ('Edgar''s', 'Tocineta Adicional', 'Tocineta Adicional'),
    ('Edgar''s', 'Salchicha Adicional', 'Salchicha Adicional'),
    ('Edgar''s', 'Pan Adicional', 'Pan Adicional'),
    ('Edgar''s', 'Pechuga Adicional', 'Pechuga Adicional'),
    ('Edgar''s', 'Res Adicional', 'Res Adicional'),
    ('Edgar''s', 'Mixto Adicional', 'Mixto Adicional'),
    ('Edgar''s', 'Vaso con Hielo', 'Vaso con Hielo')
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
