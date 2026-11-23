-- =============================================================================
-- LA MAISON FRANCAISE (d15b231d) — todos los impuestos activos en TODOS los productos, en EXCLUSIVO
-- · 20-nov-2026
-- =============================================================================
-- Pedido: activar los impuestos a todos los productos y ponerlos exclusivos.
-- Decisiones del dueño:
--   · Se vinculan TODOS los impuestos ACTIVOS del negocio (Ajustes > Impuestos).
--   · El PRECIO NO SE TOCA. En exclusivo el impuesto se cobra ENCIMA:
--     un producto de 100 con ITBIS 18% cobra 118 (con Ley 10% en mesa, 128).
--   · Sin excepciones: las 2 aguas (Dasani, Panna) y el jugo de empleado
--     también reciben ITBIS + LEY.
--
-- QUÉ HACE:
--   1. Guarda en respaldo.maison_impuestos_20261120 cómo estaba cada producto
--      (modo e impuestos). Solo la 1ª vez: si se corre de nuevo, no lo pisa.
--   2. Vincula cada producto (activos e inactivos) con cada impuesto activo
--      en menu_item_taxes, que es la ÚNICA fuente del impuesto por producto.
--   3. Pone tax_mode = 'exclusive' y updated_at = now() en los productos que
--      cambian, para que las cajas los vuelvan a bajar.
--   4. Verifica que no quede ningún producto sin un impuesto o en inclusivo.
--
-- NO TOCA: precios, ventas ya hechas, comprobantes, la config de los impuestos
-- (tasas, banderas apply_on_*, include_in_ecf) ni los vínculos a impuestos
-- inactivos. Los ítems ya agregados a una mesa conservan su impuesto.
--
-- GUARDAS (aborta sin escribir nada):
--   · el ID no existe o el negocio no se llama «...maison...»;
--   · no hay impuestos activos;
--   · algún impuesto activo tiene is_service_fee = true (factura doble);
--   · business_settings.service_fee_enabled = true (la Ley se cobra 2 veces);
--   · hay mesas abiertas con un producto agregado en las últimas 24 h (en
--     servicio). Correr con el salón vacío, o poner
--     v_forzar_con_mesas_abiertas := true (esas mesas quedan con ítems viejos
--     en inclusivo y nuevos en exclusivo). Las abiertas sin movimiento en 24 h
--     (fantasma: T1 del 07/07 y T9 del 09/07) no frenan; quedan en el reporte.
--
-- Se puede correr dos veces (la 2ª no cambia nada).
-- Deshacer: REVERTIR_impuestos_exclusivos_la_maison_20261120.sql
-- Pegar COMPLETO en el SQL Editor. La tabla del final es el reporte.
-- Después: cerrar y abrir la app en cada caja para que baje el catálogo.
-- =============================================================================

create temp table if not exists _lm_cambios (orden int, paso text, filas int);
truncate _lm_cambios;

begin;

create schema if not exists respaldo;

create table if not exists respaldo.maison_impuestos_20261120 (
  item_id       uuid primary key,
  business_id   uuid not null,
  tax_mode_antes text not null,
  tax_ids_antes uuid[] not null,
  guardado_en   timestamptz not null default now()
);

do $$
declare
  v_business uuid := 'd15b231d-ff9d-43c3-b467-f4a06f2a56d4';
  -- 20-nov: el dueño decidió correrlo en servicio (T13 y T10 abiertas).
  v_forzar_con_mesas_abiertas boolean := true;

  v_nombre   text;
  v_n        int;
  v_abiertas int;
  v_vieja    timestamptz;
