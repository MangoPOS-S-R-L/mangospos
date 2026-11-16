-- ============================================================================
-- Sophisticated Management — VERIFICAR CÓMO QUEDÓ EL CATÁLOGO (solo lectura)
--   FOOD SHOP  f054fbc2-3fb7-4e34-a020-11341ff11d84
--   GASTROBAR  af2ec2e7-2cdd-4583-bf5a-7e7476173b72
--
-- No escribe nada. Pegar TODO el archivo en el SQL Editor. Sale UNA tabla:
--   1 Corridas: cada vez que corrió 10 (limpieza) o 12 (igualar), a qué hora,
--     cuántas filas respaldó y cuántas ya se deshicieron (11 / 13 no guardan
--     hora; solo marcan sus filas «_deshecho»).
--   2 Estado actual de cada negocio: lo que 10 y 12 debían dejar en cero.
-- ============================================================================

with
biz(negocio, id) as (
  values ('FOOD SHOP', 'f054fbc2-3fb7-4e34-a020-11341ff11d84'::uuid),
         ('GASTROBAR', 'af2ec2e7-2cdd-4583-bf5a-7e7476173b72'::uuid)
),
bk as (
  select '10 limpieza' as script, corrida, tipo
  from public.zz_backup_catalogo_sophisticated_20261108
  union all
  select '12 igualar', corrida, tipo
  from public.zz_backup_igualar_sophisticated_20261108
),
corr as (
  select script, corrida,
         count(*) filter (where tipo not in ('corrida') and tipo not like '%\_deshecho') as vigentes,
         count(*) filter (where tipo like '%\_deshecho') as deshechas
  from bk
  group by script, corrida
),
p as (
  select b.negocio, mi.*
  from public.menu_items mi
  join biz b on b.id = mi.business_id
  where mi.is_active
),
c as (
  select b.negocio, c.*,
         regexp_replace(translate(lower(c.name), 'áéíóúüñ', 'aeiouun'),
                        '[^a-z0-9]+', '', 'g') as k
  from public.categories c
  join biz b on b.id = c.business_id
),
r(orden, seccion, detalle, valor) as (
  select 1, '1 Corrida ' || script,
         to_char(corrida at time zone 'America/Santo_Domingo', 'DD/MM HH24:MI:SS'),
         format('%s filas vigentes · %s deshechas', vigentes, deshechas)
  from corr

  union all
  select 2, '2 ' || b.negocio, v.detalle, v.valor::text
  from biz b
  cross join lateral (values
    ('Activos con nombre que no está en MAYÚSCULAS o con espacios de más',
     (select count(*) from p where p.negocio = b.negocio
        and p.name <> translate(upper(btrim(regexp_replace(p.name, '\s+', ' ', 'g'))),
                                'áéíóúüñ', 'ÁÉÍÓÚÜÑ'))),
    ('Categorías con nombre viejo (COCKTELES, BEBIDAS ALCOHOLICA, AGUAS…)',
     (select count(*) from c where c.negocio = b.negocio
        and c.k in ('bebidasalcoholica', 'bebidashidratanteses', 'cigarilloselectr',
                    'cervezasartesan', 'cervezasnacional', 'cockteles',
                    'productoslacte', 'aguas'))),
    ('Categorías activas repetidas (MENU FIESTA BANDOM…)',
     (select count(*) - count(distinct k) from c
       where c.negocio = b.negocio and c.is_active)),
    ('Activos sin área de comanda activa en menu_item_print_areas',
     (select count(*) from p where p.negocio = b.negocio
        and not exists (select 1 from public.menu_item_print_areas x
                        join public.print_areas a on a.id = x.print_area_id
                        where x.menu_item_id = p.id and a.is_active))),
    ('Activos con print_area_code distinto a su única área N:M',
     (select count(*) from p where p.negocio = b.negocio
        and (select count(distinct a.code) from public.menu_item_print_areas x
             join public.print_areas a on a.id = x.print_area_id
             where x.menu_item_id = p.id) = 1
        and not exists (select 1 from public.menu_item_print_areas x
                        join public.print_areas a on a.id = x.print_area_id
                        where x.menu_item_id = p.id and a.code = p.print_area_code)))
  ) v(detalle, valor)
)
select seccion, detalle, valor
from r
order by orden, seccion, detalle;
