import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/presentation/credits/state/customer_credit_group.dart';

Map<String, dynamic> _credit(
  String id, {
  String? customer = 'c-1',
  String name = 'JUAN PEREZ',
  double balance = 100,
  double original = 100,
  String status = 'pending',
  String? due,
  String created = '2026-11-01T10:00:00Z',
}) =>
    {
      'id': id,
      'customer_id': customer,
      'balance': balance,
      'original_amount': original,
      'status': status,
      'due_date': due,
      'created_at': created,
      'customers': {'name': name},
    };

void main() {
  test('suma por cliente y ordena como se paga', () {
    final groups = groupReceivablesByCustomer([
      _credit('a', balance: 3000, original: 3000, due: '2026-11-20',
          created: '2026-10-21T10:00:00Z'),
      _credit('b', customer: 'c-2', name: 'MARIA', balance: 500),
      _credit('c', balance: 1200, original: 2000, status: 'partial',
          due: '2026-11-10', created: '2026-10-11T10:00:00Z'),
      _credit('d', balance: 0, original: 900, status: 'paid',
          due: '2026-09-01'),
    ]);
    expect(groups.map((g) => g.name), ['JUAN PEREZ', 'MARIA']);
    final juan = groups.first;
    expect(juan.credits.map((c) => c['id']), ['d', 'c', 'a']);
    expect(juan.openBalance, 4200);
    expect(juan.openOriginal, 5000);
    expect(juan.openCount, 2);
    expect(juan.nextDueDate, DateTime(2026, 11, 10));
    expect(juan.isOpen, isTrue);
  });

  test('sin vencimiento cuenta la fecha de la venta', () {
    final ordered = [
      _credit('tarde', created: '2026-11-05T10:00:00Z'),
      _credit('vence', due: '2026-11-03', created: '2026-11-06T10:00:00Z'),
    ]..sort(compareCreditsByPayOrder);
    expect(ordered.map((c) => c['id']), ['vence', 'tarde']);
  });

  test('crédito sin cliente va solo', () {
    final groups = groupReceivablesByCustomer([
      _credit('x', customer: null),
      _credit('y', customer: null),
    ]);
    expect(groups, hasLength(2));
    expect(groups.every((g) => g.customerId == null), isTrue);
  });

  test('vencida se marca en el grupo', () {
    final g = groupReceivablesByCustomer([
      _credit('v', due: '2020-01-01'),
      _credit('n', due: '2999-01-01'),
    ]).single;
    expect(g.hasOverdue, isTrue);
  });
}
