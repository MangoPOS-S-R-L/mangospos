-- =============================================================================
-- 20261123_0002 — Recetas de PRODUCCIÓN desde la app (DH P6)
-- =============================================================================
--
-- PROBLEMA. Producción (20260516_0008) exige una receta ligada al INSUMO que
-- se fabrica (`recipes.inventory_item_id`), pero:
--   · las políticas de `recipes` y `recipe_ingredients` (20260308_0020) solo
--     dejan leer y escribir recetas ligadas a un producto del menú
--     (`menu_item_id`): una receta de producción no se puede crear desde la
--     app, y la que se cree por SQL ni siquiera se ve
--     (`ProductionRepository.listProducibleItems` volvía vacío);
--   · el editor de Recetas solo crea recetas de platos.
--
-- QUÉ HACE.
--   1. Políticas de LECTURA para las recetas de producción y sus
--      ingredientes, con el mismo criterio de las de platos
--      (`user_has_business_access` del negocio del insumo). Son permisivas:
--      se suman a las de hoy, no las cambian.
--   2. `fn_production_recipe_save(insumo, rendimiento, ingredientes, notas)`:
--      crea o reemplaza la receta y sus ingredientes EN UNA SOLA
--      transacción. El rendimiento va en la unidad del insumo que se produce;
--      cada ingrediente, en la unidad base de SU insumo (la etiqueta la pone
--      el servidor). Mismo rol que crear una orden de producción
--      (owner/admin/manager).
--   3. `fn_production_recipe_delete(insumo)`. Las órdenes ya creadas no se
--      tocan: guardaron su propia copia de las cantidades.
--
-- IDEMPOTENTE. Reversa: 20261123_0002_production_recipes_ROLLBACK.sql.
-- =============================================================================

begin;

do $$
begin
  if not exists (
    select 1 from information_schema.columns
     where table_schema = 'public' and table_name = 'recipes'
       and column_name = 'inventory_item_id'
  ) then
    raise exception 'Falta 20260516_0007 (recipes.inventory_item_id): no se aplicó nada.';
  end if;
end $$;

-- 1) Lectura -------------------------------------------------------------------

drop policy if exists "rec_select_production" on public.recipes;
create policy "rec_select_production"
on public.recipes
for select
to authenticated
using (
  recipes.inventory_item_id is not null
  and exists (
    select 1
      from public.inventory_items ii
     where ii.id = recipes.inventory_item_id
       and public.user_has_business_access(auth.uid(), ii.business_id)
  )
);

drop policy if exists "ri_select_production" on public.recipe_ingredients;
create policy "ri_select_production"
on public.recipe_ingredients
for select
to authenticated
using (
  exists (
    select 1
      from public.recipes r
      join public.inventory_items ii on ii.id = r.inventory_item_id
     where r.id = recipe_ingredients.recipe_id
       and public.user_has_business_access(auth.uid(), ii.business_id)
  )
);

-- 2) Guardar -------------------------------------------------------------------

