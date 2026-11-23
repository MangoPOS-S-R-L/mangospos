-- =============================================================================
-- LA COCINA MEXICANA DE ADRIANA (b0bd6f20) — encender la NOTA DE VENTA a mano
-- · 22-nov-2026
-- =============================================================================
-- La POS 2.0.30 ya no tiene el switch: se movió al dashboard, y esa versión
-- del dashboard todavía no salió. Esto hace lo mismo que el botón del
-- dashboard (SalesNoteSettingsService.save): business_settings.sales_note_enabled
-- = true y el prefijo (NV- si no tiene).
--
-- En la 2.0.30 la nota es una ELECCIÓN MANUAL del cajero: el cobro arranca en
-- factura, y la nota solo sale para consumidor final pagado todo en efectivo.
-- No consume NCF ni e-NCF y no va al 607. Sí entra a caja y al inventario.
--
-- QUÉ MÁS HACE:
--   · sales_note_default = false (la POS vieja lo usaba para preseleccionar).
--   · Si el ciclo de 20261008_0002 sigue vivo (20261116_0002 sin aplicar),
--     sube SOLO para este negocio sales_note_limit al máximo. Si no, a la
--     4ª nota seguida el servidor rechaza el cobro con
--     SALES_NOTE_LIMIT_REQUIRES_INVOICE o la convierte en factura.
--
-- GUARDAS (aborta sin escribir nada):
--   · el ID no existe o el negocio no se llama «...mexicana...»;
--   · falta la migración de la nota de venta (20260910_0001);
--   · algún equipo del negocio, activo en los últimos 30 días, tiene una POS
--     anterior a la 2.0.30 (build 20300) o sin versión. La POS vieja
--     PRESELECCIONA la nota en cada cobro en efectivo: hay que actualizarla
--     antes. Si el equipo ya no se usa, ciérralo desde Dispositivos o pon
--     v_ignorar_equipos_viejos := true.
--
-- Se puede correr dos veces. Deshacer: apagar el switch desde el dashboard
-- cuando salga, o el UPDATE del final de este archivo (comentado).
-- Pegar COMPLETO en el SQL Editor. La tabla del final es el reporte.
-- Después: cerrar y abrir la app en cada caja para que lea el ajuste.
-- =============================================================================

create temp table if not exists _nv_equipos (detalle text);
truncate _nv_equipos;

begin;

do $$
declare
  v_business uuid := 'b0bd6f20-850c-4e9a-85ae-4cd619e1a0ee';
  v_ignorar_equipos_viejos boolean := false;

  v_nombre text;
  v_viejos text;
  v_ciclo  boolean;
  v_n      int;
