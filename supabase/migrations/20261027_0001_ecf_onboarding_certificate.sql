-- Certificado de la solicitud disponible para firma desde el panel.
-- El bundle .p12 + contraseña se cifra en la Edge Function con AES-256-GCM,
-- ECF_CREDENTIALS_KEY y business_id:ecf-certificate como dato autenticado.
-- RLS sigue sin policies: solo service_role puede leer o escribir la tabla.
begin;

alter table public.ecf_onboarding
  add column if not exists certificate_filename text,
  add column if not exists certificate_updated_at timestamptz,
  add column if not exists certificate_enc text;

alter table public.ecf_onboarding
  drop constraint if exists ecf_onboarding_certificate_sealed,
  add constraint ecf_onboarding_certificate_sealed
    check (certificate_enc is null or certificate_enc like 'v1:%');

comment on column public.ecf_onboarding.certificate_enc is
  'Bundle de certificado digital y contraseña cifrado con AES-256-GCM y '
  'ECF_CREDENTIALS_KEY, AAD business_id:ecf-certificate. Nunca va en status '
  'ni se devuelve al navegador; se abre solo para firmar en el servidor.';
comment on column public.ecf_onboarding.certificate_filename is
  'Nombre del certificado recibido del cliente o cargado por un operador.';
comment on column public.ecf_onboarding.certificate_updated_at is
  'Cuándo se recibió o reemplazó el certificado para firma.';
comment on table public.ecf_onboarding is
  'Avance del alta e-CF. Solo la toca ecf-onboarding con service_role. '
  'La clave OFV y el certificado con su contraseña se guardan cifrados; '
  'los secretos no forman parte del estado que lee el panel.';

commit;
