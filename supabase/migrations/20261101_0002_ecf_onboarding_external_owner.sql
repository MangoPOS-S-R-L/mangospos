-- =============================================================================
-- 20261101_0002 — Alta e-CF de empresas de OTRAS apps (Busi Pos Web)
-- =============================================================================
--
-- Las empresas de Busi Pos Web (flutter_shop+) pasan por la misma
-- certificación ante la DGII que un negocio de MangoPOS: datos del
-- contribuyente, empresa en Alanube, firma de los XML, sets de pruebas,
-- simulación y representaciones impresas. Esas empresas NO existen en
-- `businesses`: su dueño en esta base es la fila de `external_ecf_requests`
-- que mandó su app.
--
-- `ecf_onboarding` y `ecf_test_set_cases` tienen ahora uno de dos dueños:
--   - business_id          → negocio de MangoPOS (como hasta hoy)
--   - external_request_id  → solicitud de otra app
-- Exactamente uno de los dos (check). `ecf_onboarding` pasa a tener `id`
-- propio como llave; `business_id` sigue siendo único.
--
-- Las secuencias e-NCF y la activación de esas empresas NO viven aquí: las
-- hace el cliente en su app, que es la que emite. MangoPOS no escribe en la
-- base de Busi Pos Web.
--
-- Las dos funciones de reemplazo del set reciben `p_external_request_id`
-- (opcional, al final): la versión anterior de ecf-onboarding, que no lo
-- manda, sigue funcionando.
--
-- Depende de 20260926_0001 (external_ecf_requests) y 20261009_0006.
-- Aplicar ANTES de publicar la versión de ecf-onboarding que la usa.
-- IDEMPOTENTE. Reversa: ..._ROLLBACK.sql.
-- =============================================================================

begin;

-- ── ecf_onboarding ──────────────────────────────────────────────────────────

alter table public.ecf_onboarding
  add column if not exists id uuid not null default gen_random_uuid(),
  add column if not exists external_request_id uuid
    references public.external_ecf_requests(id) on delete cascade;

do $$
begin
  -- La llave era business_id; pasa a `id` para admitir filas sin negocio.
  if exists (
    select 1
    from pg_constraint c
    join pg_attribute a on a.attrelid = c.conrelid and a.attnum = any (c.conkey)
    where c.conrelid = 'public.ecf_onboarding'::regclass
      and c.contype = 'p'
      and a.attname = 'business_id'
  ) then
    alter table public.ecf_onboarding drop constraint ecf_onboarding_pkey;
  end if;
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.ecf_onboarding'::regclass and contype = 'p'
  ) then
    alter table public.ecf_onboarding add constraint ecf_onboarding_pkey primary key (id);
  end if;
end;
$$;

alter table public.ecf_onboarding alter column business_id drop not null;

alter table public.ecf_onboarding
  drop constraint if exists ecf_onboarding_business_id_key,
  add constraint ecf_onboarding_business_id_key unique (business_id),
  drop constraint if exists ecf_onboarding_external_request_id_key,
  add constraint ecf_onboarding_external_request_id_key unique (external_request_id),
  drop constraint if exists ecf_onboarding_one_owner,
  add constraint ecf_onboarding_one_owner
    check (num_nonnulls(business_id, external_request_id) = 1);

comment on column public.ecf_onboarding.external_request_id is
  'Dueño cuando la empresa es de otra app (Busi Pos Web): la solicitud que '
  'llegó a external_ecf_requests. Exactamente uno de business_id y '
  'external_request_id. El certificado se cifra con AAD <dueño>:ecf-certificate.';

-- ── ecf_test_set_cases ──────────────────────────────────────────────────────

alter table public.ecf_test_set_cases
  add column if not exists external_request_id uuid
    references public.external_ecf_requests(id) on delete cascade;

alter table public.ecf_test_set_cases alter column business_id drop not null;

alter table public.ecf_test_set_cases
  drop constraint if exists ecf_test_set_cases_one_owner,
  add constraint ecf_test_set_cases_one_owner
    check (num_nonnulls(business_id, external_request_id) = 1);

-- Las de business_id (20261009_0006) no cubren las filas con business_id null.
create unique index if not exists ecf_test_set_cases_ext_encf_unique
  on public.ecf_test_set_cases (external_request_id, kind, encf)
  where kind <> 'acecf' and external_request_id is not null;
