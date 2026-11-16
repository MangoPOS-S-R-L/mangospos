-- ============================================================================
-- Sophisticated Management — LIMPIEZA DEL CATÁLOGO (CAMBIA DATOS)
--   FOOD SHOP  f054fbc2-3fb7-4e34-a020-11341ff11d84
--   GASTROBAR  af2ec2e7-2cdd-4583-bf5a-7e7476173b72  (EL ENCUENTRO GASTROBAR)
--
-- Decidido con el dueño de la cuenta el 08-nov-2026 a partir de 01..04.
-- Qué hace (en los DOS negocios):
--   1. Nombres de producto: quita espacios sobrantes y pasa a MAYÚSCULAS.
--   2. Categorías: corrige nombres cortados o mal escritos y los iguala entre
--      los dos negocios (AGUAS del GastroBar pasa a AGUAS Y HIELO, como en
--      Food Shop). Une las categorías con el mismo nombre (MENU FIESTA BANDOM
--      del GastroBar): pasa los productos a la que tiene más y apaga la otra.
--   3. Mueve productos mal categorizados: ENSALADA EXTRA de CIGARROS a COCINA
--      (los dos), DESPERADOS de CIGARRILLOS y PAULANER RUBIA GDE de
--      BEBIDAS HIDRATANTES a CERVEZAS EXTRANJERAS (GastroBar).
--   4. Áreas de comanda, solo productos activos:
--      a) tiene UNA área N:M y print_area_code dice otra → print_area_code =
--         la del N:M. Con internet no cambia nada (la app usa primero el
--         N:M); arregla el ruteo sin red.
--      b) sin N:M y print_area_code es un área activa → crea el N:M con esa
--         misma área. No cambia nada de lo que imprime hoy.
--      c) sin N:M y print_area_code no existe o está vacío → toma el área que
--         más usan los productos de su categoría (p. ej. COCINA → cocina).
--
-- NO toca: precios, costos, tax_mode, impuestos, inventario, SKU, códigos de
-- barras, productos inactivos (salvo nombre y categoría), ni borra nada.
--
-- Cómo correr: pegar TODO el archivo en el SQL Editor y ejecutar UNA vez.
-- Si algo no cuadra con el diagnóstico, se detiene con un error y no cambia
-- nada. Al final sale UNA tabla con lo que cambió.
-- Respaldo: public.zz_backup_catalogo_sophisticated_20261108 (RLS encendido y
-- sin políticas: no se ve por la API). Deshacer: 11_deshacer_limpieza.sql.
-- Re-ejecutarlo no hace daño: lo que ya está limpio no se vuelve a tocar.
-- Después: cerrar y abrir la app en las cajas para que bajen el catálogo.
-- ============================================================================

create table if not exists public.zz_backup_catalogo_sophisticated_20261108 (
  id       bigserial primary key,
  corrida  timestamptz not null,
  tipo     text not null,   -- menu_item | categoria | nm_insertado (+ _deshecho)
  negocio  text not null,
  ref_id   uuid not null,
  datos    jsonb not null   -- la fila ANTES del cambio
);
alter table public.zz_backup_catalogo_sophisticated_20261108 enable row level security;

do $norm$
declare
  v_corrida constant timestamptz := clock_timestamp();
  v_n int;
  v_txt text;
