-- Versiones instaladas: Pai Campo y MAX Pícame el Pollo (SOLO LECTURA)
-- Última publicada: 2.0.27. Equipos vistos en los últimos 30 días.
with biz as (
  select b.id,
         coalesce(to_jsonb(b) ->> 'business_name', '?')
           || coalesce(' · ' || (to_jsonb(b) ->> 'branch_name'), '') as negocio
    from public.businesses b
   where b.id::text like 'd16497fa%'
      or concat_ws(' ', to_jsonb(b) ->> 'business_name', to_jsonb(b) ->> 'branch_name')
           ilike any (array['%pai%campo%', '%paicampo%', '%picame%', '%pícame%'])
),
dev as (
  select biz.negocio, d.device_name, d.platform, d.app_version, d.user_name,
         d.employee_name, d.last_seen_at, d.signed_out_at, d.revoked_at,
         case when split_part(coalesce(d.app_version, ''), '+', 1) ~ '^\d+\.\d+\.\d+$'
              then string_to_array(split_part(d.app_version, '+', 1), '.')::int[]
         end as v
    from biz
    join public.device_sessions d on d.business_id = biz.id
   where d.last_seen_at >= now() - interval '30 days'
)
select negocio,
       coalesce(device_name, '?') || ' (' || coalesce(platform, '?') || ')' as equipo,
       coalesce(app_version, '?') as version,
       case when v is null then 'sin dato'
            when v >= array[2, 0, 27] then 'al día'
            else 'VIEJA: actualizar' end as estado_version,
       coalesce(employee_name, user_name, '-') as quien,
       to_char(last_seen_at at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI') as visto,
       case when revoked_at is not null then 'revocado'
            when signed_out_at is not null then 'cerró sesión'
            else 'conectado' end as sesion
  from dev
 order by negocio, (v is null), v, last_seen_at desc;
