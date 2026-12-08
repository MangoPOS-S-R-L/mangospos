-- ===========================================================================
-- 20261207_0001 — Pausar el cobro automático de un negocio
--
-- POR QUÉ
-- Migración de clientes desde el sistema anterior: hay negocios con la tarjeta
-- ya registrada aquí que todavía pagan en el sistema viejo. Si el cron les
-- cobra también, el cargo sale doble. Suspender o cancelar la suscripción no
-- sirve: bloquea el POS (20260825_0001).
--
-- QUÉ
--   · memberships.auto_charge_paused_at: con valor, NADA de este sistema cobra
--     la mensualidad a la tarjeta de ese negocio. La tarjeta queda guardada y
--     el acceso al POS no cambia. Se lee en la membresía ancla.
--   · El cron (fn_azul_run_due_charges) no encola a los pausados.
--   · Segunda barrera en las Edge Functions: azul-charge-subscription responde
--     422 auto_charge_paused sin tocar Azul (cubre un cobro ya encolado y el
--     "Pagar sistema" del POS, que delega en ella); azul-charge-now responde
--     409 con un mensaje para el dueño.
--   · La pausa y la reanudación las hace la consola operadora
--     (admin_set_auto_charge_pause, mangopos_administrador 0055), con razón
--     obligatoria en noc_audit_log. La razón NO va en memberships: la app del
--     cliente lee esa fila.
--
-- La función del cron es la de 20260915_0007 más el filtro de la pausa.
--
-- ORDEN DE DESPLIEGUE: esta migración ANTES de desplegar azul-charge-subscription
-- y azul-charge-now. Las funciones nuevas leen la columna: sin ella fallan con
-- db_error y no cobra nadie.
-- DEPENDE de 20260915_0007. Idempotente.
-- Rollback: 20261207_0001_auto_charge_pause_ROLLBACK.sql
-- ===========================================================================

begin;

do $$
begin
  if to_regprocedure('public.subscription_effective_price_cents(uuid,date)') is null then
    raise exception
      'Falta 20260915_0006_subscription_price_override.sql. Aplicarla antes que 20261207_0001.';
  end if;
end $$;

alter table public.memberships
  add column if not exists auto_charge_paused_at timestamptz;

comment on column public.memberships.auto_charge_paused_at is
  'Con valor: el cobro automático (cron, Pagar sistema) no cobra a la tarjeta de este negocio. Solo en la membresía ancla. Lo pone y quita la consola operadora; la razón está en noc_audit_log.';

create or replace function private.fn_azul_run_due_charges()
returns integer
language plpgsql
security definer
set search_path = public, private
as $$
declare
  v_cfg private.azul_cron_config%rowtype;
  v_count int := 0;
  r record;
begin
  if not exists (select 1 from pg_extension where extname = 'pg_net') then
    raise notice 'pg_net no disponible; el cron de cobro no puede invocar la Edge Function.';
    return 0;
  end if;

  select * into v_cfg from private.azul_cron_config where id = true;
  if not found then
    raise notice 'private.azul_cron_config sin configurar; el cron de cobro no hace nada.';
    return 0;
  end if;

  for r in
    select m.id as membership_id,
           coalesce(m.current_attempt_number, 0) + 1 as attempt_number,
           coalesce(m.next_billing_date, current_date)::text as billing_period_start
    from public.memberships m
    where m.is_billing_anchor = true
      and m.billing_status in ('active', 'past_due')
      and m.next_billing_date is not null
      and m.next_billing_date <= current_date
      and m.plan_id is not null
      and coalesce(m.current_attempt_number, 0) < 3
      -- Pausado por la consola (migración de clientes que pagan en otro lado).
      and m.auto_charge_paused_at is null
      and exists (
        select 1 from public.azul_payment_methods pm
        where pm.business_id = m.business_id
          and pm.is_default = true
          and pm.status = 'verified'
      )
      -- Nada que cobrar: precio efectivo 0 (o sin precio resoluble) para el
      -- período que se cobraría. Sin esto, Azul rechazaba una venta de RD$0
      -- todos los días.
      and coalesce(
            public.subscription_effective_price_cents(
              m.id, coalesce(m.next_billing_date, current_date)
            ),
            0
          ) > 0
  loop
    perform net.http_post(
      url := rtrim(v_cfg.functions_base_url, '/') || '/azul-charge-subscription',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'Authorization', 'Bearer ' || v_cfg.service_role_key
      ),
      body := jsonb_build_object(
        'membership_id', r.membership_id,
        'attempt_number', r.attempt_number,
        'billing_period_start', r.billing_period_start
      )
    );
    v_count := v_count + 1;
  end loop;

  return v_count;
end;
$$;

alter function private.fn_azul_run_due_charges() owner to postgres;

commit;
