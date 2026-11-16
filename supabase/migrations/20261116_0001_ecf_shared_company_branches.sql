-- =============================================================================
-- 20261116_0001 — Sucursales con el mismo RNC comparten la empresa de Alanube
-- =============================================================================
--
-- PROBLEMA (16-nov-2026):
--   Un RNC es UNA empresa en Alanube (un certificado). Un cliente con dos
--   sucursales (dos negocios en MangoPOS, mismo RNC) no podía activar la
--   segunda: «Dar de alta» decía «ya hay una empresa con ese RNC» (correcto: no
--   se crea otra) y «Vincular» la rechazaba por «ya es de otro negocio», porque
--   alanube_company_id era UNIQUE en business_alanube_settings y en
--   ecf_onboarding.
--
-- QUÉ HACE:
--   1) Quita esos dos UNIQUE (deja índices normales para las búsquedas). Quién
--      puede compartir lo decide el código: solo negocios de MangoPOS, y solo
--      con el mismo RNC que la empresa en Alanube (ecf-onboarding y
--      provision-ecf lo verifican contra Alanube; no se salta).
--   2) Candado de numeración: la DGII numera los e-NCF POR RNC, no por
--      sucursal. Si dos sucursales emiten el mismo E32…, la segunda queda
--      rechazada por duplicada. Trigger en ncf_sequences (solo serie E, solo
--      entre negocios DISTINTOS con el mismo RNC) que no deja guardar un rango
--      cuyos números por emitir:
--        a) se crucen con los números por emitir de otra sucursal, o
--        b) choquen con un e-CF que otra sucursal ya emitió.
--      «Por emitir» = de max(range_start, current_number + 1) a range_end:
--      la POS guarda siempre range_start = 1 con «último usado», así que el
--      rango en papel no sirve para comparar.
--      Solo corre al cambiar rango / tipo / negocio / activo: el cobro (que
--      solo sube current_number) no lo dispara.
--      Las series por dispositivo (mismo negocio) no se comparan entre sí.
--
-- IDEMPOTENTE. Reversa: 20261116_0001_ecf_shared_company_branches_ROLLBACK.sql
-- (la reversa vuelve a poner los UNIQUE: falla si ya hay sucursales compartiendo).
-- =============================================================================

begin;

-- ── 1. Sin UNIQUE en alanube_company_id ────────────────────────────────────
do $$
declare
  r record;
begin
  -- Constraints UNIQUE de UNA sola columna alanube_company_id (el nombre en
  -- prod puede no ser el del repo).
  for r in
    select c.conrelid::regclass as tbl, c.conname
    from pg_constraint c
    join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
    where c.contype = 'u'
      and c.conrelid in ('public.business_alanube_settings'::regclass, 'public.ecf_onboarding'::regclass)
      and array_length(c.conkey, 1) = 1
      and a.attname = 'alanube_company_id'
  loop
    execute format('alter table %s drop constraint %I', r.tbl, r.conname);
    raise notice 'quitado UNIQUE % en %', r.conname, r.tbl;
  end loop;

  -- Índices UNIQUE sueltos sobre la misma columna.
  for r in
    select i.indexrelid::regclass as idx
    from pg_index i
    join pg_attribute a on a.attrelid = i.indrelid and a.attnum = i.indkey[0]
    where i.indisunique and not i.indisprimary
      and i.indrelid in ('public.business_alanube_settings'::regclass, 'public.ecf_onboarding'::regclass)
      and i.indnatts = 1
      and a.attname = 'alanube_company_id'
      and not exists (select 1 from pg_constraint c where c.conindid = i.indexrelid)
  loop
    execute format('drop index %s', r.idx);
    raise notice 'quitado índice UNIQUE %', r.idx;
  end loop;
end $$;

create index if not exists idx_business_alanube_settings_company
  on public.business_alanube_settings (alanube_company_id);
create index if not exists idx_ecf_onboarding_company
  on public.ecf_onboarding (alanube_company_id);

comment on column public.business_alanube_settings.alanube_company_id is
  'ULID de la empresa en Alanube. Las sucursales con el mismo RNC comparten la '
  'misma (un RNC = una empresa en Alanube); cada una numera con su propio rango '
  '(trigger tg_ncf_sequences_e_branch_overlap). 20261116_0001.';

-- ── 2. Candado de rangos e-NCF entre sucursales del mismo RNC ──────────────
create or replace function public.fn_ncf_sequences_e_branch_overlap()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_type  text := NEW.ncf_type::text;
  v_rnc   text;
  v_lo    bigint;
  v_hi    bigint;
  v_hit   record;
  v_where text;
