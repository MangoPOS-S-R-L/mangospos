# Documentación Completa: Notas de Venta (Estado Actual)

Este documento describe el funcionamiento completo del módulo de **Notas de Venta** en **MangoPOS** tal como opera actualmente, abarcando desde su activación en la **App Dashboard** hasta todo su ciclo de vida dentro de la **App del Restaurante (POS)** y la base de datos.

---

## 1. ¿Qué es una Nota de Venta en MangoPOS?

La **Nota de Venta** es un documento de venta **no fiscal** con numeración propia del negocio (por ejemplo `NV-000123`).

* **Impacto operativo:** Registra una venta real — **entra el dinero a caja, descuenta inventario y suma en los reportes de ventas**.
* **Impacto fiscal:** **No consume secuencias NCF ni e-NCF**, no se envía a Alanube/DGII y **no aparece en el 607**.
* **Almacenamiento separado:** Vive en `public.sales_notes` y no en `public.fiscal_documents` (esta última queda reservada exclusivamente para documentos fiscales).

---

## 2. Activación y Configuración (Desde la App Dashboard)

La app del restaurante **no tiene switch ni pantalla de configuración** para notas de venta (se retiró de Configuración Fiscal del POS para evitar cambios locales desde caja). Todo se administra desde la **App Dashboard** escribiendo en `public.business_settings`.

### Columnas en `public.business_settings`

| Columna | Tipo | Default | Quién la escribe | Descripción |
| :--- | :--- | :--- | :--- | :--- |
| `sales_note_enabled` | `boolean` | `false` | Dashboard | Interruptor principal que habilita/deshabilita el módulo para el negocio. |
| `sales_note_prefix` | `text` | `'NV-'` | Dashboard | Prefijo impreso en el correlativo del ticket (si viene vacío, el POS usa `'NV-'`). |
| `sales_note_limit` | `integer` | `3` | Dashboard | Cantidad de notas de venta consecutivas permitidas antes de exigir una factura fiscal (`> 0`). |
| `sales_note_count` | `integer` | `0` | PostgreSQL (Trigger) | Contador del ciclo vigente. **Solo lectura** en Dashboard y POS. |
| `sales_note_default` | `boolean` | `false` | Dashboard (legacy) | Conservado por compatibilidad en el modelo. |

### Triggers requeridos en PostgreSQL (Supabase)

Para que el servidor lleve el conteo del ciclo y fuerce la factura al llegar al límite, deben estar activos los triggers de la migración `supabase/migrations/20261122_0001_restore_sales_note_cycle.sql`:

* `trg_account_sales_note_cycle` sobre `public.sales_notes` (incrementa `sales_note_count` al emitir una nota).
* `trg_account_sales_note_cycle` sobre `public.fiscal_documents` (reinicia `sales_note_count` a `0` al cerrar con factura fiscal de consumo en efectivo).

### Ejemplo de guardado desde el Dashboard

```typescript
await supabase
  .from('business_settings')
  .upsert(
    {
      business_id: businessId,
      sales_note_enabled: enabled,
      sales_note_prefix: prefix.trim() || 'NV-',
      sales_note_limit: Math.max(1, Math.floor(limit || 3)),
    },
    { onConflict: 'business_id' },
  );
```

> El POS solo **lee** estos ajustes (`PosSettingsRepository.getBusinessFeatures`). Al guardar otras banderas del negocio desde el POS (cocina, delivery, inventario), las columnas `sales_note_*` se excluyen del payload para no pisar lo configurado en el Dashboard.

---

## 3. Reglas de Negocio (`SalesNotePolicy`)

La política central vive en `lib/core/fiscal/sales_note_policy.dart` y exige **todas** estas condiciones simultáneamente para permitir y preseleccionar una Nota de Venta:

1. **Módulo activo:** `sales_note_enabled == true`.
2. **Cupo disponible en el ciclo:** `sales_note_limit > 0` y `sales_note_count < sales_note_limit`.
3. **Solo Consumidor Final:** El tipo fiscal del cobro debe ser **`B02` o `E32`** (incluyendo códigos cortos `'02'` / `'32'`).
4. **Solo Efectivo:** Todos los métodos de pago del cobro deben tener código `'cash'`.

