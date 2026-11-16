-- ============================================================================
-- Pizza Fornaretto — CARGA DE INSUMOS
-- Business f20cd0d2-d8ba-49fc-aa8c-d7ca6cbe5971
--
-- Fuente: Consultar Artículos de Venta (sistema anterior, 10/11/2026), familias TARTA e INGRED/DESECH. El usuario (10/11):
-- son insumos, no productos de venta.
-- Este archivo lo arma build.py (scripts/import_f20cd0d2). No lo edites a
-- mano: cambia INSUMOS en catalogo.py y vuelve a correr build.py.
-- ============================================================================
--
-- QUÉ CARGA
--   24 insumos: 16 de cocina y 8 gastables.
--     Paq. Tartas Personales     sku MASPERS    costo   350.00  simple
--     Paq. Tartas Medianas       sku MASMED     costo   450.00  simple
--     Paq. Tartas Grandes        sku MASGRD     costo   500.00  simple
--     Paq. Tartas Familiares     sku MASFAM     costo   550.00  simple
--     Jamón                      sku JAMON      costo   100.00  simple
--     Pepperoni                  sku PEPPERONN  costo 1,350.00  simple
--     Queso Mozzarella Funda     sku QMFUN      costo 1,100.00  simple
--     Queso Mozzarella Barra     sku QUEMZ      costo 1,150.00  simple
--     Salchicha Italiana         sku SALITA     costo 1,200.00  simple
--     Pollo                      sku POLLO      costo   150.00  simple
--     Pierna                     sku PIERNA     costo   150.00  simple
--     Salsa para Pizza           sku SALSA      costo   320.00  simple
--     Maíz Galón                 sku LATMAIZ    costo   460.00  simple
--     Ajo Granulado 1.5 lb       sku AJOGRAN    costo   470.00  simple
--     Orégano o Albahaca         sku ALBAHACA   costo   195.00  simple
--     Pimienta Roja 12 oz        sku PICANTE    costo   500.00  simple
--     Cajas Personales #9        sku CAJASPERS  costo 1,150.00  supply
--     Cajas #12                  sku CAJAMED    costo 1,600.00  supply
--     Cajas Grandes #14          sku CAJASMED   costo 1,650.00  supply
--     Cajas Familiares #16       sku CAJASFAM   costo 1,950.00  supply
--     Servilletas 500            sku CERVILLETA costo   110.00  supply
--     Fundas 51                  sku FUNDAS     costo   100.00  supply
--     Fundas para Salsa          sku FUNSALS    costo    30.00  supply
--     Platos 9                   sku PLATOS     costo    65.00  supply
--
-- CÓMO LOS CREA: igual que la app (InventoryRepository.createItem): una fila
--   en inventory_items (sku = código del sistema anterior, unidad «unidad»,
--   costo y clase) y existencia 0 en el almacén PRINCIPAL. No mueve stock.
--   Costo = el precio del archivo, como referencia: la primera compra lo
--   reemplaza (costo = último precio).
--   Gastables (cajas, fundas, servilletas, platos): clase 'supply'. Si la
--   base no acepta esa clase todavía, quedan como insumo normal ('simple').
--
-- CÓMO CORRERLO: después de 00_diagnostico.sql, pega este entero en el SQL
--   Editor y dale Run. La tabla del final es el reporte: todo ✓.
--   Se puede volver a correr: un insumo que ya esté en el negocio con el
--   mismo nombre (o el nombre del archivo) NO se toca ni se duplica.
--
-- TODO O NADA: una transacción. Si algo no cuadra, revierte entera.
-- Rollback: 99_rollback_insumos.sql
-- ============================================================================

begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

drop table if exists pg_temp._ins_rep;
create temp table _ins_rep (orden int, concepto text, encontrado text, esperado text, ok boolean);

create temp table _ins (
  sku     text primary key,
  name    text not null,
  impreso text not null,
  cost    numeric(12,2) not null,
  clase   text not null check (clase in ('simple', 'supply')),
  pos     int not null
) on commit drop;

