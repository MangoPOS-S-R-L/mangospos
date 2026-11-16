-- LA COCINA MEXICANA AUTENTICA — AGORA SANTIAGO CENTER: la postulación e-CF se
-- cargó con el RNC 133261682 (error de dedo); el correcto es 133788993
-- (dueño, 16-nov-2026). El RNC ya se corrigió en Alanube (empresa
-- 01M7JG8EEE2ZSSRCX4QMFFCP7D). Aquí se corrige en MangoPOS.
--
-- ESCRIBE en prod. Pegar completo en el SQL Editor; la tabla que sale es el
-- estado final. Correrlo dos veces no cambia nada.
--
--   1) ecf_onboarding.rnc → 133788993.
--   2) Lo que se armó con el RNC viejo vuelve a «por hacer»:
--      · postulación firmada (el XML firmado lleva el RNC adentro) → hay que
--        firmarla de nuevo en el panel y subirla en la Oficina Virtual del
--        RNC correcto;
--      · los 11 casos de la simulación (4 ya rebotaron en la DGII) se borran y
--        su numeración vuelve a empezar: la DGII cuenta los e-NCF por RNC;
--      · el token de pruebas de la DGII se olvida (se pide otro solo).
--   3) fiscal_settings de Agora: si tuviera el RNC viejo se corrige. Hoy está
--      vacío: lo llena «Sincronizar con la POS» del panel (paso 1).
--
-- No toca la empresa de Alanube, el certificado, los datos de contacto ni a
-- Los Jardines / REAL FOOD PARK / FOODTROPOLIS.

do $$
declare
  v_old text := '133261682';
  v_new text := '133788993';
  v_biz uuid;
  v_rnc text;
  v_cases int;
begin
  -- Exactamente un negocio (si no, STRICT aborta todo).
  select b.id into strict v_biz
  from public.businesses b
  where b.business_name ilike '%COCINA MEXICANA%'
    and b.branch_name ilike '%AGORA%';

  select regexp_replace(coalesce(o.rnc, ''), '\D', '', 'g') into strict v_rnc
  from public.ecf_onboarding o
  where o.business_id = v_biz;

  if v_rnc not in (v_old, v_new) then
    raise exception 'El borrador de Agora tiene el RNC % (ni el viejo ni el nuevo): revisar a mano.', v_rnc;
  end if;

  select count(*) into v_cases
  from public.ecf_test_set_cases c
  where c.business_id = v_biz and c.fields::text like '%' || v_old || '%';

  if v_rnc = v_new and v_cases = 0 then
    raise notice 'Agora ya estaba corregida: no se cambió nada.';
    return;
  end if;

  update public.ecf_onboarding
     set rnc = v_new,
         postulation_signed_at = null,
         simulation_set_generated_at = null,
         simulation_sequences = '{}'::jsonb,
         dgii_test_token_enc = null,
         dgii_test_token_expires_at = null,
         updated_at = now()
   where business_id = v_biz;

  -- Todo el set se armó con el RNC viejo (hoy solo hay simulación).
  delete from public.ecf_test_set_cases where business_id = v_biz;
  update public.ecf_onboarding
     set test_set_filename = null, test_set_loaded_at = null,
         approval_set_filename = null, approval_set_loaded_at = null
   where business_id = v_biz;

  update public.fiscal_settings
     set rnc = v_new
   where business_id = v_biz
     and regexp_replace(coalesce(rnc, ''), '\D', '', 'g') = v_old;

  raise notice 'Agora: RNC % → %; postulación y simulación por rehacer.', v_old, v_new;
end $$;

select o.rnc as rnc_borrador,
       o.legal_name as razon_social,
       o.alanube_company_id as empresa_alanube,
       coalesce(to_char(o.postulation_signed_at, 'DD/MM/YY'), 'por firmar') as postulacion,
       coalesce(to_char(o.simulation_set_generated_at, 'DD/MM/YY'), 'por generar') as simulacion,
       (select count(*) from public.ecf_test_set_cases c where c.business_id = o.business_id) as casos,
       (o.dgii_test_token_expires_at is null) as token_dgii_olvidado,
       coalesce((select f.rnc from public.fiscal_settings f where f.business_id = o.business_id), '— (falta Sincronizar)') as rnc_pos
from public.ecf_onboarding o
join public.businesses b on b.id = o.business_id
where b.business_name ilike '%COCINA MEXICANA%'
  and b.branch_name ilike '%AGORA%';
