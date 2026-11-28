import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;
import 'package:uuid/uuid.dart';

import '../../../app/router/routes.dart';
import '../../../app/theme/mango_styles.dart';
import '../../../core/business/business_features_provider.dart';
import '../../../core/inventory/pack_conversion.dart';
import '../../../core/inventory/purchase_cost_guard.dart';
import '../../../core/inventory/unit_catalog.dart' show unitShortLabel;
import '../../../data/repositories/credits_repository.dart';
import '../../../data/repositories/purchases_repository.dart'
    show CreatedPurchaseOrder;
import '../../../services/session/session_controller.dart';
import '../../sales/widgets/pos_barcode_scanner.dart' show BarcodeScanListener;
import '../state/goods_receipt.dart';
import '../state/purchases_state.dart';
import '../utils/discount_input.dart';
import '../utils/ncf_format.dart';
import '../utils/payment_terms.dart';
import '../utils/purchase_status.dart';
import '../viewmodel/purchases_viewmodel.dart';
import '../widgets/create_supplier_dialog.dart';
import 'goods_receipt_dialog.dart';
import '../../../core/theme/app_colors.dart';
import 'package:mangopos/core/utils/app_snackbar.dart';
import 'package:mangopos/core/utils/friendly_error.dart';

/// Cómo trae el ITBIS cada línea de la factura del proveedor.
/// - [included]: el costo digitado YA trae el ITBIS → se desglosa con el %
///   digitado (neto = costo / (1 + %/100), default 18).
/// - [separate]: el costo es neto; ITBIS = % digitado (default 18) o, si se
///   escribe el pagado POR UNIDAD con ITBIS, pagado − costo (escala con la
///   cantidad).
/// - [exempt]: la línea no lleva ITBIS.
enum _TaxMode { included, separate, exempt }

/// Respuesta al aviso de costos: volver a la pantalla, pasar a unidad base
/// las líneas escritas por unidad, o guardar tal cual.
enum _CostChoice { review, fix, save }

extension _TaxModeLabel on _TaxMode {
  String get short {
    switch (this) {
      case _TaxMode.included:
        return 'Incluido';
      case _TaxMode.separate:
        return 'Aparte';
      case _TaxMode.exempt:
        return 'Exento';
    }
  }
}

class PurchasesRegisterView extends ConsumerStatefulWidget {
  /// Id de la compra que se está CORRIGIENDO. `null` = alta normal.
  ///
  /// La corrección reusa esta pantalla a propósito: editar una compra con una
  /// pantalla distinta a la que la registró garantiza que las dos se
  /// desincronicen (el ITBIS por línea, el empaque, el descuento global). Lo
  /// que cambia es de dónde salen los datos y a qué RPC se guarda.
  final String? editOrderId;

  const PurchasesRegisterView({super.key, this.editOrderId});

  @override
  ConsumerState<PurchasesRegisterView> createState() =>
      _PurchasesRegisterViewState();
}

class _PurchasesRegisterViewState extends ConsumerState<PurchasesRegisterView> {
  final _notesCtrl = TextEditingController();
  final _orderNumberCtrl = TextEditingController();
  final _invoiceNumberCtrl = TextEditingController();
  // NCF: comprobante fiscal. Vive en su PROPIA columna porque el número de
  // factura y el comprobante son identificadores distintos con dueños
  // distintos — meterlos juntos obliga a elegir cuál se pierde.
  final _ncfCtrl = TextEditingController();
  final _orderNumberFocus = FocusNode();
  final _invoiceNumberFocus = FocusNode();
  final _ncfFocus = FocusNode();
  final _notesFocus = FocusNode();
  String? _supplierId;
  String? _warehouseId;
  // Por defecto la compra se registra ya "Recibida": el caso común es que la
  // mercancía ya llegó, así que el registro debe sumar el stock de una vez.
  // El usuario puede bajarlo a Borrador/Enviada para órdenes que aún no llegan.
  String _status = 'received';

  /// El negocio exige recepción en almacén (`business_settings
  /// .require_goods_receipt`). Con esto en true, registrar una compra NO
  /// mueve stock: la mercancía entra cuando el almacén la recibe y emite su
  /// conduce. Se descarta la opción "Recibida" del selector y el default
  /// baja a "Enviada".
  bool _requireGoodsReceipt = false;
  DateTime _expectedDate = DateTime.now().add(const Duration(days: 3));

  // Condición de pago: al contado (default) o a crédito. Contado es el valor
  // por defecto porque es el caso mayoritario y porque es el que no
  // compromete dinero futuro. A crédito se crea una cuenta por pagar
  // (supplier_credits) vinculada a la orden, visible en Créditos → Cuentas
  // por Pagar. El selector solo se dibuja con `compras.ordenes.credito`.
  bool _isCredit = false;
  // Vencimiento de la CxP. `null` = no hay plazo defendible todavía; guardar
  // a crédito exige elegirlo (§6.3: nunca se adivina una fecha).
  DateTime? _creditDueDate;
  // Ficha de plazo activa (15/30/45/60) o null si la fecha se eligió a mano.
  int? _creditTermDays;

  /// Momento del último escaneo procesado. El `BarcodeScanListener` no
  /// consume los caracteres, así que el código también se teclea en el campo
  /// enfocado; esta marca evita que el `onSubmitted` del buscador reaccione
  /// al mismo Enter que ya cerró un escaneo.
  DateTime? _lastScanAt;
  bool _scanBusy = false;

  /// Campo de costo al que el PROPIO escaneo mandó el foco.
  ///
  /// Un disparo que cae en un campo numérico se descarta (un EAN convertido
  /// en costo es un error caro y silencioso), pero el costo de la última
  /// línea escaneada es la excepción: ahí lo dejó la pistola, y volver a
  /// disparar es el flujo normal de contar cajas. Se acepta el escaneo y se
  /// le devuelve al campo lo que tuviera —incluido el costo recién tecleado.
  FocusNode? _scanCostFocus;

  /// Productos ya agregados a la factura (la lista de abajo). Empieza vacía;
  /// se llena con el flujo rápido de teclado o con el buscador multi-selección.
  final List<_DraftItemControllers> _lines = [];

  // Descuento GLOBAL de la orden (Resumen): monto RD$ o "%" (ej. "500" ó
  // "5%"). Es financiero: rebaja el total pero no toca costos ni kardex.
  final _orderDiscountCtrl = TextEditingController();

  // ── Estado del renglón de captura rápida (producto → cant → costo → Enter).
  final _entryQtyCtrl = TextEditingController(text: '1');
  final _entryCostCtrl = TextEditingController(text: '0');
  final _entryPaidCtrl = TextEditingController();
  // Descuento de la LÍNEA en captura: monto RD$ por línea o "%" del valor.
  final _entryDiscountCtrl = TextEditingController();
  // % de ITBIS para el modo "Aparte". Se conserva entre líneas porque una
  // misma factura suele traer la misma tasa en todos sus renglones.
  final _entryTaxPctCtrl = TextEditingController(text: '18');
  final _qtyFocus = FocusNode();
  final _costFocus = FocusNode();
  final _paidFocus = FocusNode();
  final _taxPctFocus = FocusNode();
  final _entryDiscountFocus = FocusNode();
  final _orderDiscountFocus = FocusNode();
  PurchaseInventoryItem? _entrySelected;
  _TaxMode _entryTaxMode = _TaxMode.included;
  // Snapshot de empaque del insumo seleccionado en el renglón de captura.
  String _entryPurchaseUnit = '';
  double _entryPackSize = 1;
  String _entryBaseUnit = '';

  // Controlador/foco del campo de búsqueda del Autocomplete (capturados en
  // fieldViewBuilder para poder limpiar y devolver el foco tras cada alta).
  TextEditingController? _productFieldCtrl;
  FocusNode? _productFocus;
  /// Callback del Autocomplete para confirmar la opción resaltada. Se guarda
  /// para poder reproducir el flujo manual cuando un Enter que el lector ya
  /// cerró resulta ser tecleo humano.
  VoidCallback? _productOnFieldSubmitted;

  bool get _entryHasPack =>
      _entryPackSize > 1 && _entryPurchaseUnit.trim().isNotEmpty;

  /// % de ITBIS vigente en el renglón de captura; vacío/ilegible cae al 18%.
  double get _entryTaxPct =>
      double.tryParse(_entryTaxPctCtrl.text.trim()) ?? 18;

  // ── Modo corrección ────────────────────────────────────────────────────
  /// La compra que se está corrigiendo, tal como estaba al abrir. Se guarda
  /// para saber qué mercancía YA había entrado: es lo que decide si guardar
  /// mueve el almacén o solo cambia papeles.
  PurchaseOrderDetail? _editing;
  bool _loadingEdit = false;
  String? _editLoadError;

  /// Motivo de la corrección, que va a la bitácora. Editar una compra
  /// registrada sin dejar dicho por qué es justo lo que hace imposible
  /// auditarla después.
  final _reasonCtrl = TextEditingController();

  /// Misma llave en cada reintento: un doble toque no postea dos veces las
  /// correcciones de stock.
  final String _editKey = const Uuid().v4();

  /// Igual para el alta: si el primer intento sí llegó a la base (timeout,
  /// error al refrescar), reintentar devuelve la misma compra en vez de
  /// registrar la factura otra vez con el número siguiente.
  final String _createKey = const Uuid().v4();

  /// Candado del guardado. Se prende de forma SÍNCRONA al primer toque y no
  /// se apaga hasta salir de la pantalla (o hasta que el guardado falle):
  /// antes el botón volvía a quedar activo mientras se creaba la CxP y se
  /// imprimía, y un segundo toque registraba la misma factura dos veces.
  bool _submitting = false;

  /// Paso que se le muestra al usuario sobre la pantalla tapada. Va aparte
  /// del candado porque la corrección pregunta antes de guardar: mientras el
  /// diálogo está abierto el botón ya no responde, pero tampoco se dice
  /// «Guardando…» de algo que todavía no se confirmó.
  String? _savingStep;

  bool get _isEditing => widget.editOrderId != null;

  /// Unidades que la compra YA metió al almacén. Con esto > 0, guardar va a
  /// mover inventario y la pantalla lo dice antes de que se toque el botón.
  double get _receivedUnits =>
      _editing?.lines.fold<double>(0, (sum, l) => sum + l.quantityReceived) ??
      0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final vm = ref.read(purchasesViewModelProvider);
      await vm.init();
      if (!mounted) return;

      if (_isEditing) {
        await _loadOrderForEdit();
        return;
      }

