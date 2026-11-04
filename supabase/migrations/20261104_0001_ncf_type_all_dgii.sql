-- =============================================================================
-- 20261104_0001 — Todos los tipos de comprobante de la DGII en el enum ncf_type
-- =============================================================================
--
-- PROBLEMA (2026-11-04): un cliente quiere cargar todas sus secuencias
-- (notas de credito, gubernamental, y el resto). La pantalla de secuencias
-- ahora ofrece el catalogo completo de la DGII, pero el enum public.ncf_type
-- solo tenia B01, B02, B03, B04, B14, B15, B16, E31-E34, E44 y E45: cualquier
-- otro tipo reventaba al guardar la secuencia (22P02 invalid input value for
-- enum ncf_type).
--
-- QUE HACE: agrega los codigos que faltan para completar las dos series:
--   Papel (Bxx):  B01 B02 B03 B04 B11 B12 B13 B14 B15 B16 B17
--   e-CF  (Exx):  E31 E32 E33 E34 E41 E43 E44 E45 E46 E47
-- B03/B04 ya vienen de 20260903_0001; se repiten con `if not exists` por si
-- esa migracion no corrio en alguna base.
--
-- Agregar un valor al enum no cambia ningun dato ni ninguna funcion: solo deja
-- de rechazar esos codigos. Que la caja los ofrezca al cobrar lo decide la app.
--
-- Va SIN begin/commit: Postgres no deja usar un valor de enum en la misma
-- transaccion en que se agrega, y `add value if not exists` es idempotente.
-- =============================================================================

alter type public.ncf_type add value if not exists 'B03';
alter type public.ncf_type add value if not exists 'B04';
alter type public.ncf_type add value if not exists 'B11';
alter type public.ncf_type add value if not exists 'B12';
alter type public.ncf_type add value if not exists 'B13';
alter type public.ncf_type add value if not exists 'B17';
alter type public.ncf_type add value if not exists 'E41';
alter type public.ncf_type add value if not exists 'E43';
alter type public.ncf_type add value if not exists 'E46';
alter type public.ncf_type add value if not exists 'E47';
