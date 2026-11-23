-- =============================================================================
-- 20261116_0007 — Tramos e-NCF en cola: la caja pasa sola al siguiente
-- =============================================================================
--
-- PROBLEMA (16-nov-2026):
--   Las sucursales con el mismo RNC se reparten los e-NCF que autoriza la DGII
--   (Agora 1–5000, otra 5001–7500…). Cuando la DGII autoriza más, había que
--   EDITAR la única fila de cada sucursal:
--     - si se editaba antes de agotar el tramo, se perdían los números que
--       quedaban; si se esperaba, la caja se frenaba con «Secuencia NCF agotada»;
--     - la fila quedaba con el vencimiento NUEVO: un e-CF del tramo viejo que
--       saliera después (cola, reintento) iba con la fecha nueva y la DGII lo
--       rechaza (145).
--
-- POR QUÉ UNA TABLA APARTE (y no más filas en ncf_sequences):
--   La POS arma el tipo como serie + tipo. Una segunda fila del mismo tipo
--   necesitaría otra `serie` (UNIQUE business_id + ncf_type + serie) y las POS
--   ya instaladas armarían «E-1000132» y lo mandarían al cobro. Así,
--   ncf_sequences sigue con UNA fila por tipo (el tramo en uso) y ninguna POS
--   nota el cambio.
--
-- QUÉ HACE:
--   1) ncf_sequence_tranches: tramos de una autorización. `queued` = en cola;
--      `promoted` = pasó a ser el tramo en uso; `retired` = el tramo que
--      reemplazó (historial: de ahí sale la fecha de vencimiento de un e-CF
--      viejo que se mande después); `cancelled` = quitado antes de usarse.
--      RLS sin políticas: solo service_role (ecf-onboarding, emit-document).
--   2) fn_ncf_promote_next_tranche: cuando la fila del tipo se agota o vence,
--      la reemplaza por el siguiente tramo en cola (el de número más bajo) y
--      guarda el viejo como `retired`. Bloquea la fila: dos cobros a la vez no
--      promueven dos veces.
--   3) generate_ncf: igual que antes (misma fila, mismos textos de error que la
--      POS reconoce) y, sin números, promueve y reintenta. La búsqueda de
--      colisiones se acota al rango de la fila (un número de otro tramo no la
--      «llena»); una fila llena por colisiones queda marcada llena.
--   4) El candado de 20261116_0001 también mira los tramos en cola de todo el
--      RNC (esta sucursal incluida): nadie edita su rango encima de un tramo ya
--      repartido.
--   5) fn_ecf_authorization_overview y fn_ecf_split_authorization: el panel
--      reparte una autorización entre las sucursales del RNC (todo o nada,
--      idempotente).
--
-- NO TOCA: issue_fiscal_document ni los demás que llaman a generate_ncf, ni la
-- POS. fiscal_documents.ncf_sequence_id sigue apuntando a la fila (no al tramo).
--
-- ANTES DE APLICAR: scripts/diagnostics/precheck_tramos_ncf_20261116.sql
-- Reversa: 20261116_0007_ncf_queued_tranches_ROLLBACK.sql
-- =============================================================================

begin;

-- ── 1. Tramos ───────────────────────────────────────────────────────────────
create table if not exists public.ncf_sequence_tranches (
  id              uuid primary key default gen_random_uuid(),
  business_id     uuid not null references public.businesses(id) on delete cascade,
  ncf_type        public.ncf_type not null,
  range_start     bigint not null,
  range_end       bigint not null,
  expiration_date date,
  authorized_by   text,
  status          text not null default 'queued',
  sequence_id     uuid references public.ncf_sequences(id) on delete set null,
  created_at      timestamptz not null default now(),
  created_by      uuid,
  promoted_at     timestamptz,
  cancelled_at    timestamptz,
  constraint ncf_sequence_tranches_range_check check (range_start >= 1 and range_end >= range_start),
  constraint ncf_sequence_tranches_status_check
    check (status in ('queued', 'promoted', 'retired', 'cancelled'))
);