      final state = vm.state;
      if (_supplierId == null && state.suppliers.isNotEmpty) {
        _supplierId = state.suppliers.first.id;
      }
      if (_warehouseId == null && state.warehouses.isNotEmpty) {
        _warehouseId = state.warehouses.first.id;
      }
      final nextNumber = await vm.generateNextOrderNumber();
      // Se lee DESPUÉS de init(): la bandera vive en business_settings y
      // necesita el negocio activo ya resuelto.
      final requireReceipt = await vm.requiresGoodsReceipt();
      if (!mounted) return;
      setState(() {
        _orderNumberCtrl.text = nextNumber;
        _requireGoodsReceipt = requireReceipt;
        if (requireReceipt && _status == 'received') {
          // La orden nace pendiente: el stock lo mete la recepción.
          _status = 'sent';
        }
      });
      _syncCreditTermsWithSupplier();
    });
  }

  /// Trae la compra a corregir y la vuelve a poner en los mismos campos con
  /// los que se registró.
  ///
  /// La reconstrucción usa el modo de ITBIS «Aparte» con la tasa guardada de
  /// cada línea: la base guardada es NETA y el impuesto sale de esa tasa, así
  /// que reabrirla en ese modo devuelve exactamente los mismos números. El
  /// campo de descuento de línea se deja VACÍO a propósito — el costo
  /// guardado ya viene descontado, y repetir el descuento lo aplicaría dos
  /// veces.
  Future<void> _loadOrderForEdit() async {
    final orderId = widget.editOrderId;
    if (orderId == null) return;
    setState(() {
      _loadingEdit = true;
      _editLoadError = null;
    });
    try {
      final detail = await ref
          .read(purchasesViewModelProvider)
          .loadOrderDetail(orderId);
      if (!mounted) return;
      final order = detail.order;

      for (final line in _lines) {
        line.dispose();
      }
      _lines
        ..clear()
        ..addAll(detail.lines.map(_DraftItemControllers.fromOrderLine));

      setState(() {
        _editing = detail;
        _loadingEdit = false;
        _supplierId = order.supplierId.isEmpty ? null : order.supplierId;
        _warehouseId = order.warehouseId.isEmpty ? null : order.warehouseId;
        _status = order.status;
        _orderNumberCtrl.text = order.orderNumber;
        _invoiceNumberCtrl.text = order.invoiceNumber;
        _ncfCtrl.text = order.ncf;
        _notesCtrl.text = order.notes;
        _expectedDate = order.expectedDate ?? order.createdAt;
        // El descuento global se reabre como monto: se guardó en RD\$, y
        // reabrirlo como «%» lo recalcularía sobre un total que ya cambió.
        _orderDiscountCtrl.text =
            detail.discount > 0 ? detail.discount.toStringAsFixed(2) : '';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingEdit = false;
        _editLoadError =
            FriendlyError.humanize('No se pudo abrir la compra: \$e');
      });
    }
  }

  @override
  void dispose() {
    _reasonCtrl.dispose();
    _notesCtrl.dispose();
    _orderNumberCtrl.dispose();
    _invoiceNumberCtrl.dispose();
    _ncfCtrl.dispose();
    _orderDiscountCtrl.dispose();
    _entryQtyCtrl.dispose();
    _entryCostCtrl.dispose();
    _entryPaidCtrl.dispose();
    _entryDiscountCtrl.dispose();
    _entryTaxPctCtrl.dispose();
    _orderNumberFocus.dispose();
    _invoiceNumberFocus.dispose();
    _ncfFocus.dispose();
    _notesFocus.dispose();
    _qtyFocus.dispose();
    _costFocus.dispose();
    _paidFocus.dispose();
    _taxPctFocus.dispose();
    _entryDiscountFocus.dispose();
    _orderDiscountFocus.dispose();
    for (final line in _lines) {
      line.dispose();
    }
    super.dispose();
  }

  // ───────────────────────────────── Condiciones del proveedor / plazo ──

  PurchaseSupplier? _selectedSupplier(PurchasesState state) {
    final id = _supplierId;
    if (id == null) return null;
    for (final supplier in state.suppliers) {
      if (supplier.id == id) return supplier;
    }
    return null;
  }

  PaymentTermsSuggestion _termsSuggestion(PurchasesState state) {
    final supplier = _selectedSupplier(state);
    return PaymentTerms.resolve(
      days: supplier?.paymentTermsDays,
      freeText: supplier?.paymentTerms,
    );
  }

  /// Preselecciona la ficha de plazo del proveedor, si hay una que la
  /// respalde. Nunca deduce en silencio: sin número inequívoco deja el
  /// vencimiento vacío y obliga a elegirlo a mano (§6.3).
  void _syncCreditTermsWithSupplier() {
    if (!mounted) return;
    final suggestion =
        _termsSuggestion(ref.read(purchasesViewModelProvider).state);
    setState(() {
      _creditTermDays = suggestion.days;
      _creditDueDate = suggestion.days == null
          ? null
          : _dueDateFromTerm(suggestion.days!);
    });
  }

  /// El vencimiento se cuenta sobre la fecha de la FACTURA (la fecha de
  /// entrega/documento que trae la cabecera), no sobre la de captura: una
  /// factura que se registra tres días tarde no gana tres días de plazo.
  DateTime _dueDateFromTerm(int days) =>
      DateTime(_expectedDate.year, _expectedDate.month, _expectedDate.day)
          .add(Duration(days: days));

  @override
  Widget build(BuildContext context) {
    final vm = ref.watch(purchasesViewModelProvider);
    final state = vm.state;
    final barcodeEnabled =
        ref.watch(businessFeaturesProvider).value?.barcodeEnabled ?? false;
    // El shell mantiene VIVAS las ramas que no están al frente
    // (StatefulShellRoute.indexedStack). `TickerMode` es false en las ramas
    // inactivas: sin este guard, esta pantalla seguiría siendo el suscriptor
    // de arriba del despachador y se comería los escaneos de la caja al
    // volver a ventas.
    final scannerEnabled =
        barcodeEnabled && TickerMode.valuesOf(context).enabled;

    // El permiso se aplica ACÁ porque el gate del router hace match por
    // prefijo y no puede ver el `/edit` que va después del id de la orden.
    // El servidor lo vuelve a exigir: esto es la puerta, no la cerradura.
    if (_isEditing &&
        !ref.watch(sessionProvider.notifier).hasPermission(
              'compras.ordenes.editar',
            )) {
      return _noEditPermissionScreen();
    }

    return BarcodeScanListener(
      // Escanear mientras se guarda metería líneas que no van en la compra
      // guardada pero sí en el papel que se imprime después.
      enabled: scannerEnabled && !_submitting,
      onScan: _handleScan,
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: _SavingBarrier(
          step: _savingStep,
          child:
              _loadingEdit ||
                  (state.loading &&
                      state.suppliers.isEmpty &&
                      state.warehouses.isEmpty)
              ? const Center(child: CircularProgressIndicator())
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          IconButton(
                            onPressed: () => context.go(AppRoutes.purchasesList),
                            icon: const Icon(Icons.arrow_back),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _isEditing
                                      ? 'Editar compra'
                                      : 'Registro de compra',
                                  style: const TextStyle(
                                    fontSize: 28,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  _isEditing
                                      ? _editSubtitle()
                                      : 'Registra la factura del proveedor y agrega sus productos',
                                  style: const TextStyle(
                                    fontSize: 14,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          _ScannerBadge(enabled: barcodeEnabled),
                        ],
                      ),
                      const SizedBox(height: 20),
                      if (_isEditing && _editLoadError != null) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEF2F2),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFFFECACA)),
                          ),
                          child: Text(
                            _editLoadError!,
                            style: const TextStyle(color: Color(0xFF991B1B)),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (_isEditing && _receivedUnits > 0) ...[
                        _stockWarningBanner(),
                        const SizedBox(height: 16),
                      ],
                      if (state.error != null) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEF2F2),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFFFECACA)),
                          ),
                          child: Text(
                            state.error!,
                            style: const TextStyle(color: Color(0xFF991B1B)),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      _card(child: _buildHeaderCard(state)),
                      const SizedBox(height: 20),
                      _card(child: _buildProductsCard(state)),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  Widget _noEditPermissionScreen() {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline, size: 40, color: Color(0xFF94A3B8)),
              const SizedBox(height: 14),
              const Text(
                'No tienes permiso para editar compras registradas',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              const Text(
                'Pídele a un administrador el permiso «Editar ordenes de '
                'compra registradas».',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 18),
              FilledButton(
                onPressed: () => context.go(AppRoutes.purchasesList),
                child: const Text('Volver a Compras'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _editSubtitle() {
    final order = _editing?.order;
    if (order == null) return 'Corrigiendo la compra';
    final parts = <String>[
      order.orderNumber,
      if (order.invoiceNumber.isNotEmpty) 'Factura ${order.invoiceNumber}',
      purchaseStatusLabel(order.status),
    ];
    return parts.join(' · ');
  }

  /// Lo que va a pasar con el almacén, dicho ANTES de tocar nada. Una compra
  /// recibida ya movió stock: corregir una cantidad o un costo vuelve a
  /// moverlo, y quien edita tiene que saberlo de entrada, no descubrirlo
  /// después en el kardex.
  Widget _stockWarningBanner() {
    final warehouseName = _editing?.order.warehouseName ?? 'el almacén';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFDE68A)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.inventory_2_outlined,
            size: 18,
            color: Color(0xFFB45309),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Esta compra ya metió ${_trimNum(_receivedUnits)} unidades a '
              '$warehouseName. Si cambias cantidades, costos o el almacén, el '
              'inventario se corrige solo y queda registrado quién lo hizo.',
              style: const TextStyle(
                fontSize: 12.5,
                color: Color(0xFF92400E),
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Piso del selector de fecha de entrega: 90 días atrás, o la fecha que ya
  /// tiene la compra si es más vieja todavía.
  DateTime _datePickerFloor() {
    final standard = DateTime.now().subtract(const Duration(days: 90));
    return _expectedDate.isBefore(standard) ? _expectedDate : standard;
  }

  Widget _card({required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: child,
    );
  }

  // ─────────────────────────────────────────── Datos generales / factura ──
  Widget _buildHeaderCard(PurchasesState state) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Datos generales',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: _orderNumberCtrl,
                focusNode: _orderNumberFocus,
                // El número identifica la compra en el archivo del contable y
                // en la CxP: corregir la factura no puede renumerarla.
                readOnly: _isEditing,
                decoration: InputDecoration(
                  labelText: 'Número de orden',
                  helperText: _isEditing ? 'No cambia al corregir' : null,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _invoiceNumberCtrl,
                focusNode: _invoiceNumberFocus,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  labelText: 'Número de factura *',
                  hintText: 'Ej. 0004521',
                  helperText: 'El que asigna el proveedor',
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _ncfCtrl,
                focusNode: _ncfFocus,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                  labelText: 'NCF (opcional)',
                  hintText: 'Ej. B0100000284',
                  helperText: 'Comprobante fiscal',
                  // Se valida SOLO si trae contenido: no toda compra legítima
                  // tiene comprobante, pero el que viene tiene que ser válido.
                  errorText: NcfFormat.isValid(_ncfCtrl.text) ||
                          _ncfCtrl.text.trim().isEmpty
                      ? null
                      : 'Formato de NCF inválido',
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: 12),
            // Al corregir NO se ofrece el estado: lo recalcula el servidor
            // con lo que quedó pendiente tras la edición. Un selector que
            // promete un estado que la RPC va a recalcular miente.
            if (!_isEditing)
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: _status,
                decoration: InputDecoration(
                  labelText: 'Estado',
                  helperText: _requireGoodsReceipt
                      ? 'El stock entra al recibir en almacén'
                      : null,
                  helperMaxLines: 2,
                ),
                items: [
                  const DropdownMenuItem(
                    value: 'draft',
                    child: Text('Borrador'),
                  ),
                  const DropdownMenuItem(
                    value: 'sent',
                    child: Text('Enviada'),
                  ),
                  // Con recepción obligatoria la opción no se ofrece: no es
                  // que se ignore al elegirla, es que no existe. Un selector
                  // que promete algo que el negocio prohíbe es peor que uno
                  // corto.
                  if (!_requireGoodsReceipt)
                    const DropdownMenuItem(
                      value: 'received',
                      child: Text('Recibida'),
                    ),
                ],
                onChanged: (value) {
                  if (value == null) return;
                  setState(() => _status = value);
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: _supplierId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Proveedor'),
                items: state.suppliers
                    .map(
                      (supplier) => DropdownMenuItem(
                        value: supplier.id,
                        child: Text(
                          supplier.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(growable: false),
                onChanged: (value) {
                  setState(() => _supplierId = value);
                  // Cambiar de proveedor cambia las condiciones de pago: se
                  // repropone el plazo (o se borra si el nuevo no tiene uno).
                  _syncCreditTermsWithSupplier();
                },
              ),
            ),
            const SizedBox(width: 6),
            _AddIconButton(
              tooltip: 'Nuevo proveedor',
              onPressed: state.saving ? null : _showCreateSupplierDialog,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: _warehouseId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Almacén'),
                items: state.warehouses
                    .map(
                      (warehouse) => DropdownMenuItem(
                        value: warehouse.id,
                        child: Text(
                          warehouse.isMain
                              ? '${warehouse.name} · Principal'
                              : warehouse.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(growable: false),
                onChanged: (value) => setState(() => _warehouseId = value),
              ),
            ),
            const SizedBox(width: 6),
            _AddIconButton(
              tooltip: 'Nuevo almacén',
              onPressed: state.saving ? null : _showCreateWarehouseDialog,
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: InputDecorator(
                decoration: const InputDecoration(labelText: 'Fecha de entrega'),
                child: InkWell(
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: _expectedDate,
                      // El piso tiene que caber la fecha que ya trae la
                      // compra: al corregir una factura vieja, `initialDate`
                      // queda fuera del rango por defecto y el selector
                      // revienta en vez de abrir.
                      firstDate: _datePickerFloor(),
                      lastDate: DateTime.now().add(const Duration(days: 365)),
                    );
                    if (picked == null) return;
                    setState(() {
                      _expectedDate = picked;
                      // El vencimiento cuelga de la fecha del documento, no de
                      // la de captura: si cambia la fecha, la ficha de plazo
                      // recalcula sobre la nueva.
                      final term = _creditTermDays;
                      if (term != null) _creditDueDate = _dueDateFromTerm(term);
                    });
                  },
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        DateFormat('dd/MM/yyyy').format(_expectedDate),
                        style: const TextStyle(fontSize: 14),
                      ),
                      const Icon(Icons.event_outlined, size: 18, color: Color(0xFF64748B)),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            const Expanded(child: SizedBox()),
            const SizedBox(width: 12),
            const Expanded(child: SizedBox()),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _notesCtrl,
          focusNode: _notesFocus,
          maxLines: 2,
          decoration: const InputDecoration(
            labelText: 'Notas',
            alignLabelWithHint: true,
          ),
        ),
      ],
    );
  }

  // ─────────────────────────────────────────────── Productos / captura ──
  Widget _buildProductsCard(PurchasesState state) {
    final currency = NumberFormat.currency(
      locale: 'en_US',
      symbol: 'RD\$',
      decimalDigits: 2,
    );
    final subtotal = _lines.fold<double>(0, (sum, l) => sum + l.baseSubtotal);
    final estimatedTax = _lines.fold<double>(0, (sum, l) => sum + l.taxAmount);
    // Descuentos por línea ya aplicados (informativo: el subtotal ya los trae
    // rebajados) y descuento global de la orden sobre subtotal + ITBIS.
    final lineDiscounts =
        _lines.fold<double>(0, (sum, l) => sum + l.lineDiscountNet);
    final orderDiscount = DiscountInput.parse(_orderDiscountCtrl.text)
        .amountOn(subtotal + estimatedTax);
    // Lo realmente adeudado: total menos el descuento global. Es el monto con
    // el que nace la cuenta por pagar, no el bruto.
    final total = subtotal + estimatedTax - orderDiscount;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Productos de la factura',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
            ),
            OutlinedButton.icon(
              onPressed: () => _openMultiSearchDialog(state),
              icon: const Icon(Icons.playlist_add_check, size: 18),
              label: const Text('Buscar y seleccionar varios'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        const Text(
          'Dispara la pistola o escribe el producto y presiona Enter, luego '
          'cantidad · Enter, luego costo · Enter.',
          style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
        ),
        const SizedBox(height: 14),
        _buildEntryRow(state),
        const SizedBox(height: 18),
        if (_lines.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 28),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: const Text(
              'Aún no has agregado productos a esta factura.',
              style: TextStyle(color: Color(0xFF64748B)),
            ),
          )
        else
          _buildLinesTable(),
        const SizedBox(height: 20),
        Align(
            alignment: Alignment.centerRight,
            child: Container(
              width: 340,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Resumen',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _SummaryRow(
                    label: 'Subtotal (neto)',
                    value: currency.format(subtotal),
                  ),
                  if (lineDiscounts > 0) ...[
                    const SizedBox(height: 8),
                    _SummaryRow(
                      label: 'Desc. en líneas (aplicado)',
                      value: '−${currency.format(lineDiscounts)}',
                    ),
                  ],
                  const SizedBox(height: 8),
                  _SummaryRow(
                    label: 'ITBIS',
                    value: currency.format(estimatedTax),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Desc. a la orden',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 110,
                        child: _MiniField(
                          controller: _orderDiscountCtrl,
                          focusNode: _orderDiscountFocus,
                          hint: '0 ó 5%',
                          allowPercent: true,
                          onChanged: () => setState(() {}),
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 20),
                  _SummaryRow(
                    label: 'Total',
                    value: currency.format(total),
                    bold: true,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${_lines.length} líneas · ${_trimNum(totalUnits)} unidades',
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFF64748B),
                    ),
                  ),
                  ..._buildPaymentConditionSection(state, total, currency),
                ],
              ),
            ),
          ),
      ],
    );
  }

  // ─────────────────────────────────── Condición de pago / vencimiento ──

  /// Selector Contado / A crédito, vencimiento y botón de guardar (§6).
  ///
  /// El permiso se comprueba ANTES de construir el control: sin
  /// `compras.ordenes.credito` el selector no existe en el árbol y la compra
  /// es al contado — no aparece deshabilitado.
  List<Widget> _buildPaymentConditionSection(
    PurchasesState state,
    double total,
    NumberFormat currency,
  ) {
    final canBuyOnCredit = ref
        .watch(sessionProvider.notifier)
        .hasPermission('compras.ordenes.credito');
    final suggestion = _termsSuggestion(state);
    final supplier = _selectedSupplier(state);
    final warehouseName = state.warehouses
        .where((w) => w.id == _warehouseId)
        .map((w) => w.name)
        .firstOrNull;
    final dateFormat = DateFormat('dd/MM/yyyy');
    // Lo que va a pasar de verdad al guardar, escrito debajo del botón.
    final consequences = <String>[
      if (_status == 'received')
        '${_trimNum(totalUnits)} unidades a ${warehouseName ?? 'el almacén'}',
      if (_isCredit && canBuyOnCredit) 'CxP en Créditos',
    ];

    if (_isEditing) {
      return _buildEditSaveSection(state, total, currency);
    }

    return [
      if (canBuyOnCredit) ...[
        const Divider(height: 24),
        const Text(
          'CONDICIÓN DE PAGO',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.6,
            color: Color(0xFF64748B),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _ConditionChip(
                label: 'Contado',
                selected: !_isCredit,
                onTap: () => setState(() => _isCredit = false),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _ConditionChip(
                label: 'A crédito',
                selected: _isCredit,
                onTap: () {
                  setState(() => _isCredit = true);
                  _syncCreditTermsWithSupplier();
                },
              ),
            ),
          ],
        ),
        if (_isCredit) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              const Text(
                'Vence',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF64748B),
                  fontSize: 13,
                ),
              ),
              const Spacer(),
              Text(
                _creditDueDate == null
                    ? 'Elige la fecha'
                    : dateFormat.format(_creditDueDate!),
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: _creditDueDate == null
                      ? const Color(0xFFB45309)
                      : const Color(0xFF0F172A),
                ),
              ),
              if (_creditTermDays != null) ...[
                const SizedBox(width: 6),
                Text(
                  '${_creditTermDays}d',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF64748B),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (final days in PaymentTerms.offeredDays) ...[
                Expanded(
                  child: _TermChip(
                    days: days,
                    selected: _creditTermDays == days,
                    onTap: () => setState(() {
                      _creditTermDays = days;
                      _creditDueDate = _dueDateFromTerm(days);
                    }),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              IconButton.outlined(
                tooltip: 'Elegir fecha',
                onPressed: _pickCreditDueDate,
                icon: const Icon(Icons.event_outlined, size: 18),
                style: IconButton.styleFrom(
                  minimumSize: const Size(38, 38),
                  maximumSize: const Size(38, 38),
                  padding: EdgeInsets.zero,
                ),
              ),
            ],
          ),
          if (suggestion.hasText) ...[
            const SizedBox(height: 6),
            Text(
              'Condiciones del proveedor: «${suggestion.text}»'
              '${suggestion.fromNumber ? '' : ' · sugerencia, no dato'}',
              style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
            ),
          ] else ...[
            const SizedBox(height: 6),
            const Text(
              'El proveedor no tiene condiciones registradas: elige el '
              'vencimiento a mano.',
              style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
            ),
          ],
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFBFDBFE)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.account_balance_wallet_outlined,
                  size: 16,
                  color: Color(0xFF1D4ED8),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Nace una cuenta por pagar de ${currency.format(total)} a '
                    '${supplier?.name ?? 'este proveedor'}, con la factura, '
                    'el NCF y esta orden vinculados.',
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFF1E3A8A),
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
      const SizedBox(height: 14),
      SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          onPressed: state.saving || _submitting ? null : _submit,
          icon: _saveButtonIcon,
          label: Text(_savingStep != null ? 'Guardando…' : _saveButtonLabel),
        ),
      ),
      if (consequences.isNotEmpty) ...[
        const SizedBox(height: 6),
        Text(
          consequences.join(' · '),
          style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
        ),
      ],
    ];
  }

  /// Pie de la corrección: el motivo (que va a la bitácora), el botón y, si la
  /// mercancía ya había entrado, lo que va a pasar con el almacén.
  ///
  /// La condición de pago NO se ofrece acá: la cuenta por pagar de esta
  /// compra ya existe (o no), y lo que corresponde al corregir es reajustar
  /// su monto, no crear una segunda. De eso se encarga el servidor.
  List<Widget> _buildEditSaveSection(
    PurchasesState state,
    double total,
    NumberFormat currency,
  ) {
    final before = _editing;
    final delta = before == null ? 0.0 : total - before.order.total;
    final warehouseChanged =
        before != null && _warehouseId != before.order.warehouseId;

    return [
      const Divider(height: 24),
      TextField(
        controller: _reasonCtrl,
        decoration: const InputDecoration(
          labelText: 'Motivo de la corrección',
          hintText: 'Ej. se digitó 12 y llegaron 10',
          helperText: 'Queda en la bitácora de la compra',
        ),
      ),
      const SizedBox(height: 14),
      SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          onPressed: state.saving || _submitting || _editing == null
              ? null
              : _submitEdit,
          icon: _saveButtonIcon,
          label: Text(
            _savingStep != null
                ? 'Guardando…'
                : _receivedUnits > 0
                ? 'Guardar y ajustar inventario'
                : 'Guardar cambios',
          ),
        ),
      ),
      if (before != null) ...[
        const SizedBox(height: 6),
        Text(
          [
            if (delta.abs() >= 0.01)
              'Total ${currency.format(before.order.total)} → '
                  '${currency.format(total)}',
            if (warehouseChanged) 'cambia de almacén',
          ].join(' · '),
          style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
        ),
      ],
    ];
  }

  /// El botón nombra sus consecuencias reales: un botón que promete algo que
  /// no ocurre erosiona la confianza más rápido que uno escueto.
  String get _saveButtonLabel {
    final entersStock = _status == 'received';
    if (_isCredit) {
      return entersStock ? 'Guardar, stock y CxP' : 'Guardar orden y CxP';
    }
    return entersStock ? 'Guardar e ingresar stock' : 'Guardar orden';
  }

  Widget get _saveButtonIcon => _savingStep != null
      ? const SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: Colors.white,
          ),
        )
      : const Icon(Icons.save_outlined, size: 18);

  /// Unidades digitadas (en unidad de COMPRA, que es como se cuentan las
  /// cajas contra el papel).
  double get totalUnits =>
      _lines.fold<double>(0, (sum, l) => sum + l.enteredQty);

  Future<void> _pickCreditDueDate() async {
    final base = _creditDueDate ?? _dueDateFromTerm(30);
    final picked = await showDatePicker(
      context: context,
      initialDate: base,
      firstDate: DateTime.now().subtract(const Duration(days: 90)),
      lastDate: DateTime.now().add(const Duration(days: 730)),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _creditDueDate = picked;
      // Fecha a mano: ninguna ficha queda activa, porque ya no representa el
      // plazo elegido.
      _creditTermDays = null;
    });
  }

  Widget _buildEntryRow(PurchasesState state) {
    final selected = _entrySelected;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFCBD5E1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 4, child: _buildProductAutocomplete(state)),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: TextField(
                  controller: _entryQtyCtrl,
                  focusNode: _qtyFocus,
                  enabled: selected != null,
                  textInputAction: TextInputAction.next,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                  ],
                  decoration: InputDecoration(
                    labelText: _entryHasPack
                        ? 'Cant. ($_entryPurchaseUnit)'
                        : 'Cantidad',
                    filled: true,
                    fillColor: Colors.white,
                  ),
                  onSubmitted: (_) => _costFocus.requestFocus(),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: TextField(
                  controller: _entryCostCtrl,
                  focusNode: _costFocus,
                  enabled: selected != null,
                  textInputAction: _entryTaxMode == _TaxMode.separate
                      ? TextInputAction.next
                      : TextInputAction.done,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                  ],
                  decoration: InputDecoration(
                    labelText: _entryHasPack
                        ? 'Costo x $_entryPurchaseUnit'
                        : 'Costo unitario',
                    suffixText: _entryTaxMode == _TaxMode.included
                        ? 'c/ITBIS'
                        : null,
                    filled: true,
                    fillColor: Colors.white,
                  ),
                  onSubmitted: (_) {
                    if (_entryTaxMode == _TaxMode.separate) {
                      _paidFocus.requestFocus();
                    } else {
                      _commitEntry();
                    }
                  },
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                height: 48,
                child: FilledButton(
                  onPressed: selected == null ? null : _commitEntry,
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                    ),
                  ),
                  child: const Text('Agregar'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Text(
                'ITBIS:',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF475569),
                ),
              ),
              const SizedBox(width: 8),
              _TaxModeDropdown(
                value: _entryTaxMode,
                onChanged: (m) => setState(() {
                  _entryTaxMode = m;
                  if (m != _TaxMode.separate) _entryPaidCtrl.clear();
                }),
              ),
              if (_entryTaxMode != _TaxMode.exempt) ...[
                const SizedBox(width: 12),
                SizedBox(
                  width: 90,
                  child: TextField(
                    controller: _entryTaxPctCtrl,
                    focusNode: _taxPctFocus,
                    enabled: selected != null,
                    textInputAction: TextInputAction.done,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                    ],
                    decoration: const InputDecoration(
                      labelText: '% ITBIS',
                      isDense: true,
                      filled: true,
                      fillColor: Colors.white,
                    ),
                    // % y pagado son alternativas: digitar el % descarta el
                    // pagado (que tiene prioridad cuando existe).
                    onChanged: (_) => setState(() => _entryPaidCtrl.clear()),
                    onSubmitted: (_) => _commitEntry(),
                  ),
                ),
              ],
              if (_entryTaxMode == _TaxMode.separate) ...[
                const SizedBox(width: 8),
                SizedBox(
                  width: 200,
                  child: TextField(
                    controller: _entryPaidCtrl,
                    focusNode: _paidFocus,
                    enabled: selected != null,
                    textInputAction: TextInputAction.done,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                    ],
                    decoration: const InputDecoration(
                      labelText: 'Pagado por unidad (c/ITBIS)',
                      helperText: 'opcional · manda sobre el %',
                      isDense: true,
                      filled: true,
                      fillColor: Colors.white,
                    ),
                    // Pagado y descuento son alternativas (el pagado ya
                    // debería venir con el descuento aplicado).
                    onChanged: (_) => setState(() => _entryDiscountCtrl.clear()),
                    onSubmitted: (_) => _commitEntry(),
                  ),
                ),
              ],
              const SizedBox(width: 12),
              SizedBox(
                width: 120,
                child: TextField(
                  controller: _entryDiscountCtrl,
                  focusNode: _entryDiscountFocus,
                  enabled: selected != null,
                  textInputAction: TextInputAction.done,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9.%]')),
                  ],
                  decoration: const InputDecoration(
                    labelText: 'Descuento',
                    hintText: '150 ó 10%',
                    helperText: 'RD\$ por línea o %',
                    isDense: true,
                    filled: true,
                    fillColor: Colors.white,
                  ),
                  // Descuento y pagado son alternativas: digitar el descuento
                  // descarta el pagado (evita que el ITBIS se infle al bajar
                  // el neto con un pagado viejo).
                  onChanged: (_) => setState(() => _entryPaidCtrl.clear()),
                  onSubmitted: (_) => _commitEntry(),
                ),
              ),
              const Spacer(),
              if (_entryHasPack && selected != null)
                // Se redibuja con cada tecla: es lo que deja ver, ANTES de
                // agregar, que 210 cajas son 17,640 unidades.
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _entryQtyCtrl,
                  builder: (_, value, _) {
                    final qty = double.tryParse(value.text.trim()) ?? 0;
                    final base = packToBase(qty, _entryPackSize);
                    return Text(
                      '= ${_trimNum(base)} $_entryBaseUnit '
                      '(1 $_entryPurchaseUnit = '
                      '${_trimNum(_entryPackSize)} $_entryBaseUnit)',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF64748B),
                      ),
                    );
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildProductAutocomplete(PurchasesState state) {
    return Autocomplete<_ProductOption>(
      displayStringForOption: (opt) => opt.label,
      optionsBuilder: (TextEditingValue value) {
        final raw = value.text.trim();
        if (raw.isEmpty) return const Iterable<_ProductOption>.empty();
        // Nombre, SKU o CÓDIGO DE BARRAS: escribir el código completo a mano
        // encuentra el insumo lo mismo que dispararle la pistola.
        final matches = state.inventoryItems
            .where((it) => it.matchesQuery(raw))
            .take(20)
            .map(_ProductOption.item)
            .toList();
        matches.add(_ProductOption.create(raw));
        return matches;
      },
      onSelected: (opt) => _onProductOptionSelected(opt),
      fieldViewBuilder: (context, textController, focusNode, onFieldSubmitted) {
        _productFieldCtrl = textController;
        _productFocus = focusNode;
        _productOnFieldSubmitted = onFieldSubmitted;
        return TextField(
          controller: textController,
          focusNode: focusNode,
          decoration: const InputDecoration(
            labelText: 'Producto',
            hintText: 'Nombre, SKU o código de barras…',
            prefixIcon: Icon(Icons.search),
            filled: true,
            fillColor: Colors.white,
          ),
          onSubmitted: (value) {
            // El lector no consume las teclas: el mismo Enter que cerró un
            // escaneo puede llegar hasta acá. Sin este guard, un disparo
            // dispararía además la selección del autocompletado.
            if (_justScanned) return;
            _submitProductField(value, state);
          },
        );
      },
      optionsViewBuilder: (context, onSelected, options) {
        final currency = NumberFormat.currency(
          locale: 'en_US',
          symbol: 'RD\$',
          decimalDigits: 2,
        );
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 4,
            borderRadius: BorderRadius.circular(12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320, maxWidth: 520),
              child: ListView.builder(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                itemCount: options.length,
                itemBuilder: (context, index) {
                  final opt = options.elementAt(index);
                  if (opt.isCreate) {
                    return ListTile(
                      leading: const Icon(
                        Icons.add_circle_outline,
                        color: Color(0xFF2563EB),
                      ),
                      title: Text('Crear "${opt.rawText}"'),
                      subtitle: const Text('Nuevo insumo en inventario'),
                      onTap: () => onSelected(opt),
                    );
                  }
                  final item = opt.item!;
                  return ListTile(
                    title: Text(item.name),
                    subtitle: Text(
                      [
                        if (item.sku.trim().isNotEmpty) item.sku,
                        if (item.cost > 0)
                          'Costo actual ${currency.format(item.cost)}',
                      ].join(' · '),
                    ),
                    onTap: () => onSelected(opt),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _onProductOptionSelected(_ProductOption opt) async {
    PurchaseInventoryItem? item = opt.item;
    if (opt.isCreate) {
      try {
        item = await ref
            .read(purchasesViewModelProvider)
            .createInventoryItem(name: opt.rawText);
      } catch (_) {
        return; // el error ya quedó en el state.error de la vista
      }
      if (!mounted) return;
    }
    if (item == null) return;
    final hasPack = item.packSize > 1 && item.purchaseUnit.trim().isNotEmpty;
    // Costo NETO por unidad de compra (el costo maestro se guarda sin ITBIS).
    final netPurchaseUnit = hasPack ? item.cost * item.packSize : item.cost;
    setState(() {
      _entrySelected = item;
      _entryPurchaseUnit = hasPack ? item!.purchaseUnit : '';
      _entryPackSize = hasPack ? item!.packSize : 1;
      _entryBaseUnit = item!.unit;
      _entryQtyCtrl.text = '1';
      _entryPaidCtrl.clear();
      // Si el modo es "incluido", el campo costo espera el precio CON ITBIS
      // (al % vigente del renglón de captura).
      final prefill = netPurchaseUnit <= 0
          ? ''
          : (_entryTaxMode == _TaxMode.included
                    ? netPurchaseUnit * (1 + _entryTaxPct / 100)
                    : netPurchaseUnit)
                .toStringAsFixed(2);
      _entryCostCtrl.text = prefill;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _qtyFocus.requestFocus();
    });
  }

  void _commitEntry() {
    final item = _entrySelected;
    if (item == null) return;
    final qty = double.tryParse(_entryQtyCtrl.text.trim()) ?? 0;
    if (qty <= 0) {
      _qtyFocus.requestFocus();
      return;
    }
    final cost = double.tryParse(_entryCostCtrl.text.trim()) ?? 0;
    final paid = double.tryParse(_entryPaidCtrl.text.trim()) ?? 0;
    final taxPct = double.tryParse(_entryTaxPctCtrl.text.trim()) ?? 18;
    setState(() {
      _lines.add(
        _DraftItemControllers.fromItem(
          item,
          qty: qty,
          cost: cost,
          taxMode: _entryTaxMode,
          paid: paid,
          taxPct: taxPct,
          discountText: _entryDiscountCtrl.text.trim(),
        ),
      );
    });
    _resetEntry();
  }

  void _resetEntry() {
    setState(() {
      _entrySelected = null;
      _entryPurchaseUnit = '';
      _entryPackSize = 1;
      _entryBaseUnit = '';
      _entryQtyCtrl.text = '1';
      _entryCostCtrl.text = '0';
      _entryPaidCtrl.clear();
      // El descuento no persiste entre líneas: suele ser puntual por renglón.
      _entryDiscountCtrl.clear();
    });
    _productFieldCtrl?.clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _productFocus?.requestFocus();
    });
  }

  void _addSkuProductDirectly(PurchaseInventoryItem item) {
    _addOrIncrementLine(item);
    _resetEntry();
  }

  /// Costo a prefijar en una línea nueva, en la moneda que espera el campo
  /// según el modo de ITBIS vigente en el renglón de captura.
  double _prefillCostFor(PurchaseInventoryItem item) {
    final hasPack = item.packSize > 1 && item.purchaseUnit.trim().isNotEmpty;
    final netPurchaseUnit = hasPack ? item.cost * item.packSize : item.cost;
    return _entryTaxMode == _TaxMode.included
        ? netPurchaseUnit * (1 + _entryTaxPct / 100)
        : netPurchaseUnit;
  }

  /// Agrega el insumo a la factura o, si ya está, sube su cantidad en 1.
  /// Devuelve la línea afectada. NO se crea una segunda línea del mismo
  /// insumo: veinte cajas del mismo producto tienen que dar una línea de
  /// veinte, no veinte líneas de una.
  _DraftItemControllers _addOrIncrementLine(
    PurchaseInventoryItem item, {
    String scannedCode = '',
  }) {
    late _DraftItemControllers line;
    setState(() {
      final existingIndex =
          _lines.indexWhere((l) => l.inventoryItemId == item.id);
      if (existingIndex != -1) {
        line = _lines[existingIndex];
        if (scannedCode.isEmpty) {
          line.quantity.text = _DraftItemControllers._fmt(line.enteredQty + 1);
        } else {
          line.registerScanHit(scannedCode);
        }
      } else {
        line = _DraftItemControllers.fromItem(
          item,
          qty: 1,
          cost: _prefillCostFor(item),
          taxMode: _entryTaxMode,
          paid: 0,
          taxPct: _entryTaxPct,
          scannedCode: scannedCode,
        );
        _lines.add(line);
      }
    });
    return line;
  }

  /// Devuelve el foco al buscador de producto, que es la puerta por la que
  /// entran tanto el tecleo como el escaneo.
  void _focusProductSearch() {
    _scanCostFocus = null;
    _productFocus?.requestFocus();
  }

  // ──────────────────────────────────────────── Lector de código de barras ──

  /// Ventana en la que un Enter se considera parte del escaneo recién
  /// procesado y no una confirmación del buscador.
  bool get _justScanned {
    final last = _lastScanAt;
    if (last == null) return false;
    return DateTime.now().difference(last) < const Duration(milliseconds: 400);
  }

  /// Campos de texto de ESTA pantalla, por foco. Sirve para saber si un
  /// escaneo cayó donde no debía y para devolverle su valor anterior.
  Map<FocusNode, TextEditingController> get _fieldsByFocus {
    final map = <FocusNode, TextEditingController>{
      _orderNumberFocus: _orderNumberCtrl,
      _invoiceNumberFocus: _invoiceNumberCtrl,
      _ncfFocus: _ncfCtrl,
      _notesFocus: _notesCtrl,
      _qtyFocus: _entryQtyCtrl,
      _costFocus: _entryCostCtrl,
      _paidFocus: _entryPaidCtrl,
      _taxPctFocus: _entryTaxPctCtrl,
      _entryDiscountFocus: _entryDiscountCtrl,
      _orderDiscountFocus: _orderDiscountCtrl,
    };
    for (final line in _lines) {
      map[line.quantityFocus] = line.quantity;
      map[line.unitCostFocus] = line.unitCost;
      map[line.paidFocus] = line.paid;
      map[line.taxPctFocus] = line.taxPct;
      map[line.discountFocus] = line.discount;
    }
    return map;
  }

  /// Un lector HID escribe como un teclado: los caracteres ya entraron en el
  /// campo enfocado. Si ese campo no era el buscador, hay que sacarlos —
  /// el campo conserva su valor anterior. Los formatters filtran caracteres,
  /// así que se prueba también la proyección numérica del código.
  void _undoTypedCode(TextEditingController controller, String code) {
    final text = controller.text;
    final candidates = <String>{
      code,
      code.replaceAll(RegExp(r'[^0-9.]'), ''),
      code.replaceAll(RegExp(r'[^0-9.%]'), ''),
    };
    for (final candidate in candidates) {
      if (candidate.isEmpty || !text.endsWith(candidate)) continue;
      final restored = text.substring(0, text.length - candidate.length);
      controller.value = TextEditingValue(
        text: restored,
        selection: TextSelection.collapsed(offset: restored.length),
      );
      return;
    }
  }

  /// Un código de pistola: solo dígitos y suficientemente largo (EAN/UPC).
  /// Sirve para no gritar «código no encontrado» cuando lo que hubo fue
  /// tecleo humano cerrado con Enter, que es un flujo legítimo del registro.
  static final RegExp _scannedCodeShape = RegExp(r'^\d{8,}$');

  /// Reproduce el Enter del buscador: SKU exacto agrega directo; cualquier
  /// otra cosa cae en la selección del autocompletado, como siempre.
  void _submitProductField(String value, PurchasesState state) {
    final query = value.trim().toLowerCase();
    if (query.isNotEmpty) {
      for (final it in state.inventoryItems) {
        if (it.sku.trim().toLowerCase() == query) {
          _addSkuProductDirectly(it);
          return;
        }
      }
    }
    _productOnFieldSubmitted?.call();
  }

  Future<void> _handleScan(String rawCode) async {
    final code = rawCode.trim();
    if (code.isEmpty || _scanBusy) return;
    _lastScanAt = DateTime.now();

    // ① ¿Dónde cayó el código? El lector escribe como un teclado, así que los
    //    caracteres ya entraron en el campo enfocado: hay que sacarlos SIEMPRE
    //    —un EAN convertido en costo es un error caro y silencioso— y decidir
    //    si el escaneo se atiende o se descarta.
    final focused = FocusManager.instance.primaryFocus;
    if (focused != null && focused != _productFocus) {
      final controller = _fieldsByFocus[focused];
      if (controller != null) {
        _undoTypedCode(controller, code);
        // Única excepción: el costo donde el escaneo anterior dejó el foco.
        if (focused != _scanCostFocus) {
          setState(() {});
          _snack(
            'Escaneo descartado: el foco no estaba en el buscador de '
            'producto. El campo conserva su valor.',
          );
          return;
        }
      }
    }

    _scanBusy = true;
    try {
      final vm = ref.read(purchasesViewModelProvider);
      final state = vm.state;

      // ② Catálogo ya cargado: barcode exacto y, si no, SKU — el mismo
      //    criterio del buscador manual.
      var matches = state.inventoryItems
          .where((it) => it.barcode.trim().toLowerCase() == code.toLowerCase())
          .toList(growable: false);
      if (matches.isEmpty) {
        matches = state.inventoryItems
            .where((it) => it.sku.trim().toLowerCase() == code.toLowerCase())
            .toList(growable: false);
      }

      // ③ Consulta en línea, por si el insumo se dio de alta después de
      //    cargar la pantalla. El snapshot offline solo trae menu_items, no
      //    insumos: sin conexión hay que decirlo, no fallar sin mensaje.
      if (matches.isEmpty) {
        try {
          matches = await vm.findItemsByCode(code);
        } catch (_) {
          if (!mounted) return;
          // El buscador recibió los caracteres del lector: se limpia para que
          // el próximo disparo no se concatene con este.
          _productFieldCtrl?.clear();
          _snack(
            'Sin conexión: escanear insumos requiere conexión. Puedes '
            'agregarlos por nombre si ya están en la lista.',
          );
          return;
        }
      }
      if (!mounted) return;

      if (matches.isEmpty) {
        if (_scannedCodeShape.hasMatch(code)) {
          // La factura en curso queda como estaba: no se crea insumo ni línea.
          _productFieldCtrl?.clear();
          _snack('Código no encontrado: $code');
        } else {
          // No vino de la pistola: era tecleo cerrado con Enter.
          _submitProductField(_productFieldCtrl?.text ?? code, state);
        }
        return;
      }

      // Un mismo código en dos insumos: se toma el primero y se avisa. La
      // ambigüedad se resuelve en el catálogo, no en la captura.
      final ambiguous = matches.length > 1;
      _applyScanHit(
        matches.first,
        code,
        warning: ambiguous
            ? 'Código repetido en ${matches.length} insumos · '
            : null,
      );
    } finally {
      _scanBusy = false;
    }
  }

  void _applyScanHit(
    PurchaseInventoryItem item,
    String code, {
    String? warning,
  }) {
    final line = _addOrIncrementLine(item, scannedCode: code);
    // El buscador recibió los caracteres del lector: se limpia para que la
    // próxima ráfaga empiece de cero.
    _productFieldCtrl?.clear();

    final qty = _trimNum(line.enteredQty);
    final unit = line.hasPack ? ' ${line.purchaseUnit}' : '';
    _snack('${warning ?? ''}${item.name} · cantidad $qty$unit');

    // El foco salta al costo, que es el único dato que la pistola no puede
    // leer, con el valor seleccionado para que teclearlo lo reemplace.
    _scanCostFocus = line.unitCostFocus;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      line.unitCostFocus.requestFocus();
      line.unitCost.selection = TextSelection(
        baseOffset: 0,
        extentOffset: line.unitCost.text.length,
      );
    });
  }

  Widget _buildLinesTable() {
    final currency = NumberFormat.currency(
      locale: 'en_US',
      symbol: 'RD\$',
      decimalDigits: 2,
    );
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: const BoxDecoration(
            color: Color(0xFFF1F5F9),
            borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
          ),
          child: Row(
            children: const [
              Expanded(flex: 4, child: _HeaderCell('Descripción')),
              SizedBox(width: 8),
              Expanded(flex: 2, child: _HeaderCell('Cantidad', alignCenter: true)),
              SizedBox(width: 8),
              Expanded(flex: 2, child: _HeaderCell('Costo', alignCenter: true)),
              SizedBox(width: 8),
              Expanded(flex: 2, child: _HeaderCell('Desc.', alignCenter: true)),
              SizedBox(width: 8),
              SizedBox(width: 176, child: _HeaderCell('ITBIS', alignCenter: true)),
              SizedBox(width: 8),
              Expanded(flex: 2, child: _HeaderCell('Pagado und.', alignCenter: true)),
              SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: _HeaderCell('ITBIS \$', alignRight: true),
              ),
              SizedBox(width: 8),
              Expanded(flex: 2, child: _HeaderCell('Valor', alignRight: true)),
              SizedBox(width: 8),
              SizedBox(width: 36),
            ],
          ),
        ),
        for (var i = 0; i < _lines.length; i++)
          _LineRow(
            key: ValueKey(_lines[i].key),
            line: _lines[i],
            currency: currency,
            onChanged: () => setState(() {}),
            onCostSubmitted: _focusProductSearch,
            onRemove: () => setState(() {
              final removed = _lines.removeAt(i);
              // La línea se va con su foco: no puede quedar como destino
              // válido de escaneo un nodo que ya no existe.
              if (identical(_scanCostFocus, removed.unitCostFocus)) {
                _scanCostFocus = null;
              }
              removed.dispose();
            }),
          ),
      ],
    );
  }

  // ─────────────────────────────────────── Buscador multi-selección ──
  Future<void> _openMultiSearchDialog(PurchasesState state) async {
    final selectedIds = <String>{};
    final searchCtrl = TextEditingController();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setLocal) {
            final q = searchCtrl.text.trim();
            final items = state.inventoryItems
                .where((it) => q.isEmpty || it.matchesQuery(q))
                .toList(growable: false);
            final currency = NumberFormat.currency(
              locale: 'en_US',
              symbol: 'RD\$',
              decimalDigits: 2,
            );
            return AlertDialog(
              title: const Text('Seleccionar productos'),
              content: SizedBox(
                width: 520,
                height: 480,
                child: Column(
                  children: [
                    TextField(
                      controller: searchCtrl,
                      autofocus: true,
                      decoration: const InputDecoration(
                        labelText: 'Buscar por nombre, SKU o código de barras',
                        prefixIcon: Icon(Icons.search),
                      ),
                      onChanged: (_) => setLocal(() {}),
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: items.isEmpty
                          ? const Center(child: Text('Sin resultados'))
                          : ListView.builder(
                              itemCount: items.length,
                              itemBuilder: (context, index) {
                                final it = items[index];
                                final checked = selectedIds.contains(it.id);
                                return CheckboxListTile(
                                  value: checked,
                                  dense: true,
                                  controlAffinity:
                                      ListTileControlAffinity.leading,
                                  title: Text(it.name),
                                  subtitle: Text(
                                    [
                                      if (it.sku.trim().isNotEmpty) it.sku,
                                      if (it.cost > 0) currency.format(it.cost),
                                    ].join(' · '),
                                  ),
                                  onChanged: (v) => setLocal(() {
                                    if (v == true) {
                                      selectedIds.add(it.id);
                                    } else {
                                      selectedIds.remove(it.id);
                                    }
                                  }),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('Cancelar'),
                ),
                FilledButton(
                  onPressed: selectedIds.isEmpty
                      ? null
                      : () => Navigator.of(dialogContext).pop(true),
                  child: Text('Agregar (${selectedIds.length})'),
                ),
              ],
            );
          },
        );
      },
    );

    searchCtrl.dispose();
    if (confirmed != true || !mounted) return;

    setState(() {
      for (final it in state.inventoryItems) {
        if (!selectedIds.contains(it.id)) continue;
        // No duplicar: si el insumo ya está en la lista, se omite.
        final already = _lines.any((l) => l.inventoryItemId == it.id);
        if (already) continue;
        final hasPack = it.packSize > 1 && it.purchaseUnit.trim().isNotEmpty;
        final netPU = hasPack ? it.cost * it.packSize : it.cost;
        // Se agregan con el modo y % de ITBIS actuales del renglón de captura.
        final cost = _entryTaxMode == _TaxMode.included
            ? netPU * (1 + _entryTaxPct / 100)
            : netPU;
        _lines.add(
          _DraftItemControllers.fromItem(
            it,
            qty: 1,
            cost: cost,
            taxMode: _entryTaxMode,
            paid: 0,
            taxPct: _entryTaxPct,
          ),
        );
      }
    });
  }

  // ─────────────────────────────────────────────── Diálogos de alta ──
  Future<void> _showCreateSupplierDialog() async {
    final created = await showCreateSupplierDialog(context, ref);
    if (!mounted || created == null) return;
    setState(() => _supplierId = created.id);
  }

  Future<void> _showCreateWarehouseDialog() async {
    final nameCtrl = TextEditingController();
    var isMain = false;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setLocal) {
            return AlertDialog(
              title: const Text('Nuevo almacén'),
              content: SizedBox(
                width: 420,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      autofocus: true,
                      decoration: const InputDecoration(labelText: 'Nombre'),
                    ),
                    const SizedBox(height: 8),
                    CheckboxListTile(
                      value: isMain,
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: const Text('Marcar como almacén principal'),
                      onChanged: (v) => setLocal(() => isMain = v ?? false),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Cancelar'),
                ),
                FilledButton(
                  onPressed: () async {
                    final name = nameCtrl.text.trim();
                    if (name.isEmpty) return;
                    try {
                      final created = await ref
                          .read(purchasesViewModelProvider)
                          .createWarehouse(name: name, isMain: isMain);
                      if (!mounted) return;
                      setState(() => _warehouseId = created.id);
                    } catch (_) {
                      // el error se muestra vía state.error
                    }
                    if (!dialogContext.mounted) return;
                    Navigator.of(dialogContext).pop();
                  },
                  child: const Text('Guardar'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  // ───────────────────────────────────────────────────────── Guardar ──
  List<PurchaseDraftItem> get _draftItems => _lines
      .map((l) => l.toDraftItem())
      .where(
        (item) =>
            (item.description.trim().isNotEmpty ||
                item.inventoryItemId != null) &&
            item.quantity > 0,
      )
      .toList(growable: false);

  /// Candado de los dos guardados. La bandera se prende ANTES del primer
  /// `await`, así que un segundo toque que llegue en el mismo frame —antes de
  /// que el botón se redibuje deshabilitado— rebota acá. Se apaga solo si el
  /// guardado no salió de la pantalla (validación, error): al terminar bien se
  /// navega y el candado muere con ella.
  Future<void> _guardedSave(Future<void> Function() save) async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      await save();
    } finally {
      if (mounted) {
        setState(() {
          _submitting = false;
          _savingStep = null;
        });
      }
    }
  }

  void _setSavingStep(String step) {
    if (!mounted || !_submitting) return;
    setState(() => _savingStep = step);
  }

  Future<void> _submitEdit() => _guardedSave(_saveCorrection);

  Future<void> _submit() => _guardedSave(_registerPurchase);

  /// Guarda la corrección de una compra ya registrada.
  ///
  /// Se pide confirmación SOLO cuando la corrección va a mover el almacén:
  /// arreglar un NCF no debería costar un diálogo, y corregir una cantidad ya
  /// recibida no debería pasar sin uno.
  Future<void> _saveCorrection() async {
    final orderId = widget.editOrderId;
    final before = _editing;
    if (orderId == null || before == null) return;

    if (_supplierId == null || _warehouseId == null) {
      _snack('Selecciona proveedor y almacén.');
      return;
    }
    final items = _draftItems;
    if (items.isEmpty) {
      _snack('La compra no puede quedar sin productos.');
      return;
    }
    // Una línea en cero se cae del borrador sin decir nada, y al corregir eso
    // significa devolver al almacén lo que había entrado. Se avisa en vez de
    // borrarla a escondidas: para quitarla está su botón.
    if (items.length != _lines.length) {
      _snack(
        'Hay ${_lines.length - items.length} línea(s) sin cantidad o sin '
        'producto. Complétalas o quítalas con el botón de eliminar.',
      );
      return;
    }

    final invoiceNumber = _invoiceNumberCtrl.text.trim();
    if (invoiceNumber.isEmpty) {
      _snack('Escribe el número de factura del proveedor.');
      _invoiceNumberFocus.requestFocus();
      return;
    }

    final ncfError = NcfFormat.validate(_ncfCtrl.text);
    if (ncfError != null) {
      _snack(ncfError);
      _ncfFocus.requestFocus();
      return;
    }
    final ncf = NcfFormat.normalize(_ncfCtrl.text);

    final grossTotal = items.fold<double>(
      0,
      (sum, item) => sum + item.total + item.taxValue,
    );
    final orderDiscount =
        DiscountInput.parse(_orderDiscountCtrl.text).amountOn(grossTotal);

    if (!await _confirmLineCosts()) return;
    if (!mounted) return;
    if (_receivedUnits > 0 && !await _confirmStockEdit(before)) return;
    if (!mounted) return;

    _setSavingStep('Guardando cambios…');
    final PurchaseOrderUpdateResult result;
    try {
      result = await ref
          .read(purchasesViewModelProvider)
          .updatePurchaseOrder(
            orderId: orderId,
            supplierId: _supplierId!,
            warehouseId: _warehouseId!,
            expectedDate: _expectedDate,
            items: items,
            idempotencyKey: _editKey,
            notes: _notesCtrl.text.trim(),
            invoiceNumber: invoiceNumber,
            ncf: ncf.isEmpty ? null : ncf,
            discount: orderDiscount,
            reason: _reasonCtrl.text.trim(),
          );
    } catch (_) {
      // El motivo ya quedó en state.error, que la pantalla pinta arriba.
      return;
    }

    if (!mounted) return;
    _snack(
      result.movementsCreated > 0
          ? 'Compra corregida. Se ajustó el inventario'
              '${result.payableAdjusted ? ' y la cuenta por pagar' : ''}.'
          : 'Compra corregida.',
    );
    context.go(AppRoutes.purchasesOrderDetailPath(orderId));
  }

  /// El diálogo dice lo que va a pasar, no pregunta «¿estás seguro?».
  Future<bool> _confirmStockEdit(PurchaseOrderDetail before) async {
    final warehouseName = before.order.warehouseName;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Esta corrección mueve inventario'),
        content: Text(
          'Se va a devolver a $warehouseName lo que esta compra había metido '
          'y a volver a entrar lo corregido, con los costos que dejes. El '
          'movimiento queda en el kardex a tu nombre.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Corregir'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  /// Pregunta antes de guardar líneas cuyo costo por unidad base no se
  /// parece al que tiene hoy el insumo; el caso típico es escribir unidades
  /// sueltas en una línea que se cuenta en cajas (el total cuadra, pero entra
  /// 84 veces la cantidad a 1/84 del costo). false = volver a la pantalla.
  Future<bool> _confirmLineCosts() async {
    final items = {
      for (final it
          in ref.read(purchasesViewModelProvider).state.inventoryItems)
        it.id: it,
    };
    final saved = {
      for (final l in _editing?.lines ?? const <PurchaseOrderLine>[]) l.id: l,
    };
    bool close(double a, double b) =>
        (a - b).abs() <= 0.005 * (a.abs() > b.abs() ? a.abs() : b.abs()) + 1e-6;

    final flagged = <(_DraftItemControllers, PurchaseCostWarning)>[];
    for (final line in _lines) {
      final item = items[line.inventoryItemId];
      if (item == null) continue;
      final draft = line.toDraftItem();
      if (draft.quantity <= 0) continue;
      // Línea ya guardada que no se tocó: se decidió al registrarla, y
      // corregir un NCF no debería costar este diálogo.
      final old = saved[line.lineId];
      if (old != null &&
          close(old.unitCost, draft.unitCost) &&
          close(old.quantityOrdered, draft.quantity)) {
        continue;
      }
      final warning = checkPurchaseLineCost(
        baseUnitCost: draft.unitCost,
        referenceCost: item.cost,
        packSize: line.hasPack ? line.packSize : 1,
      );
      if (warning != null) flagged.add((line, warning));
    }
    if (flagged.isEmpty || !mounted) return true;

    final currency = NumberFormat.currency(
      locale: 'en_US',
      symbol: 'RD\$',
      decimalDigits: 2,
    );
    final fixable = [
      for (final (line, w) in flagged)
        if (w.issue == PurchaseCostIssue.unitsInPackField) line,
    ];
    final choice = await showDialog<_CostChoice>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Revisa estos costos'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'El costo con el que entran no se parece al que tiene hoy el '
                  'insumo. Cuando la mercancía entra, ese costo pasa al insumo '
                  'y a las recetas que lo usan.',
                ),
                for (final (line, w) in flagged) ...[
                  const SizedBox(height: 12),
                  Text(
                    line.description.text.trim(),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    w.describe(
                      qty: line.enteredQty,
                      packSize: line.packSize,
                      purchaseUnit: line.purchaseUnit,
                      baseUnit: line.baseUnit,
                      money: currency.format,
                    ),
                  ),
                  if (w.issue == PurchaseCostIssue.unitsInPackField)
                    Text(
                      'Con «Corregir» queda en ${unitShortLabel(line.baseUnit)}: '
                      '${_trimNum(line.enteredQty)} a '
                      '${currency.format(w.baseUnitCost * line.packSize)} c/u, '
                      'el mismo total.',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF64748B),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(_CostChoice.review),
            child: const Text('Revisar'),
          ),
          if (fixable.isNotEmpty)
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(_CostChoice.fix),
              child: Text(
                fixable.length == 1
                    ? 'Corregir'
                    : 'Corregir ${fixable.length} líneas',
              ),
            ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(_CostChoice.save),
            child: const Text('Guardar así'),
          ),
        ],
      ),
    );
    if (choice == _CostChoice.save) return true;
    if (choice == _CostChoice.fix && mounted) {
      // La línea pasa a unidad base con lo mismo que se escribió: la
      // cantidad y el costo ya eran por unidad, y el total no cambia.
      setState(() {
        for (final line in fixable) {
          line.purchaseUnit = '';
          line.packSize = 1;
        }
      });
      _snack(
        fixable.length == 1
            ? 'Línea corregida, mismo total. Revísala y guarda.'
            : '${fixable.length} líneas corregidas, mismo total. Revísalas y '
                'guarda.',
      );
    }
    return false;
  }

  Future<void> _registerPurchase() async {
    if (_supplierId == null || _warehouseId == null) {
      _snack('Selecciona proveedor y almacén.');
      return;
    }
    final items = _draftItems;
    if (items.isEmpty) {
      _snack('Agrega al menos un producto a la factura.');
      return;
    }

    // El número de factura es el identificador con el que se le reclama al
    // proveedor: se pide siempre.
    final invoiceNumber = _invoiceNumberCtrl.text.trim();
    if (invoiceNumber.isEmpty) {
      _snack('Escribe el número de factura del proveedor.');
      _invoiceNumberFocus.requestFocus();
      return;
    }

    // El NCF es opcional, pero si viene tiene que ser válido: un NCF mal
    // escrito no sirve para nada y solo se descubre meses después.
    final ncfError = NcfFormat.validate(_ncfCtrl.text);
    if (ncfError != null) {
      _snack(ncfError);
      _ncfFocus.requestFocus();
      return;
    }
    final ncf = NcfFormat.normalize(_ncfCtrl.text);

    // Comprometer dinero futuro exige el permiso, aunque el selector ya no se
    // dibuje sin él.
    final canBuyOnCredit = ref
        .read(sessionProvider.notifier)
        .hasPermission('compras.ordenes.credito');
    final isCredit = _isCredit && canBuyOnCredit;
    if (isCredit && _creditDueDate == null) {
      _snack(
        'Elige el vencimiento de la cuenta por pagar: las condiciones del '
        'proveedor no permiten deducir una fecha.',
      );
      return;
    }

    // Descuento global de la orden (monto o %) sobre subtotal + ITBIS.
    final grossTotal = items.fold<double>(
      0,
      (sum, item) => sum + item.total + item.taxValue,
    );
    final orderDiscount =
        DiscountInput.parse(_orderDiscountCtrl.text).amountOn(grossTotal);

    final notes = _notesCtrl.text.trim();

    if (!await _confirmLineCosts()) return;
    if (!mounted) return;

    _setSavingStep('Guardando compra…');
    final CreatedPurchaseOrder created;
    try {
      created = await ref
          .read(purchasesViewModelProvider)
          .createPurchaseOrder(
            supplierId: _supplierId!,
            warehouseId: _warehouseId!,
            orderNumber: _orderNumberCtrl.text.trim(),
            status: _status,
            expectedDate: _expectedDate,
            notes: notes,
            invoiceNumber: invoiceNumber,
            ncf: ncf.isEmpty ? null : ncf,
            items: items,
            // El costo maestro del insumo NO se actualiza al guardar: solo
            // cuando la mercancía entra (el trigger de inventario recostea al
            // postear el movimiento de compra). Una orden en Borrador o
            // cancelada ya no deja el costo movido.
            discount: orderDiscount,
            idempotencyKey: _createKey,
          );
    } catch (_) {
      // El motivo ya quedó en state.error, que la pantalla pinta arriba.
      return;
    }

    if (!mounted) return;
    if (ref.read(purchasesViewModelProvider).state.error != null) return;

    final orderId = created.id;
    // El número que quedó en la base: si otro equipo tomó el que mostraba la
    // pantalla, la base asignó el siguiente, y el papel y la CxP llevan ESE.
    final orderNumber = created.orderNumber;

    // Compra a crédito → cuenta por pagar vinculada a la orden. La orden ya
    // quedó registrada; si la CxP falla queda un estado partido (mercancía
    // dentro, deuda sin registrar) que NO puede ser silencioso: se marca la
    // orden para que el listado lo muestre.
    if (isCredit) {
      // La CxP nace por lo realmente adeudado: total menos descuento global.
      final total = grossTotal - orderDiscount;
      _setSavingStep('Creando cuenta por pagar…');
      try {
        final businessId =
            ref.read(purchasesViewModelProvider).state.businessId;
        if (businessId == null) {
          throw Exception('No hay negocio activo.');
        }
        await CreditsRepository(Supabase.instance.client).createPayable(
          businessId: businessId,
          supplierId: _supplierId!,
          amount: double.parse(total.toStringAsFixed(2)),
          purchaseOrderId: orderId,
          invoiceNumber: invoiceNumber,
          ncf: ncf.isEmpty ? null : ncf,
          dueDate: _creditDueDate,
          notes: 'Compra a crédito $orderNumber',
        );
        if (!mounted) return;
        _announcePayableCreated();
      } catch (e) {
        await ref
            .read(purchasesViewModelProvider)
            .markPayablePending(orderId: orderId, currentNotes: notes);
        if (!mounted) return;
        _snack(
          'Compra registrada, pero NO se creó la cuenta por pagar: $e. '
          'La orden quedó marcada como «CxP pendiente de registrar» en el '
          'listado; regístrala en Créditos → Cuentas por Pagar.',
        );
      }
    }

    // El papel de la compra: se pregunta en qué formato (ticket, hoja o PDF)
    // en vez de tirar el ticket solo. Va de último y no puede tumbar nada —
    // la compra ya está guardada y la CxP ya nació.
    _setSavingStep('Preparando orden de compra…');
    await _printPurchaseDocument(
      orderId: orderId,
      orderNumber: orderNumber,
      invoiceNumber: invoiceNumber,
      ncf: ncf,
      notes: notes,
      discount: orderDiscount,
    );

    if (!mounted) return;
    context.go(AppRoutes.purchasesList);
  }

  /// Arma la ORDEN DE COMPRA de lo que se acaba de guardar y la muestra en
  /// pantalla preguntando el formato: ticket por la impresora del POS, hoja
  /// carta o PDF para compartir. Nada sale en papel sin que se elija.
  ///
  /// El documento se construye con los datos LOCALES —no se relee la orden—
  /// para que el papel salga de inmediato y sin otra ida al servidor: son
  /// exactamente los valores que acaban de guardarse.
  ///
  /// El conduce de recepción es OTRO papel y nace en su momento (al recibir
  /// la mercancía en almacén); acá todavía no hay mercancía que declarar.
  Future<void> _printPurchaseDocument({
    required String orderId,
    required String orderNumber,
    required String invoiceNumber,
    required String ncf,
    required String notes,
    required double discount,
  }) async {
    try {
      final state = ref.read(purchasesViewModelProvider).state;
      final supplier = _selectedSupplier(state);
      final warehouseName = state.warehouses
              .where((w) => w.id == _warehouseId)
              .map((w) => w.name)
              .firstOrNull ??
          'Almacén';

      final lines = <GoodsReceiptLine>[];
      double subtotal = 0;
      double tax = 0;
      for (final row in _lines) {
        final draft = row.toDraftItem();
        final named =
            draft.description.trim().isNotEmpty || draft.inventoryItemId != null;
        if (!named || draft.quantity <= 0) continue;
        subtotal += draft.total;
        tax += draft.taxValue;
        lines.add(
          GoodsReceiptLine(
            // Lo escaneado se imprime como código: es lo que permite casar el
            // renglón con la caja física cuando llegue.
            code: row.scannedCode,
            reference: '',
            description: draft.description,
            // Cantidad y costo van en unidad BASE, igual que en el conduce.
            quantity: draft.quantity,
            unit: row.baseUnit.trim().isEmpty ? 'unidad' : row.baseUnit.trim(),
            unitCost: draft.unitCost,
          ),
        );
      }
      if (lines.isEmpty) return;

      final now = DateTime.now();
      final document = GoodsReceipt(
        id: orderId,
        number: orderNumber,
        date: now,
        createdAt: now,
        status: _status,
        orderId: orderId,
        orderNumber: orderNumber,
        invoiceNumber: invoiceNumber,
        ncf: ncf,
        supplierName: supplier?.name ?? 'Proveedor no asignado',
        supplierRnc: '',
        warehouseName: warehouseName,
        // Quién recibe se firma a mano sobre la raya: al registrar la compra
        // todavía no hay nadie que haya recibido nada.
        receivedByName: '',
        notes: notes,
        lines: lines,
        kind: PurchaseDocumentKind.order,
        issuedByName: (ref.read(sessionProvider).userName ?? '').trim(),
        subtotal: subtotal,
        taxTotal: tax,
        discountTotal: discount,
      );

      if (!mounted) return;
      // Pedido del dueño (2026-11-06): NO se tira el ticket de 80 mm solo. El
      // diálogo muestra la orden y pregunta el formato: ticket, hoja carta o
      // PDF. Cerrarlo sin elegir = no se imprime nada.
      await showGoodsReceiptDialog(
        context,
        ref,
        receipt: document,
        askFormat: true,
      );
    } catch (e) {
      // La compra YA está guardada: un fallo imprimiendo no puede parecer un
      // fallo del registro. Se avisa y se sigue.
      _snack('La compra se guardó, pero el documento no se pudo imprimir: $e');
    }
  }

  /// Avisa que la deuda nació y ofrece ir a verla. Si el rol no tiene
  /// `creditos.acceso`, informa igual pero no ofrece navegar.
  void _announcePayableCreated() {
    final canSeeCredits =
        ref.read(sessionProvider.notifier).hasPermission('creditos.acceso');
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showAppSnackBar(
        SnackBar(
          content: const Text('Cuenta por pagar creada y vinculada a la orden.'),
          duration: const Duration(seconds: 4),
          action: canSeeCredits
              ? SnackBarAction(
                  label: 'Ver en Créditos',
                  onPressed: () => context.go(AppRoutes.credits),
                )
              : null,
        ),
      );
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showAppSnackBar(SnackBar(content: Text(message)));
  }
}

