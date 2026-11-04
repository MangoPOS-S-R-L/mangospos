-- «Faltan migraciones de ecf_onboarding» al abrir una empresa de Busi Pos Web
-- en el panel: la ecf-onboarding publicada ya busca por external_request_id
-- (20261101_0002). Antes de aplicarla: ¿están sus dependencias? (SOLO LECTURA)
-- Todo debe salir true salvo tiene_20261101_0002 (false = falta aplicarla).
select to_regclass('public.external_ecf_requests') is not null as tiene_20260926_0001,
       to_regprocedure('public.fn_ecf_replace_test_set_cases(uuid,text,jsonb)') is not null
         or to_regprocedure('public.fn_ecf_replace_test_set_cases(uuid,text,jsonb,uuid)') is not null
         as tiene_20261009_0006,
       exists (select 1 from information_schema.columns
                where table_schema = 'public' and table_name = 'ecf_onboarding'
                  and column_name = 'certificate_filename') as tiene_20261027_0001,
       exists (select 1 from information_schema.columns
                where table_schema = 'public' and table_name = 'ecf_onboarding'
                  and column_name = 'external_request_id') as tiene_20261101_0002;
