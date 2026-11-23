-- Reversa de 20261116_0007.
--   - generate_ncf vuelve EXACTO al que corría en prod el 17-nov (huella
--     f0ab85c7…; misma lógica que 20260506_0003, otro formato).
--   - El candado de rangos vuelve al de 20261116_0001.
--   - Se quitan las funciones de cola, resumen y reparto.
--   - La tabla ncf_sequence_tranches QUEDA (son datos: tramos repartidos y el
--     historial de vencimientos). Sin 0007 nadie la usa; los tramos en cola
--     habría que cargarlos a mano en la POS cuando se acabe el actual.
--     Bórrala a mano solo si no se va a volver a aplicar.
--   - emit-document tolera la tabla (la lee si está).

begin;

CREATE OR REPLACE FUNCTION public.generate_ncf(_business_id uuid, _ncf_type public.ncf_type)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  _sequence public.ncf_sequences%rowtype;
  _max_used bigint := 0;
  _new_number bigint;
  _padding integer;
begin
  select * into _sequence
  from public.ncf_sequences
  where business_id = _business_id
    and ncf_type = _ncf_type
    and is_active = true
    and current_number < range_end
    and (expiration_date is null or expiration_date > current_date)
  order by created_at desc, id desc
  limit 1
  for update;

  if not found then
    raise exception 'No hay secuencia NCF disponible para tipo %', _ncf_type;
  end if;

  -- e-CF (Exx) = 10 dígitos (13 chars). NCF físico (Bxx) = 8 dígitos (11 chars).
  if left(_ncf_type::text, 1) = 'E' then
    _padding := 10;
  else
    _padding := 8;
  end if;

  select coalesce(max(cast(
           substring(fd.ncf_number from char_length(_sequence.prefix) + 1) as bigint
         )), 0)
    into _max_used
  from public.fiscal_documents fd
  where fd.business_id = _business_id
    and fd.ncf_number like _sequence.prefix || '%'
    and substring(fd.ncf_number from char_length(_sequence.prefix) + 1) ~ '^[0-9]+$';

  _new_number := greatest(_sequence.current_number + 1,
                          _sequence.range_start,
                          _max_used + 1);

  if _new_number > _sequence.range_end then
    raise exception 'Secuencia NCF agotada para tipo %', _ncf_type;
  end if;

  update public.ncf_sequences
  set current_number = _new_number
  where id = _sequence.id;

  return _sequence.prefix || lpad(_new_number::text, _padding, '0');
end;
$function$;

comment on function public.generate_ncf(uuid, public.ncf_type) is null;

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

comment on function public.fn_ncf_sequences_e_branch_overlap() is
  'Impide que dos sucursales con el mismo RNC tengan rangos e-NCF por emitir que '
  'se crucen, o que una emita un número que la otra ya usó. 20261116_0001.';

drop function if exists public.fn_ecf_split_authorization(uuid, text, bigint, bigint, date, text, jsonb, uuid);
drop function if exists public.fn_ecf_authorization_overview(uuid);
drop function if exists public.fn_ncf_promote_next_tranche(uuid, public.ncf_type);

commit;
