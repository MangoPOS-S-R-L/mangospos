-- Columnas que lee la ecf-onboarding publicada (ONBOARDING_COLUMNS y los dueños
-- business_id / external_request_id) que NO existen en ecf_onboarding.
-- 0 filas = no falta ninguna. (SOLO LECTURA)
select c.col as columna_que_falta
  from unnest(array[
    'business_id', 'external_request_id', 'id', 'rnc', 'legal_name', 'trade_name',
    'fiscal_address', 'province', 'municipality', 'email', 'alanube_company_id',
    'company_linked_via', 'company_linked_at', 'postulation_signed_at',
    'declaration_signed_at', 'roles_signed_at', 'dgii_authorized_at', 'requested_at',
    'contact_name', 'contact_phone', 'already_authorized', 'phone', 'legal_rep_name',
    'branches', 'ecf_types', 'ofv_user', 'ofv_password_updated_at',
    'certificate_filename', 'certificate_updated_at', 'test_set_filename',
    'test_set_loaded_at', 'approval_set_filename', 'approval_set_loaded_at',
    'simulation_set_generated_at', 'simulation_sequences',
    'dgii_test_token_expires_at', 'created_at', 'updated_at'
  ]) as c(col)
 where not exists (
         select 1 from information_schema.columns ic
          where ic.table_schema = 'public' and ic.table_name = 'ecf_onboarding'
            and ic.column_name = c.col)
 order by 1;
