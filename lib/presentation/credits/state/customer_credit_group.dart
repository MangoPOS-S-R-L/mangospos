// Cuentas por cobrar agrupadas por cliente.
//
// Antes la pestaña listaba una tarjeta por cada venta fiada: el cliente con
// seis facturas salía seis veces y nadie veía cuánto debía en total. Ahora
// sale una tarjeta por cliente con la suma, y el abono va al total
// (`fn_register_customer_abono`, 20261123_0005): se reparte del crédito que
// vence primero al último, el mismo orden en que se listan aquí.

import '../viewmodel/credits_viewmodel.dart';

class CustomerCreditGroup {
  /// `customer_id`, o el id del crédito si no tiene cliente (CxC manual).
  final String key;
  final String? customerId;
  final String name;

  /// Los créditos del cliente, en el orden en que se pagan: vence primero →
  /// vence último (a igual fecha, el más viejo).
  final List<Map<String, dynamic>> credits;

  const CustomerCreditGroup({
    required this.key,
    required this.customerId,
    required this.name,
    required this.credits,
  });

  static bool _isOpen(Map<String, dynamic> c) {
    final status = c['status'] as String? ?? 'pending';
    return status != 'paid' && status != 'cancelled';
  }

  static double _num(Object? v) => v is num ? v.toDouble() : 0;

  List<Map<String, dynamic>> get openCredits =>
      credits.where(_isOpen).toList(growable: false);

  /// Lo que debe hoy, sumando todas sus facturas abiertas.
  double get openBalance =>
      openCredits.fold(0, (sum, c) => sum + _num(c['balance']));

  /// Lo que se fió en esas mismas facturas abiertas.
  double get openOriginal =>
      openCredits.fold(0, (sum, c) => sum + _num(c['original_amount']));

  int get openCount => openCredits.length;

  bool get isOpen => openBalance > 0.009;

  bool get hasOverdue => credits.any(CreditsViewModel.isOverdue);

  /// El vencimiento más cercano entre las abiertas: el que manda.
  DateTime? get nextDueDate {
    DateTime? best;
    for (final c in openCredits) {
      final due = DateTime.tryParse(c['due_date'] as String? ?? '');
      if (due == null) continue;
      if (best == null || due.isBefore(best)) best = due;
    }
    return best;
  }
}

/// Orden de cobro de `fn_register_customer_abono`: vencimiento (o fecha de
/// la venta si no tiene), luego la más vieja.
int compareCreditsByPayOrder(Map<String, dynamic> a, Map<String, dynamic> b) {
  DateTime key(Map<String, dynamic> c) {
    final due = DateTime.tryParse(c['due_date'] as String? ?? '');
    if (due != null) return due;
    final created = DateTime.tryParse(c['created_at'] as String? ?? '');
    if (created == null) return DateTime(9999);
    final local = created.toLocal();
    return DateTime(local.year, local.month, local.day);
  }

  final byKey = key(a).compareTo(key(b));
  if (byKey != 0) return byKey;
  return (a['created_at'] as String? ?? '').compareTo(
    b['created_at'] as String? ?? '',
  );
}

/// Agrupa [credits] por cliente. Los grupos salen en el orden en que aparece
/// su primer crédito en la lista (la lista llega de la más reciente a la más
/// vieja: arriba el cliente que fió último).
List<CustomerCreditGroup> groupReceivablesByCustomer(
  List<Map<String, dynamic>> credits,
) {
  final buckets = <String, List<Map<String, dynamic>>>{};
  final names = <String, String>{};
  final customerIds = <String, String?>{};
  for (final c in credits) {
    final customerId = (c['customer_id'] as String?)?.trim();
    final key = (customerId == null || customerId.isEmpty)
        ? 'credit:${c['id']}'
        : customerId;
    buckets.putIfAbsent(key, () => []).add(c);
    customerIds[key] = (customerId == null || customerId.isEmpty)
        ? null
        : customerId;
    final party = c['customers'];
    final name = party is Map ? (party['name'] as String?)?.trim() : null;
    if (name != null && name.isNotEmpty) names.putIfAbsent(key, () => name);
  }
  return [
    for (final entry in buckets.entries)
      CustomerCreditGroup(
        key: entry.key,
        customerId: customerIds[entry.key],
        name: names[entry.key] ?? 'Cliente',
        credits: [...entry.value]..sort(compareCreditsByPayOrder),
      ),
  ];
}
