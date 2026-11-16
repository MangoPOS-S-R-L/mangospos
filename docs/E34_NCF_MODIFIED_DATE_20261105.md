# MangoPOS: E34 rechazadas (`ncfModifiedDate`) y avisos de Alanube de otra app — 5 nov 2026

Dos arreglos listos en el disco, **sin commit y sin publicar**:

1. **Notas de crédito E34:** Alanube las rechazaba todas.
2. **Webhook de Alanube:** podía pegarle a un comprobante de MangoPOS el aviso de una empresa de otra app.

## 1. Notas de crédito E34 rechazadas por Alanube

### Qué pasa

```
Alanube 400 on POST /credit-notes
{"code":400,"message":["instance.informationReference requires property \"ncfModifiedDate\""]}
```

`_shared/ecf-payload.ts` mandaba la fecha del comprobante que se anula como
`informationReference.ncfModificationDate`. Alanube la exige como **`ncfModifiedDate`**.
Por eso **ninguna** E34 de MangoPOS llega a la DGII.

Se encontró al emitir las primeras E34 de Busi Pos Web, que usa una copia exacta
de este `ecf-payload.ts`. Allá ya se corrigió y se publicó, y las notas salieron
(`E340000000002` y `E340000000003` de Maranatha).

### El arreglo

- `supabase/functions/_shared/ecf-payload.ts`, línea 249:
  `ncfModificationDate: modifiedDate` → `ncfModifiedDate: modifiedDate`
- `supabase/functions/_shared/ecf-payload_test.ts`, línea 264: la prueba espera `ncfModifiedDate`.
- `deno test --no-check --allow-read --allow-net supabase/functions/_shared/ecf-payload_test.ts` → 38 pasan.

El archivo sigue **idéntico** al de `flutter_shop+/supabase/functions/_shared/ecf-payload.ts`.
Si se cambia aquí, hay que cambiarlo allá.

### Las E34 que ya fallaron: NO se reenvían

Decisión del dueño (5 nov 2026): **el cliente no va a cancelar esas facturas.** Se
quedan como están:

- La E34 queda en `rejected`. Alanube la frenó antes de la DGII, así que para la
  DGII nunca existió.
- La factura que esa nota iba a anular **sigue válida ante la DGII**.

Si en MangoPOS esa venta sigue marcada como anulada, los reportes del POS no la
cuentan y la DGII sí. Conviene revisarlo caso por caso. Para verlas, sin cambiar nada:

```sql
select fd.business_id, fd.ncf_number as nota, fd.issued_at,
       r.ncf_number as factura, r.status as estado_factura, r.total
  from fiscal_documents fd
  left join fiscal_documents r on r.id = fd.related_document_id
 where fd.ncf_type::text = 'E34'
   and fd.alanube_document_id is null
   and fd.last_error ilike '%ncfModifiedDate%'
 order by fd.issued_at;
```

## 2. Avisos de Alanube de otra app

### Qué pasa

El 5 nov, una empresa de **Busi Pos Web** (Maranatha, RNC 132941519, ULID
`01M69QHQYWFQ5XC9CH81E754E8`) tenía sus webhooks de Alanube apuntando a
`https://supabase.mangopos.do/functions/v1/alanube-webhook`. Su servidor tenía
`ALANUBE_WEBHOOK_URL` copiada de MangoPOS; eso se corrige del lado de Busi Pos Web.

El webhook de MangoPOS busca el documento por su ID de Alanube, y eso no falla.
Pero si no lo encuentra, cae a `fn_alanube_adopt_uncertain(e-NCF)`, que adopta el
aviso si hay **un solo** documento incierto con ese e-NCF, **sin mirar el RNC**.
Cada empresa numera desde `E310000000001`, así que el aviso de otra empresa podía
pegarse a un comprobante de MangoPOS.

### El arreglo

