-- Reversa de 20261123_0002_production_recipes.sql. Las recetas de producción
-- que se hayan creado se QUEDAN (son datos); solo deja de poder verlas y
-- editarlas la app.
begin;

drop function if exists public.fn_production_recipe_save(uuid, numeric, jsonb, text);
drop function if exists public.fn_production_recipe_delete(uuid);
drop policy if exists "ri_select_production" on public.recipe_ingredients;
drop policy if exists "rec_select_production" on public.recipes;

notify pgrst, 'reload schema';

commit;
