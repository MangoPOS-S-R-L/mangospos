-- Limpia los datos del emisor de TODOS los negocios (11-nov-2026).
--
-- ESCRIBE en prod. Pegar completo en el SQL Editor: devuelve UNA tabla con cada
-- campo que cambió, antes y después. Correrlo dos veces no cambia nada.
--
-- Por qué: emit-document manda a Alanube estos campos tal como están guardados,
-- y la app y el alta e-CF los guardan tal como se escriben.
--   - ECOBAR AND LOUNGE: RNC '132-96997-9' -> Alanube 400 en sus 95 primeros e-CF.
--   - RIQA FOOD: RNC con guiones.
--   - EL RINCON DE ADDA, PEPPER'S SITE: RNC y razón social con '\r' al final (Excel).
-- Desde el 11-nov el armado del e-CF (_shared/ecf-payload.ts) ya los limpia al
-- mandar. Esto deja limpios también los datos: el papel (B01/B02), el 606/607 y
-- cualquier lector futuro.
--
-- Qué toca, solo en las filas que lo necesitan:
--   fiscal_settings.rnc                  -> solo números
--   fiscal_settings.business_legal_name  -> sin caracteres de control, sin
--                                           espacios repetidos ni a los lados
--   businesses.business_name / branch_name / address
--                                        -> sin caracteres de control ni
--                                           espacios a los lados
-- No inventa nada: un RNC vacío queda vacío.

with fs_antes as (
  select fs.business_id, fs.rnc, fs.business_legal_name
  from public.fiscal_settings fs
  where fs.rnc ~ '[^0-9]'
     or fs.business_legal_name ~ '[[:cntrl:]]|^\s|\s$|\s\s'
),
fs_fix as (
  update public.fiscal_settings fs
     set rnc = regexp_replace(fs.rnc, '[^0-9]', '', 'g'),
         business_legal_name = btrim(regexp_replace(
                                 regexp_replace(fs.business_legal_name, '[[:cntrl:]]+', ' ', 'g'),
                                 '\s{2,}', ' ', 'g'))
    from fs_antes a
   where fs.business_id = a.business_id
  returning fs.business_id, fs.rnc, fs.business_legal_name
),
b_antes as (
  select b.id, b.business_name, b.branch_name, b.address
  from public.businesses b
  where b.business_name ~ '[[:cntrl:]]|^\s|\s$'
     or b.branch_name   ~ '[[:cntrl:]]|^\s|\s$'
     or b.address       ~ '[[:cntrl:]]|^\s|\s$'
),
b_fix as (
  update public.businesses b
     set business_name = btrim(regexp_replace(b.business_name, '[[:cntrl:]]+', ' ', 'g')),
         branch_name   = btrim(regexp_replace(b.branch_name,   '[[:cntrl:]]+', ' ', 'g')),
         address       = btrim(regexp_replace(b.address,       '[[:cntrl:]]+', ' ', 'g'))
    from b_antes a
   where b.id = a.id
  returning b.id, b.business_name, b.branch_name, b.address
),
cambios(negocio, campo, antes, ahora) as (
  select bz.business_name, 'RNC', a.rnc, f.rnc
  from fs_antes a join fs_fix f using (business_id)
  join public.businesses bz on bz.id = a.business_id
  where a.rnc is distinct from f.rnc
  union all
  select bz.business_name, 'Razón social', a.business_legal_name, f.business_legal_name
  from fs_antes a join fs_fix f using (business_id)
  join public.businesses bz on bz.id = a.business_id
  where a.business_legal_name is distinct from f.business_legal_name
  union all
  select f.business_name, 'Nombre del negocio', a.business_name, f.business_name
  from b_antes a join b_fix f using (id)
  where a.business_name is distinct from f.business_name
  union all
  select f.business_name, 'Sucursal', a.branch_name, f.branch_name
  from b_antes a join b_fix f using (id)
  where a.branch_name is distinct from f.branch_name
  union all
  select f.business_name, 'Dirección', a.address, f.address
  from b_antes a join b_fix f using (id)
  where a.address is distinct from f.address
)
select negocio, campo,
       -- Los caracteres invisibles se muestran: \r = salto de línea de Excel.
       replace(replace(replace(antes, E'\r', '\r'), E'\n', '\n'), E'\t', '\t') as antes,
       ahora
from cambios
order by negocio, campo;
