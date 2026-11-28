-- =============================================================================
-- LA PENDA EXPRESS · DH PUNTOS 1-3 · COSTO EN LA UNIDAD NUEVA
-- business_id = 35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6
--
-- ESCRIBE (solo inventory_items: costo y empaque de compra). Una sola
-- transacción, con respaldo y DESHACER. Queda en el Historial de cambios.
--
-- Al cambiar la unidad a mano, el costo se quedó en la unidad vieja (consulta
-- de costos del 23-nov). Se divide entre lo que trae la unidad vieja:
--   · COCINA · Queso parmesano libras  435 por lb → /16  = 27.1875 por oz
--   · Parmesano Belgioioso P/24lb      435 por lb → /16  = 27.1875 por oz
--   · QUESO GEO                      283.90 por «L» → /16 = 17.7438 por oz
--       («L» = LIBRA en los datos de Penda: el mozzarella «libras» y el «ajo
--       libra» también estuvieron en «L»; el Geo se compra en 7.81 y 8.56,
--       que son pesos de queso, no litros)
--   · MARGARINA DORINA      337.38 por pote → /45.01 = 7.4957 por oz
--       (empaque que ya tiene puesto: pote x45.01 oz)
--   · SEMILLA AJONJOLI NEGRO 2.22 LBS 974.58 por bolsa → /35.52 = 27.4375 por oz
--   · SEMILLA AJONJOLI BLANCO        805.07 por bolsa → /35.52 = 22.6653 por oz
--       SUPUESTO: bolsa de 2.22 lb igual que el negro (los dos tienen 35.52 oz)
--   · COCINA · Panko               2,415.25 por bolsa → /160  = 15.0953 por oz
--       SUPUESTO: bolsa de 10 lb (2 bolsas compradas = 320 oz en el Principal)
--       CORREGIDO 23-nov tras correrlo: el insumo ya tenía empaque SACO x320
--       (puesto por Penda) → 2,415.25 / 320 = 7.5477 por oz (update aparte).
--       El respaldo _penda_p1b_bk_costos guarda el 2,415.25 original.
--
-- Además pone el empaque de compra (lb x16 / bolsa xN) a los que no tienen,
-- para que la próxima compra se teclee en lb o bolsas y el costo por oz salga
-- solo (como ya pasa con el queso de freír y el mozzarella).
--
-- NO toca existencias: el stock de estos insumos mezcla unidades viejas y
-- nuevas (p. ej. Geo 7.81 que son lb, Dorina 30 que son potes); va con un
-- conteo. Queso de freír y mozzarella ya tienen el costo bien (10.85 y 12.59).
--
-- Guarda: cada insumo tiene que tener HOY el costo y la unidad de la consulta;
-- si uno cambió, no se toca nada.
-- =============================================================================

do $$
declare
  v_biz uuid := '35c5076a-bd85-4a1b-8d1c-ce719c4f9ae6';
  v_n   int;
  v_mal text;
begin
  if to_regclass('public._penda_p1b_bk_costos') is not null then
    raise exception 'Ya existe _penda_p1b_bk_costos: este arreglo ya se corrió. No se repite.';
  end if;

  create temp table _c (item_id uuid primary key, costo_antes numeric, divisor numeric,
                        empaque text, tam numeric, empaque_esperado numeric) on commit drop;
  insert into _c values
    ('6b08a316-fdca-4122-acd6-ff4b1d4ac0d9',  435.00, 16,    'lb',    16,    null),  -- COCINA · Queso parmesano libras
    ('b898bbb5-8fbd-4de9-b412-0a525f371d0d',  435.00, 16,    'lb',    16,    null),  -- Parmesano Belgioioso P/24lb
    ('50ca7ec4-48b8-4421-a10f-80af73ed7cfa',  283.90, 16,    'lb',    16,    null),  -- QUESO GEO
    ('f400bcfa-da9c-4979-a1d9-92bdf3703b7f',  337.38, 45.01, null,    null,  45.01), -- MARGARINA DORINA (empaque ya puesto)
    ('2f8cbfa5-ff5c-4d5e-b2ca-da1b35e47ab7',  974.58, 35.52, 'bolsa', 35.52, null),  -- SEMILLA AJONJOLI NEGRO 2.22 LBS
    ('8ddb30f7-e6f0-484b-8dc8-34f0d232529f',  805.07, 35.52, 'bolsa', 35.52, null),  -- SEMILLA AJONJOLI BLANCO (SUPUESTO 2.22 lb)
    ('46e70d7a-0434-414c-a3b4-c05f8397ad6e', 2415.25, 160,   'bolsa', 160,   null);  -- COCINA · Panko (SUPUESTO 10 lb)

  select count(*),
         string_agg(coalesce(i.name, c.item_id::text), ', ') filter (
           where i.id is null
              or i.business_id <> v_biz
              or round(i.cost, 2) <> c.costo_antes
              or lower(trim(i.unit)) <> 'oz'
              or (c.empaque_esperado is not null
                  and round(coalesce(i.pack_size, 0), 2) <> c.empaque_esperado))
    into v_n, v_mal
    from _c c
    left join public.inventory_items i on i.id = c.item_id;
  if v_n <> 7 or v_mal is not null then
    raise exception 'Estos insumos ya no están como los mostró la consulta de costos: %. No se tocó nada.', v_mal;
  end if;

  create table public._penda_p1b_bk_costos as
  select i.id, i.name, i.cost, i.purchase_unit, i.pack_size, now() as respaldado_en
    from public.inventory_items i
   where i.id in (select item_id from _c);

  update public.inventory_items i
     set cost          = round(c.costo_antes / c.divisor, 4),
         -- empaque solo si no tiene uno puesto
         purchase_unit = case when c.empaque is not null and coalesce(i.pack_size, 1) <= 1
                              then c.empaque else i.purchase_unit end,
         pack_size     = case when c.empaque is not null and coalesce(i.pack_size, 1) <= 1
                              then c.tam else i.pack_size end
    from _c c
   where i.id = c.item_id;
end $$;

select b.name                                                        as insumo,
       i.unit                                                        as unidad,
       round(b.cost, 4)                                              as costo_antes,
       round(i.cost, 4)                                              as costo_ahora,
       coalesce(b.purchase_unit, '-') || ' x' || coalesce(round(b.pack_size, 2)::text, '1')
                                                                     as empaque_antes,
       coalesce(i.purchase_unit, '-') || ' x' || coalesce(round(i.pack_size, 2)::text, '1')
                                                                     as empaque_ahora,
       (select string_agg(w.name || ': ' || round(s.quantity, 2)::text, ' | ' order by w.name)
          from public.inventory_stock s
          join public.warehouses w on w.id = s.warehouse_id
         where s.item_id = i.id and s.quantity <> 0)                 as existencia_a_contar
  from public._penda_p1b_bk_costos b
  join public.inventory_items i on i.id = b.id
 order by b.name;


-- ═══ DESHACER ═══════════════════════════════════════════════════════════════
/*
update public.inventory_items i
   set cost = b.cost, purchase_unit = b.purchase_unit, pack_size = b.pack_size
  from public._penda_p1b_bk_costos b
 where b.id = i.id;
drop table public._penda_p1b_bk_costos;
*/
