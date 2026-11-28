import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:mangopos/data/repositories/cashier_repository.dart';
import 'package:mangopos/data/repositories/credits_repository.dart';
import 'package:mangopos/data/utils/business_id_resolver.dart';
import 'package:mangopos/services/session/session_controller.dart';
import '../state/credit_ncf_change.dart';
import '../state/credit_payment_receipt.dart';
import 'package:mangopos/core/utils/friendly_error.dart';

final creditsRepositoryProvider = Provider<CreditsRepository>((ref) {
  return CreditsRepository(Supabase.instance.client);
});

final creditsViewModelProvider = ChangeNotifierProvider<CreditsViewModel>((
  ref,
) {
  return CreditsViewModel(
    ref.read(creditsRepositoryProvider),
    canOperateAnyDevice: () => ref.read(sessionProvider).isOwnerOrAdmin,
  );
});

class CreditsViewModel extends ChangeNotifier {
  final CreditsRepository _repository;
  // Dueño/admin cobran abonos desde cualquier equipo; el resto solo con la
  // caja abierta en su equipo.
  final bool Function()? _canOperateAnyDevice;

  bool _isLoading = false;
  String? _businessId;
  String? _error;
  List<Map<String, dynamic>> _receivables = [];
  List<Map<String, dynamic>> _payables = [];

  /// Sube con cada carga; una recarga silenciosa que termina después de otra
  /// más nueva no pisa ese resultado.
  int _loadGeneration = 0;

  CreditsViewModel(this._repository, {bool Function()? canOperateAnyDevice})
    : _canOperateAnyDevice = canOperateAnyDevice;

  bool get isLoading => _isLoading;
  String? get error => _error;
  String? get businessId => _businessId;
  List<Map<String, dynamic>> get receivables => _receivables;
  List<Map<String, dynamic>> get payables => _payables;