Si **cualquiera** de estas condiciones falla (por ejemplo: pago con tarjeta, transferencia, crédito, pago mixto efectivo+tarjeta, crédito fiscal `B01`/`E31`, o límite del ciclo alcanzado), `allowsNote(...)` devuelve `false`.

---

## 4. Funcionamiento en la App del Restaurante (POS)

### A. Carga inicial de configuración
Al abrir el modal de cobro, `PosSettingsRepository.getBusinessFeatures(businessId)` lee la fila de `business_settings` (con caché local para funcionar también offline) e inicializa `SalesNotePolicy(enabled, notesBeforeInvoice: salesNoteLimit, currentCount: salesNoteCount)`.

### B. Cobro estándar (`PaymentModal` + `PaymentViewModel`)
* **Cuándo aparece el selector:**
  * El botón **«Nota de venta»** (`code: 'NOTA'`, badge `NO FISCAL`) **solo se renderiza cuando `state.salesNoteAvailable == true`** (efectivo + consumidor final + cupo disponible).
  * Si el cajero selecciona **Tarjeta**, **Transferencia**, **Crédito**, o cambia el comprobante a **Crédito Fiscal (`B01`/`E31`)** u otro tipo distinto de consumidor final, el selector de Nota de Venta **desaparece por completo** y se emite el comprobante fiscal correspondiente.
* **Preselección automática:**
  * Al elegir **Efectivo** teniendo **Consumidor Final (`B02`/`E32`)** y cupo disponible, el sistema **preselecciona automáticamente** «Nota de venta».
  * El cajero puede cambiar manualmente a factura tocando el chip de `B02`/`E32` (son excluyentes).
* **Indicador del ciclo en pantalla:**
  * Mientras el método sea efectivo y consumidor final, el modal muestra debajo de los chips:
    * Con cupo: *"Notas de venta utilizadas: X de Y. Después corresponde una factura."*
    * Límite alcanzado: *"Límite de Y notas alcanzado. Esta venta corresponde a factura con comprobante."* (y el cobro queda forzado a factura fiscal).

### C. Cobro dividido (`PaymentSplitDialog` + `PaymentSplitViewModel`)
* Evalúa la lista completa de pagos planificados (`_plannedMethodCodes`):
  * Si todos los abonos son **Efectivo** y el tipo fiscal es **Consumidor Final (`B02`/`E32`)** con cupo disponible, muestra el selector **`Factura | Nota de venta`** preseleccionando Nota de Venta y mostrando el mensaje del ciclo (`salesNoteCycleMessage`).
  * Si se agrega un abono con tarjeta, transferencia u otro método, o si la cuenta es de crédito fiscal, el selector **se oculta automáticamente** (`salesNoteAvailable == false`) y el cobro continúa como factura fiscal.

### D. Emisión en el servidor al confirmar el pago
1. **Marca previa:** Antes de ejecutar el RPC de cobro, si `salesNotePolicy.enabled` está activo, el POS llama a `SalesRepository.markAsSalesNote(...)` para marcar `is_sales_note = true` (o `false` si el cajero eligió factura) en `orders` o en `order_checks` (si es subcuenta).
2. **Decisión final en PostgreSQL:** Al cerrarse la orden o subcuenta dentro del RPC de pago, el servidor vuelve a validar en `fn_sales_note_policy_scope` / `fn_issue_sales_note`:
   * Que `sales_note_enabled` siga encendido.
   * Que todos los pagos completados sean `cash` y de consumidor final (`B02`/`E32`).
   * Que `sales_note_count < sales_note_limit` (protege contra cajas concurrentes que alcancen el límite al mismo tiempo).
3. **Fallback seguro:** Si otra caja agotó el límite mientras el modal estaba abierto y el servidor emite un `fiscal_document` en lugar de una nota, el POS detecta el `fiscalDocument`, apaga `salesNoteSelected`, procesa el e-CF/NCF si aplica y avisa al cajero si la nota no se emitió.

### E. Operación Offline (`OfflinePosService`)
* Si no hay conexión al cobrar con Nota de Venta:
  * **No** solicita ni consume un NCF del Hub local (`offlineNcf` queda `null`), evitando quemar secuencias fiscales autorizadas.
  * Encola la acción `process_payment` con `is_sales_note: state.salesNoteSelected` y `requested_ncf_type`.
