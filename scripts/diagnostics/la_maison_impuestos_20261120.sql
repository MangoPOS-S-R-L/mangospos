-- =============================================================================
-- LA MAISON — cómo están hoy los impuestos de sus productos (SOLO LECTURA)
-- · 20-nov-2026
-- =============================================================================
-- Antes de correr ACTIVAR_impuestos_exclusivos_la_maison_20261120.sql.
-- Busca el negocio por nombre (ilike '%maison%') y muestra, por negocio:
--   · el ID (para pegarlo en el script de cambio);
--   · cada impuesto con sus banderas y cuántos productos lo tienen;
--   · productos por modo (inclusivo / exclusivo) y sin impuesto;
--   · cuántos vínculos faltan para tener TODOS los impuestos activos;
--   · service_fee_enabled y mesas abiertas (las guardas del script);
--   · cuánto cobra hoy y cuánto cobraría después un producto de 100 en mesa.
-- No escribe nada. Pegar COMPLETO en el SQL Editor: es UNA sola tabla.
-- =============================================================================

with neg as (
  select b.id, b.business_name
  from public.businesses b
  where b.business_name ilike '%maison%'
),
tx as (
  select t.*, to_jsonb(t) as j
  from public.taxes t
  join neg on neg.id = t.business_id
),
it as (
  select i.*,
         (select count(*) from public.menu_item_taxes x
            join public.taxes t on t.id = x.tax_id and t.is_active
           where x.item_id = i.id) as activos_vinculados
  from public.menu_items i
  join neg on neg.id = i.business_id
),
tasa_mesa as (
  select tx.business_id,
         coalesce(sum(tx.rate) filter (where tx.is_active
                    and coalesce((tx.j->>'apply_on_zone')::boolean, true)), 0) as tasa
  from tx group by tx.business_id
)
select negocio, seccion, detalle, valor from (
  select neg.business_name as negocio, 0 as o, 'Negocio' as seccion,
         'ID' as detalle, neg.id::text as valor
  from neg

  union all
  select neg.business_name, 1, 'Impuesto',
         tx.name || ' ' || tx.rate || '%' || case when tx.is_active then '' else ' (INACTIVO)' end,
         'productos: ' || (select count(*) from public.menu_item_taxes x where x.tax_id = tx.id)
         || ' · mesa ' || coalesce(tx.j->>'apply_on_zone', '?')
         || ' · manual ' || coalesce(tx.j->>'apply_on_manual', '?')
         || ' · rápida ' || coalesce(tx.j->>'apply_on_quick', '?')
         || ' · delivery ' || coalesce(tx.j->>'apply_on_delivery', '?')
         || ' · llevar ' || coalesce(tx.j->>'apply_on_takeout', '?')
         || ' · e-CF ' || coalesce(tx.j->>'include_in_ecf', '?')
         || ' · is_service_fee ' || coalesce(tx.j->>'is_service_fee', '?')
  from tx join neg on neg.id = tx.business_id

  union all
  select neg.business_name, 2, 'Impuesto', '(ninguno configurado)', '—'
  from neg where not exists (select 1 from tx where tx.business_id = neg.id)

  union all
  select neg.business_name, 3, 'Productos', 'total / activos',
         count(it.id)::text || ' / ' || count(it.id) filter (where it.is_active)::text
  from neg left join it on it.business_id = neg.id
  group by neg.id, neg.business_name

  union all
  select neg.business_name, 4, 'Productos', 'activos por modo',
         'inclusivo ' || count(it.id) filter (where it.is_active and it.tax_mode = 'inclusive')
         || ' · exclusivo ' || count(it.id) filter (where it.is_active and it.tax_mode = 'exclusive')
  from neg left join it on it.business_id = neg.id
  group by neg.id, neg.business_name

  union all
  select neg.business_name, 5, 'Productos', 'activos SIN ningún impuesto activo',
         count(it.id) filter (where it.is_active and it.activos_vinculados = 0)::text
  from neg left join it on it.business_id = neg.id
  group by neg.id, neg.business_name

  union all
  select neg.business_name, 6, 'Productos', 'a los que les falta algún impuesto activo (todos)',
         count(it.id) filter (where it.activos_vinculados
                              < (select count(*) from tx where tx.business_id = neg.id and tx.is_active))::text
  from neg left join it on it.business_id = neg.id
  group by neg.id, neg.business_name

  union all
  select neg.business_name, 7, 'Ajustes', 'service_fee_enabled (debe ser false)',
         coalesce((select string_agg(coalesce(s.service_fee_enabled::text, 'null'), ', ')
                   from public.business_settings s where s.business_id = neg.id), 'sin fila')
  from neg

  union all
  select neg.business_name, 8, 'Mesas abiertas', 'con productos (correr con el salón vacío)',
         count(o.id)::text
         || coalesce(' · la más vieja ' || to_char(min(o.created_at) at time zone 'America/Santo_Domingo',
                                                    'DD/MM/YYYY HH24:MI'), '')
  from neg
  left join public.orders o
    on o.status_ext::text in ('open', 'sent_to_kitchen', 'partially_paid')
   and exists (select 1
               from public.order_items oi
               join public.menu_items mi on mi.id = oi.product_id
               where oi.order_id = o.id
                 and mi.business_id = neg.id
                 and oi.status::text is distinct from 'void')
  group by neg.id, neg.business_name

  union all
  select neg.business_name, 9, 'Ejemplo en mesa', 'producto de 100.00 HOY si es inclusivo',
         '100.00 (el impuesto sale de adentro)'
  from neg

  union all
  select neg.business_name, 10, 'Ejemplo en mesa', 'producto de 100.00 DESPUÉS (exclusivo, todos)',
         to_char(100 * (1 + coalesce(tm.tasa, 0) / 100.0), 'FM999,990.00')
  from neg left join tasa_mesa tm on tm.business_id = neg.id
) r
order by negocio, o, detalle;
