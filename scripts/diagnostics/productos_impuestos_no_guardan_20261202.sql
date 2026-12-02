-- =============================================================================
-- «Actualizamos un producto con los impuestos y al cargar de nuevo vuelve sin
-- impuestos» (02-dic). SOLO LECTURA.
--
-- Hipótesis: quien edita no es owner/admin en user_businesses. Las policies
-- menu_items_write y menu_item_taxes_write solo dejan a owner/admin; a otro
-- rol el UPDATE le responde 0 filas SIN error y el insert de impuestos falla
-- con 42501, pero la app cerraba el diálogo sin esperar y nadie veía el error.
--
-- Cambia SOLO el nombre del negocio en la línea marcada (ilike).
-- Una fila por usuario del negocio. Las 2 últimas columnas son las policies
-- VIVAS (por si la BD diverge del repo) y se repiten en todas las filas.
-- =============================================================================
with negocio as (
  select b.id, b.business_name, b.owner_id
    from public.businesses b
   where b.business_name ilike '%NOMBRE DEL NEGOCIO%'   -- <<< CAMBIAR
),
gente as (
  select n.id as business_id, n.business_name, ub.user_id, ub.role as rol_user_businesses
    from negocio n
    join public.user_businesses ub on ub.business_id = n.id
  union
  -- Dueño por businesses.owner_id aunque no tenga fila en user_businesses.
  select n.id, n.business_name, n.owner_id, null
    from negocio n
   where n.owner_id is not null
     and not exists (select 1 from public.user_businesses ub
                      where ub.business_id = n.id and ub.user_id = n.owner_id)
),
policies as (
  select string_agg(format('%s/%s: %s', p.tablename, p.policyname,
                           coalesce(p.with_check, p.qual)), E'\n'
                    order by p.tablename, p.policyname) as texto
    from pg_policies p
   where p.schemaname = 'public'
     and p.tablename in ('menu_items', 'menu_item_taxes')
     and p.cmd in ('ALL', 'UPDATE', 'INSERT')
)
select
  g.business_name                                         as negocio,
  g.business_id,
  u.email,
  u.last_sign_in_at                                       as ultimo_ingreso,
  g.rol_user_businesses,
  public.user_business_role(g.user_id, g.business_id)     as rol_efectivo,
  -- menu_items_write (repo): fila en user_businesses con owner/admin.
  coalesce(g.rol_user_businesses in ('owner', 'admin'), false)
                                                          as puede_editar_producto,
  -- menu_item_taxes_write (repo): user_business_role owner/admin.
  coalesce(public.user_business_role(g.user_id, g.business_id) in ('owner', 'admin'), false)
                                                          as puede_guardar_impuestos,
  (select count(*) from public.menu_items mi
    where mi.business_id = g.business_id and mi.is_active
      and not exists (select 1 from public.menu_item_taxes mit where mit.item_id = mi.id))
                                                          as productos_activos_sin_impuesto,
  (select count(*) from public.menu_items mi
    where mi.business_id = g.business_id and mi.is_active)
                                                          as productos_activos,
  (select p.texto from policies p)                        as policies_vivas
from gente g
left join auth.users u on u.id = g.user_id
order by g.business_name, puede_editar_producto, u.email;