* Al recuperar conexión, `OfflinePosService` ejecuta `markAsSalesNote(...)` **antes** de `replayOfflinePayment(...)` para que el servidor emita el documento correcto al reproducir el cobro.

### F. Impresión, Reimpresión y Anulación
* **Impresión del ticket (`PrintTicketService`):**
  * Si existe `salesNoteNumber`, imprime el título **«Nota de venta»** (o copia/reimpresión) y **`No. NV-XXXXXX`**, omitiendo NCF, e-NCF, QR DGII y datos fiscales, e incluye la leyenda centrada **`DOCUMENTO SIN VALOR FISCAL`**.
* **Historial y Reimpresión (`SalesHistoryView` / `invoice_reprint.dart`):**
  * Los cobros cerrados con nota de venta se consultan desde `sales_notes` (identificados por `doc_kind == 'sales_note'` o `sales_note_id`) y se reimprimen sin pasar por flujos de e-CF/DGII.
* **Anulación (`SalesRepository.annulOrder`):**
  * Al anular una orden pagada con Nota de Venta, actualiza la fila en `sales_notes` a `status = 'cancelled'` (con `cancelled_at` y `cancellation_reason`) sin emitir Nota de Crédito fiscal.

---

## 5. Archivos Clave de Referencia

* **Política y reglas:** [`lib/core/fiscal/sales_note_policy.dart`](file:///Users/cristiangomez/dev/mangospos/lib/core/fiscal/sales_note_policy.dart)
* **Modelo de datos:** [`lib/data/models/sales_note.dart`](file:///Users/cristiangomez/dev/mangospos/lib/data/models/sales_note.dart)
* **Lectura de configuración:** [`lib/data/repositories/pos_settings_repository.dart`](file:///Users/cristiangomez/dev/mangospos/lib/data/repositories/pos_settings_repository.dart)
* **Cobro estándar:** [`lib/presentation/payments/state/payment_state.dart`](file:///Users/cristiangomez/dev/mangospos/lib/presentation/payments/state/payment_state.dart), [`lib/presentation/payments/viewmodel/payment_viewmodel.dart`](file:///Users/cristiangomez/dev/mangospos/lib/presentation/payments/viewmodel/payment_viewmodel.dart) y [`lib/presentation/payments/widgets/payment_modal.dart`](file:///Users/cristiangomez/dev/mangospos/lib/presentation/payments/widgets/payment_modal.dart)
* **Cobro dividido:** [`lib/presentation/sales/viewmodel/payment_split_viewmodel.dart`](file:///Users/cristiangomez/dev/mangospos/lib/presentation/sales/viewmodel/payment_split_viewmodel.dart) y [`lib/presentation/sales/view/payment_split_screen.dart`](file:///Users/cristiangomez/dev/mangospos/lib/presentation/sales/view/payment_split_screen.dart)
* **Repositorio y anulación:** [`lib/data/repositories/sales_repository.dart`](file:///Users/cristiangomez/dev/mangospos/lib/data/repositories/sales_repository.dart)
* **Cola offline:** [`lib/core/offline/offline_pos_service.dart`](file:///Users/cristiangomez/dev/mangospos/lib/core/offline/offline_pos_service.dart)
* **Impresión y reimpresión:** [`lib/services/printing/print_ticket_service.dart`](file:///Users/cristiangomez/dev/mangospos/lib/services/printing/print_ticket_service.dart) y [`lib/presentation/cashier/utils/invoice_reprint.dart`](file:///Users/cristiangomez/dev/mangospos/lib/presentation/cashier/utils/invoice_reprint.dart)
* **Migraciones de ciclo:** [`supabase/migrations/20261008_0002_sales_note_cash_cycle.sql`](file:///Users/cristiangomez/dev/mangospos/supabase/migrations/20261008_0002_sales_note_cash_cycle.sql) y [`supabase/migrations/20261122_0001_restore_sales_note_cycle.sql`](file:///Users/cristiangomez/dev/mangospos/supabase/migrations/20261122_0001_restore_sales_note_cycle.sql)
