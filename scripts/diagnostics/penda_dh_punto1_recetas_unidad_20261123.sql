-- =============================================================================
-- La Penda Express (35c5076a) · DH punto 1 · «las recetas no convierten
-- unidades» (14 g de parmesano descontados como 14 oz = RD$6,090)
-- SOLO LECTURA. Una sola tabla.
--
-- HECHO (código): el motor de consumo descuenta recipe_ingredients.quantity
-- TAL CUAL en la unidad base del insumo; NO lee recipe_ingredients.unit ni
-- recipes.yield_quantity. El editor de recetas de la app convierte al guardar,
-- así que una línea con unidad distinta a la del insumo viene de una carga por
-- SQL o de un cambio de unidad del insumo DESPUÉS de hacer la receta.
--
-- Lista cada línea de receta cuya unidad no es la del insumo (o cuya receta
-- rinde ≠ 1) con: cuánto descuenta hoy, cuánto debería, costo de la línea hoy
-- vs correcto, platos vendidos (órdenes pagadas) desde el 01-oct y el exceso
-- estimado. «oz» se resuelve por el otro lado (peso 28.35 g / volumen 29.57 ml).
-- Si no hay conversión física, usa la equivalencia del insumo
-- (1 [unidad] = conversion_factor [conversion_unit]).
-- =============================================================================
with u(alias, canon, dim, f) as (values
  ('g', 'g', 'peso', 1::numeric), ('gr', 'g', 'peso', 1), ('grs', 'g', 'peso', 1),
  ('gramo', 'g', 'peso', 1), ('gramos', 'g', 'peso', 1),
  ('kg', 'kg', 'peso', 1000), ('kgs', 'kg', 'peso', 1000), ('kilo', 'kg', 'peso', 1000),
  ('kilos', 'kg', 'peso', 1000), ('kilogramo', 'kg', 'peso', 1000), ('kilogramos', 'kg', 'peso', 1000),
  ('mg', 'mg', 'peso', 0.001),
  ('lb', 'lb', 'peso', 453.59237), ('lbs', 'lb', 'peso', 453.59237),
  ('libra', 'lb', 'peso', 453.59237), ('libras', 'lb', 'peso', 453.59237),
  ('oz', 'oz', null, null), ('onza', 'oz', null, null), ('onzas', 'oz', null, null),
  ('fl oz', 'floz', 'vol', 29.5735), ('floz', 'floz', 'vol', 29.5735),
  ('oz fl', 'floz', 'vol', 29.5735), ('onza liquida', 'floz', 'vol', 29.5735),
  ('ml', 'ml', 'vol', 1), ('mililitro', 'ml', 'vol', 1), ('mililitros', 'ml', 'vol', 1),
  ('cc', 'ml', 'vol', 1),
  ('cl', 'cl', 'vol', 10),
  ('l', 'l', 'vol', 1000), ('lt', 'l', 'vol', 1000), ('lts', 'l', 'vol', 1000),
  ('litro', 'l', 'vol', 1000), ('litros', 'l', 'vol', 1000),
  ('gal', 'gal', 'vol', 3785.411784), ('galon', 'gal', 'vol', 3785.411784),
  ('galones', 'gal', 'vol', 3785.411784),
  ('unidad', 'ud', 'unidad', 1), ('unidades', 'ud', 'unidad', 1), ('ud', 'ud', 'unidad', 1),
  ('uds', 'ud', 'unidad', 1), ('und', 'ud', 'unidad', 1), ('unid', 'ud', 'unidad', 1),
  ('u', 'ud', 'unidad', 1), ('un', 'ud', 'unidad', 1), ('unit', 'ud', 'unidad', 1),
  ('units', 'ud', 'unidad', 1), ('pza', 'ud', 'unidad', 1), ('pieza', 'ud', 'unidad', 1),
  ('piezas', 'ud', 'unidad', 1), ('ea', 'ud', 'unidad', 1)
),
l as materialized (
  select m.id as menu_item_id, m.name as plato, m.is_active as plato_activo, m.price,
         m.is_inventory_tracked, r.id as recipe_id, coalesce(r.yield_quantity, 1) as rinde,
         ri.id as line_id, ri.quantity, ri.unit as unidad_linea,
         i.id as item_id, i.name as insumo, i.unit as unidad_insumo, i.cost,
         i.conversion_unit, i.conversion_factor,
         lower(trim(translate(coalesce(ri.unit, ''), 'ÁÉÍÓÚáéíóú.', 'AEIOUaeiou'))) as nl,
         lower(trim(translate(coalesce(i.unit, ''),  'ÁÉÍÓÚáéíóú.', 'AEIOUaeiou'))) as ni,
         lower(trim(translate(coalesce(i.conversion_unit, ''), 'ÁÉÍÓÚáéíóú.', 'AEIOUaeiou'))) as nc
    from public.menu_items m
    join public.recipes r            on r.menu_item_id = m.id
    join public.recipe_ingredients ri on ri.recipe_id = r.id
    join public.inventory_items i    on i.id = ri.inventory_item_id
   where m.business_id = '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6'
),
x as materialized (
  select l.*,
         ul.canon as cl, uc_i.canon as ci, ucc.canon as cc,
         -- dimensión y factor de cada lado; «oz» toma la del otro lado
         coalesce(ul.dim,  case when ul.canon  = 'oz' then coalesce(uc_i.dim, ucc.dim, 'peso') end) as dl,
         coalesce(uc_i.dim, case when uc_i.canon = 'oz' then coalesce(ul.dim, 'peso') end)          as di,
         coalesce(ucc.dim,  case when ucc.canon  = 'oz' then coalesce(ul.dim, 'peso') end)          as dc,
         ul.f as fl0, uc_i.f as fi0, ucc.f as fc0
    from l
    left join u ul   on ul.alias   = l.nl
    left join u uc_i on uc_i.alias = l.ni
    left join u ucc  on ucc.alias  = l.nc
),
y as materialized (
  select x.*,
         coalesce(x.fl0, case x.dl when 'peso' then 28.349523125 when 'vol' then 29.5735 end) as fl,
         coalesce(x.fi0, case x.di when 'peso' then 28.349523125 when 'vol' then 29.5735 end) as fi,
         coalesce(x.fc0, case x.dc when 'peso' then 28.349523125 when 'vol' then 29.5735 end) as fc
    from x
   where x.nl <> x.ni or x.rinde <> 1
),
z as materialized (
  select y.*,
         case
           when y.nl = y.ni or y.cl = y.ci                     then 1::numeric
           when y.dl is not null and y.dl = y.di and y.fi > 0  then y.fl / y.fi
           when y.dl is not null and y.dl = y.dc and y.fc > 0
                and coalesce(y.conversion_factor, 0) > 0       then (y.fl / y.fc) / y.conversion_factor
         end as factor
    from y
),
sold as materialized (
  select oi.product_id, sum(coalesce(oi.qty, oi.quantity::numeric)) as vendidos
    from public.order_items oi
    join public.orders o on o.id = oi.order_id
   where oi.product_id in (select menu_item_id from z)
     and oi.created_at >= timestamptz '2026-10-01 00:00:00-04'
     and o.status = 'paid'
     and oi.status is distinct from 'void'
   group by oi.product_id
)
select
  z.plato,
  z.plato_activo,
  z.is_inventory_tracked                                       as plato_descuenta,
  z.insumo,
  z.quantity::text || ' ' || coalesce(z.unidad_linea, '?')     as en_la_receta,
  round(z.quantity, 4)::text || ' ' || coalesce(z.unidad_insumo, '?')
                                                               as se_descuenta_hoy,
  case when z.factor is not null
       then round(z.quantity * z.factor / z.rinde, 4)::text || ' ' || coalesce(z.unidad_insumo, '?')
  end                                                          as deberia_descontar,
  case
    when z.factor is null
      then 'NO CONVERTIBLE: ' || coalesce(z.unidad_linea, '?') || ' -> ' || coalesce(z.unidad_insumo, '?')
           || ' (falta equivalencia en el insumo)'
    when z.factor = 1
      then 'Receta rinde ' || round(z.rinde, 2)::text || ': se descuenta la tanda completa por venta'
    else 'UNIDAD SIN CONVERTIR (x' || round(1 / (z.factor / z.rinde), 2)::text || ' de mas/menos)'
  end                                                          as diagnostico,
  round(z.cost, 4)                                             as costo_insumo,
  round(z.quantity * z.cost, 2)                                as costo_linea_hoy,
  round(z.quantity * z.factor / z.rinde * z.cost, 2)           as costo_linea_correcto,
  coalesce(s.vendidos, 0)                                      as vendidos_desde_1oct,
  -- Solo descuenta si el plato tiene «descontar inventario»; si no, el error
  -- afecta el costo teórico pero no la existencia.
  case when z.is_inventory_tracked then
    round((z.quantity - z.quantity * z.factor / z.rinde) * coalesce(s.vendidos, 0), 3)
  end                                                          as exceso_descontado,
  case when z.is_inventory_tracked then
    round((z.quantity - z.quantity * z.factor / z.rinde) * coalesce(s.vendidos, 0) * z.cost, 2)
  end                                                          as exceso_rd,
  z.line_id,
  z.recipe_id,
  z.item_id
from z
left join sold s on s.product_id = z.menu_item_id
-- «ud» vs «unidad» (factor 1, rinde 1): mismo descuento, fuera. OJO: factor
-- NULL = NO CONVERTIBLE (g contra «unidad») y tiene que salir: sin coalesce,
-- `not (null = 1 and …)` da NULL y el renglón se perdía.
where coalesce(z.factor, 0) <> 1 or z.rinde <> 1
order by (z.factor is null) desc,
         z.is_inventory_tracked desc,
         abs(coalesce((z.quantity - z.quantity * z.factor / z.rinde) * coalesce(s.vendidos, 0) * z.cost, 0)) desc,
         z.plato, z.insumo;