  Future<void> init() async {
    _loadGeneration++;
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      final client = Supabase.instance.client;
      _businessId = await resolveBusinessIdOrNull(client, 'auto');
      if (_businessId != null) {
        await _fetchAll();
      }
    } catch (e) {
      _error = FriendlyError.from(e);
      debugPrint('Error loading credits: $e');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> reload() async {
    if (_businessId == null) return init();
    _loadGeneration++;
    _isLoading = true;
    notifyListeners();
    try {
      await _fetchAll();
      _error = null;
    } catch (e) {
      _error = FriendlyError.from(e);
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Recarga sin spinner (abono o crédito hecho en otro equipo): conserva
  /// filtros y grupos abiertos de la pantalla y, si falla, lo que ya se ve.
  Future<void> refreshSilently() async {
    final bid = _businessId;
    if (bid == null || _isLoading) return;
    final generation = ++_loadGeneration;
    try {
      final lists = await _fetchLists(bid);
      if (generation != _loadGeneration || bid != _businessId) return;
      _receivables = lists.receivables;
      _payables = lists.payables;
      _error = null;
      notifyListeners();
    } catch (e) {
      debugPrint('Recarga silenciosa de créditos falló: $e');
    }
  }

  Future<void> _fetchAll() async {
    final bid = _businessId;
    if (bid == null) return;
    final lists = await _fetchLists(bid);
    _receivables = lists.receivables;
    _payables = lists.payables;
  }

  Future<
    ({
      List<Map<String, dynamic>> receivables,
      List<Map<String, dynamic>> payables,
    })
  >
  _fetchLists(String bid) async {
    final results = await Future.wait([
      _repository.getReceivables(bid),
      _repository.getPayables(bid),
    ]);
    await _attachInvoices(results[0]);
    return (receivables: results[0], payables: results[1]);
  }

  /// Pone en cada CxC abierta su comprobante (`invoice`) y el NCF (`ncf`,
  /// que la tarjeta ya pinta). Informativo: si falla, la lista sale igual.
  Future<void> _attachInvoices(List<Map<String, dynamic>> credits) async {
    final open = credits.where((c) {
      final status = c['status'] as String?;
      return status != 'paid' && status != 'cancelled';
    }).toList(growable: false);
    if (open.isEmpty) return;
    try {
      final invoices = await _repository.getReceivableInvoices(open);
      for (final c in open) {
        final row = invoices['${c['id']}'];
        if (row == null) continue;
        final info = CreditInvoiceInfo.fromRow(row);
        c['invoice'] = info;
        if (info.ncf.isNotEmpty) c['ncf'] = info.ncf;
      }
    } catch (e) {
      debugPrint('credits: no se pudieron leer los comprobantes: $e');
    }
  }

  /// Lo que debe hoy un cliente sumando todas sus facturas abiertas, sin
  /// importar el filtro de la pantalla: es lo que reparte el abono al total.
  double customerOpenBalance(String customerId) {
    double total = 0;
    for (final c in _receivables) {
      if (c['customer_id'] != customerId) continue;
      final status = c['status'] as String?;
      if (status == 'paid' || status == 'cancelled') continue;
      total += ((c['balance'] as num?) ?? 0).toDouble();
    }
    return total;
  }

  /// Vencida = con saldo y due_date pasada (status overdue solo derivado).
  static bool isOverdue(Map<String, dynamic> credit) {
    final status = credit['status'] as String?;
    if (status == 'paid' || status == 'cancelled') return false;
    final due = credit['due_date'] as String?;
    if (due == null || due.isEmpty) return false;
    final dueDate = DateTime.tryParse(due);
    if (dueDate == null) return false;
    final now = DateTime.now();
    return dueDate.isBefore(DateTime(now.year, now.month, now.day));
  }

  double get totalReceivableOpen => _openTotal(_receivables);
  double get totalPayableOpen => _openTotal(_payables);
  double get totalReceivableOverdue => _overdueTotal(_receivables);
  double get totalPayableOverdue => _overdueTotal(_payables);

  static double _openTotal(List<Map<String, dynamic>> credits) {
    double total = 0;
    for (final c in credits) {
      final status = c['status'] as String?;
      if (status == 'paid' || status == 'cancelled') continue;
      total += ((c['balance'] as num?) ?? 0).toDouble();
    }
    return total;
  }

  static double _overdueTotal(List<Map<String, dynamic>> credits) {
    double total = 0;
    for (final c in credits) {
      if (!isOverdue(c)) continue;
      total += ((c['balance'] as num?) ?? 0).toDouble();
    }
    return total;
  }

  /// Abono a una CxC. Si es en efectivo necesita la caja abierta del usuario
  /// (el RPC registra el depósito en esa sesión).
  /// Registra un abono y devuelve el recibo para imprimirlo.
  ///
  /// Devuelve `null` cuando la BD todavía no tiene `fn_register_credit_abono_v2`
  /// (mig 20260902_0002 sin aplicar): el abono SÍ quedó registrado, lo único
  /// que no hay es número de recibo. Quien llama tiene que distinguir esos
  /// dos casos y no decirle al cajero que el abono falló.
  Future<CreditPaymentReceipt?> registerReceivableAbono({
    required String creditId,
    required double amount,
    required String paymentMethodCode,
    String? reference,
  }) async {
    final sessionId = await _resolveCashSessionId(
      requiredForCash: paymentMethodCode == 'cash',
    );
    final result = await _repository.registerReceivableAbono(
      creditId: creditId,
      amount: amount,
      paymentMethodCode: paymentMethodCode,
      reference: reference,
      sessionId: sessionId,
    );
    await reload();

    final payment = result['payment'];
    if (payment is! Map) return null;
    return CreditPaymentReceipt.fromRpc(Map<String, dynamic>.from(payment));
  }

  /// Abono al total de un cliente: el servidor lo reparte del crédito que
  /// vence primero al último y devuelve UN recibo con las facturas cubiertas.
  Future<CreditPaymentReceipt> registerCustomerAbono({
    required String customerId,
    required double amount,
    required String paymentMethodCode,
    String? reference,
  }) async {
    final sessionId = await _resolveCashSessionId(
      requiredForCash: paymentMethodCode == 'cash',
    );
    final result = await _repository.registerCustomerAbono(
      customerId: customerId,
      amount: amount,
      paymentMethodCode: paymentMethodCode,
      reference: reference,
      sessionId: sessionId,
    );
    await reload();
    return CreditPaymentReceipt.fromCustomerAbono(result);
  }

  Future<({List<String> types, bool ecfEnabled})> loadSaleNcfOptions() async {
    final bid = _businessId;
    if (bid == null) return (types: const <String>[], ecfEnabled: false);
    return _repository.getSaleNcfOptions(bid);
  }

  /// Cambia el comprobante de una venta a crédito. Los e-CF nuevos (la nota
  /// E34 y la factura) se mandan a la DGII enseguida; si no alcanza, quedan
  /// en la cola.
  Future<CreditNcfChangeResult> changeCreditNcfType({
    required String creditId,
    required String newType,
    String? customerRnc,
    String? customerName,
    String? reason,
  }) async {
    final map = await _repository.changeCreditNcfType(
      creditId: creditId,
      newType: newType,
      customerRnc: customerRnc,
      customerName: customerName,
      reason: reason,
    );
    final result = CreditNcfChangeResult.fromMap(map);
    if (result.isElectronic) {
      await Future.wait([
        if (result.noteId != null) _repository.pushEcfNow(result.noteId!),
        if (result.newId.isNotEmpty) _repository.pushEcfNow(result.newId),
      ]);
    }
    await reload();
    return result;
  }

  /// Pago/abono a una CxP. El efectivo sale de caja solo si hay caja abierta.
  Future<void> registerPayablePayment({
    required String creditId,
    required double amount,
    required String paymentMethodCode,
    String? reference,
    bool affectCashSession = true,
  }) async {
    String? sessionId;
    if (paymentMethodCode == 'cash' && affectCashSession) {
      sessionId = await _resolveCashSessionId(requiredForCash: false);
    }
    await _repository.registerPayablePayment(
      creditId: creditId,
      amount: amount,
      paymentMethodCode: paymentMethodCode,
      reference: reference,
      sessionId: sessionId,
    );
    await reload();
  }

  Future<void> createManualPayable({
    required String supplierId,
    required double amount,
    String? invoiceNumber,
    DateTime? dueDate,
    String? notes,
  }) async {
    final bid = _businessId;
    if (bid == null) throw Exception('Negocio no resuelto');
    await _repository.createPayable(
      businessId: bid,
      supplierId: supplierId,
      amount: amount,
      invoiceNumber: invoiceNumber,
      dueDate: dueDate,
      notes: notes,
    );
    await reload();
  }

  Future<void> cancelReceivable(String creditId, {String? reason}) async {
    await _repository.cancelReceivable(creditId, reason: reason);
    await reload();
  }

  Future<void> cancelPayable(String creditId, {String? reason}) async {
    await _repository.cancelPayable(creditId, reason: reason);
    await reload();
  }

  Future<List<Map<String, dynamic>>> getReceivablePayments(String creditId) {
    return _repository.getReceivablePayments(creditId);
  }

  Future<List<Map<String, dynamic>>> getPayablePayments(String creditId) {
    return _repository.getPayablePayments(creditId);
  }

  Future<List<Map<String, dynamic>>> getSuppliers() async {
    final bid = _businessId;
    if (bid == null) return const [];
    final rows = await Supabase.instance.client
        .from('suppliers')
        .select('id, name')
        .eq('business_id', bid)
        .eq('is_active', true)
        .order('name');
    return List<Map<String, dynamic>>.from(rows);
  }

  Future<String?> _resolveCashSessionId({required bool requiredForCash}) async {
    final bid = _businessId;
    if (bid == null) return null;
    final cashierRepo = CashierRepository(Supabase.instance.client);
    // La caja es del equipo donde se abrió: el abono entra a la caja de ESTE
    // equipo (dueño/admin: la suya o la del negocio). Antes era "mi caja en
    // el negocio", que dejaba cobrar desde cualquier PC.
    try {
      final session = await cashierRepo.requireActiveSession(
        businessId: bid,
        canOperateAnyDevice: _canOperateAnyDevice?.call() ?? false,
      );
      return session.id;
    } catch (e) {
      final message = e.toString();
      final onOtherDevice = message.contains(
        CashierRepository.cashOnOtherDeviceMessage,
      );
      final noSession =
          onOtherDevice ||
          message.contains(CashierRepository.noCashSessionMessage);
      if (!noSession) rethrow; // Red u otro error: que se vea tal cual.
      if (!requiredForCash) return null;
      if (onOtherDevice) rethrow;
      throw Exception(
        'Necesitas una caja abierta para recibir abonos en efectivo.',
      );
    }
  }
}