insert into _ins (name, sku, cost, clase, impreso, pos) values
  ('Paq. Tartas Personales', 'MASPERS', 350.00, 'simple', 'PAQ TARTAS PERSONALES', 1),
  ('Paq. Tartas Medianas', 'MASMED', 450.00, 'simple', 'PAQ TARTAS MEDIANAS', 2),
  ('Paq. Tartas Grandes', 'MASGRD', 500.00, 'simple', 'PAQ TARTAS GRANDES', 3),
  ('Paq. Tartas Familiares', 'MASFAM', 550.00, 'simple', 'PAQ TARTAS FAMILIARES', 4),
  ('Jamón', 'JAMON', 100.00, 'simple', 'JAMON', 5),
  ('Pepperoni', 'PEPPERONN', 1350.00, 'simple', 'PEPPERONNY', 6),
  ('Queso Mozzarella Funda', 'QMFUN', 1100.00, 'simple', 'QUESO MOZZARELLA FUNDA', 7),
  ('Queso Mozzarella Barra', 'QUEMZ', 1150.00, 'simple', 'QUESO MOZZARELLA BARRA', 8),
  ('Salchicha Italiana', 'SALITA', 1200.00, 'simple', 'SALCHICHA ITALIANA', 9),
  ('Pollo', 'POLLO', 150.00, 'simple', 'POLLO', 10),
  ('Pierna', 'PIERNA', 150.00, 'simple', 'PIERNA', 11),
  ('Salsa para Pizza', 'SALSA', 320.00, 'simple', 'SALSA PARA PIZZA', 12),
  ('Maíz Galón', 'LATMAIZ', 460.00, 'simple', 'MAIZ GALON', 13),
  ('Ajo Granulado 1.5 lb', 'AJOGRAN', 470.00, 'simple', 'AJO GRANULADO 1.5 Lbs', 14),
  ('Orégano o Albahaca', 'ALBAHACA', 195.00, 'simple', 'OREGANO O ALBAHACA', 15),
  ('Pimienta Roja 12 oz', 'PICANTE', 500.00, 'simple', 'PIMIENTA ROJA 12 oz', 16),
  ('Cajas Personales #9', 'CAJASPERS', 1150.00, 'supply', 'CAJAS PERSONALES #9', 17),
  ('Cajas #12', 'CAJAMED', 1600.00, 'supply', 'Cajas # 12', 18),
  ('Cajas Grandes #14', 'CAJASMED', 1650.00, 'supply', 'CAJAS GRANDE #14', 19),
  ('Cajas Familiares #16', 'CAJASFAM', 1950.00, 'supply', 'CAJAS FAMILIARES #16', 20),
  ('Servilletas 500', 'CERVILLETA', 110.00, 'supply', 'CERVILLETAS 500', 21),
  ('Fundas 51', 'FUNDAS', 100.00, 'supply', 'FUNDAS 51', 22),
  ('Fundas para Salsa', 'FUNSALS', 30.00, 'supply', 'FUNDAS PARA SALSA', 23),
  ('Platos 9', 'PLATOS', 65.00, 'supply', 'PLATOS 9', 24)
;

create or replace function pg_temp.norm(text) returns text language sql immutable as $f$
  select translate(lower(regexp_replace(btrim(coalesce($1, '')), '\s+', ' ', 'g')),
                   'áéíóúüñÁÉÍÓÚÜÑ', 'aeiouunaeiouun')
$f$;

do $ins$
declare
  v_business constant uuid := 'f20cd0d2-d8ba-49fc-aa8c-d7ca6cbe5971';
  v_check    text;
  v_supply   boolean;
  v_main     uuid;
  v_dobles   text;
  v_nuevos   int;
  v_ya       int;
  v_n        int;