// ─────────────────────────────────────────────────────── Widgets aux ──

/// Mientras se guarda, tapa el formulario entero (también la flecha de
/// volver) y dice en qué paso va: el usuario ve que la compra está entrando y
/// no tiene dónde volver a tocar «Guardar». El «atrás» del sistema también se
/// bloquea: salir a medias deja la compra sin su cuenta por pagar.
///
/// La barrera solo frena toques; el teclado se corta aparte (`ExcludeFocus`):
/// un Enter en el renglón de captura agregaría una línea que no va en la
/// compra guardada pero sí en el papel que se imprime al final.
class _SavingBarrier extends StatelessWidget {
  final String? step;
  final Widget child;

  const _SavingBarrier({required this.step, required this.child});

  @override
  Widget build(BuildContext context) {
    final step = this.step;
    return PopScope(
      canPop: step == null,
      child: Stack(
        children: [
          Positioned.fill(
            child: ExcludeFocus(excluding: step != null, child: child),
          ),
          if (step != null) ...[
            const Positioned.fill(
              child: ModalBarrier(
                dismissible: false,
                color: Color(0x55000000),
              ),
            ),
            Center(
              child: Material(
                borderRadius: BorderRadius.circular(14),
                color: Colors.white,
                elevation: 6,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 20,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(strokeWidth: 2.5),
                          ),
                          const SizedBox(width: 14),
                          Text(
                            step,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'No cierres esta pantalla.',
                        style: TextStyle(
                          fontSize: 12,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _AddIconButton extends StatelessWidget {
  final String tooltip;
  final VoidCallback? onPressed;

  const _AddIconButton({required this.tooltip, this.onPressed});

  @override
  Widget build(BuildContext context) {
    final borderCol = Theme.of(context).colorScheme.outline;
    return IconButton.outlined(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: const Icon(Icons.add, size: 20),
      style: IconButton.styleFrom(
        foregroundColor: Theme.of(context).colorScheme.primary,
        side: BorderSide(color: borderCol),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MangoRadius.input),
        ),
        minimumSize: const Size(48, 48),
        maximumSize: const Size(48, 48),
      ),
    );
  }
}

/// Selector compacto del modo de ITBIS de una línea.
class _TaxModeDropdown extends StatelessWidget {
  final _TaxMode value;
  final ValueChanged<_TaxMode> onChanged;
  final bool dense;

  const _TaxModeDropdown({
    required this.value,
    required this.onChanged,
    this.dense = false,
  });

  @override
  Widget build(BuildContext context) {
    final bgCol = dense ? const Color(0xFFF8FAFC) : Colors.white;
    final borderCol = dense ? const Color(0xFFE2E8F0) : const Color(0xFFCBD5E1);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 8, vertical: dense ? 4 : 8),
      decoration: BoxDecoration(
        color: bgCol,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: borderCol),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<_TaxMode>(
          value: value,
          isDense: true,
          style: TextStyle(
            fontSize: dense ? 12 : 13,
            fontWeight: FontWeight.w600,
            color: const Color(0xFF0F172A),
          ),
          items: _TaxMode.values
              .map((m) => DropdownMenuItem(value: m, child: Text(m.short)))
              .toList(growable: false),
          onChanged: (m) {
            if (m != null) onChanged(m);
          },
        ),
      ),
    );
  }
}

class _HeaderCell extends StatelessWidget {
  final String label;
  final bool alignRight;
  final bool alignCenter;

  const _HeaderCell(
    this.label, {
    this.alignRight = false,
    this.alignCenter = false,
  });

  @override
  Widget build(BuildContext context) {
    final align = alignRight
        ? TextAlign.right
        : (alignCenter ? TextAlign.center : TextAlign.left);
    return Text(
      label,
      textAlign: align,
      style: const TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        color: Color(0xFF475569),
      ),
    );
  }
}

class _LineRow extends StatelessWidget {
  final _DraftItemControllers line;
  final NumberFormat currency;
  final VoidCallback onChanged;
  final VoidCallback onRemove;
  /// Enter en el costo devuelve el foco al buscador, para que el ciclo
  /// disparar → costo → disparar no obligue a tocar el ratón.
  final VoidCallback onCostSubmitted;

  const _LineRow({
    super.key,
    required this.line,
    required this.currency,
    required this.onChanged,
    required this.onRemove,
    required this.onCostSubmitted,
  });

  @override
  Widget build(BuildContext context) {
    final isSeparate = line.taxMode == _TaxMode.separate;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            flex: 4,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        line.description.text,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    // Marca de origen: distinguir lo escaneado de lo tecleado
                    // es lo que permite auditar contra el papel.
                    if (line.scanCount > 0) ...[
                      const SizedBox(width: 6),
                      _ScannedTag(count: line.scanCount),
                    ],
                  ],
                ),
                if (line.scannedCode.isNotEmpty || line.hasPack)
                  Text(
                    [
                      if (line.scannedCode.isNotEmpty) line.scannedCode,
                      if (line.hasPack)
                        '1 ${line.purchaseUnit} = ${_trimNum(line.packSize)} ${line.baseUnit}',
                    ].join(' · '),
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFF94A3B8),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: _MiniField(
              controller: line.quantity,
              focusNode: line.quantityFocus,
              suffix: line.hasPack ? line.purchaseUnit : null,
              onChanged: onChanged,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: _MiniField(
              controller: line.unitCost,
              focusNode: line.unitCostFocus,
              onChanged: onChanged,
              onSubmitted: onCostSubmitted,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: _MiniField(
              controller: line.discount,
              focusNode: line.discountFocus,
              hint: '0 ó %',
              allowPercent: true,
              onChanged: () {
                // Descuento y pagado son alternativas (el pagado real ya
                // debería traer el descuento aplicado).
                line.paid.clear();
                onChanged();
              },
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 176,
            child: Row(
              children: [
                _TaxModeDropdown(
                  value: line.taxMode,
                  dense: true,
                  onChanged: (m) {
                    line.taxMode = m;
                    onChanged();
                  },
                ),
                if (line.taxMode != _TaxMode.exempt) ...[
                  const SizedBox(width: 6),
                  Expanded(
                    child: _MiniField(
                      controller: line.taxPct,
                      focusNode: line.taxPctFocus,
                      suffix: '%',
                      onChanged: () {
                        // % y pagado son alternativas: digitar el % descarta
                        // el pagado (que tiene prioridad cuando existe).
                        line.paid.clear();
                        onChanged();
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: isSeparate
                ? _MiniField(
                    controller: line.paid,
                    focusNode: line.paidFocus,
                    hint: 'Pagado/und.',
                    onChanged: () {
                      // El pagado real ya trae el descuento: digitarlo
                      // descarta el descuento de la línea.
                      line.discount.clear();
                      onChanged();
                    },
                  )
                // En "incluido"/"exento" lo pagado por unidad ES el costo
                // digitado; se muestra como referencia (no editable).
                : Center(
                    child: Text(
                      currency.format(line.paidPerUnitDisplay),
                      style: const TextStyle(color: Color(0xFF64748B)),
                    ),
                  ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: Text(
              currency.format(line.taxAmount),
              textAlign: TextAlign.right,
              style: const TextStyle(color: Color(0xFF64748B)),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: Text(
              currency.format(line.lineTotal),
              textAlign: TextAlign.right,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 36,
            child: IconButton(
              tooltip: 'Quitar',
              onPressed: onRemove,
              icon: const Icon(Icons.close, size: 18, color: Color(0xFF94A3B8)),
            ),
          ),
        ],
      ),
    );
  }
}

/// Marca de origen de una línea creada o incrementada por la pistola.
class _ScannedTag extends StatelessWidget {
  final int count;

  const _ScannedTag({required this.count});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0xFFECFDF5),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: const Color(0xFFA7F3D0)),
      ),
      child: Text(
        count > 1 ? 'escaneado ×$count' : 'escaneado',
        style: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: Color(0xFF047857),
        ),
      ),
    );
  }
}

/// Chip del selector de condición de pago (Contado / A crédito).
class _ConditionChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ConditionChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? primary.withValues(alpha: 0.10) : Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? primary : const Color(0xFFE2E8F0),
            width: selected ? 1.6 : 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 13,
            color: selected ? primary : const Color(0xFF64748B),
          ),
        ),
      ),
    );
  }
}

