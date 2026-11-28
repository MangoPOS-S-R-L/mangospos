-- =============================================================================
-- 20261128_0004 — Versiones de prueba: solo las ven los probadores
-- =============================================================================
--
-- POR QUÉ. Decisión del dueño (28-nov): probar cada versión en sus propios
-- equipos antes de que la vea la flota. Hasta hoy, una fila en app_releases
-- la veía TODO equipo de esa plataforma (incluidos los de versiones viejas)
-- en cuanto existía; en Windows y Android, desde la 2.0.32, además la bajan
-- y la instalan.
--
-- QUÉ HACE.
--   · app_releases.channel: 'stable' (todos, como hasta hoy) o 'test'.
--   · app_release_testers: los usuarios que ven las filas 'test'. Privada:
--     solo se llena desde el SQL Editor.
--   · La regla de lectura de app_releases esconde las 'test' a quien no esté
--     en la lista (y a anon, sin sesión). El filtro lo hace la base, así que
--     vale para TODAS las versiones de la app ya instaladas: ninguna cambia
--     su consulta (la más nueva de su plataforma por build).
--
-- PUBLICAR: la fila sale como 'test' (scripts/sign_release.dart y
--   release_macos.sh ya la imprimen así). Probada en tus equipos, pasarla a
--   todos es UNA línea:
--     update public.app_releases set channel = 'stable', published_at = now()
--      where platform = 'macos' and build = 20330;
--
-- La app lee la tabla al abrir, cada 30 min y con «Buscar de nuevo» en
-- Actualizaciones; lo leído queda para el usuario que tenía la sesión en ese
-- momento. Probar con tu usuario en tus equipos.
--
-- IDEMPOTENTE. ROLLBACK: 20261128_0004_app_releases_test_channel_ROLLBACK.sql
-- =============================================================================

begin;

-- ---------------------------------------------------------------------------
-- 1. El canal de cada versión
-- ---------------------------------------------------------------------------

alter table public.app_releases
  add column if not exists channel text not null default 'stable';

alter table public.app_releases
  drop constraint if exists app_releases_channel_valid;
alter table public.app_releases
  add constraint app_releases_channel_valid
  check (channel in ('stable', 'test'));

comment on column public.app_releases.channel is
  'stable = la ven todos; test = solo los usuarios de app_release_testers '
  '(20261128_0004).';

-- ---------------------------------------------------------------------------
-- 2. Quiénes prueban
-- ---------------------------------------------------------------------------

create table if not exists public.app_release_testers (
  user_id  uuid primary key references auth.users (id) on delete cascade,
  note     text,
  added_at timestamptz not null default now()
);

comment on table public.app_release_testers is
  'Usuarios que ven las versiones de prueba de app_releases (channel = test). '
  'Solo se escribe desde el SQL Editor (20261128_0004).';

alter table public.app_release_testers enable row level security;
-- Sin reglas a propósito: ni anon ni authenticated la leen ni la escriben.
revoke all on public.app_release_testers from anon, authenticated;

-- La regla de app_releases no puede leer la lista directamente: anon no
-- tiene permiso sobre ella y la consulta del equipo sin sesión fallaría.
-- Esta función responde solo por el usuario que pregunta.
create or replace function public.is_app_release_tester()
returns boolean
language sql
stable
security definer
set search_path to 'public'
as $$
  select exists (
    select 1 from public.app_release_testers t
     where t.user_id = auth.uid()
  );
$$;

comment on function public.is_app_release_tester() is
  '¿El usuario de la sesión ve las versiones de prueba? (20261128_0004)';

revoke all on function public.is_app_release_tester() from public;
grant execute on function public.is_app_release_tester()
  to anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. Quién ve qué versión
-- ---------------------------------------------------------------------------

drop policy if exists app_releases_read on public.app_releases;
create policy app_releases_read on public.app_releases
  for select to anon, authenticated
  using (
    channel = 'stable'
    or (select public.is_app_release_tester())
  );

notify pgrst, 'reload schema';

commit;

-- =============================================================================
-- VERIFICACIÓN (consulta aparte): canal en la tabla, regla nueva, 0 filas de
-- probadores hasta que agregues el tuyo.
-- =============================================================================
-- select
--   (select column_default from information_schema.columns
--     where table_schema = 'public' and table_name = 'app_releases'
--       and column_name = 'channel') as canal_por_defecto,
--   (select pg_get_expr(p.polqual, p.polrelid) from pg_policy p
--     where p.polrelid = 'public.app_releases'::regclass
--       and p.polname = 'app_releases_read') as regla_lectura,
--   (select count(*) from public.app_release_testers) as probadores;
