-- Comprobantes de PAPEL (B01, B02...) emitidos por negocios que ya facturaban
-- electrónico (desde su primer E31/E32). SOLO LEE. Una fila por negocio.
-- Separa los de SUBCUENTA (cuenta dividida) de los de cuenta entera, y cuenta
-- las subcuentas en papel cuya mesa tuvo otra subcuenta en e-CF (el caso de
-- LA PENDA: E310000000008 + B0200171149 en la misma mesa).
-- Sin notas (B03/B04), sin anulados, sin negocios de prueba.
with ecf as (
  select fd.business_id, min(fd.issued_at) as desde
  from public.fiscal_documents fd
  where fd.is_electronic
    and fd.ncf_type::text in ('E31', 'E32')
  group by fd.business_id
)
select b.business_name || coalesce(' — ' || nullif(btrim(b.branch_name), ''), '') as negocio,
       fs.ecf_enabled as ecf_hoy,
       fs.default_ncf_type as predefinido,
       to_char(e.desde at time zone 'America/Santo_Domingo', 'DD/MM/YYYY') as ecf_desde,
       (select count(*) from public.fiscal_documents x
         where x.business_id = e.business_id and x.is_electronic and x.status = 'active'
           and x.ncf_type::text in ('E31', 'E32') and x.issued_at >= e.desde) as ecf_emitidos,
       count(*) as papel_emitidos,
       count(*) filter (where fd.check_id is not null) as papel_en_subcuenta,
       count(*) filter (where fd.check_id is null) as papel_cuenta_entera,
       count(*) filter (where fd.check_id is not null and exists (
         select 1 from public.fiscal_documents o
         where o.order_id = fd.order_id and o.check_id is distinct from fd.check_id
           and o.is_electronic and o.status = 'active')) as subcuenta_papel_con_otra_ecf,
       string_agg(distinct fd.ncf_type::text, ', ') as tipos_papel,
       round(sum(fd.total), 2) as total_papel,
       to_char(min(fd.issued_at) at time zone 'America/Santo_Domingo', 'DD/MM/YYYY') as primero,
       to_char(max(fd.issued_at) at time zone 'America/Santo_Domingo', 'DD/MM/YYYY') as ultimo
from public.fiscal_documents fd
join ecf e on e.business_id = fd.business_id and fd.issued_at >= e.desde
join public.businesses b on b.id = fd.business_id
left join public.fiscal_settings fs on fs.business_id = fd.business_id
where not fd.is_electronic
  and fd.ncf_type::text like 'B%'
  and fd.ncf_type::text not in ('B03', 'B04')
  and fd.status = 'active'
  and fd.business_id not in (
    '4d068df7-a5bf-4f55-bea1-70a84d08d662',  -- cristian (prueba)
    '59301a9b-4959-4d6f-bbfb-78e98e221aec',  -- Restaurante Vistamar (prueba)
    '27ad8a05-d26d-4461-ab2c-b0926b986600'   -- Prueba
  )
group by 1, 2, 3, 4, e.business_id, e.desde
order by papel_en_subcuenta desc, negocio;