begin
  -- Clave de comparación: minúsculas, sin acentos, solo letras y números.
  create or replace function pg_temp.clave(t text) returns text
  language sql immutable as $f$
    select regexp_replace(
             translate(lower(coalesce(t, '')), 'áéíóúüñàèìòùÁÉÍÓÚÜÑÀÈÌÒÙ',
                                               'aeiouunaeiouaeiouunaeiou'),
             '[^a-z0-9]+', '', 'g')
  $f$;
  -- Nombre limpio: espacios simples, sin bordes, MAYÚSCULAS (con acentos).
  create or replace function pg_temp.limpio(t text) returns text
  language sql immutable as $f$
    select translate(upper(btrim(regexp_replace(t, '\s+', ' ', 'g'))),
                     'áéíóúüñàèìòù', 'ÁÉÍÓÚÜÑÀÈÌÒÙ')
  $f$;

  -- Marca de la corrida: el reporte de abajo muestra SOLO esta corrida.
  insert into public.zz_backup_catalogo_sophisticated_20261108
         (corrida, tipo, negocio, ref_id, datos)
  values (v_corrida, 'corrida', 'AMBOS', '00000000-0000-0000-0000-000000000000',
          '{}'::jsonb);

  create temp table t_biz on commit drop as
  select * from (values
    ('FOOD SHOP', 'f054fbc2-3fb7-4e34-a020-11341ff11d84'::uuid),
    ('GASTROBAR', 'af2ec2e7-2cdd-4583-bf5a-7e7476173b72'::uuid)
  ) v(negocio, id);

  if (select count(*) from public.businesses where id in (select id from t_biz)) <> 2 then
    raise exception 'No encuentro los 2 negocios. No se cambió nada.';
  end if;

  -- ── 2. Categorías ────────────────────────────────────────────────────────
  create temp table t_cat on commit drop as
  select c.id, c.business_id, b.negocio, c.name as antes, c.is_active,
         coalesce(r.despues, pg_temp.limpio(c.name)) as despues
  from public.categories c
  join t_biz b on b.id = c.business_id
  left join (values
    ('BEBIDAS ALCOHOLICA',    'BEBIDAS ALCOHOLICAS'),
    ('BEBIDAS HIDRATANTESES', 'BEBIDAS HIDRATANTES'),
    ('CIGARILLOS ELECTR',     'CIGARRILLOS ELECTRONICOS'),
    ('CERVEZAS ARTESAN',      'CERVEZAS ARTESANALES'),
    ('CERVEZAS NACIONAL',     'CERVEZAS NACIONALES'),
    ('COCKTELES',             'COCTELES'),
    ('PRODUCTOS LACTE',       'PRODUCTOS LACTEOS'),
    ('AGUAS',                 'AGUAS Y HIELO')
  ) r(antes, despues) on pg_temp.limpio(c.name) = r.antes;

  -- Un nombre nuevo no puede chocar con OTRA categoría del mismo negocio que
  -- ya se llame así (eso sería una fusión que nadie decidió).
  select string_agg(distinct t.negocio || ': ' || t.despues, ', ') into v_txt
  from t_cat t
  join t_cat o on o.business_id = t.business_id and o.id <> t.id
              and pg_temp.clave(o.antes) = pg_temp.clave(t.despues)
  where pg_temp.clave(t.antes) <> pg_temp.clave(t.despues);
  if v_txt is not null then
    raise exception 'El nuevo nombre ya existe en otra categoría (%). No se cambió nada.', v_txt;
  end if;

  -- Categorías repetidas (misma clave en el mismo negocio): se queda la de
  -- más productos activos; las otras pasan sus productos y se apagan.
  create temp table t_cat_merge on commit drop as
  with k as (
    select t.*, pg_temp.clave(t.despues) as k,
           (select count(*) from public.menu_items mi
            where mi.category_id = t.id and mi.is_active) as activos
    from t_cat t
  ),
  r as (
    select k.*, row_number() over (partition by business_id, k
                                   order by activos desc, is_active desc, id) as rn,
           count(*) over (partition by business_id, k) as n
    from k
  )
  select d.id as from_id, w.id as to_id, d.negocio, d.despues as nombre, d.activos
  from r d
  join r w on w.business_id = d.business_id and w.k = d.k and w.rn = 1
  where d.rn > 1;

  if (select count(*) from t_cat_merge) > 2 then
    raise exception 'Hay % categorías repetidas; el diagnóstico decía 1. No se cambió nada.',
      (select count(*) from t_cat_merge);
  end if;

  -- ── 1 y 3. Productos: nombre y categoría ─────────────────────────────────
  create temp table t_mi on commit drop as
  select mi.id, b.negocio, mi.business_id, mi.is_active,
         mi.name as name_antes, pg_temp.limpio(mi.name) as name_despues,
         mi.category_id as cat_antes,
         coalesce(m.to_id, mi.category_id) as cat_despues,
         mi.print_area_code as area_antes,
         mi.print_area_code as area_despues,
         null::uuid as nm_area_id
  from public.menu_items mi
  join t_biz b on b.id = mi.business_id
  left join t_cat_merge m on m.from_id = mi.category_id;

  -- Movidas decididas. Cada una debe tocar 0 (ya hecha) o 1 producto.
  create temp table t_mov on commit drop as
  select * from (values
    ('FOOD SHOP', 'ensaladaextra',    'cigarros',             'cocina'),
    ('GASTROBAR', 'ensaladaextra',    'cigarros',             'cocina'),
    ('GASTROBAR', 'desperados',       'cigarrillos',          'cervezasextranjeras'),
    ('GASTROBAR', 'paulanerrubiagde', 'bebidashidratanteses', 'cervezasextranjeras')
  ) v(negocio, prod, desde, hasta);

  select string_agg(format('%s %s: %s categorías destino', m.negocio, m.hasta, x.n), ', ')
    into v_txt
  from t_mov m
  cross join lateral (
    select count(*) as n from t_cat c
    where c.negocio = m.negocio and pg_temp.clave(c.antes) = m.hasta
      and c.id not in (select from_id from t_cat_merge)
  ) x
  where x.n <> 1;
  if v_txt is not null then
    raise exception 'Destino de la movida no es único (%). No se cambió nada.', v_txt;
  end if;

  select string_agg(format('%s %s: %s productos', m.negocio, m.prod, x.n), ', ')
    into v_txt
  from t_mov m
  cross join lateral (
    select count(*) as n
    from t_mi t
    join t_cat c on c.id = t.cat_antes
    where t.negocio = m.negocio and pg_temp.clave(t.name_antes) = m.prod
      and pg_temp.clave(c.antes) = m.desde
  ) x
  where x.n > 1;
  if v_txt is not null then
    raise exception 'Movida toca más de 1 producto (%). No se cambió nada.', v_txt;
  end if;

  update t_mi t
     set cat_despues = d.id
  from t_mov m, t_cat c, t_cat d
  where t.negocio = m.negocio
    and pg_temp.clave(t.name_antes) = m.prod
    and c.id = t.cat_antes and pg_temp.clave(c.antes) = m.desde
    and d.negocio = m.negocio and pg_temp.clave(d.antes) = m.hasta
    and d.id not in (select from_id from t_cat_merge);

  -- ── 4. Áreas de comanda (solo activos) ──────────────────────────────────
  create temp table t_nm on commit drop as
  select x.menu_item_id, a.id as area_id, a.code, a.is_active
  from public.menu_item_print_areas x
  join public.print_areas a on a.id = x.print_area_id
  join t_mi t on t.id = x.menu_item_id and a.business_id = t.business_id;

  create temp table t_area on commit drop as
  select distinct on (a.business_id, a.code) a.business_id, a.code, a.id
  from public.print_areas a
  where a.business_id in (select id from t_biz) and a.is_active
  order by a.business_id, a.code, a.created_at, a.id;

  -- Área que más usan los productos activos de cada categoría (ya fusionada).
  create temp table t_cat_area on commit drop as
  select distinct on (t.business_id, t.cat_despues)
         t.business_id, t.cat_despues as category_id, n.code
  from t_mi t
  join t_nm n on n.menu_item_id = t.id and n.is_active
  where t.is_active and t.cat_despues is not null
  group by t.business_id, t.cat_despues, n.code
  order by t.business_id, t.cat_despues, count(*) desc, n.code;

  -- a) una sola área N:M y el código legacy dice otra.
  update t_mi t
     set area_despues = s.code
  from (select menu_item_id, min(code) as code
        from t_nm group by menu_item_id
        having count(distinct code) = 1) s
  where s.menu_item_id = t.id and t.is_active
    and t.area_antes is distinct from s.code;

  -- b) sin N:M y el código legacy es un área activa: crear el N:M igual.
  update t_mi t
     set nm_area_id = a.id
  from t_area a
  where t.is_active
    and not exists (select 1 from t_nm n where n.menu_item_id = t.id)
    and a.business_id = t.business_id and a.code = t.area_antes;

  -- c) sin N:M y código inexistente o vacío: área de la categoría.
  update t_mi t
     set area_despues = ca.code, nm_area_id = a.id
  from t_cat_area ca
  join t_area a on a.business_id = ca.business_id and a.code = ca.code
  where t.is_active
    and not exists (select 1 from t_nm n where n.menu_item_id = t.id)
    and not exists (select 1 from t_area x
                    where x.business_id = t.business_id and x.code = t.area_antes)
    and ca.business_id = t.business_id and ca.category_id = t.cat_despues;

  -- Topes contra sorpresas (diagnóstico: ~80 nombres, ~45 áreas).
  select count(*) into v_n from t_mi where name_despues is distinct from name_antes;
  if v_n > 200 then
    raise exception '% nombres por cambiar; el diagnóstico decía ~80. No se cambió nada.', v_n;
  end if;
  select count(*) into v_n from t_mi
  where area_despues is distinct from area_antes or nm_area_id is not null;
  if v_n > 120 then
    raise exception '% productos con cambio de área; el diagnóstico decía ~45. No se cambió nada.', v_n;
  end if;

  -- ── Respaldo (fila completa ANTES del cambio) ────────────────────────────
  insert into public.zz_backup_catalogo_sophisticated_20261108
         (corrida, tipo, negocio, ref_id, datos)
  select v_corrida, 'menu_item', t.negocio, t.id, to_jsonb(mi)
  from t_mi t
  join public.menu_items mi on mi.id = t.id
  where t.name_despues is distinct from t.name_antes
     or t.cat_despues  is distinct from t.cat_antes
     or t.area_despues is distinct from t.area_antes;

  insert into public.zz_backup_catalogo_sophisticated_20261108
         (corrida, tipo, negocio, ref_id, datos)
  select v_corrida, 'categoria', t.negocio, t.id, to_jsonb(c)
  from t_cat t
  join public.categories c on c.id = t.id
  where t.despues is distinct from t.antes
     or (t.id in (select from_id from t_cat_merge) and t.is_active);

  -- ── Cambios ─────────────────────────────────────────────────────────────
  update public.menu_items mi
     set name = t.name_despues,
         category_id = t.cat_despues,
         print_area_code = t.area_despues
  from t_mi t
  where mi.id = t.id
    and (t.name_despues is distinct from t.name_antes
      or t.cat_despues  is distinct from t.cat_antes
      or t.area_despues is distinct from t.area_antes);

  with ins as (
    insert into public.menu_item_print_areas (menu_item_id, print_area_id)
    select t.id, t.nm_area_id from t_mi t where t.nm_area_id is not null
    on conflict do nothing
    returning menu_item_id, print_area_id
  )
  insert into public.zz_backup_catalogo_sophisticated_20261108
         (corrida, tipo, negocio, ref_id, datos)
  select v_corrida, 'nm_insertado', t.negocio, ins.menu_item_id,
         jsonb_build_object('menu_item_id', ins.menu_item_id,
                            'print_area_id', ins.print_area_id)
  from ins
  join t_mi t on t.id = ins.menu_item_id;

  update public.categories c
     set name = t.despues
  from t_cat t
  where c.id = t.id and t.despues is distinct from t.antes;

  update public.categories c
     set is_active = false
  where c.id in (select from_id from t_cat_merge) and c.is_active;