begin
  if v_type not like 'E%' or coalesce(NEW.is_active, false) = false then
    return NEW;
  end if;

  -- Números que esta serie todavía va a emitir.
  v_lo := greatest(NEW.range_start, NEW.current_number + 1);
  v_hi := NEW.range_end;
  if v_lo > v_hi then
    return NEW;  -- agotada: no emite nada más
  end if;

  select regexp_replace(coalesce(fs.rnc, ''), '\D', '', 'g')
    into v_rnc
  from public.fiscal_settings fs
  where fs.business_id = NEW.business_id;
  if coalesce(v_rnc, '') = '' then
    return NEW;
  end if;

  -- Dos sucursales que guardan a la vez no se cruzan sin verse.
  perform pg_advisory_xact_lock(hashtextextended('ncf_e_rnc:' || v_rnc || ':' || v_type, 0));

  -- a) Números por emitir de otra sucursal activa.
  select b.business_name, b.branch_name,
         greatest(s.range_start, s.current_number + 1) as lo, s.range_end as hi
    into v_hit
  from public.ncf_sequences s
  join public.fiscal_settings fs on fs.business_id = s.business_id
  join public.businesses b on b.id = s.business_id
  where s.business_id <> NEW.business_id
    and s.ncf_type = NEW.ncf_type
    and coalesce(s.is_active, false)
    and regexp_replace(coalesce(fs.rnc, ''), '\D', '', 'g') = v_rnc
    and greatest(s.range_start, s.current_number + 1) <= s.range_end
    and greatest(s.range_start, s.current_number + 1) <= v_hi
    and s.range_end >= v_lo
  order by b.business_name
  limit 1;

  if found then
    v_where := coalesce(nullif(btrim(v_hit.business_name || coalesce(' — ' || nullif(btrim(v_hit.branch_name), ''), '')), ''), 'otra sucursal');
    raise exception using
      errcode = '23P01',
      message = format(
        'El rango %s por emitir (%s–%s) se cruza con el de «%s» (%s–%s), que tiene el mismo RNC. '
        'Cada sucursal necesita su propio rango: la DGII rechaza el e-NCF repetido.',
        v_type, v_lo, v_hi, v_where, v_hit.lo, v_hit.hi),
      hint = 'Divide el rango autorizado entre las sucursales (ej.: una del 1 al 5000 y la otra del 5001 al 10000).';
  end if;

  -- b) e-CF que otra sucursal ya emitió dentro de ese tramo. ncf_number tiene
  --    ancho fijo (E + tipo + 10 dígitos): la comparación de texto usa el
  --    índice (business_id, ncf_number).
  select b.business_name, b.branch_name, fd.ncf_number
    into v_hit
  from public.fiscal_settings fs
  join public.businesses b on b.id = fs.business_id
  join lateral (
    select d.ncf_number
    from public.fiscal_documents d
    where d.business_id = fs.business_id
      and d.ncf_number >= v_type || lpad(v_lo::text, 10, '0')
      and d.ncf_number <= v_type || lpad(v_hi::text, 10, '0')
      and length(d.ncf_number) = 13
    order by d.ncf_number
    limit 1
  ) fd on true
  where fs.business_id <> NEW.business_id
    and regexp_replace(coalesce(fs.rnc, ''), '\D', '', 'g') = v_rnc
  order by fd.ncf_number
  limit 1;

  if found then
    v_where := coalesce(nullif(btrim(v_hit.business_name || coalesce(' — ' || nullif(btrim(v_hit.branch_name), ''), '')), ''), 'otra sucursal');
    raise exception using
      errcode = '23P01',
      message = format(
        'El rango %s por emitir (%s–%s) incluye el %s, que ya emitió «%s» (mismo RNC). '
        'Cada sucursal necesita su propio rango: la DGII rechaza el e-NCF repetido.',
        v_type, v_lo, v_hi, v_hit.ncf_number, v_where),
      hint = 'Empieza el rango después del último e-NCF que emitió la otra sucursal.';
  end if;

  return NEW;
end;
$$;

alter function public.fn_ncf_sequences_e_branch_overlap() owner to postgres;
revoke all on function public.fn_ncf_sequences_e_branch_overlap() from public, anon, authenticated;

comment on function public.fn_ncf_sequences_e_branch_overlap() is
  'Impide que dos sucursales con el mismo RNC tengan rangos e-NCF por emitir que '
  'se crucen, o que una emita un número que la otra ya usó. 20261116_0001.';

drop trigger if exists tg_ncf_sequences_e_branch_overlap on public.ncf_sequences;
create trigger tg_ncf_sequences_e_branch_overlap
  before insert or update of range_start, range_end, ncf_type, business_id, is_active
  on public.ncf_sequences
  for each row
  execute function public.fn_ncf_sequences_e_branch_overlap();

commit;