create or replace function public.fn_production_recipe_save(
  p_item_id uuid,
  p_yield numeric,
  p_ingredients jsonb,
  p_instructions text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_business uuid;
  v_role text;
  v_recipe uuid;
  v_n int := 0;
  v_e jsonb;
  v_ing uuid;
  v_qty numeric;
begin
  if p_item_id is null or p_yield is null or p_yield <= 0 then
    raise exception 'PRODUCTION_RECIPE_INVALID: el rendimiento tiene que ser mayor que 0';
  end if;
  if p_ingredients is null or jsonb_typeof(p_ingredients) <> 'array'
     or jsonb_array_length(p_ingredients) = 0 then
    raise exception 'PRODUCTION_RECIPE_INVALID: agrega al menos un ingrediente';
  end if;

  select ii.business_id into v_business
    from public.inventory_items ii
   where ii.id = p_item_id;
  if v_business is null then
    raise exception 'PRODUCTION_RECIPE_INVALID: el insumo que se produce no existe';
  end if;

  -- Desde la app: rol del negocio. Desde el SQL Editor (sin JWT): se permite.
  if auth.uid() is null then
    if coalesce(auth.role(), '') in ('anon', 'authenticated') then
      raise exception 'AUTH_REQUIRED';
    end if;
  else
    v_role := public.user_business_role(auth.uid(), v_business);
    if coalesce(v_role, '') not in ('owner', 'admin', 'manager') then
      raise exception 'INSUFFICIENT_ROLE';
    end if;
  end if;

  for v_e in select value from jsonb_array_elements(p_ingredients) loop
    begin
      v_ing := nullif(v_e ->> 'inventory_item_id', '')::uuid;
      v_qty := (v_e ->> 'quantity')::numeric;
    exception when others then
      raise exception 'PRODUCTION_RECIPE_INVALID: un ingrediente viene mal escrito';
    end;
    if v_ing is null or v_qty is null or v_qty <= 0 then
      raise exception 'PRODUCTION_RECIPE_INVALID: cada ingrediente necesita insumo y cantidad mayor que 0';
    end if;
    if v_ing = p_item_id then
      raise exception 'PRODUCTION_RECIPE_INVALID: un insumo no puede ser ingrediente de sí mismo';
    end if;
    if not exists (
      select 1 from public.inventory_items ii
       where ii.id = v_ing and ii.business_id = v_business
    ) then
      raise exception 'PRODUCTION_RECIPE_INVALID: un ingrediente no es de este negocio';
    end if;
  end loop;

  -- Dos guardados a la vez del mismo insumo: uno espera al otro.
  perform pg_advisory_xact_lock(hashtext('fn_production_recipe_save:' || p_item_id::text));

  select r.id into v_recipe
    from public.recipes r
   where r.inventory_item_id = p_item_id;

  if v_recipe is null then
    insert into public.recipes (inventory_item_id, yield_quantity, instructions)
    values (p_item_id, p_yield, nullif(btrim(coalesce(p_instructions, '')), ''))
    returning id into v_recipe;
  else
    update public.recipes
       set yield_quantity = p_yield,
           instructions = nullif(btrim(coalesce(p_instructions, '')), '')
     where id = v_recipe;
    delete from public.recipe_ingredients where recipe_id = v_recipe;
  end if;

  insert into public.recipe_ingredients (recipe_id, inventory_item_id, quantity, unit)
  select v_recipe,
         ii.id,
         (e.value ->> 'quantity')::numeric,
         coalesce(nullif(btrim(ii.unit), ''), 'unidad')
    from jsonb_array_elements(p_ingredients) with ordinality as e(value, ord)
    join public.inventory_items ii
      on ii.id = (e.value ->> 'inventory_item_id')::uuid
   order by e.ord;
  get diagnostics v_n = row_count;

  return jsonb_build_object(
    'recipe_id', v_recipe,
    'item_id', p_item_id,
    'yield_quantity', p_yield,
    'ingredients', v_n
  );
end;
$$;

-- 3) Borrar --------------------------------------------------------------------

create or replace function public.fn_production_recipe_delete(p_item_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_business uuid;
  v_role text;
  v_n int;
begin
  select ii.business_id into v_business
    from public.inventory_items ii
   where ii.id = p_item_id;
  if v_business is null then
    return false;
  end if;

  if auth.uid() is null then
    if coalesce(auth.role(), '') in ('anon', 'authenticated') then
      raise exception 'AUTH_REQUIRED';
    end if;
  else
    v_role := public.user_business_role(auth.uid(), v_business);
    if coalesce(v_role, '') not in ('owner', 'admin', 'manager') then
      raise exception 'INSUFFICIENT_ROLE';
    end if;
  end if;

  -- recipe_ingredients se van por ON DELETE CASCADE.
  delete from public.recipes where inventory_item_id = p_item_id;
  get diagnostics v_n = row_count;
  return v_n > 0;
end;
$$;

revoke all on function public.fn_production_recipe_save(uuid, numeric, jsonb, text) from public, anon;
revoke all on function public.fn_production_recipe_delete(uuid) from public, anon;
grant execute on function public.fn_production_recipe_save(uuid, numeric, jsonb, text) to authenticated;
grant execute on function public.fn_production_recipe_delete(uuid) to authenticated;

notify pgrst, 'reload schema';

commit;
