-- ============================================================================
-- __NOMBRE__ — DIAGNÓSTICO PREVIO A LA CARGA DEL MENÚ
-- Business __BUSINESS__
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
--    8) clientes: cuántos hay, columnas, reglas y triggers de la tabla
--    9) combos, ofertas y columna de foto
--   10) insumos: almacenes, insumos que ya existen con un nombre de la
--       lista, la regla de clases y los triggers
--
-- Este archivo lo arma build.py. No lo edites a mano.
-- ============================================================================

with
biz(negocio, id) as (
  values (__NEGOCIO_Q__, '__BUSINESS__'::uuid)
),
lista(negocio, name, impreso) as (
  values
--@@LISTA@@
),
lista_ins(name, impreso) as (
  values
--@@LISTA_INSUMOS@@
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

  -- 8) Clientes: lo que ya hay y cómo es la tabla en prod (la carga de
  --    clientes empareja por teléfono y nombre).
  union all
  select b.negocio, 8, 0, '8 Clientes',
         format('total=%s · con teléfono=%s · con RNC/cédula=%s · con razón social=%s · '
                'con crédito=%s',
                count(c.id),
                count(c.id) filter (where nullif(btrim(c.j->>'phone'), '') is not null),
                count(c.id) filter (where nullif(btrim(c.j->>'tax_id'), '') is not null),
                count(c.id) filter (where nullif(btrim(c.j->>'legal_name'), '') is not null),
                count(c.id) filter (where (c.j->>'credit_enabled')::boolean))
  from biz b
  left join (select id, business_id, to_jsonb(cu) as j from public.customers cu) c
    on c.business_id = b.id
  group by b.negocio
  union all
  select b.negocio, 8, 1, '8 Clientes: columnas',
         (select string_agg(format('%s %s%s', col.column_name, col.data_type,
                                   case when col.is_nullable = 'NO' then ' NOT NULL' else '' end),
                            ', ' order by col.ordinal_position)
          from information_schema.columns col
          where col.table_schema = 'public' and col.table_name = 'customers')
  from biz b
  union all
  select b.negocio, 8, 2, '8 Clientes: índice o regla',
         format('%s: %s', i.indexname, i.indexdef)
  from biz b
  join pg_indexes i on i.schemaname = 'public' and i.tablename = 'customers'
  union all
  select b.negocio, 8, 2, '8 Clientes: restricción',
         format('%s: %s', k.conname, pg_get_constraintdef(k.oid))
  from biz b
  join pg_constraint k on k.conrelid = 'public.customers'::regclass
                      and k.contype in ('c', 'u', 'x')
  union all
  select b.negocio, 8, 3, '8 Clientes: trigger',
         format('%s: %s', t.tgname, pg_get_triggerdef(t.oid))
  from biz b
  join pg_trigger t on t.tgrelid = 'public.customers'::regclass and not t.tgisinternal
  union all
  select b.negocio, 8, 4, '8 Cliente de muestra',
         format('%s · tel %s · RNC %s · %s',
                c.j->>'name', coalesce(c.j->>'phone', '—'), coalesce(c.j->>'tax_id', '—'),
                to_char((c.j->>'created_at')::timestamptz at time zone 'America/Santo_Domingo',
                        'DD/MM/YYYY'))
  from biz b
  join lateral (select to_jsonb(cu) as j from public.customers cu
                where cu.business_id = b.id
                order by cu.created_at desc limit 5) c on true

  -- 9) Combos, ofertas y fotos: qué soporta la base y qué tiene el negocio.
  union all
  select b.negocio, 9, 0, '9 Combos y ofertas',
         format('combo_groups=%s · combo_group_items=%s · productos combo=%s · '
                'ofertas (promotions)=%s · columna de foto en menu_items=%s',
                coalesce(to_regclass('public.combo_groups')::text, 'NO EXISTE'),
                coalesce(to_regclass('public.combo_group_items')::text, 'NO EXISTE'),
                (select count(*) from prods p
                 where p.negocio = b.negocio and to_jsonb(p)->>'item_type' = 'combo'),
                (select count(*) from public.promotions pr where pr.business_id = b.id),
                coalesce((select string_agg(col.column_name, ', ')
                          from information_schema.columns col
                          where col.table_schema = 'public' and col.table_name = 'menu_items'
                            and col.column_name ~ '(image|photo|foto)'), 'ninguna'))
  from biz b

  -- 10) Insumos (la carga de insumos crea 24 y les pone existencia 0 en el
  --     almacén principal).
  union all
  select b.negocio, 10, 0, '10 Insumos',
         format('insumos=%s (activos %s) · con sku=%s · clases: %s',
                count(ii.id), count(ii.id) filter (where ii.is_active),
                count(ii.id) filter (where nullif(btrim(ii.sku), '') is not null),
                coalesce(string_agg(distinct coalesce(ii.item_classification, 'simple'), ', '), '—'))
  from biz b
  left join public.inventory_items ii on ii.business_id = b.id
  group by b.negocio
  union all
  select b.negocio, 10, 1, '10 Almacén',
         format('%s · principal=%s · activo=%s · insumos con existencia=%s',
                w.name, coalesce(w.is_main, false), coalesce(w.is_active, true),
                (select count(*) from public.inventory_stock st where st.warehouse_id = w.id))
  from biz b
  join public.warehouses w on w.business_id = b.id
  union all
  select b.negocio, 10, 1, '10 Almacén', 'ninguno: la carga crea los insumos sin existencia'
  from biz b
  where not exists (select 1 from public.warehouses w where w.business_id = b.id)
  union all
  select b.negocio, 10, 2, '10 Insumo ya existe (nombre de la lista)',
         format('%s · sku %s · %s · costo %s · %s · activo=%s',
                ii.name, coalesce(ii.sku, '—'), ii.unit, ii.cost,
                coalesce(ii.item_classification, 'simple'), ii.is_active)
  from biz b
  join public.inventory_items ii on ii.business_id = b.id
  where exists (select 1 from lista_ins l
                where translate(lower(regexp_replace(btrim(ii.name), '\s+', ' ', 'g')),
                                'áéíóúüñÁÉÍÓÚÜÑ', 'aeiouunaeiouun')
                      in (translate(lower(regexp_replace(btrim(l.name), '\s+', ' ', 'g')),
                                    'áéíóúüñÁÉÍÓÚÜÑ', 'aeiouunaeiouun'),
                          translate(lower(regexp_replace(btrim(l.impreso), '\s+', ' ', 'g')),
                                    'áéíóúüñÁÉÍÓÚÜÑ', 'aeiouunaeiouun')))
  union all
  select b.negocio, 10, 3, '10 Regla de clases',
         coalesce((select string_agg(pg_get_constraintdef(k.oid), ' | ')
                   from pg_constraint k
                   where k.conrelid = 'public.inventory_items'::regclass and k.contype = 'c'
                     and pg_get_constraintdef(k.oid) ilike '%item_classification%'),
                  'sin CHECK sobre item_classification')
  from biz b
  union all
  select b.negocio, 10, 4, '10 Trigger de insumos',
         format('%s.%s: %s', t.tgrelid::regclass, t.tgname, pg_get_triggerdef(t.oid))
  from biz b
  join pg_trigger t on t.tgrelid in ('public.inventory_items'::regclass,
                                     'public.inventory_stock'::regclass)
                   and not t.tgisinternal
)
select negocio, seccion, detalle
from r
order by negocio, orden, sub, detalle;
