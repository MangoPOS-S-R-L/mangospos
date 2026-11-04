-- =============================================================================
-- 20261101_0001 — El dueño/administrador del negocio puede quitar lo enviado
-- =============================================================================
--
-- PROBLEMA (video 31-oct, Maricela's Restaurant 1971ae49, mesa TE0117). La
-- dueña toca Eliminar sobre COSTILLA BBQ (ya enviada a cocina), escoge el
-- motivo y QUITAR PRODUCTO: el producto sigue en la cuenta. Terminaron
-- anulando la cuenta entera (7a2abcb0, RD$9,541.70) y marcándola de nuevo en
-- TE0102.
--   * fn_delete_item exige `ventas.orden.eliminar_item` a quien está logueado
--     y lo saca de fn_user_effective_permissions, que SOLO mira user_roles +
--     user_permission_overrides.
--   * El registro de la app (register_step2_viewmodel) crea el negocio y la
--     membresía owner directo, sin fn_seed_business_rbac_defaults: el negocio
--     queda sin roles de sistema y el dueño sin user_roles. Para el servidor
--     el dueño no tiene NINGÚN permiso → 42501 al quitar lo enviado.
--   * La app (session_controller._loadEffectivePermissions) le da TODO a
--     owner/admin por la membresía, así que no pide PIN y el rechazo no se
--     veía (arreglado aparte en product_detail_modal).
--   Al 01-nov: 23 negocios con el dueño en esa situación, todos sin roles de
--   sistema (review_miembros_sin_roles_20261101.sql).
--
-- QUÉ CAMBIA (solo fn_delete_item; el resto del cuerpo queda textual): si la
-- cuenta conectada no tiene el permiso por roles, pero su membresía del
-- negocio es owner/admin (mismas palabras que normalizeBusinessRole de la
-- app: owner, admin, administrador), puede quitar lo enviado. Es la misma
-- regla que ya aplica la app. Va ANTES de la aprobación por PIN (D1,
-- 20261020_0002), que sigue igual para los demás.
--
-- No toca: el candado fiscal (MP404), lo no enviado (0026), la aprobación por
-- PIN, fn_user_effective_permissions, roles ni permisos.
--
-- SEGURIDAD: se niega a correr si fn_delete_item en vivo no trae exactamente
-- un «where p.code = 'ventas.orden.eliminar_item';» (la lectura del permiso).
-- Re-ejecutar no hace nada.
-- ROLLBACK: 20261101_0001_owner_admin_delete_sent_items_ROLLBACK.sql
-- =============================================================================

begin;

do $$
declare
  s text;
  needle constant text := 'where p.code = ''ventas.orden.eliminar_item'';';
begin
  s := pg_get_functiondef('public.fn_delete_item(uuid)'::regprocedure);
  if position('20261101_0001' in s) > 0 then
    raise notice 'fn_delete_item ya deja quitar al dueño/administrador: no se toca.';
    return;
  end if;
  if (length(s) - length(replace(s, needle, ''))) / length(needle) <> 1
     or position('into v_allowed' in s) = 0
     or position('v_business_id' in s) = 0 then
    raise exception
      'fn_delete_item en vivo no es la esperada (una lectura de ventas.orden.eliminar_item into v_allowed). No se cambió nada.';
  end if;
  s := replace(s, needle, needle || $patch$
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
    end if;$patch$);
  execute s;
end $$;

commit;
