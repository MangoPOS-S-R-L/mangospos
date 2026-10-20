-- =============================================================================
-- 20261020_0002 — El PIN del supervisor autoriza borrar algo ya enviado (D1)
-- =============================================================================
--
-- EL HUECO:
--   Para quitar de la cuenta algo que ya salió a cocina, la app pide el PIN de
--   un Supervisor/Administrador. Pero fn_delete_item solo mira el permiso
--   ventas.orden.eliminar_item de la CUENTA conectada en el equipo (la del
--   cajero): el PIN no autorizaba nada en el servidor y el borrado se
--   rechazaba con 42501 aunque el supervisor lo hubiera aprobado.
--
-- QUÉ HACE:
--   1. order_item_removal_approvals: aprobaciones de borrado (sin el PIN).
--   2. fn_issue_order_item_removal_approval(p_order_id, p_item_ids, p_pin):
--      valida el PIN aquí (fn_verify_employee_pin + rol owner/admin/manager,
--      igual que 20261005_0003) y devuelve una aprobación para ESOS productos
--      de ESA cuenta, que vence en 2 horas. El PIN no se guarda en ningún
--      lado; en la cola y en order_group_edit_ops solo viaja la aprobación.
--   3. fn_apply_order_edit, rama 'delete': si args.approval_token es una
--      aprobación vigente de ese producto en esa cuenta, lo marca para
--      fn_delete_item (set_config local a la transacción) y lo desmarca al
--      volver. Los cambios de grupo (fn_apply_order_item_group) pasan sus args
--      tal cual a fn_apply_order_edit: no hace falta tocarlos.
--   4. fn_delete_item: si la cuenta no tiene el permiso, acepta el producto
--      marcado por la aprobación.
--   Se editan las funciones EN VIVO (pg_get_functiondef + replace): si no se
--   encuentra el texto esperado, aborta sin cambiar nada.
--
-- NO CAMBIA: quién borra sin PIN, ni lo que no salió a cocina (20261010_0026),
--   ni el candado fiscal de fn_delete_item.
--
-- IDEMPOTENTE. ROLLBACK: 20261020_0002_removal_pin_authorization_ROLLBACK.sql
-- =============================================================================

begin;

do $$
begin
  if to_regprocedure('public.fn_verify_employee_pin(uuid, text)') is null then
    raise exception 'Falta public.fn_verify_employee_pin(uuid, text).';
  end if;
  if to_regprocedure('public.user_business_role(uuid, uuid)') is null then
    raise exception 'Falta public.user_business_role(uuid, uuid).';
  end if;
  if to_regprocedure('public.is_member_of_business(uuid)') is null then
    raise exception 'Falta public.is_member_of_business(uuid).';
  end if;
end $$;

-- 1. Aprobaciones ------------------------------------------------------------
create table if not exists public.order_item_removal_approvals (
  token                   uuid primary key default gen_random_uuid(),
  business_id             uuid not null,
  order_id                uuid not null,
  item_ids                uuid[] not null,
  approved_by_employee_id uuid,
  approved_by_user_id     uuid,
  requested_by            uuid,
  created_at              timestamptz not null default now(),
  expires_at              timestamptz not null default now() + interval '2 hours'
);
create index if not exists order_item_removal_approvals_order_idx
  on public.order_item_removal_approvals (order_id);
-- Solo por las funciones de abajo (security definer).
alter table public.order_item_removal_approvals enable row level security;
revoke all on public.order_item_removal_approvals from public, anon, authenticated;

