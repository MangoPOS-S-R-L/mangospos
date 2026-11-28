# Lógica del POS: Notas de Venta

Este documento detalla la lógica exacta implementada en la aplicación **MangoPOS (Flutter)** para el manejo de **Notas de Venta**, cubriendo reglas de validación, carga de configuración, flujo de cobro normal y dividido, operación online/offline, impresión y anulación.

---

## 1. Regla de Decisión (`SalesNotePolicy`)

Archivo: `lib/core/fiscal/sales_note_policy.dart`

```dart
static bool isConsumerFinal(String? fiscalType) =>
    const {'B02', 'E32'}.contains(fullNcfCode(fiscalType));

bool allowsNote({
  required String? fiscalType,
  required Iterable<String> paymentMethodCodes,
}) {
  final methods = paymentMethodCodes.toList();
  return enabled &&
      notesBeforeInvoice > 0 &&
      currentCount < notesBeforeInvoice &&
      isConsumerFinal(fiscalType) &&
      methods.isNotEmpty &&
      methods.every((code) => code.trim().toLowerCase() == 'cash');
}

bool shouldSelectNote({
  required String? fiscalType,
  required Iterable<String> paymentMethodCodes,
}) => allowsNote(
  fiscalType: fiscalType,
  paymentMethodCodes: paymentMethodCodes,
);
```

### Condiciones obligatorias (todas deben cumplirse)
1. **Módulo activo:** `sales_note_enabled == true`.
2. **Cupo disponible en el ciclo:** `sales_note_limit > 0` y `sales_note_count < sales_note_limit`.
3. **Solo Consumidor Final:** El tipo de comprobante del cobro debe ser **`B02`** o **`E32`** (incluyendo variantes cortas `'02'` / `'32'`).
4. **Solo Efectivo:** Todos los métodos de pago del cobro deben tener código `'cash'`.

Si cualquiera de estas condiciones no se cumple (tarjeta, transferencia, crédito, pago mixto, crédito fiscal `B01`/`E31`, o límite alcanzado), `allowsNote(...)` devuelve `false`.

---

## 2. Carga de Configuración en el POS

Archivos: `lib/data/repositories/pos_settings_repository.dart`, `lib/presentation/payments/viewmodel/payment_viewmodel.dart`

1. Al inicializar el cobro, el POS lee `public.business_settings` mediante `PosSettingsRepository.getBusinessFeatures(businessId)` (con caché local para funcionar también offline).
2. Inicializa la política en memoria:
   ```dart
   _salesNotePolicy = SalesNotePolicy(
     enabled: features.salesNoteEnabled,
     notesBeforeInvoice: features.salesNoteLimit,
     currentCount: features.salesNoteCount,
   );
   ```
3. El POS **nunca escribe** las columnas `sales_note_*` al guardar otros ajustes del negocio; la activación, prefijo y límite se administran exclusivamente desde la App Dashboard.

---

## 3. Cobro Estándar (`PaymentViewModel` + `PaymentModal`)

Archivos: `lib/presentation/payments/viewmodel/payment_viewmodel.dart`, `lib/presentation/payments/state/payment_state.dart`, `lib/presentation/payments/widgets/payment_modal.dart`

### Transiciones de estado
* **Al seleccionar método de pago (`selectPaymentMethod`):**
  Llama `_applySalesNotePolicy(selectDefault: true)`:
  * Si es `cash` + `B02`/`E32` + hay cupo → `salesNoteAvailable = true` y **preselecciona** la nota (`salesNoteSelected = true`).
  * Si es `card`, `transfer`, `credit` o se alcanzó el límite → `salesNoteAvailable = false` y `salesNoteSelected = false`.
* **Al seleccionar un NCF (`selectNcfType`):**
  Fuerza `salesNoteSelected = false` y llama `_applySalesNotePolicy()`:
  * Si eligió `B01`/`E31` (u otro no consumidor final) → `salesNoteAvailable = false` y el selector de Nota de Venta desaparece.
  * Si eligió `B02`/`E32` manualmente → desmarca la nota para emitir factura, pero mantiene disponible el botón de Nota de Venta por si el cajero desea volver a seleccionarlo.
* **Al tocar Nota de Venta (`selectSalesNote`):**
  Solo actúa si `state.salesNoteAvailable == true`, marcando `salesNoteSelected = true`.