/// Ficha de plazo (15 / 30 / 45 / 60 días).
class _TermChip extends StatelessWidget {
  final int days;
  final bool selected;
  final VoidCallback onTap;

  const _TermChip({
    required this.days,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        height: 38,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? primary.withValues(alpha: 0.10) : Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? primary : const Color(0xFFE2E8F0),
            width: selected ? 1.6 : 1,
          ),
        ),
        child: Text(
          '$days',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 13,
            color: selected ? primary : const Color(0xFF64748B),
          ),
        ),
      ),
    );
  }
}

/// Estado del lector HID, que refleja el flag `barcodeEnabled` del negocio.
class _ScannerBadge extends StatelessWidget {
  final bool enabled;

  const _ScannerBadge({required this.enabled});

  @override
  Widget build(BuildContext context) {
    final color = enabled ? const Color(0xFF059669) : const Color(0xFF94A3B8);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: enabled ? const Color(0xFFECFDF5) : const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: enabled ? const Color(0xFFA7F3D0) : const Color(0xFFE2E8F0),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.qr_code_scanner, size: 16, color: color),
          const SizedBox(width: 6),
          Text(
            enabled ? 'Pistola lista' : 'Pistola desactivada',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniField extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String? suffix;
  final String? hint;
  // Permite el carácter '%' (campos de descuento: monto RD$ o porcentaje).
  final bool allowPercent;
  final VoidCallback onChanged;
  final VoidCallback? onSubmitted;

  const _MiniField({
    required this.controller,
    required this.onChanged,
    this.focusNode,
    this.suffix,
    this.hint,
    this.allowPercent = false,
    this.onSubmitted,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      focusNode: focusNode,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [
        FilteringTextInputFormatter.allow(
          allowPercent ? RegExp(r'[0-9.%]') : RegExp(r'[0-9.]'),
        ),
      ],
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 14),
      onSubmitted: onSubmitted == null ? null : (_) => onSubmitted!(),
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        filled: true,
        fillColor: const Color(0xFFF8FAFC),
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        suffixText: suffix,
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(
            color: Theme.of(context).colorScheme.primary,
            width: 1.5,
          ),
        ),
      ),
      onChanged: (_) => onChanged(),
    );
  }
}