create unique index if not exists ecf_test_set_cases_ext_acecf_unique
  on public.ecf_test_set_cases (external_request_id, kind, coalesce(issuer_rnc, ''), encf)
  where kind = 'acecf' and external_request_id is not null;
create index if not exists ecf_test_set_cases_external_idx
  on public.ecf_test_set_cases (external_request_id, kind, position)
  where external_request_id is not null;

-- ── Reemplazo atómico, con cualquiera de los dos dueños ─────────────────────

drop function if exists public.fn_ecf_replace_test_set_cases(uuid, text, jsonb);
drop function if exists public.fn_ecf_replace_simulation_set(uuid, uuid, jsonb, jsonb, jsonb);

create or replace function public.fn_ecf_replace_test_set_cases(
  p_business_id uuid,
  p_kind text,
  p_cases jsonb,
  p_external_request_id uuid default null
)
returns integer
language plpgsql
set search_path = public
as $$
declare
  v_count integer;
begin
  if num_nonnulls(p_business_id, p_external_request_id) <> 1 or p_kind is null then
    raise exception 'OWNER_AND_KIND_REQUIRED';
  end if;
  if jsonb_typeof(p_cases) is distinct from 'array' then
    raise exception 'CASES_MUST_BE_ARRAY';
  end if;

  delete from public.ecf_test_set_cases
  where kind = p_kind
    and (business_id = p_business_id or external_request_id = p_external_request_id);

  insert into public.ecf_test_set_cases (
    business_id, external_request_id, kind, position, case_id, ecf_type, encf,
    total, via, modifies, fields, summary_fields, issuer_rnc
  )
  select p_business_id, p_external_request_id, p_kind, c.position, c.case_id,
         c.ecf_type, c.encf, c.total, c.via, c.modifies, c.fields,
         c.summary_fields, c.issuer_rnc
  from jsonb_to_recordset(p_cases) as c(
    position integer, case_id text, ecf_type text, encf text, total numeric,
    via text, modifies text, fields jsonb, summary_fields jsonb, issuer_rnc text
  );
  get diagnostics v_count = row_count;

  return v_count;
end;
$$;

create or replace function public.fn_ecf_replace_simulation_set(
  p_business_id uuid,
  p_user_id uuid,
  p_expected_sequences jsonb,
  p_sequences jsonb,
  p_cases jsonb,
  p_external_request_id uuid default null
)
returns timestamptz
language plpgsql
set search_path = public
as $$
declare
  v_id uuid;
  v_current jsonb;
  v_now timestamptz := now();
begin
  if num_nonnulls(p_business_id, p_external_request_id) <> 1 then
    raise exception 'OWNER_REQUIRED';
  end if;

  select id, simulation_sequences into v_id, v_current
  from public.ecf_onboarding
  where business_id = p_business_id or external_request_id = p_external_request_id
  for update;

  if not found then
    raise exception 'ONBOARDING_NOT_FOUND';
  end if;
  if v_current is distinct from coalesce(p_expected_sequences, '{}'::jsonb) then
    raise exception 'SIMULATION_CONFLICT'
      using detail = 'Otra simulación reservó números mientras se armaba esta.';
  end if;

  update public.ecf_onboarding
  set simulation_sequences = p_sequences,
      simulation_set_generated_at = v_now,
      updated_by = p_user_id
  where id = v_id;

  perform public.fn_ecf_replace_test_set_cases(p_business_id, 'sim', p_cases, p_external_request_id);

  return v_now;
end;
$$;

revoke all on function public.fn_ecf_replace_test_set_cases(uuid, text, jsonb, uuid)
  from public, anon, authenticated;
revoke all on function public.fn_ecf_replace_simulation_set(uuid, uuid, jsonb, jsonb, jsonb, uuid)
  from public, anon, authenticated;
grant execute on function public.fn_ecf_replace_test_set_cases(uuid, text, jsonb, uuid) to service_role;
grant execute on function public.fn_ecf_replace_simulation_set(uuid, uuid, jsonb, jsonb, jsonb, uuid) to service_role;

commit;

notify pgrst, 'reload schema';
