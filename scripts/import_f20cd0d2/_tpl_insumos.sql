-- ============================================================================
-- __NOMBRE__ — CARGA DE INSUMOS
-- Business __BUSINESS__
--
-- Fuente: __FUENTE__, familias TARTA e INGRED/DESECH. El usuario (10/11):
-- son insumos, no productos de venta.
-- Este archivo lo arma build.py (scripts/import_f20cd0d2). No lo edites a
-- mano: cambia INSUMOS en catalogo.py y vuelve a correr build.py.
-- ============================================================================
--
-- QUÉ CARGA
--@@RESUMEN@@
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
--@@INSUMOS@@
;

create or replace function pg_temp.norm(text) returns text language sql immutable as $f$
  select translate(lower(regexp_replace(btrim(coalesce($1, '')), '\s+', ' ', 'g')),
                   'áéíóúüñÁÉÍÓÚÜÑ', 'aeiouunaeiouun')
$f$;

do $ins$
declare
  v_business constant uuid := '__BUSINESS__';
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
  if v_n <> __CUANTOS__ then
    raise exception 'La lista debía traer __CUANTOS__ insumos y trae %.', v_n;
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
    (2, 'Insumos de la lista', (select count(*) from _ins)::text, '__CUANTOS__', true),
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
  on x.business_id = '__BUSINESS__'
 and pg_temp.norm(x.name) in (pg_temp.norm(i.name), pg_temp.norm(i.impreso));

commit;

select concepto, encontrado, esperado, case when ok then '✓' else '✗ REVISAR' end as estado
from pg_temp._ins_rep
order by orden;