end
$norm$;

-- ── Reporte de ESTA corrida (una sola tabla) ───────────────────────────────
with ult as (
  select max(corrida) as corrida
  from public.zz_backup_catalogo_sophisticated_20261108
  where tipo = 'corrida'
),
bk as (
  select b.* from public.zz_backup_catalogo_sophisticated_20261108 b, ult
  where b.corrida = ult.corrida
),
mi as (
  select bk.negocio, bk.datos as antes, to_jsonb(m) as ahora
  from bk join public.menu_items m on m.id = bk.ref_id
  where bk.tipo = 'menu_item'
),
r(negocio, orden, cambio, total, ejemplos) as (
  select negocio, 1, 'Nombre de producto', count(*),
         string_agg(format('%s → %s', antes->>'name', ahora->>'name'), ' | '
                    order by ahora->>'name')
  from mi where antes->>'name' is distinct from ahora->>'name'
  group by negocio
  union all
  select mi.negocio, 2, 'Categoría de producto', count(*),
         string_agg(format('%s: %s → %s', mi.ahora->>'name', ca.name, cn.name), ' | ')
  from mi
  left join public.categories ca on ca.id = (mi.antes->>'category_id')::uuid
  left join public.categories cn on cn.id = (mi.ahora->>'category_id')::uuid
  where mi.antes->>'category_id' is distinct from mi.ahora->>'category_id'
  group by mi.negocio
  union all
  select negocio, 3, 'print_area_code', count(*),
         string_agg(format('%s: %s → %s', ahora->>'name',
                           coalesce(nullif(antes->>'print_area_code', ''), '(vacío)'),
                           ahora->>'print_area_code'), ' | ' order by ahora->>'name')
  from mi where antes->>'print_area_code' is distinct from ahora->>'print_area_code'
  group by negocio
  union all
  select bk.negocio, 4, 'Área N:M creada', count(*),
         string_agg(format('%s → %s', m.name, a.code), ' | ' order by m.name)
  from bk
  join public.menu_items m on m.id = (bk.datos->>'menu_item_id')::uuid
  join public.print_areas a on a.id = (bk.datos->>'print_area_id')::uuid
  where bk.tipo = 'nm_insertado'
  group by bk.negocio
  union all
  select bk.negocio, 5, 'Categoría', count(*),
         string_agg(format('%s → %s%s', bk.datos->>'name', c.name,
                           case when c.is_active then '' else ' (APAGADA)' end), ' | ')
  from bk join public.categories c on c.id = bk.ref_id
  where bk.tipo = 'categoria'
  group by bk.negocio
  union all
  select b.negocio, 6, 'SIGUE sin área válida (revisar a mano)', count(m.id),
         coalesce(string_agg(format('%s (code %s)', m.name,
                                    coalesce(nullif(m.print_area_code, ''), 'vacío')),
                             ' | ' order by m.name) filter (where m.id is not null), '—')
  from (values ('FOOD SHOP', 'f054fbc2-3fb7-4e34-a020-11341ff11d84'::uuid),
               ('GASTROBAR', 'af2ec2e7-2cdd-4583-bf5a-7e7476173b72'::uuid)) b(negocio, id)
  left join public.menu_items m
    on m.business_id = b.id and m.is_active
   and not exists (select 1 from public.menu_item_print_areas x
                   join public.print_areas a on a.id = x.print_area_id
                   where x.menu_item_id = m.id and a.is_active)
  group by b.negocio
)
select negocio, cambio, total, ejemplos
from r
order by negocio, orden;
