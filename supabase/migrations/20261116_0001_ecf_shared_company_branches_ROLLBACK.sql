-- Reversa de 20261116_0001_ecf_shared_company_branches.sql: quita el candado de
-- rangos e-NCF entre sucursales y vuelve a poner UNIQUE en alanube_company_id.
--
-- OJO: si ya hay sucursales compartiendo empresa, volver a poner el UNIQUE
-- falla (23505) y no se deshace nada. Primero desvincular una de las dos.

begin;

drop trigger if exists tg_ncf_sequences_e_branch_overlap on public.ncf_sequences;
drop function if exists public.fn_ncf_sequences_e_branch_overlap();

drop index if exists public.idx_business_alanube_settings_company;
drop index if exists public.idx_ecf_onboarding_company;

do $$
begin
  if not exists (select 1 from pg_constraint
                 where conname = 'business_alanube_settings_alanube_company_id_key') then
    alter table public.business_alanube_settings
      add constraint business_alanube_settings_alanube_company_id_key unique (alanube_company_id);
  end if;
  if not exists (select 1 from pg_constraint
                 where conname = 'ecf_onboarding_alanube_company_id_key') then
    alter table public.ecf_onboarding
      add constraint ecf_onboarding_alanube_company_id_key unique (alanube_company_id);
  end if;
end $$;

commit;
