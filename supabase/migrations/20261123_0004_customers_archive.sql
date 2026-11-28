-- =============================================================================
-- 20261123_0004 — Eliminar clientes que ya tienen ventas (archivar)
-- =============================================================================
--
-- PROBLEMA. «Eliminar cliente» hacía un DELETE. Un cliente con facturas,
-- créditos, puntos o tarjetas de regalo no se puede borrar (llaves foráneas
-- sin ON DELETE) y el error salía crudo; y uno con órdenes pero sin factura
-- SÍ se borraba, dejando esas órdenes sin cliente (ON DELETE SET NULL). Los
-- duplicados se acumulaban en el cobro y en la lista.
--
-- QUÉ HACE.
--   · `customers.deleted_at` / `deleted_by`: el cliente eliminado se queda en
--     la base (sus ventas, facturas y créditos siguen apuntando a él) pero la
--     app ya no lo lista.
--   · `fn_customer_archive(cliente)`: lo marca eliminado. Mismo permiso que
--     crear/editar clientes. No deja eliminar a quien todavía debe un crédito:
--     la deuda quedaría escondida.
--
-- Para devolver uno por SQL: update public.customers set deleted_at = null,
-- deleted_by = null where id = '…';
--
-- IDEMPOTENTE. Reversa: 20261123_0004_customers_archive_ROLLBACK.sql.
-- =============================================================================

begin;

alter table public.customers
  add column if not exists deleted_at timestamptz,
  add column if not exists deleted_by uuid;

comment on column public.customers.deleted_at is
  'Cliente eliminado desde la app: no se lista, pero su historial sigue. Ver 20261123_0004.';

create index if not exists idx_customers_business_active
  on public.customers (business_id, name)
  where deleted_at is null;

create or replace function public.fn_customer_archive(p_customer_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user     uuid := auth.uid();
  v_customer public.customers;
  v_role     text;
  v_debt     numeric := 0;
  v_count    bigint := 0;
begin
  select * into v_customer from public.customers where id = p_customer_id for update;
  if not found
     or (v_user is not null
         and not public.user_has_business_access(v_user, v_customer.business_id)) then
    raise exception 'CUSTOMER_NOT_FOUND';
  end if;

  if v_user is not null then
    v_role := public.user_business_role(v_user, v_customer.business_id);
    if coalesce(v_role, '') not in ('owner', 'admin')
       and not public.user_has_business_permission(
             v_customer.business_id, 'clientes.crear_editar') then
      raise exception 'CUSTOMER_ARCHIVE_DENIED';
    end if;
  elsif coalesce(auth.role(), '') in ('anon', 'authenticated') then
    raise exception 'AUTH_REQUIRED';
  end if;

  if v_customer.deleted_at is not null then
    return jsonb_build_object('customer_id', p_customer_id, 'already', true);
  end if;

  select coalesce(sum(cc.balance), 0), count(*)
    into v_debt, v_count
    from public.customer_credits cc
   where cc.customer_id = p_customer_id
     and coalesce(cc.status, 'pending') not in ('paid', 'cancelled')
     and coalesce(cc.balance, 0) > 0;
  if v_debt > 0 then
    raise exception 'CUSTOMER_HAS_PENDING_CREDIT: «%» debe % en % crédito(s): cóbralos o cancélalos antes de eliminarlo',
      v_customer.name, round(v_debt, 2)::text, v_count;
  end if;

  update public.customers
     set deleted_at = now(),
         deleted_by = v_user,
         credit_enabled = false
   where id = p_customer_id;

  return jsonb_build_object('customer_id', p_customer_id, 'already', false);
end;
$$;

comment on function public.fn_customer_archive(uuid) is
  'Elimina un cliente de la lista sin borrar su historial (deleted_at). '
  'Bloquea si debe créditos. Ver 20261123_0004.';

revoke all on function public.fn_customer_archive(uuid) from public, anon;
grant execute on function public.fn_customer_archive(uuid) to authenticated;

notify pgrst, 'reload schema';

commit;