create index if not exists ncf_sequence_tranches_business_type_idx
  on public.ncf_sequence_tranches (business_id, ncf_type, status, range_start);

alter table public.ncf_sequence_tranches enable row level security;
revoke all on public.ncf_sequence_tranches from public, anon, authenticated;
grant all on public.ncf_sequence_tranches to service_role;

comment on table public.ncf_sequence_tranches is
  'Tramos de autorizaciones e-NCF: en cola (queued), en uso (promoted), reemplazados '
  '(retired: historial para el vencimiento) o quitados (cancelled). 20261116_0007.';

-- ── 2. Pasar al siguiente tramo ─────────────────────────────────────────────
create or replace function public.fn_ncf_promote_next_tranche(
  _business_id uuid,
  _ncf_type public.ncf_type
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_row public.ncf_sequences%rowtype;
  v_has_row boolean;
  v_tr public.ncf_sequence_tranches%rowtype;
begin
  -- La fila del tipo (la misma que usa la caja). El FOR UPDATE ordena a dos
  -- cobros que llegan a la vez al final del tramo.
  select *
    into v_row
  from public.ncf_sequences
  where business_id = _business_id
    and ncf_type = _ncf_type
  order by coalesce(is_active, false) desc, (serie = left(_ncf_type::text, 1)) desc, created_at desc, id desc
  limit 1
  for update;
  v_has_row := found;

  if v_has_row then
    -- Apagada a propósito: no se prende sola.
    if not coalesce(v_row.is_active, false) then
      return false;
    end if;
    -- Otro cobro ya promovió mientras se esperaba el candado.
    if v_row.current_number < v_row.range_end
       and (v_row.expiration_date is null or v_row.expiration_date > current_date) then
      return true;
    end if;
  end if;

  select *
    into v_tr
  from public.ncf_sequence_tranches
  where business_id = _business_id
    and ncf_type = _ncf_type
    and status = 'queued'
    and (expiration_date is null or expiration_date > current_date)
  order by range_start, created_at
  limit 1
  for update;
  if not found then
    return false;
  end if;

  begin
    -- Primero sale de la cola: el candado de rangos no debe verlo como cruce.
    update public.ncf_sequence_tranches
    set status = 'promoted', promoted_at = now()
    where id = v_tr.id;

    if v_has_row then
      insert into public.ncf_sequence_tranches (
        business_id, ncf_type, range_start, range_end, expiration_date,
        authorized_by, status, sequence_id, promoted_at
      ) values (
        v_row.business_id, v_row.ncf_type, greatest(v_row.range_start, 1),
        greatest(v_row.range_end, greatest(v_row.range_start, 1)), v_row.expiration_date,
        v_row.authorized_by, 'retired', v_row.id, now()
      );

      update public.ncf_sequences
      set range_start = v_tr.range_start,
          range_end = v_tr.range_end,
          current_number = v_tr.range_start - 1,
          expiration_date = v_tr.expiration_date,
          authorized_by = coalesce(v_tr.authorized_by, authorized_by)
      where id = v_row.id;
    else
      insert into public.ncf_sequences (
        business_id, ncf_type, serie, prefix, range_start, range_end,
        current_number, expiration_date, is_active, authorized_by
      ) values (
        _business_id, _ncf_type, left(_ncf_type::text, 1), _ncf_type::text,
        v_tr.range_start, v_tr.range_end, v_tr.range_start - 1,
        v_tr.expiration_date, true, v_tr.authorized_by
      )
      returning * into v_row;
    end if;

    update public.ncf_sequence_tranches set sequence_id = v_row.id where id = v_tr.id;
  exception when sqlstate '23P01' then
    -- Cruce con otra sucursal que apareció después del reparto: no se emite
    -- un número repetido; el tramo queda en cola para revisarlo.
    raise warning 'Tramo % % %–% no se pudo usar: %', _ncf_type, _business_id,
      v_tr.range_start, v_tr.range_end, sqlerrm;
    return false;
  end;

  return true;
end;
$$;

alter function public.fn_ncf_promote_next_tranche(uuid, public.ncf_type) owner to postgres;
revoke all on function public.fn_ncf_promote_next_tranche(uuid, public.ncf_type) from public, anon, authenticated;

comment on function public.fn_ncf_promote_next_tranche(uuid, public.ncf_type) is
  'La fila del tipo se agotó o venció: la reemplaza por el siguiente tramo en cola y '
  'guarda el viejo como retired. Lo llama generate_ncf. 20261116_0007.';

-- ── 3. generate_ncf ─────────────────────────────────────────────────────────
create or replace function public.generate_ncf(
  _business_id uuid,
  _ncf_type public.ncf_type
)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  _sequence public.ncf_sequences%rowtype;
  _has_row boolean;
  _max_used bigint;
  _new_number bigint;
  _promotions integer := 0;
  -- DGII: e-CF (Exx) lleva 10 dígitos (13 caracteres); el NCF en papel, 8.
  _padding integer := case when left(_ncf_type::text, 1) = 'E' then 10 else 8 end;
begin
  loop
    -- La misma fila que antes: la activa más reciente con números y sin vencer.
    select *
      into _sequence
    from public.ncf_sequences
    where business_id = _business_id
      and ncf_type = _ncf_type
      and is_active = true
      and current_number < range_end
      and (expiration_date is null or expiration_date > current_date)
    order by created_at desc, id desc
    limit 1
    for update;
    _has_row := found;

    if _has_row then
      -- Colisiones: el número más alto ya emitido DENTRO de este tramo. Tolera
      -- registros viejos con otro relleno de ceros (parsea el número).
      select coalesce(max(used.n), 0)
        into _max_used
      from (
        select case
                 when substring(fd.ncf_number from char_length(_sequence.prefix) + 1) ~ '^[0-9]{1,18}$'
                   then cast(substring(fd.ncf_number from char_length(_sequence.prefix) + 1) as bigint)
               end as n
        from public.fiscal_documents fd
        where fd.business_id = _business_id
          and fd.ncf_number like _sequence.prefix || '%'
      ) used
      where used.n between _sequence.range_start and _sequence.range_end;

      _new_number := greatest(
        _sequence.current_number + 1,
        _sequence.range_start,
        _max_used + 1
      );

      if _new_number <= _sequence.range_end then
        update public.ncf_sequences
        set current_number = _new_number
        where id = _sequence.id;

        return _sequence.prefix || lpad(_new_number::text, _padding, '0');
      end if;

      -- Llena por números usados por fuera del contador: queda marcada llena.
      update public.ncf_sequences
      set current_number = range_end
      where id = _sequence.id;
    end if;

    -- Sin números: el siguiente tramo en cola (20261116_0007).
    _promotions := _promotions + 1;
    if _promotions > 5 or not public.fn_ncf_promote_next_tranche(_business_id, _ncf_type) then
      if _has_row then
        raise exception 'Secuencia NCF agotada para tipo %', _ncf_type;
      end if;
      raise exception 'No hay secuencia NCF disponible para tipo %', _ncf_type;
    end if;
  end loop;
end;
$$;

comment on function public.generate_ncf(uuid, public.ncf_type) is
  'Siguiente NCF del negocio. Sin números en la fila del tipo, pasa al siguiente '
  'tramo en cola (fn_ncf_promote_next_tranche). 20261116_0007.';

-- ── 4. Candado de rangos: también contra los tramos en cola ─────────────────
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


  -- c) Tramos EN COLA (20261116_0007) de cualquier sucursal del RNC, esta
  --    incluida: la caja los va a tomar cuando se acabe el que usa.
  select b.business_name, b.branch_name, t.range_start as lo, t.range_end as hi
    into v_hit
  from public.ncf_sequence_tranches t
  join public.fiscal_settings fs on fs.business_id = t.business_id
  join public.businesses b on b.id = t.business_id
  where t.status = 'queued'
    and t.ncf_type = NEW.ncf_type
    and regexp_replace(coalesce(fs.rnc, ''), '\D', '', 'g') = v_rnc
    and t.range_start <= v_hi
    and t.range_end >= v_lo
  order by t.range_start
  limit 1;

  if found then
    v_where := coalesce(nullif(btrim(v_hit.business_name || coalesce(' — ' || nullif(btrim(v_hit.branch_name), ''), '')), ''), 'otra sucursal');
    raise exception using
      errcode = '23P01',
      message = format(
        'El rango %s por emitir (%s–%s) se cruza con el tramo en cola %s–%s de «%s» (mismo RNC).',
        v_type, v_lo, v_hi, v_hit.lo, v_hit.hi, v_where),
      hint = 'Ese tramo ya está repartido: la caja lo toma sola cuando se acabe el actual.';
  end if;

  return NEW;