begin
  -- ── Guardas ────────────────────────────────────────────────────────────────
  select b.business_name into v_nombre
  from public.businesses b where b.id = v_business;
  if v_nombre is null then
    raise exception 'No existe el negocio %. No se hace nada.', v_business;
  end if;
  if v_nombre not ilike '%mexicana%' then
    raise exception 'El negocio % se llama «%», no La Cocina Mexicana. No se hace nada.', v_business, v_nombre;
  end if;

  if not exists (select 1 from information_schema.columns
                 where table_schema = 'public' and table_name = 'business_settings'
                   and column_name = 'sales_note_enabled')
     or to_regclass('public.sales_notes') is null then
    raise exception 'Falta la migración 20260910_0001 (nota de venta). No se hace nada.';
  end if;

  if to_regclass('public.device_sessions') is null then
    insert into _nv_equipos values ('(sin device_sessions: no se pudo ver la versión)');
    if not v_ignorar_equipos_viejos then
      raise exception 'No existe device_sessions: no puedo ver la versión de los equipos. Confirma que todos tienen la 2.0.30 y pon v_ignorar_equipos_viejos := true.';
    end if;
  else
    execute $q$
      insert into _nv_equipos
      select format('%s · %s · visto %s',
                    coalesce(nullif(s.device_name, ''), s.platform, 'sin nombre'),
                    coalesce(s.app_version, 'sin versión'),
                    to_char(s.last_seen_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI'))
      from public.device_sessions s
      where s.business_id = $1
        and s.revoked_at is null and s.end_reason is null
        and s.last_seen_at >= now() - interval '30 days'
      order by s.last_seen_at desc
    $q$ using v_business;

    execute $q$
    select string_agg(format('%s (%s, visto %s)',
                             coalesce(nullif(s.device_name, ''), s.platform, 'sin nombre'),
                             coalesce(s.app_version, 'sin versión'),
                             to_char(s.last_seen_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI')),
                      ' · ' order by s.last_seen_at desc)
    from public.device_sessions s
    where s.business_id = $1
      and s.revoked_at is null
      and s.end_reason is null
      and s.last_seen_at >= now() - interval '30 days'
      and case
            when s.app_version ~ '\+\d+$'
              then substring(s.app_version from '\+(\d+)$')::int < 20300
            when s.app_version ~ '^\d+\.\d+\.\d+'
              then string_to_array(substring(s.app_version from '^(\d+\.\d+\.\d+)'), '.')::int[]
                   < array[2, 0, 30]
            else true
          end
    $q$ into v_viejos using v_business;
    if v_viejos is not null and not v_ignorar_equipos_viejos then
      raise exception 'Equipos con POS anterior a la 2.0.30: %. Actualízalos (la POS vieja preselecciona la nota en cada cobro en efectivo) o pon v_ignorar_equipos_viejos := true si ya no se usan.', v_viejos;
    end if;
  end if;

  -- ── Encender (igual que el dashboard) ─────────────────────────────────────
  insert into public.business_settings (business_id, sales_note_enabled, sales_note_prefix)
  values (v_business, true, 'NV-')
  on conflict (business_id) do update
    set sales_note_enabled = true,
        sales_note_prefix  = coalesce(nullif(btrim(public.business_settings.sales_note_prefix), ''), 'NV-');

  update public.business_settings
  set sales_note_default = false
  where business_id = v_business and sales_note_default is distinct from false;

  -- ── Sin tope si el ciclo viejo sigue vivo ─────────────────────────────────
  v_ciclo := exists (select 1 from pg_trigger
                     where tgname = 'trg_account_sales_note_cycle' and not tgisinternal);
  if v_ciclo then
    update public.business_settings
    set sales_note_limit = 2147483647
    where business_id = v_business and sales_note_limit <> 2147483647;
    get diagnostics v_n = row_count;
    raise notice 'Ciclo viejo activo (20261116_0002 sin aplicar): tope quitado para este negocio (% fila).', v_n;
  end if;

  if not exists (select 1 from public.business_settings
                 where business_id = v_business and sales_note_enabled) then
    raise exception 'La nota de venta no quedó encendida. Revertido.';
  end if;

  raise notice 'OK — nota de venta encendida en «%».', v_nombre;
end $$;

commit;

-- ── Reporte ──────────────────────────────────────────────────────────────────
select orden, que, detalle from (
  select 1 as orden, 'negocio' as que, b.business_name || ' · ' || b.id as detalle
  from public.businesses b
  where b.id = 'b0bd6f20-850c-4e9a-85ae-4cd619e1a0ee'::uuid

  union all
  select 2, 'ajustes de la nota',
         format('encendida %s · prefijo %s · preseleccionar %s · tope %s · contador %s',
                j->>'sales_note_enabled', j->>'sales_note_prefix', j->>'sales_note_default',
                coalesce(j->>'sales_note_limit', '(sin columna)'),
                coalesce(j->>'sales_note_count', '(sin columna)'))
  from (select to_jsonb(bs) as j from public.business_settings bs
        where bs.business_id = 'b0bd6f20-850c-4e9a-85ae-4cd619e1a0ee'::uuid) x

  union all
  select 3, 'ciclo viejo (20261008_0002)',
         case when exists (select 1 from pg_trigger
                           where tgname = 'trg_account_sales_note_cycle' and not tgisinternal)
              then 'VIVO: 20261116_0002 sin aplicar; tope quitado solo aquí'
              else 'apagado (20261116_0002 aplicada)' end

  union all
  select 4, 'equipo activo (30 días)', e.detalle from _nv_equipos e

  union all
  select 4, 'equipo activo (30 días)', 'ninguno'
  where not exists (select 1 from _nv_equipos)

  union all
  select 5, 'notas emitidas (total)',
         (select count(*)::text from public.sales_notes n
          where n.business_id = 'b0bd6f20-850c-4e9a-85ae-4cd619e1a0ee'::uuid)
) r
order by orden;

-- ── Para APAGARLA (no correr junto con lo de arriba) ─────────────────────────
-- update public.business_settings set sales_note_enabled = false
-- where business_id = 'b0bd6f20-850c-4e9a-85ae-4cd619e1a0ee'::uuid;