- `supabase/migrations/20261105_0001_adopt_uncertain_by_rnc.sql`, con su
  `_ROLLBACK`: la función recibe además el RNC del emisor y solo cuenta documentos
  de negocios con ese RNC (`fiscal_settings.rnc`, comparado solo por dígitos). Sin
  RNC se porta igual que antes.
- `supabase/functions/alanube-webhook/index.ts`: le pasa `data.companyIdentification`.
- Probado en un Postgres local:
  - Sin RNC, con dos negocios y el mismo e-NCF: no adopta ninguno.
  - Con un RNC ajeno: no adopta.
  - Con el RNC del negocio (aunque venga con guiones): adopta solo el suyo.
  - Queda una sola versión de la función, y el rollback vuelve a la anterior.

Para confirmar que no se pegó nada de Maranatha. Si no devuelve filas, todo bien:

```sql
select id, business_id, ncf_number, ecf_status, alanube_document_id
  from fiscal_documents
 where alanube_document_id in (
   '01M6PD689WZE8D84KF0X5BABRE', '01M6PD7R7DYZ366VTS814P4HGC',
   '01M6PH9MY1X6JB9J3WZSXFYQW3', '01M6PH9PMGQDNC1Q5C9W40JWA9'
 );
```

## Cómo publicarlo

### 1. Revisar qué sale

El despliegue sube cada función y `_shared` completo **tal como están en el disco**:

```bash
cd ~/dev/mangospos
git status --short supabase/functions supabase/migrations
```

Lo esperado:

| Archivo | Por qué |
|---|---|
| `_shared/ecf-payload.ts` y `_shared/ecf-payload_test.ts` | arreglo 1 |
| `alanube-webhook/index.ts` | arreglo 2 |
| `migrations/20261105_0001_adopt_uncertain_by_rnc*.sql` | arreglo 2 |
| `ecf-onboarding/index.ts` | trabajo de otra sesión; este despliegue **no** lo publica |

Si aparece otro archivo de `_shared`, revisarlo antes de publicar.

### 2. La migración (SQL Editor del Studio de MangoPOS)

Correr `supabase/migrations/20261105_0001_adopt_uncertain_by_rnc.sql`. Va **antes**
del webhook nuevo, aunque el webhook publicado hoy sigue funcionando con ella.

### 3. Publicar las dos funciones

MangoPOS corre en un **Supabase propio en Coolify** (31.97.40.114, servicio
`n84o0s8s0w08cko8c48gsog4`), no en Supabase Cloud. **`supabase functions deploy`
no sirve aquí**: el 5 nov dio `403` porque apunta a un proyecto de la nube que no es
el de producción. Se publica con el script del repo, que copia al volumen del
edge-runtime y reinicia el contenedor:

```bash
cd ~/dev/mangospos
CHECK=1 ./scripts/deploy_edge_functions.sh emit-document alanube-webhook
```

`CHECK=1` solo lista lo que cambiaría, sin copiar nada. `_shared` viaja **completo**:
si el VPS tiene un archivo de `_shared` más nuevo que el repo (alguien publicó sin
commit), se pisaría sin aviso. Lo que aparezca y no sea `ecf-payload.ts`, revisarlo y,
si hay que dejarlo como está en el VPS, pasarlo en `SKIP_SHARED="archivo.ts"`.

Cuando la lista sea la esperada:

```bash
./scripts/deploy_edge_functions.sh emit-document alanube-webhook
```

### 4. Comprobar

La próxima anulación de una e-CF aceptada debe dejar su E34 en `sent` y luego en
`accepted`:

```sql
select ncf_number, ecf_status, alanube_document_id, left(last_error, 150)
  from fiscal_documents
 where ncf_type::text = 'E34'
 order by issued_at desc
 limit 10;
```

Si una vuelve a `rejected`, el problema es otro: revisar su `last_error`.

**Plazo:** una E34 que sale **más de 30 días** después de la factura que anula va con
`creditNoteIndicator = 1`, y la DGII **no** deja rebajar el ITBIS con ella.