begin
  if not exists (select 1 from public.businesses where id = v_business) then
    raise exception 'El negocio % no existe.', v_business;
  end if;
  select count(*) into v_n from _ins;
  if v_n <> 24 then
    raise exception 'La lista debía traer 24 insumos y trae %.', v_n;
  end if;

  -- ¿La base acepta la clase gastable? (CHECK de 20260516_0003 ampliado en
  -- 20260930_0051). Sin CHECK sobre la columna, la acepta.
  select string_agg(pg_get_constraintdef(k.oid), ' ') into v_check
  from pg_constraint k
  where k.conrelid = 'public.inventory_items'::regclass
    and k.contype = 'c'
    and pg_get_constraintdef(k.oid) ilike '%item_classification%';
  v_supply := v_check is null or v_check like '%''supply''%';
  if not v_supply then
    update _ins set clase = 'simple' where clase = 'supply';
    raise notice 'La base todavía no tiene la clase «Gastable» (supply): los desechables quedan como insumo normal.';
  end if;

  -- Un nombre de la lista que cae en DOS insumos del negocio: no se sabe
  -- cuál es. Mejor parar.
  select string_agg(i.name, ', ') into v_dobles
  from _ins i
  where (select count(*) from public.inventory_items x
         where x.business_id = v_business
           and pg_temp.norm(x.name) in (pg_temp.norm(i.name), pg_temp.norm(i.impreso))) > 1;
  if v_dobles is not null then
    raise exception 'Estos insumos ya están DOS veces en el negocio: %. Deja uno solo y vuelve a correr.', v_dobles;
  end if;

  select count(*) into v_ya
  from _ins i
  where exists (select 1 from public.inventory_items x
                where x.business_id = v_business
                  and pg_temp.norm(x.name) in (pg_temp.norm(i.name), pg_temp.norm(i.impreso)));

  insert into public.inventory_items
    (business_id, sku, name, unit, cost, min_stock, is_active, item_classification)
  select v_business, i.sku, i.name, 'unidad', i.cost, 0, true, i.clase
  from _ins i
  where not exists (select 1 from public.inventory_items x
                    where x.business_id = v_business
                      and pg_temp.norm(x.name) in (pg_temp.norm(i.name), pg_temp.norm(i.impreso)))
  order by i.pos;
  get diagnostics v_nuevos = row_count;

  -- Existencia 0 en el almacén principal, como la app.
  select w.id into v_main
  from public.warehouses w
  where w.business_id = v_business and w.is_main
  order by w.created_at
  limit 1;
  if v_main is not null then
    insert into public.inventory_stock (warehouse_id, item_id, quantity)
    select v_main, x.id, 0
    from public.inventory_items x
    join _ins i on pg_temp.norm(x.name) in (pg_temp.norm(i.name), pg_temp.norm(i.impreso))
    where x.business_id = v_business
    on conflict (warehouse_id, item_id) do nothing;
  end if;

  -- Comprobación: cada insumo de la lista está una vez en el negocio.
  select count(*) into v_n
  from _ins i
  where (select count(*) from public.inventory_items x
         where x.business_id = v_business
           and pg_temp.norm(x.name) in (pg_temp.norm(i.name), pg_temp.norm(i.impreso))) <> 1;
  if v_n > 0 then
    raise exception '% insumos de la lista no quedaron una sola vez en el negocio.', v_n;
  end if;

  insert into _ins_rep values
    (1, 'Negocio', (select coalesce(b.business_name, '?') from public.businesses b where b.id = v_business), 'existe', true),
    (2, 'Insumos de la lista', (select count(*) from _ins)::text, '24', true),
    (3, 'Creados ahora', v_nuevos::text, 'los que faltaban', true),
    (4, 'Ya estaban (no se tocan)', v_ya::text, '—', true),
    (5, 'Clase «Gastable» para desechables',
        case when v_supply then 'sí' else 'no (quedan como insumo normal)' end, 'sí', v_supply),
    (6, 'Almacén principal',
        coalesce((select w.name from public.warehouses w where w.id = v_main), 'ninguno'),
        'uno', v_main is not null);
  raise notice 'OK: % insumos creados, % ya estaban. Commit.', v_nuevos, v_ya;
end
$ins$;

-- Lo que quedó, insumo por insumo (el costo y la clase de los que ya estaban
-- son los suyos, no los de la lista).
insert into _ins_rep
select 10 + i.pos,
       i.name,
       format('sku %s · %s · costo %s · %s · en principal: %s',
              coalesce(x.sku, '—'), x.unit, x.cost, coalesce(x.item_classification, 'simple'),
              case when exists (select 1 from public.inventory_stock st
                                join public.warehouses w on w.id = st.warehouse_id
                                where st.item_id = x.id and w.is_main) then 'sí' else 'no' end),
       format('costo %s · %s', i.cost, i.clase),
       x.cost = i.cost and coalesce(x.item_classification, 'simple') = i.clase
from _ins i
join public.inventory_items x
  on x.business_id = 'f20cd0d2-d8ba-49fc-aa8c-d7ca6cbe5971'
 and pg_temp.norm(x.name) in (pg_temp.norm(i.name), pg_temp.norm(i.impreso));

commit;

select concepto, encontrado, esperado, case when ok then '✓' else '✗ REVISAR' end as estado
from pg_temp._ins_rep
order by orden;