### Renderizado en UI (`PaymentModal`)
* El chip **«Nota de venta»** (`code: 'NOTA'`, etiqueta `NO FISCAL`) **únicamente se renderiza cuando `state.salesNoteAvailable == true`**.
* Con tarjeta, transferencia, crédito o un comprobante que no sea consumidor final, el selector de Nota de Venta **no se muestra**.
* Cuando el módulo está encendido y el cobro es en efectivo a consumidor final, muestra el contador del ciclo:
  * Con cupo: *"Notas de venta utilizadas: X de Y. Después corresponde una factura."*
  * Límite alcanzado: *"Límite de Y notas alcanzado. Esta venta corresponde a factura con comprobante."*

---

## 4. Cobro Dividido (`PaymentSplitViewModel` + `PaymentSplitDialog`)

Archivos: `lib/presentation/sales/viewmodel/payment_split_viewmodel.dart`, `lib/presentation/sales/view/payment_split_screen.dart`

* Evalúa el plan completo de métodos (`_plannedMethodCodes`: transacciones ya agregadas + método activo si aún falta saldo por cubrir).
* Cada cambio en método (`setMethod`), adición (`addTransaction`) o eliminación (`removeTransaction`) recalcula `_applySalesNotePolicy()`:
  * Si todos los métodos del plan son `cash` + el tipo fiscal es `B02`/`E32` + hay cupo → muestra el toggle `Factura | Nota de venta` y lo preselecciona.
  * Si entra cualquier pago con tarjeta/transferencia o un comprobante no consumidor final → `salesNoteAvailable = false` y el toggle se oculta por completo.
* Muestra `salesNoteCycleMessage` mientras el cobro participe en el ciclo de efectivo a consumidor final.

---

## 5. Confirmación del Pago (Online y Offline)

Archivos: `lib/presentation/payments/viewmodel/payment_viewmodel.dart`, `lib/core/offline/offline_pos_service.dart`, `lib/data/repositories/sales_repository.dart`

### Flujo Online
1. **Marca previa en BD:** Antes de invocar el RPC de cobro, si `_salesNotePolicy.enabled == true`, el POS llama `SalesRepository.markAsSalesNote(orderId, checkId, value: state.salesNoteSelected)` para fijar `is_sales_note` en `orders` o `order_checks`.
2. **Validación atómica en servidor:** Al cerrarse la orden o subcuenta dentro del RPC, PostgreSQL (`fn_sales_note_policy_scope` / `fn_issue_sales_note`) vuelve a verificar que el negocio tenga el módulo activo, que todos los pagos sean `cash` a consumidor final y que `sales_note_count < sales_note_limit`.
3. **Resolución del documento emitido:**
   * Si `state.salesNoteSelected == true`, consulta la nota emitida vía `getSalesNote(...)` para imprimir `NV-XXXXXX`.
   * Si otra caja agotó el límite concurrentemente y el servidor emitió un `fiscal_document`, el POS apaga `salesNoteSelected`, procesa el flujo fiscal/e-CF correspondiente y notifica si la nota no se emitió.

### Flujo Offline
1. Si `state.salesNoteSelected == true`, el POS **omite solicitar un NCF al Hub local** (`offlineNcf = null`) para no consumir secuencias fiscales autorizadas.
2. Encola `process_payment` en `OfflinePosService` con `'is_sales_note': state.salesNoteSelected` y `'requested_ncf_type': state.selectedNcfType`.
3. Al recuperar conexión y sincronizar, `OfflinePosService` ejecuta `markAsSalesNote(...)` **antes** de `replayOfflinePayment(...)` para que el servidor emita el documento correspondiente.

---

## 6. Impresión, Reimpresión y Anulación

* **Impresión (`lib/services/printing/print_ticket_service.dart`):**
  * Cuando recibe `salesNoteNumber`, imprime el título **«Nota de venta»**, **`No. NV-XXXXXX`** y la leyenda centrada **`DOCUMENTO SIN VALOR FISCAL`**, omitiendo NCF/e-NCF, código de seguridad y QR de la DGII.
* **Reimpresión (`lib/presentation/cashier/utils/invoice_reprint.dart`):**
  * Identifica las notas mediante `doc_kind == 'sales_note'` o `sales_note_id`, leyendo los datos desde `public.sales_notes` y saltando las consultas fiscales.
* **Anulación (`SalesRepository.annulOrder`):**
  * Marca las filas activas asociadas en `public.sales_notes` con `status = 'cancelled'`, `cancelled_at` y `cancellation_reason`, sin generar Nota de Crédito fiscal ante la DGII.
