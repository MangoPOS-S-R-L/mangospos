-- =============================================================================
-- ROLLBACK de 20261101_0002 — vuelve a un solo dueño (business_id)
-- =============================================================================
--
-- BORRA el avance e-CF de las empresas de otras apps (filas con
-- external_request_id): datos capturados, certificado cifrado, sets de
-- pruebas y simulación. Publica antes la versión de ecf-onboarding anterior.
-- =============================================================================

begin;

delete from public.ecf_test_set_cases where external_request_id is not null;
delete from public.ecf_onboarding where external_request_id is not null;

drop function if exists public.fn_ecf_replace_simulation_set(uuid, uuid, jsonb, jsonb, jsonb, uuid);
drop function if exists public.fn_ecf_replace_test_set_cases(uuid, text, jsonb, uuid);

create or replace function public.fn_ecf_replace_test_set_cases(
  p_business_id uuid,
  p_kind text,
  p_cases jsonb
)
returns integer
language plpgsql
set search_path = public
as $$
declare
  v_count integer;
begin
  if p_business_id is null or p_kind is null then
    raise exception 'BUSINESS_AND_KIND_REQUIRED';
  end if;
  if jsonb_typeof(p_cases) is distinct from 'array' then
    raise exception 'CASES_MUST_BE_ARRAY';
  end if;

  delete from public.ecf_test_set_cases
  where business_id = p_business_id
    and kind = p_kind;

  insert into public.ecf_test_set_cases (
    business_id, kind, position, case_id, ecf_type, encf, total, via,
    modifies, fields, summary_fields, issuer_rnc
  )
  select p_business_id, p_kind, c.position, c.case_id, c.ecf_type, c.encf,
         c.total, c.via, c.modifies, c.fields, c.summary_fields, c.issuer_rnc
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
  p_cases jsonb
)
returns timestamptz
language plpgsql
set search_path = public
as $$
declare
  v_current jsonb;
  v_now timestamptz := now();
begin
  select simulation_sequences into v_current
  from public.ecf_onboarding
  where business_id = p_business_id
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
  where business_id = p_business_id;

  perform public.fn_ecf_replace_test_set_cases(p_business_id, 'sim', p_cases);

  return v_now;
end;
$$;

revoke all on function public.fn_ecf_replace_test_set_cases(uuid, text, jsonb)
  from public, anon, authenticated;
revoke all on function public.fn_ecf_replace_simulation_set(uuid, uuid, jsonb, jsonb, jsonb)
  from public, anon, authenticated;
grant execute on function public.fn_ecf_replace_test_set_cases(uuid, text, jsonb) to service_role;
grant execute on function public.fn_ecf_replace_simulation_set(uuid, uuid, jsonb, jsonb, jsonb) to service_role;

drop index if exists public.ecf_test_set_cases_external_idx;
drop index if exists public.ecf_test_set_cases_ext_acecf_unique;
drop index if exists public.ecf_test_set_cases_ext_encf_unique;
alter table public.ecf_test_set_cases drop constraint if exists ecf_test_set_cases_one_owner;
alter table public.ecf_test_set_cases alter column business_id set not null;
alter table public.ecf_test_set_cases drop column if exists external_request_id;

alter table public.ecf_onboarding
  drop constraint if exists ecf_onboarding_one_owner,
  drop constraint if exists ecf_onboarding_external_request_id_key,
  drop constraint if exists ecf_onboarding_pkey;
alter table public.ecf_onboarding alter column business_id set not null;
alter table public.ecf_onboarding
  drop constraint if exists ecf_onboarding_business_id_key,
  add constraint ecf_onboarding_pkey primary key (business_id);
alter table public.ecf_onboarding
  drop column if exists external_request_id,
  drop column if exists id;

commit;

notify pgrst, 'reload schema';
