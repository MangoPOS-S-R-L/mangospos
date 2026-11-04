-- ROLLBACK de 20261101_0001: fn_delete_item vuelve a exigir el permiso por
-- roles (o la aprobación por PIN) también al dueño/administrador sin roles.
-- Quita SOLO el bloque que agregó 20261101_0001; el resto queda textual.

begin;

do $$
declare
  s text;
  needle constant text := 'where p.code = ''ventas.orden.eliminar_item'';';
  block constant text := $patch$
    -- 20261101_0001: el dueño/administrador del negocio puede, aunque no
    -- tenga roles asignados (la app ya lo trata así por la membresía).
    if not coalesce(v_allowed, false) then
      v_allowed := exists (
        select 1
          from public.user_businesses ub
         where ub.user_id = auth.uid()
           and ub.business_id = v_business_id
           and lower(trim(ub.role)) in ('owner', 'admin', 'administrador')
      );
    end if;$patch$;
begin
  s := pg_get_functiondef('public.fn_delete_item(uuid)'::regprocedure);
  if position('20261101_0001' in s) = 0 then
    raise notice 'fn_delete_item no tiene 20261101_0001: no se toca.';
    return;
  end if;
  if position(needle || block in s) = 0 then
    raise exception
      'El bloque de 20261101_0001 en fn_delete_item no está como se agregó. No se cambió nada.';
  end if;
  s := replace(s, needle || block, needle);
  execute s;
end $$;

commit;
