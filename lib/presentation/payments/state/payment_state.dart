import 'package:equatable/equatable.dart';
import '../../../core/fiscal/ncf_types.dart';
import '../../../core/fiscal/payment_stage.dart';
import '../../../core/fiscal/sales_note_policy.dart';
import '../../../data/models/bank_account.dart';
import '../../../data/models/payment_models.dart';
import '../../../data/models/sales_models.dart';
import '../../../data/models/sales_note.dart';

// `PaymentStage` se mudó a core/fiscal cuando el cobro por split (mesas)
// también empezó a necesitarla. Se reexporta para que los imports que ya
// apuntaban aquí sigan resolviendo.
export '../../../core/fiscal/payment_stage.dart';

/// 💰 Estado del proceso de pago
class PaymentState extends Equatable {
  final bool loading;
  final String? error;

  // Orden y check
  final Order? order;
  final OrderCheck? check;
  final double totalToPay;

  // Métodos de pago disponibles
  final List<PaymentMethod> paymentMethods;
  final PaymentMethod? selectedMethod;

  // Sesión de caja
  final CashRegisterSession? cashSession;

  // Pago en efectivo
  final double amountReceived;
  final double change;

  // Referencia (para tarjeta/transferencia)
  final String? reference;

  // Cuenta bancaria seleccionada (solo aplica para transferencias). Las
  // cuentas se administran desde Ajustes → Tipos de Pago. Cuando el
  // cajero elige el método 'transfer', el modal le muestra un selector
  // con las cuentas activas del negocio. Persistido en
  // payments.bank_account_id para trazabilidad.
  final BankAccount? selectedBankAccount;

  // Cliente (para factura)
  final String? customerId;
  final String? customerRnc;
  final String? customerName;

  // Tipo de comprobante fiscal
  // Tipos disponibles del business (ncf_sequences activas con rango libre).
  // Ej: ['B02', 'E32'] o ['B02', 'E31', 'E32'] segun config del business.
  final List<String> availableNcfTypes;
  // Tipo seleccionado por el cajero. Default = default_ncf_type del business.
  final String? selectedNcfType;
  // True si el business tiene e-CF habilitado (al menos una sequence Exx activa).
  final bool ecfEnabled;

  // ── Nota de venta (documento NO fiscal) ──
  final bool salesNoteEnabled;
  final int salesNoteLimit;
  final int salesNoteCount;

  /// Disponible únicamente para consumidor final en efectivo bajo el límite.
  final bool salesNoteAvailable;

  /// El cajero eligió nota de venta. [selectedNcfType] conserva el tipo de
  /// consumidor final para validar la regla al cerrar, sin consumir un NCF.
  final bool salesNoteSelected;

  /// La nota emitida al cerrar el cobro. Es lo que se imprime en el ticket en
  /// lugar del NCF. Null hasta que el cobro cierra.
  final SalesNote? salesNote;

  // Estado del proceso
  final bool processingPayment; // true while payment RPC is in flight
  /// Qué se está esperando ahora mismo. `processingPayment` sigue siendo el
  /// interruptor que bloquea la UI; esto solo dice el porqué.
  final PaymentStage stage;

  /// La emisión e-CF no completó a tiempo y el comprobante sale en
  /// contingencia. No es un error de cobro: la venta quedó registrada y el
  /// ticket se imprime igual; el cron de respaldo y el webhook reenvían el
  /// documento a la DGII después. Se separa de `stage` porque es el
  /// resultado de la etapa DGII, no una etapa más — el flujo sigue avanzando
  /// a `imprimiendo` y el aviso tiene que sobrevivir a ese avance.
  final bool dgiiContingency;
  final bool paymentProcessed;
  final Payment? processedPayment;
  final FiscalDocument? fiscalDocument;
  final bool offlineQueued;