String _trimNum(double v) {
  final s = v.toStringAsFixed(2);
  if (s.endsWith('.00')) return s.substring(0, s.length - 3);
  if (s.endsWith('0')) return s.substring(0, s.length - 1);
  return s;
}

class _SummaryRow extends StatelessWidget {
  final String label;
  final String value;
  final bool bold;

  const _SummaryRow({
    required this.label,
    required this.value,
    this.bold = false,
  });

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
      color: const Color(0xFF0F172A),
    );
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: style.copyWith(
              color: bold ? const Color(0xFF0F172A) : const Color(0xFF64748B),
            ),
          ),
        ),
        Text(value, style: style),
      ],
    );
  }
}

/// Opción del buscador: un insumo existente o el sentinel "crear nuevo".
class _ProductOption {
  final PurchaseInventoryItem? item;
  final String rawText;

  const _ProductOption._(this.item, this.rawText);

  factory _ProductOption.item(PurchaseInventoryItem it) =>
      _ProductOption._(it, it.name);

  factory _ProductOption.create(String rawText) =>
      _ProductOption._(null, rawText);

  bool get isCreate => item == null;

  String get label => item?.name ?? rawText;
}

class _DraftItemControllers {
  // Clave estable para keys de widgets al reordenar/eliminar filas.
  static int _seq = 0;
  final int key = _seq++;

