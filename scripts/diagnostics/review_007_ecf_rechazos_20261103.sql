-- 007 BAR & SNACK (3c5c3b8e-28e6-45f0-8dc7-85e3efe8d30c): ¿por qué se rechazan los e-CF?
-- SOLO LECTURA. Pegar completo en el SQL Editor: devuelve UNA sola tabla.
--
-- Cubre los dos caminos donde un comprobante de 007 puede salir "rechazado":
--   A) Ventas reales: fiscal_documents (ecf_status / last_error) + alanube_emit_outbox
--      (error, http, outcome) + alanube_webhook_inbox (governmentResponse COMPLETO de la
--      DGII; el webhook solo guarda en last_error el PRIMER mensaje).
--   B) Certificación: ecf_test_set_cases (set de pruebas / simulación) con los mensajes
--      que devolvió la DGII.
-- Secciones: 1 config · 2 resumen 60 días · 3 motivos agrupados · 4 últimos 20 con
-- detalle · 5 set de pruebas.

set max_parallel_workers_per_gather = 0;

with params as (
  select '3c5c3b8e-28e6-45f0-8dc7-85e3efe8d30c'::uuid as bid,
         now() - interval '60 days'                    as desde
),
docs as materialized (
  select fd.id, fd.ncf_type::text as ncf_type, fd.ncf_number, fd.ecf_status, fd.status,
         fd.total, fd.customer_name, fd.customer_rnc, fd.last_error, fd.issued_at,
         fd.alanube_document_id,
         ob.status   as ob_status,
         ob.attempts as ob_attempts,
         ob.error    as ob_error,
         to_jsonb(ob) ->> 'last_http_status' as ob_http,
         to_jsonb(ob) ->> 'last_outcome'     as ob_outcome
  from public.fiscal_documents fd
  cross join params p
  left join public.alanube_emit_outbox ob on ob.fiscal_document_id = fd.id
  where fd.business_id = p.bid
    and fd.is_electronic = true
    and fd.issued_at >= p.desde
),
malos as materialized (
  select d.*
  from docs d
  where coalesce(d.ecf_status, '') not in ('accepted', 'sent', 'pending')
     or d.ob_status in ('failed', 'uncertain')
     or (d.ecf_status = 'pending' and d.last_error is not null)
),
wh as materialized (
  select distinct on (x.alanube_id) x.alanube_id, x.legal, x.gr, x.received_at
  from (
    select coalesce(w.payload -> 'data' ->> 'id', w.payload ->> 'id') as alanube_id,
           coalesce(w.payload -> 'data' ->> 'legalStatus', w.payload ->> 'legalStatus') as legal,
           coalesce(w.payload -> 'data' -> 'governmentResponse', w.payload -> 'governmentResponse') as gr,
           w.received_at
    from public.alanube_webhook_inbox w, params p
    where w.received_at >= p.desde
  ) x
  where x.alanube_id in (select alanube_document_id from malos where alanube_document_id is not null)
  order by x.alanube_id, x.received_at desc
)
select orden, seccion, detalle, n, desde, hasta, ejemplo
from (
  -- 1 · Configuración ------------------------------------------------------
  select 1 as orden, '1 config fiscal' as seccion,
         format('rnc=%s (solo digitos 9/11: %s) | razon=%s | ecf_enabled=%s | ncf_defecto=%s | ambiente=%s',
                fs.rnc, (fs.rnc ~ '^(\d{9}|\d{11})$'), fs.business_legal_name, fs.ecf_enabled,
                fs.default_ncf_type, fs.ecf_environment) as detalle,
         null::bigint as n, null::timestamptz as desde, null::timestamptz as hasta, null::text as ejemplo
  from public.fiscal_settings fs, params p
  where fs.business_id = p.bid

  union all
  select 2, '1 config negocio',
         format('nombre=%s | sucursal=%s | direccion=%s', b.business_name, b.branch_name,
                coalesce(b.address, '<<NULL: emit-document no arma el emisor>>')),
         null, null, null, null
  from public.businesses b, params p
  where b.id = p.bid

  union all
  select 3, '1 config alanube',
         format('company=%s | env=%s | mode=%s | cert=%s | webhooks=%s',
                s.alanube_company_id, s.environment, s.mode, s.certification_status, s.webhooks_configured),
         null, s.created_at, s.updated_at, null
  from public.business_alanube_settings s, params p
  where s.business_id = p.bid

  union all
  select 4, '1 config alta e-CF',
         format('alanube=%s | vinculada=%s | autorizada_dgii=%s | set_cargado=%s',
                o.alanube_company_id, o.company_linked_at,
                to_jsonb(o) ->> 'dgii_authorized_at', to_jsonb(o) ->> 'test_set_loaded_at'),
         null, o.created_at, o.updated_at, null
  from public.ecf_onboarding o, params p
  where o.business_id = p.bid

  union all
  select 5, '1 config secuencia e-CF',
         format('%s prefijo=%s rango=%s-%s actual=%s vence=%s activa=%s',
                q.ncf_type, q.prefix, q.range_start, q.range_end, q.current_number,
                coalesce(q.expiration_date::text, 'NULL'), q.is_active),
         null, q.created_at, null, null
  from public.ncf_sequences q, params p
  where q.business_id = p.bid
    and q.ncf_type::text like 'E%'

  -- 2 · Resumen 60 días ----------------------------------------------------
  union all
  select 10, '2 resumen 60 dias',
         format('%s | ecf_status=%s | doc=%s | outbox=%s', d.ncf_type, d.ecf_status, d.status,
                coalesce(d.ob_status, '(sin outbox)')),
         count(*), min(d.issued_at), max(d.issued_at), max(d.ncf_number)
  from docs d
  group by d.ncf_type, d.ecf_status, d.status, d.ob_status

  -- 3 · Motivos agrupados --------------------------------------------------
  union all
  select 20, '3 motivo',
         format('[%s/%s http=%s %s] %s', m.ecf_status, coalesce(m.ob_status, '-'), coalesce(m.ob_http, '-'),
                coalesce(m.ob_outcome, '-'),
                left(coalesce(m.last_error, m.ob_error, '(sin mensaje)'), 400)),
         count(*), min(m.issued_at), max(m.issued_at), max(m.ncf_number)
  from malos m
  group by m.ecf_status, m.ob_status, m.ob_http, m.ob_outcome,
           left(coalesce(m.last_error, m.ob_error, '(sin mensaje)'), 400)

  -- 4 · Últimos 20 con el detalle completo de la DGII ----------------------
  union all
  select 30, '4 rechazado',
         format('%s | total=%s | cliente=%s | rnc_cliente=%s | intentos=%s | dgii_legal=%s | dgii=%s | error=%s',
                u.ncf_number, u.total, u.customer_name, coalesce(u.customer_rnc, '-'),
                coalesce(u.ob_attempts::text, '-'), coalesce(wh.legal, '-'),
                coalesce(wh.gr::text, '-'),
                left(coalesce(u.last_error, u.ob_error, '-'), 600)),
         null, u.issued_at, wh.received_at, u.id::text
  from (select * from malos order by issued_at desc limit 20) u
  left join wh on wh.alanube_id = u.alanube_document_id

  -- 5 · Set de pruebas DGII (certificación) --------------------------------
  union all
  select 40, '5 set pruebas',
         format('%s | %s | %s', coalesce(to_jsonb(c) ->> 'kind', 'ecf'), c.ecf_type, c.status),
         count(*), min(c.sent_at), max(c.checked_at), max(c.encf)
  from public.ecf_test_set_cases c, params p
  where c.business_id = p.bid
  group by coalesce(to_jsonb(c) ->> 'kind', 'ecf'), c.ecf_type, c.status

  union all
  select 41, '5 set pruebas rechazado',
         format('%s %s caso=%s total=%s | %s', t.encf, t.ecf_type, t.case_id, t.total,
                left(coalesce(t.messages::text, '(sin mensajes)'), 800)),
         null, t.sent_at, t.checked_at, t.status
  from (
    select c.*
    from public.ecf_test_set_cases c, params p
    where c.business_id = p.bid
      and c.status in ('rejected', 'error', 'conditional')
    order by c.checked_at desc nulls last
    limit 20
  ) t
) r
order by orden, desde desc nulls last;