  const PaymentState({
    this.loading = false,
    this.error,
    this.order,
    this.check,
    this.totalToPay = 0,
    this.paymentMethods = const [],
    this.selectedMethod,
    this.cashSession,
    this.amountReceived = 0,
    this.change = 0,
    this.reference,
    this.selectedBankAccount,
    this.customerId,
    this.customerRnc,
    this.customerName,
    this.availableNcfTypes = const [],
    this.selectedNcfType,
    this.ecfEnabled = false,
    this.salesNoteEnabled = false,
    this.salesNoteLimit = 3,
    this.salesNoteCount = 0,
    this.salesNoteAvailable = false,
    this.salesNoteSelected = false,
    this.salesNote,
    this.processingPayment = false,
    this.stage = PaymentStage.idle,
    this.dgiiContingency = false,
    this.paymentProcessed = false,
    this.processedPayment,
    this.fiscalDocument,
    this.offlineQueued = false,
  });

  PaymentState copyWith({
    bool? loading,
    String? error,
    Order? order,
    OrderCheck? check,
    double? totalToPay,
    List<PaymentMethod>? paymentMethods,
    PaymentMethod? selectedMethod,
    CashRegisterSession? cashSession,
    double? amountReceived,
    double? change,
    String? reference,
    Object? selectedBankAccount = _sentinel,
    String? customerId,
    String? customerRnc,
    String? customerName,
    List<String>? availableNcfTypes,
    String? selectedNcfType,

    /// Permite limpiar el tipo durante un reset del selector.
    bool clearNcfType = false,
    bool? ecfEnabled,
    bool? salesNoteEnabled,
    int? salesNoteLimit,
    int? salesNoteCount,
    bool? salesNoteAvailable,
    bool? salesNoteSelected,
    SalesNote? salesNote,
    bool? processingPayment,
    PaymentStage? stage,
    bool? dgiiContingency,
    bool? paymentProcessed,
    Payment? processedPayment,
    FiscalDocument? fiscalDocument,
    bool? offlineQueued,
  }) {
    return PaymentState(
      loading: loading ?? this.loading,
      error: error,
      order: order ?? this.order,
      check: check ?? this.check,
      totalToPay: totalToPay ?? this.totalToPay,
      paymentMethods: paymentMethods ?? this.paymentMethods,
      selectedMethod: selectedMethod ?? this.selectedMethod,
      cashSession: cashSession ?? this.cashSession,
      amountReceived: amountReceived ?? this.amountReceived,
      change: change ?? this.change,
      reference: reference ?? this.reference,
      // Sentinel para diferenciar "no se pasó" de "se pasó null
      // explícitamente" (ej. limpiar selección al cambiar de método).
      selectedBankAccount: identical(selectedBankAccount, _sentinel)
          ? this.selectedBankAccount
          : selectedBankAccount as BankAccount?,
      customerId: customerId ?? this.customerId,
      customerRnc: customerRnc ?? this.customerRnc,
      customerName: customerName ?? this.customerName,
      availableNcfTypes: availableNcfTypes ?? this.availableNcfTypes,
      selectedNcfType: clearNcfType
          ? null
          : (selectedNcfType ?? this.selectedNcfType),
      ecfEnabled: ecfEnabled ?? this.ecfEnabled,
      salesNoteEnabled: salesNoteEnabled ?? this.salesNoteEnabled,
      salesNoteLimit: salesNoteLimit ?? this.salesNoteLimit,
      salesNoteCount: salesNoteCount ?? this.salesNoteCount,
      salesNoteAvailable: salesNoteAvailable ?? this.salesNoteAvailable,
      salesNoteSelected: salesNoteSelected ?? this.salesNoteSelected,
      salesNote: salesNote ?? this.salesNote,
      processingPayment: processingPayment ?? this.processingPayment,
      stage: stage ?? this.stage,
      dgiiContingency: dgiiContingency ?? this.dgiiContingency,
      paymentProcessed: paymentProcessed ?? this.paymentProcessed,
      processedPayment: processedPayment ?? this.processedPayment,
      fiscalDocument: fiscalDocument ?? this.fiscalDocument,
      offlineQueued: offlineQueued ?? this.offlineQueued,
    );
  }