begin
  -- ── Guardas ────────────────────────────────────────────────────────────────
  select b.business_name into v_nombre
  from public.businesses b where b.id = v_business;
  if v_nombre is null then
    raise exception 'No existe el negocio %. No se hace nada.', v_business;
  end if;
  if v_nombre not ilike '%maison%' then
    raise exception 'El negocio % se llama «%», no La Maison. No se hace nada.', v_business, v_nombre;
  end if;

  if not exists (select 1 from public.taxes t
                 where t.business_id = v_business and t.is_active) then
    raise exception '«%» no tiene impuestos activos. Créalos en Ajustes > Impuestos y vuelve a correr.', v_nombre;
  end if;

  if exists (select 1 from public.taxes t
             where t.business_id = v_business and t.is_active
               and coalesce(t.is_service_fee, false)) then
    raise exception 'Hay un impuesto activo con is_service_fee = true en «%». Eso factura doble. No se hace nada.', v_nombre;
  end if;

  if exists (select 1 from public.business_settings s
             where s.business_id = v_business
               and coalesce(s.service_fee_enabled, false)) then
    raise exception '«%» tiene service_fee_enabled = true: la Ley se cobraría dos veces. No se hace nada.', v_nombre;
  end if;

  select count(*) filter (where a.ultimo_item >= now() - interval '24 hours'),
         min(a.creada) filter (where a.ultimo_item >= now() - interval '24 hours')
    into v_abiertas, v_vieja
  from (
    select o.id, o.created_at as creada, max(oi.created_at) as ultimo_item
    from public.orders o
    join public.order_items oi on oi.order_id = o.id
                              and oi.status::text is distinct from 'void'
    join public.menu_items mi on mi.id = oi.product_id
                             and mi.business_id = v_business
    where o.status_ext::text in ('open', 'sent_to_kitchen', 'partially_paid')
    group by o.id, o.created_at
  ) a;
  if v_abiertas > 0 and not v_forzar_con_mesas_abiertas then
    raise exception 'Hay % mesas en servicio (con productos agregados en las últimas 24 h) en «%»; la más vieja se abrió el %. Corre con el salón vacío o pon v_forzar_con_mesas_abiertas := true.',
      v_abiertas, v_nombre,
      to_char(v_vieja at time zone 'America/Santo_Domingo', 'DD/MM/YYYY HH24:MI');
  end if;

  -- ── 1. Respaldo (solo la 1ª vez por producto) ─────────────────────────────
  insert into respaldo.maison_impuestos_20261120 (item_id, business_id, tax_mode_antes, tax_ids_antes)
  select i.id, i.business_id, i.tax_mode,
         coalesce((select array_agg(x.tax_id order by x.tax_id)
                   from public.menu_item_taxes x where x.item_id = i.id), '{}')
  from public.menu_items i
  where i.business_id = v_business
  on conflict (item_id) do nothing;
  get diagnostics v_n = row_count;
  insert into _lm_cambios values (1, 'Productos respaldados ahora', v_n);

  -- ── 2. Vincular todos los impuestos activos ───────────────────────────────
  create temp table _lm_nuevos (item_id uuid) on commit drop;
  with ins as (
    insert into public.menu_item_taxes (item_id, tax_id)
    select i.id, t.id
    from public.menu_items i
    join public.taxes t on t.business_id = i.business_id and t.is_active
    where i.business_id = v_business
    on conflict (item_id, tax_id) do nothing
    returning item_id
  )
  insert into _lm_nuevos select item_id from ins;
  select count(*) into v_n from _lm_nuevos;
  insert into _lm_cambios values (2, 'Vínculos producto-impuesto nuevos', v_n);

  -- ── 3. Exclusivo (precio intacto) ─────────────────────────────────────────
  update public.menu_items i
  set tax_mode   = 'exclusive',
      updated_at = now()
  where i.business_id = v_business
    and (i.tax_mode <> 'exclusive'
         or exists (select 1 from _lm_nuevos n where n.item_id = i.id));
  get diagnostics v_n = row_count;
  insert into _lm_cambios values (3, 'Productos tocados (exclusivo o impuesto nuevo)', v_n);

  -- ── 4. Verificación ───────────────────────────────────────────────────────
  select count(*) into v_n
  from public.menu_items i
  where i.business_id = v_business
    and (i.tax_mode <> 'exclusive'
         or exists (select 1 from public.taxes t
                    where t.business_id = v_business and t.is_active
                      and not exists (select 1 from public.menu_item_taxes x
                                      where x.item_id = i.id and x.tax_id = t.id)));
  if v_n > 0 then
    raise exception 'Quedaron % productos sin todos los impuestos o sin exclusivo. Revertido.', v_n;
  end if;

  raise notice 'OK — «%»: todos los productos con sus impuestos activos y en exclusivo.', v_nombre;
end $$;

commit;

-- ── Reporte ──────────────────────────────────────────────────────────────────
with neg as (
  select 'd15b231d-ff9d-43c3-b467-f4a06f2a56d4'::uuid as id
),
tx as (
  select t.*, to_jsonb(t) as j
  from public.taxes t, neg
  where t.business_id = neg.id
),
it as (
  select i.* from public.menu_items i, neg where i.business_id = neg.id
)
select seccion, detalle, valor from (
  select 0 as o, 'Negocio' as seccion, b.business_name as detalle, b.id::text as valor
  from public.businesses b, neg where b.id = neg.id
  union all
  select 1, 'Cambio', paso, filas::text from _lm_cambios
  union all
  select 2, 'Impuesto',
         tx.name || ' ' || tx.rate || '%' || case when tx.is_active then '' else ' (INACTIVO)' end,
         'productos: ' || (select count(*) from public.menu_item_taxes x where x.tax_id = tx.id)
         || ' · mesa ' || coalesce(tx.j->>'apply_on_zone', '?')
         || ' · manual ' || coalesce(tx.j->>'apply_on_manual', '?')
         || ' · rápida ' || coalesce(tx.j->>'apply_on_quick', '?')
         || ' · delivery ' || coalesce(tx.j->>'apply_on_delivery', '?')
         || ' · llevar ' || coalesce(tx.j->>'apply_on_takeout', '?')
         || ' · e-CF ' || coalesce(tx.j->>'include_in_ecf', '?')
  from tx
  union all
  select 3, 'Productos', 'total / activos', count(*)::text || ' / ' || count(*) filter (where is_active)::text from it
  union all
  select 4, 'Productos', 'en exclusivo', count(*) filter (where tax_mode = 'exclusive')::text from it
  union all
  select 5, 'Productos', 'sin algún impuesto activo',
         count(*) filter (where exists (select 1 from tx where tx.is_active
                                          and not exists (select 1 from public.menu_item_taxes x
                                                          where x.item_id = it.id and x.tax_id = tx.id)))::text
  from it
  union all
  select 6, 'Ejemplo en mesa', 'producto de 100.00 cobra',
         to_char(100 * (1 + coalesce(sum(tx.rate) filter (where tx.is_active
                                                and coalesce((tx.j->>'apply_on_zone')::boolean, true)), 0) / 100.0),
                 'FM999,990.00')
  from tx
  union all
  select 7, 'Respaldo', 'productos guardados', count(*)::text
  from respaldo.maison_impuestos_20261120 r, neg where r.business_id = neg.id
) r
order by o, detalle;