  final TextEditingController description;
  final TextEditingController quantity;
  final TextEditingController unitCost;
  // Pagado POR UNIDAD (con ITBIS) para el modo "aparte". Es por unidad, no
  // por línea, para que el ITBIS escale con la cantidad en vez de anularse.
  final TextEditingController paid;
  // % de ITBIS para el modo "aparte" (editable; el pagado tiene prioridad).
  final TextEditingController taxPct;
  // Descuento del proveedor en la línea: monto RD$ por LÍNEA o "%" (ej.
  // "150" ó "10%"). Se aplica sobre el costo digitado (con ITBIS en
  // "incluido", neto en "aparte"/"exento") ANTES de desglosar el ITBIS, así
  // neto, ITBIS, costo maestro y kardex salen del costo real pagado.
  // Descuento y pagado son alternativas: la UI limpia uno al digitar el otro.
  final TextEditingController discount;
  // Foco de cada campo editable de la línea. Existen por dos razones: el
  // escaneo devuelve el foco al COSTO de la línea que acaba de tocar (es el
  // único dato que la pistola no puede leer), y saber qué campo estaba
  // enfocado permite descartar un código que se coló en un campo numérico.
  final FocusNode quantityFocus = FocusNode();
  final FocusNode unitCostFocus = FocusNode();
  final FocusNode paidFocus = FocusNode();
  final FocusNode taxPctFocus = FocusNode();
  final FocusNode discountFocus = FocusNode();
  /// Código leído que dio origen a la línea (vacío si se tecleó). Se conserva
  /// para poder auditar contra el papel cuando el total no cuadra:
  /// distinguir lo escaneado de lo tecleado señala dónde buscar.
  String scannedCode;
  /// Cuántos disparos de pistola cayeron sobre esta línea.
  int scanCount;
  String? inventoryItemId;
  _TaxMode taxMode;
  // Snapshot del empaque del insumo seleccionado. La cantidad/costo se
  // digitan en la unidad de compra y se convierten a base al guardar.
  String purchaseUnit;
  double packSize;
  String baseUnit;