-- 2. Emitir la aprobación con el PIN ----------------------------------------
create or replace function public.fn_issue_order_item_removal_approval(
  p_order_id     uuid,
  p_item_ids     uuid[],
  p_approver_pin text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid       uuid := auth.uid();
  v_business  uuid;
  v_wanted    integer;
  v_found     integer;
  v_approver  jsonb;
  v_employee  uuid;
  v_user      uuid;
  v_role      text;
  v_token     uuid;
  v_name      text;
begin
  if v_uid is null then
    return jsonb_build_object('approved', false, 'error_code', 'UNAUTHENTICATED');
  end if;
  if p_order_id is null
     or coalesce(array_length(p_item_ids, 1), 0) = 0
     or p_approver_pin is null or btrim(p_approver_pin) = '' then
    return jsonb_build_object('approved', false, 'error_code', 'APPROVAL_REQUIRED');
  end if;

  select coalesce(ts.business_id, z.business_id)
    into v_business
    from public.orders o
    join public.table_sessions ts on ts.id = o.session_id
    left join public.dining_tables dt on dt.id = ts.table_id
    left join public.zones z on z.id = dt.zone_id
   where o.id = p_order_id;
  if v_business is null
     or not coalesce(public.is_member_of_business(v_business), false) then
    return jsonb_build_object('approved', false, 'error_code', 'ORDER_NOT_FOUND');
  end if;

  -- Todos los productos tienen que ser de esa cuenta.
  select count(distinct x) into v_wanted from unnest(p_item_ids) x;
  select count(*) into v_found
    from public.order_items
   where order_id = p_order_id
     and id = any (p_item_ids);
  if v_found <> v_wanted then
    return jsonb_build_object('approved', false, 'error_code', 'ITEM_NOT_IN_ORDER');
  end if;

  -- El PIN se valida aquí, no se le cree a la app (como 20261005_0003).
  v_approver := public.fn_verify_employee_pin(v_business, btrim(p_approver_pin));
  v_employee := nullif(v_approver ->> 'employee_id', '')::uuid;
  v_user := nullif(v_approver ->> 'user_id', '')::uuid;
  if v_user is not null then
    v_role := public.user_business_role(v_user, v_business);
  end if;
  if v_employee is null
     or v_role is null
     or v_role not in ('owner', 'admin', 'manager') then
    return jsonb_build_object('approved', false,
      'error_code', 'APPROVAL_DENIED',
      'error', 'PIN inválido o sin jerarquía de Supervisor/Administrador.');
  end if;

  insert into public.order_item_removal_approvals (
    business_id, order_id, item_ids, approved_by_employee_id,
    approved_by_user_id, requested_by
  )
  values (v_business, p_order_id, p_item_ids, v_employee, v_user, v_uid)
  returning token into v_token;

  select nullif(btrim(concat_ws(' ', e.first_name, e.last_name)), '')
    into v_name
    from public.employees e
   where e.id = v_employee;

  return jsonb_build_object('approved', true, 'token', v_token,
    'approver_employee_id', v_employee, 'approver_name', v_name);
end;
$$;

revoke all on function public.fn_issue_order_item_removal_approval(uuid, uuid[], text)
  from public, anon;
grant execute on function public.fn_issue_order_item_removal_approval(uuid, uuid[], text)
  to authenticated, service_role;

-- 3. fn_apply_order_edit: la aprobación marca el producto para fn_delete_item --
do $$
declare
  s text;
  needle constant text := 'perform public.fn_delete_item(p_target_id);';
begin
  s := pg_get_functiondef(
    'public.fn_apply_order_edit(uuid,uuid,text,uuid,bigint,jsonb,jsonb,boolean)'::regprocedure);
  if position('mangopos.removal_approved_item' in s) > 0 then
    raise notice 'fn_apply_order_edit ya acepta la aprobación: no se toca.';
    return;
  end if;
  if (length(s) - length(replace(s, needle, ''))) / length(needle) <> 1
     or position('v_args' in s) = 0
     or position('p_order_id' in s) = 0 then
    raise exception
      'fn_apply_order_edit en vivo no es la esperada (una llamada a fn_delete_item, v_args). No se cambió nada.';
  end if;
  s := replace(s, needle, $patch$-- 20261020_0002 (D1): borrar algo ya enviado con el PIN de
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
            perform set_config('mangopos.removal_approved_item', '', true);$patch$);
  execute s;
end $$;

-- 4. fn_delete_item: acepta el producto aprobado -----------------------------
do $$
declare
  s text;
  needle constant text := 'if not v_allowed then';
begin
  s := pg_get_functiondef('public.fn_delete_item(uuid)'::regprocedure);
  if position('mangopos.removal_approved_item' in s) > 0 then
    raise notice 'fn_delete_item ya acepta la aprobación: no se toca.';
    return;
  end if;
  if (length(s) - length(replace(s, needle, ''))) / length(needle) <> 1
     or position('p_item_id' in s) = 0
     or position('ventas.orden.eliminar_item' in s) = 0 then
    raise exception
      'fn_delete_item en vivo no es la esperada (un «if not v_allowed then»). No se cambió nada.';
  end if;
  s := replace(s, needle, $patch$if not v_allowed then
      -- 20261020_0002 (D1): o lo autorizó con su PIN un supervisor
      -- (aprobación validada por fn_apply_order_edit en esta transacción).
      v_allowed := coalesce(
        current_setting('mangopos.removal_approved_item', true), ''
      ) = p_item_id::text;
    end if;
    if not v_allowed then$patch$);
  execute s;
end $$;

commit;

-- Sin esto la app no ve la función nueva (PGRST202) hasta que se reinicie el
-- servidor de la API, y el retiro sigue sin aprobación.
notify pgrst, 'reload schema';