  /// True si el tipo seleccionado requiere RNC del comprador: crédito
  /// fiscal, regímenes especiales y gubernamental (B01/B14/B15, E31/E44/E45).
  /// Antes solo B01/E31: un E45 sin RNC salía y la DGII lo rechazaba.
  bool get requiresCustomerRnc {
    // La nota de venta no ampara crédito fiscal: nunca exige RNC.
    if (salesNoteSelected) return false;
    return ncfRequiresBuyerRnc(selectedNcfType);
  }

  /// True si el RNC del comprador está poblado y bien formateado (9 u 11 dígitos).
  bool get hasValidCustomerRnc {
    final rnc = customerRnc?.trim() ?? '';
    if (rnc.isEmpty) return false;
    return RegExp(r'^\d{9}$|^\d{11}$').hasMatch(rnc);
  }

  bool get canProcessPayment {
    if (selectedMethod == null) return false;
    if (loading || processingPayment) return false;
    if (paymentProcessed) return false;

    // Si hay un error (ej: falta sesión de caja), no permitir pago
    if (error != null) return false;

    if (salesNoteSelected &&
        (!salesNoteAvailable ||
            !isCashPayment ||
            !SalesNotePolicy.isConsumerFinal(selectedNcfType))) {
      return false;
    }

    // Comprobantes que exigen RNC del comprador (ver requiresCustomerRnc).
    if (requiresCustomerRnc && !hasValidCustomerRnc) {
      return false;
    }

    // Para efectivo, debe recibir al menos el total
    if (selectedMethod!.isCash) {
      return amountReceived >= totalToPay;
    }

    // Venta a crédito: exige cliente asignado (la cuenta por cobrar se
    // registra a su nombre). Límite/habilitación se validan al procesar
    // (consulta online) y el trigger server-side es el backstop.
    if (isCreditPayment) {
      return customerId != null && customerId!.isNotEmpty;
    }

    // Para transferencia, exigimos seleccionar la cuenta destino. La
    // referencia es opcional por ahora (puede que el cajero la cargue
    // después de validar manual con el cliente).
    if (isTransferPayment) {
      if (selectedBankAccount == null) return false;
    }

    // Para métodos que requieren referencia
    if (requiresReference) {
      return reference != null && reference!.isNotEmpty;
    }

    // Para otros métodos, siempre puede procesar
    return true;
  }

  bool get isCashPayment => selectedMethod?.isCash ?? false;
  bool get isCreditPayment => selectedMethod?.isCredit ?? false;
  bool get requiresReference => selectedMethod?.requiresReference ?? false;

  /// `true` si el método activo es transferencia. Match defensivo:
  /// algunos businesses tienen el code en español ('transferencia') o
  /// con mayúsculas, y otros llegan con code vacío y solo el name. Se
  /// chequea code exacto Y se cae al name que contenga "transfer" si
  /// el code no matchea — así el selector funciona aunque el seed
  /// del payment_method tenga variaciones.
  bool get isTransferPayment {
    final m = selectedMethod;
    if (m == null) return false;
    final code = m.code.toLowerCase().trim();
    if (code == 'transfer' || code == 'transferencia') return true;
    final name = m.name.toLowerCase();
    return name.contains('transfer');
  }

  @override
  List<Object?> get props => [
    loading,
    error,
    order,
    check,
    totalToPay,
    paymentMethods,
    selectedMethod,
    cashSession,
    amountReceived,
    change,
    reference,
    selectedBankAccount,
    customerId,
    customerRnc,
    customerName,
    availableNcfTypes,
    selectedNcfType,
    ecfEnabled,
    salesNoteEnabled,
    salesNoteLimit,
    salesNoteCount,
    salesNoteAvailable,
    salesNoteSelected,
    salesNote,
    processingPayment,
    stage,
    dgiiContingency,
    paymentProcessed,
    processedPayment,
    fiscalDocument,
    offlineQueued,
  ];
}

/// Sentinel privado para diferenciar "no se pasó argumento" de "se pasó
/// null explícito" en `copyWith`. Sin esto, no podemos limpiar campos
/// nullable como `selectedBankAccount`.
const Object _sentinel = Object();