  /// Id de la línea GUARDADA que esta fila representa, cuando se corrige una
  /// compra registrada. Sin él, el servidor trataría la línea como nueva:
  /// devolvería al almacén todo lo que había entrado y lo volvería a meter.
  final String? lineId;

  _DraftItemControllers({
    this.lineId,
    String description = '',
    double quantity = 1,
    double unitCost = 0,
    double paid = 0,
    double taxPct = 18,
    String discountText = '',
    this.scannedCode = '',
    this.scanCount = 0,
    this.inventoryItemId,
    this.taxMode = _TaxMode.included,
    this.purchaseUnit = '',
    this.packSize = 1,
    this.baseUnit = '',
  }) : description = TextEditingController(text: description),
       quantity = TextEditingController(text: _fmt(quantity)),
       unitCost = TextEditingController(text: _fmt(unitCost)),
       paid = TextEditingController(text: paid <= 0 ? '' : _fmt(paid)),
       taxPct = TextEditingController(text: _fmt(taxPct)),
       discount = TextEditingController(text: discountText);

  factory _DraftItemControllers.fromItem(
    PurchaseInventoryItem item, {
    required double qty,
    required double cost,
    required _TaxMode taxMode,
    required double paid,
    double taxPct = 18,
    String discountText = '',
    String scannedCode = '',
  }) {
    final hasPack = item.packSize > 1 && item.purchaseUnit.trim().isNotEmpty;
    return _DraftItemControllers(
      description: item.name,
      quantity: qty,
      unitCost: cost,
      paid: paid,
      taxPct: taxPct,
      discountText: discountText,
      scannedCode: scannedCode,
      scanCount: scannedCode.isEmpty ? 0 : 1,
      inventoryItemId: item.id,
      taxMode: taxMode,
      purchaseUnit: hasPack ? item.purchaseUnit : '',
      packSize: hasPack ? item.packSize : 1,
      baseUnit: item.unit,
    );
  }

