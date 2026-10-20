-- ROLLBACK de 20261020_0002: quita lo que agregó a fn_apply_order_edit y a
-- fn_delete_item (sus cuerpos vuelven a ser los de antes), la función que
-- emite aprobaciones y su tabla.
begin;

do $$
declare
  s text;
  patched constant text := $patch$-- 20261020_0002 (D1): borrar algo ya enviado con el PIN de
            -- un supervisor (aprobación vigente de ESTE producto en ESTA cuenta).
            if coalesce(v_args ->> 'approval_token', '') <> ''
               and exists (
                 select 1
                   from public.order_item_removal_approvals ap
                  where ap.token::text = v_args ->> 'approval_token'
                    and ap.order_id = p_order_id
                    and p_target_id = any (ap.item_ids)
                    and ap.expires_at > now()) then
              perform set_config('mangopos.removal_approved_item', p_target_id::text, true);
            end if;
            perform public.fn_delete_item(p_target_id);
            perform set_config('mangopos.removal_approved_item', '', true);$patch$;
begin
  s := pg_get_functiondef(
    'public.fn_apply_order_edit(uuid,uuid,text,uuid,bigint,jsonb,jsonb,boolean)'::regprocedure);
  if position(patched in s) = 0 then
    raise notice 'fn_apply_order_edit no tiene lo de 20261020_0002: no se toca.';
  else
    execute replace(s, patched, 'perform public.fn_delete_item(p_target_id);');
  end if;
end $$;

do $$
declare
  s text;
  patched constant text := $patch$if not v_allowed then
      -- 20261020_0002 (D1): o lo autorizó con su PIN un supervisor
      -- (aprobación validada por fn_apply_order_edit en esta transacción).
      v_allowed := coalesce(
        current_setting('mangopos.removal_approved_item', true), ''
      ) = p_item_id::text;
    end if;
    if not v_allowed then$patch$;
begin
  s := pg_get_functiondef('public.fn_delete_item(uuid)'::regprocedure);
  if position(patched in s) = 0 then
    raise notice 'fn_delete_item no tiene lo de 20261020_0002: no se toca.';
  else
    execute replace(s, patched, 'if not v_allowed then');
  end if;
end $$;

drop function if exists public.fn_issue_order_item_removal_approval(uuid, uuid[], text);
drop table if exists public.order_item_removal_approvals;

commit;