end;
$$;

comment on function public.fn_ncf_sequences_e_branch_overlap() is
  'Impide que dos sucursales con el mismo RNC tengan rangos e-NCF por emitir que '
  'se crucen, que una emita un número que la otra ya usó, o que un rango pise un '
  'tramo en cola del RNC. 20261116_0001 + 20261116_0007.';

-- ── 5. Resumen por RNC ──────────────────────────────────────────────────────
create or replace function public.fn_ecf_authorization_overview(p_business_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_rnc text;
begin
  select regexp_replace(coalesce(fs.rnc, ''), '\D', '', 'g')
    into v_rnc
  from public.fiscal_settings fs
  where fs.business_id = p_business_id;

  if coalesce(v_rnc, '') = '' then
    return jsonb_build_object('rnc', null, 'branches', '[]'::jsonb, 'max_authorized', '{}'::jsonb);
  end if;

  return jsonb_build_object(
    'rnc', v_rnc,
    'branches', coalesce((
      select jsonb_agg(
               jsonb_build_object(
                 'business_id', b.id,
                 'name', b.business_name || coalesce(' — ' || nullif(btrim(b.branch_name), ''), ''),
                 'status', b.status,
                 'ecf_enabled', coalesce(fs.ecf_enabled, false),
                 'is_current', b.id = p_business_id,
                 -- Todo lo emitido (anulados incluidos: el número se gastó).
                 'usage_30d', coalesce((
                   select jsonb_object_agg(u.t, u.n)
                   from (
                     select fd.ncf_type::text as t, count(*) as n
                     from public.fiscal_documents fd
                     where fd.business_id = b.id
                       and fd.ncf_type::text like 'E%'
                       and fd.issued_at >= now() - interval '30 days'
                     group by 1
                   ) u
                 ), '{}'::jsonb),
                 'sequences', coalesce((
                   select jsonb_agg(
                            jsonb_build_object(
                              'id', s.id,
                              'ncf_type', s.ncf_type,
                              'serie', s.serie,
                              'range_start', s.range_start,
                              'range_end', s.range_end,
                              'current_number', s.current_number,
                              'expiration_date', s.expiration_date,
                              'is_active', coalesce(s.is_active, false),
                              'authorized_by', s.authorized_by
                            )
                            order by s.ncf_type, s.created_at
                          )
                   from public.ncf_sequences s
                   where s.business_id = b.id
                     and s.ncf_type::text like 'E%'
                 ), '[]'::jsonb),
                 'queued', coalesce((
                   select jsonb_agg(
                            jsonb_build_object(
                              'id', t.id,
                              'ncf_type', t.ncf_type,
                              'range_start', t.range_start,
                              'range_end', t.range_end,
                              'expiration_date', t.expiration_date,
                              'authorized_by', t.authorized_by
                            )
                            order by t.ncf_type, t.range_start
                          )
                   from public.ncf_sequence_tranches t
                   where t.business_id = b.id
                     and t.status = 'queued'
                 ), '[]'::jsonb)
               )
               order by (b.id <> p_business_id), b.business_name, b.branch_name
             )
      from public.fiscal_settings fs
      join public.businesses b on b.id = fs.business_id
      where regexp_replace(coalesce(fs.rnc, ''), '\D', '', 'g') = v_rnc
    ), '[]'::jsonb),
    -- Hasta dónde ha autorizado la DGII cada tipo a este RNC (filas y tramos
    -- vivos; sugiere dónde empieza la próxima autorización, la DGII decide).
    'max_authorized', coalesce((
      select jsonb_object_agg(x.t, x.m)
      from (
        select r.t, max(r.e) as m
        from (
          select s.ncf_type::text as t, s.range_end as e, s.business_id
          from public.ncf_sequences s
          union all
          select t.ncf_type::text, t.range_end, t.business_id
          from public.ncf_sequence_tranches t
          where t.status in ('queued', 'promoted', 'retired')
        ) r
        join public.fiscal_settings fs on fs.business_id = r.business_id
        where regexp_replace(coalesce(fs.rnc, ''), '\D', '', 'g') = v_rnc
          and r.t like 'E%'
        group by r.t
      ) x
    ), '{}'::jsonb)
  );
end;
$$;

alter function public.fn_ecf_authorization_overview(uuid) owner to postgres;
revoke all on function public.fn_ecf_authorization_overview(uuid) from public, anon, authenticated;
grant execute on function public.fn_ecf_authorization_overview(uuid) to service_role;

comment on function public.fn_ecf_authorization_overview(uuid) is
  'Sucursales con el mismo RNC que el negocio: tramo en uso, tramos en cola y emitidos '
  'en 30 días. Solo service_role (ecf-onboarding). 20261116_0007.';

-- ── 6. Repartir una autorización ────────────────────────────────────────────
create or replace function public.fn_ecf_split_authorization(
  p_business_id uuid,
  p_ncf_type text,
  p_range_start bigint,
  p_range_end bigint,
  p_expiration_date date,
  p_authorization text,
  p_allocations jsonb,
  p_actor uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_type text := upper(btrim(coalesce(p_ncf_type, '')));
  v_rnc text;
  v_auth text := nullif(btrim(coalesce(p_authorization, '')), '');
  v_alloc jsonb;
  v_business uuid;
  v_name text;
  v_qty bigint;
  v_sum bigint := 0;
  v_cursor bigint;
  v_lo bigint;
  v_hi bigint;
  v_seen uuid[] := '{}';
  v_hit record;
  v_who text;
  v_created jsonb := '[]'::jsonb;
  v_skipped jsonb := '[]'::jsonb;
begin
  -- Validaciones (22023 → la función de borde lo devuelve como 422).
  if v_type !~ '^E[0-9]{2}$'
     or not exists (select 1 from pg_enum e join pg_type t on t.oid = e.enumtypid
                    where t.typname = 'ncf_type' and e.enumlabel = v_type) then
    raise exception using errcode = '22023',
      message = format('Tipo de e-CF no válido: «%s».', coalesce(p_ncf_type, ''));
  end if;
  if p_range_start is null or p_range_end is null or p_range_start < 1
     or p_range_end > 9999999999 or p_range_end < p_range_start then
    raise exception using errcode = '22023',
      message = 'El rango autorizado no es válido (desde ≥ 1 y hasta ≥ desde).';
  end if;
  if p_expiration_date is null and v_type in ('E31', 'E33', 'E41', 'E43', 'E44', 'E45') then
    raise exception using errcode = '22023',
      message = format('%s exige la fecha de vencimiento de la autorización: sin ella la DGII rechaza con el código 145.', v_type);
  end if;
  if p_expiration_date is not null and p_expiration_date < current_date then
    raise exception using errcode = '22023',
      message = format('La autorización venció el %s.', to_char(p_expiration_date, 'DD/MM/YYYY'));
  end if;
  if length(coalesce(v_auth, '')) > 40 then
    raise exception using errcode = '22023', message = 'El número de autorización es demasiado largo.';
  end if;
  if jsonb_typeof(p_allocations) is distinct from 'array' or jsonb_array_length(p_allocations) = 0 then
    raise exception using errcode = '22023', message = 'Falta decir cuántos números lleva cada sucursal.';
  end if;

  select regexp_replace(coalesce(fs.rnc, ''), '\D', '', 'g')
    into v_rnc
  from public.fiscal_settings fs
  where fs.business_id = p_business_id;
  if coalesce(v_rnc, '') = '' then
    raise exception using errcode = '22023', message = 'El negocio no tiene RNC en su configuración fiscal.';
  end if;

  -- El mismo candado que el trigger de 20261116_0001 (es reentrante).
  perform pg_advisory_xact_lock(hashtextextended('ncf_e_rnc:' || v_rnc || ':' || v_type, 0));

  v_cursor := p_range_start;
  for v_alloc in select value from jsonb_array_elements(p_allocations) loop
    begin
      v_business := (v_alloc ->> 'business_id')::uuid;
      v_qty := (v_alloc ->> 'quantity')::bigint;
    exception when others then
      raise exception using errcode = '22023', message = 'Cada parte necesita business_id y una cantidad entera.';
    end;
    if v_business is null or v_qty is null or v_qty < 0 then
      raise exception using errcode = '22023', message = 'Cada parte necesita business_id y una cantidad entera, 0 o más.';
    end if;
    if v_business = any (v_seen) then
      raise exception using errcode = '22023', message = 'Una sucursal aparece dos veces en el reparto.';
    end if;
    v_seen := v_seen || v_business;

    select b.business_name || coalesce(' — ' || nullif(btrim(b.branch_name), ''), '')
      into v_name
    from public.fiscal_settings fs
    join public.businesses b on b.id = fs.business_id
    where fs.business_id = v_business
      and regexp_replace(coalesce(fs.rnc, ''), '\D', '', 'g') = v_rnc;
    if not found then
      raise exception using errcode = '22023',
        message = 'Una de las sucursales del reparto no tiene el mismo RNC.';
    end if;

    continue when v_qty = 0;

    v_sum := v_sum + v_qty;
    if v_sum > p_range_end - p_range_start + 1 then
      raise exception using errcode = '22023',
        message = format('El reparto suma %s y el rango autorizado tiene %s números.',
                         v_sum, p_range_end - p_range_start + 1);
    end if;

    v_lo := v_cursor;
    v_hi := v_cursor + v_qty - 1;
    v_cursor := v_hi + 1;

    -- Ya repartido con estos mismos números (reintento): no se repite.
    if exists (select 1 from public.ncf_sequence_tranches t
               where t.business_id = v_business and t.ncf_type::text = v_type
                 and t.range_start = v_lo and t.range_end = v_hi
                 and t.status in ('queued', 'promoted')) then
      v_skipped := v_skipped || jsonb_build_object(
        'business_id', v_business, 'name', v_name, 'range_start', v_lo, 'range_end', v_hi);
      continue;
    end if;

    -- a) Lo que cualquier sucursal del RNC (esta incluida) tiene por emitir.
    select b.business_name || coalesce(' — ' || nullif(btrim(b.branch_name), ''), '') as who,
           greatest(s.range_start, s.current_number + 1) as lo, s.range_end as hi
      into v_hit
    from public.ncf_sequences s
    join public.fiscal_settings fs on fs.business_id = s.business_id
    join public.businesses b on b.id = s.business_id
    where s.ncf_type::text = v_type
      and coalesce(s.is_active, false)
      and regexp_replace(coalesce(fs.rnc, ''), '\D', '', 'g') = v_rnc
      and greatest(s.range_start, s.current_number + 1) <= s.range_end
      and greatest(s.range_start, s.current_number + 1) <= v_hi
      and s.range_end >= v_lo
    limit 1;
    if found then
      raise exception using errcode = '23P01',
        message = format('El tramo %s %s–%s de «%s» se cruza con lo que «%s» tiene por emitir (%s–%s).',
                         v_type, v_lo, v_hi, v_name, v_hit.who, v_hit.lo, v_hit.hi),
        hint = 'Copia el rango tal como lo autorizó la DGII: suele empezar después del último autorizado.';
    end if;

    -- b) Un tramo ya en cola de cualquier sucursal del RNC.
    select b.business_name || coalesce(' — ' || nullif(btrim(b.branch_name), ''), '') as who,
           t.range_start as lo, t.range_end as hi
      into v_hit
    from public.ncf_sequence_tranches t
    join public.fiscal_settings fs on fs.business_id = t.business_id
    join public.businesses b on b.id = t.business_id
    where t.status = 'queued'
      and t.ncf_type::text = v_type
      and regexp_replace(coalesce(fs.rnc, ''), '\D', '', 'g') = v_rnc
      and t.range_start <= v_hi
      and t.range_end >= v_lo
    limit 1;
    if found then
      raise exception using errcode = '23P01',
        message = format('El tramo %s %s–%s de «%s» se cruza con el tramo en cola %s–%s de «%s».',
                         v_type, v_lo, v_hi, v_name, v_hit.lo, v_hit.hi, v_hit.who),
        hint = 'Ese rango ya está repartido. Para corregirlo, quita primero el tramo en cola.';
    end if;

    -- c) Un e-NCF que alguna sucursal del RNC ya emitió (ancho fijo: índice).
    select b.business_name || coalesce(' — ' || nullif(btrim(b.branch_name), ''), '') as who,
           fd.ncf_number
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
    where regexp_replace(coalesce(fs.rnc, ''), '\D', '', 'g') = v_rnc
    order by fd.ncf_number
    limit 1;
    if found then
      raise exception using errcode = '23P01',
        message = format('El tramo %s %s–%s de «%s» incluye el %s, que «%s» ya emitió.',
                         v_type, v_lo, v_hi, v_name, v_hit.ncf_number, v_hit.who),
        hint = 'Empieza el rango después del último e-NCF emitido con este RNC.';
    end if;

    insert into public.ncf_sequence_tranches (
      business_id, ncf_type, range_start, range_end, expiration_date, authorized_by, status, created_by
    ) values (
      v_business, v_type::public.ncf_type, v_lo, v_hi, p_expiration_date, v_auth, 'queued', p_actor
    );

    v_created := v_created || jsonb_build_object(
      'business_id', v_business, 'name', v_name, 'range_start', v_lo, 'range_end', v_hi);
  end loop;

  if v_sum = 0 then
    raise exception using errcode = '22023', message = 'El reparto no le da números a ninguna sucursal.';
  end if;

  return jsonb_build_object(
    'ok', true,
    'rnc', v_rnc,
    'ncf_type', v_type,
    'created', v_created,
    'skipped', v_skipped,
    'unassigned', (p_range_end - p_range_start + 1) - v_sum
  );
end;
$$;

alter function public.fn_ecf_split_authorization(uuid, text, bigint, bigint, date, text, jsonb, uuid) owner to postgres;
revoke all on function public.fn_ecf_split_authorization(uuid, text, bigint, bigint, date, text, jsonb, uuid)
  from public, anon, authenticated;
grant execute on function public.fn_ecf_split_authorization(uuid, text, bigint, bigint, date, text, jsonb, uuid)
  to service_role;

comment on function public.fn_ecf_split_authorization(uuid, text, bigint, bigint, date, text, jsonb, uuid) is
  'Reparte un rango e-NCF autorizado por la DGII entre las sucursales del mismo RNC: '
  'un tramo en cola por sucursal. Solo service_role (ecf-onboarding). 20261116_0007.';

commit;