  /// Reconstruye la fila de captura desde una línea YA guardada.
  ///
  /// Lo guardado está en unidad BASE con costo NETO; acá se devuelve a la
  /// unidad de COMPRA (que es como se contó contra el papel) usando la foto
  /// de empaque que la propia línea trae. El modo de ITBIS es «Aparte» con la
  /// tasa guardada porque la base guardada es neta: así el total reabierto es
  /// idéntico al que se guardó.
  factory _DraftItemControllers.fromOrderLine(PurchaseOrderLine line) {
    final hasPack =
        line.packSize > 1 && line.purchaseUnit.trim().isNotEmpty;
    final qty = hasPack
        ? baseToPack(line.quantityOrdered, line.packSize)
        : line.quantityOrdered;
    final cost = hasPack ? line.unitCost * line.packSize : line.unitCost;
    return _DraftItemControllers(
      lineId: line.id,
      description: line.description.trim().isNotEmpty
          ? line.description
          : line.itemName,
      quantity: qty,
      unitCost: cost,
      paid: 0,
      taxPct: line.taxRate,
      // Vacío a propósito: el costo de arriba ya viene descontado.
      discountText: '',
      inventoryItemId: line.inventoryItemId,
      taxMode: line.taxRate > 0 ? _TaxMode.separate : _TaxMode.exempt,
      purchaseUnit: hasPack ? line.purchaseUnit : '',
      packSize: hasPack ? line.packSize : 1,
      baseUnit: line.unit,
    );
  }

  static String _fmt(double v) {
    if (v == v.roundToDouble()) return v.toStringAsFixed(0);
    return v.toStringAsFixed(2);
  }

  bool get hasPack => packSize > 1 && purchaseUnit.trim().isNotEmpty;

  /// Cantidad digitada, en unidad de COMPRA.
  double get enteredQty => _enteredQty;

  /// Un disparo más de la pistola sobre esta misma línea: sube la cantidad en
  /// 1 en vez de crear una segunda línea del mismo insumo. Contar veinte
  /// cajas de un producto tiene que dar una línea de veinte, no veinte líneas
  /// de una; sin eso el cuadre contra el papel se vuelve imposible.
  void registerScanHit(String code) {
    scannedCode = code;
    scanCount += 1;
    quantity.text = _fmt(_enteredQty + 1);
  }

  double get _enteredQty => double.tryParse(quantity.text.trim()) ?? 0;
  double get _enteredCost => double.tryParse(unitCost.text.trim()) ?? 0;
  double get _enteredPaid => double.tryParse(paid.text.trim()) ?? 0;
  // % digitado; vacío o ilegible cae al 18% estándar.
  double get _enteredTaxPct => double.tryParse(taxPct.text.trim()) ?? 18;

  /// Costo por unidad DIGITADO tras aplicar el descuento de la línea, en el
  /// mismo dinero del costo digitado. Un "%" rebaja el costo ese porcentaje;
  /// un monto RD$ rebaja el valor de la LÍNEA completa (se reparte entre las
  /// unidades). Clampado: el descuento nunca deja la línea negativa.
  double get _effectiveEnteredCost {
    final qty = _enteredQty;
    if (qty <= 0) return _enteredCost;
    final lineValue = _enteredCost * qty;
    final off = DiscountInput.parse(discount.text).amountOn(lineValue);
    if (off <= 0) return _enteredCost;
    return (lineValue - off) / qty;
  }

  /// Costo NETO (sin ITBIS) por unidad de compra, YA descontado. En
  /// "incluido" el desglose usa el % digitado (16, 18, lo que traiga la
  /// factura), no un 18% fijo.
  double get _netUnitEntered => taxMode == _TaxMode.included
      ? _effectiveEnteredCost / (1 + _enteredTaxPct / 100)
      : _effectiveEnteredCost;

  /// Descuento NETO (sin ITBIS) de la línea completa, para guardarlo como
  /// dato de auditoría (el neto/costo/kardex ya lo traen aplicado).
  double get lineDiscountNet {
    final qty = _enteredQty;
    if (qty <= 0) return 0;
    final undiscountedNetUnit = taxMode == _TaxMode.included
        ? _enteredCost / (1 + _enteredTaxPct / 100)
        : _enteredCost;
    final net = (undiscountedNetUnit * qty) - baseSubtotal;
    return net > 0 ? net : 0;
  }

  /// Pagado por unidad (con ITBIS) que muestra la tabla en modos sin campo
  /// editable: el costo digitado con el descuento de la línea ya aplicado
  /// ("incluido" trae ITBIS; "exento" no lleva).
  double get paidPerUnitDisplay => _effectiveEnteredCost;

  /// Base NETA de la línea (cantidad × costo neto). Consistente en unidad de
  /// compra o base porque packToBase(q)·packCostToBase(c) = q·c.
  double get baseSubtotal => _netUnitEntered * _enteredQty;

  /// ITBIS absoluto de la línea (en dinero).
  double get taxAmount {
    switch (taxMode) {
      case _TaxMode.exempt:
        return 0;
      case _TaxMode.included:
        // Bruto descontado − neto descontado (el descuento ya viene aplicado
        // en ambos, así el ITBIS también baja con el descuento).
        return (_effectiveEnteredCost * _enteredQty) - baseSubtotal;
      case _TaxMode.separate:
        // Con "Pagado por unidad" digitado, el ITBIS unitario es
        // pagado − costo neto y escala con la cantidad (antes se restaba
        // contra la base de toda la línea y con cantidad > 1 se anulaba).
        if (_enteredPaid > 0) {
          final perUnit = _enteredPaid - _netUnitEntered;
          return perUnit > 0 ? perUnit * _enteredQty : 0;
        }
        // Sin pagado, aplica el % digitado (default 18) sobre el neto.
        return baseSubtotal * (_enteredTaxPct / 100);
    }
  }

  /// Total de la línea con ITBIS.
  double get lineTotal => baseSubtotal + taxAmount;

  PurchaseDraftItem toDraftItem() {
    // Convertir a unidad base si hay empaque (ej. 6 botellas → 4500 ml;
    // costo neto por botella → costo neto por ml). Sin empaque, 1:1.
    final qtyBase = hasPack ? packToBase(_enteredQty, packSize) : _enteredQty;
    final netUnitBase = hasPack
        ? packCostToBaseCost(_netUnitEntered, packSize)
        : _netUnitEntered;
    final base = baseSubtotal;
    final tax = taxAmount;
    return PurchaseDraftItem(
      id: lineId,
      inventoryItemId: inventoryItemId,
      description: description.text.trim(),
      quantity: qtyBase,
      // Costo NETO por unidad base, YA descontado → costo maestro y
      // movimiento de stock reflejan el costo real pagado.
      unitCost: netUnitBase,
      // Tasa efectiva (por si el ITBIS no es 18% exacto en modo "aparte").
      taxRate: base > 0 ? (tax / base * 100) : 0,
      taxAmount: tax,
      discountAmount: lineDiscountNet,
      purchaseUnit: hasPack ? purchaseUnit.trim() : '',
      packSize: hasPack ? packSize : 1,
    );
  }

  void dispose() {
    description.dispose();
    quantity.dispose();
    unitCost.dispose();
    paid.dispose();
    taxPct.dispose();
    discount.dispose();
    quantityFocus.dispose();
    unitCostFocus.dispose();
    paidFocus.dispose();
    taxPctFocus.dispose();
    discountFocus.dispose();
  }
}
