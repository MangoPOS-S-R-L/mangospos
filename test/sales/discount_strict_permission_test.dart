// 20-oct: una camarera identificada por PIN sin cuenta propia (permisos
// desconocidos) heredaba los permisos de la sesión del equipo —la cajera o el
// dueño, que además pasaba como «dueño»— y aplicaba descuentos sin que nadie
// autorizara. Para descuentos y cortesías ya no hereda: hace falta el PIN de
// un supervisor.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/core/multimesero/active_waiter_provider.dart';
import 'package:mangopos/core/multimesero/operator_permissions.dart';
import 'package:mangopos/services/session/session_controller.dart';

const _discount = 'ventas.orden.descuento_aplicar';

class _Session extends SessionController {
  _Session({required this.role, required this.permissions});
  final String role;
  final Set<String> permissions;
  @override
  SessionState build() => SessionState(
    activeBusinessId: 'biz',
    activeBusinessName: 'Negocio',
    availableBusinesses: [SessionBusiness(id: 'biz', name: 'Negocio', role: role)],
    permissions: permissions,
  );
}

class _Waiter extends ActiveWaiterController {
  _Waiter(this.waiter);
  final ActiveWaiter? waiter;
  @override
  ActiveWaiter? build() => waiter;
}

ActiveWaiter _pinWaiter({Set<String>? permissions}) => ActiveWaiter(
  employeeId: 'kimberly',
  firstName: 'Kimberly',
  businessId: 'biz',
  validatedAt: DateTime(2026, 10, 20),
  permissions: permissions,
);

Future<bool> _can(
  WidgetTester tester, {
  required String sessionRole,
  required Set<String> sessionPermissions,
  ActiveWaiter? waiter,
}) async {
  late bool result;
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        sessionProvider.overrideWith(
          () => _Session(role: sessionRole, permissions: sessionPermissions),
        ),
        activeWaiterProvider.overrideWith(() => _Waiter(waiter)),
      ],
      child: Consumer(
        builder: (context, ref, _) {
          result = operatorHasStrictPermission(ref, _discount);
          return const SizedBox();
        },
      ),
    ),
  );
  return result;
}

void main() {
  testWidgets('camarera por PIN sin permisos conocidos, en el equipo de la '
      'cajera: NO puede (pide PIN de supervisor)', (tester) async {
    expect(
      await _can(
        tester,
        sessionRole: 'cashier',
        sessionPermissions: {_discount},
        waiter: _pinWaiter(),
      ),
      isFalse,
    );
  });

  testWidgets('camarera por PIN sin permisos conocidos, en el equipo del '
      'dueño: NO puede', (tester) async {
    expect(
      await _can(
        tester,
        sessionRole: 'owner',
        sessionPermissions: const {},
        waiter: _pinWaiter(),
      ),
      isFalse,
    );
  });

  testWidgets('camarera por PIN cuyo perfil no tiene el permiso: NO puede',
      (tester) async {
    expect(
      await _can(
        tester,
        sessionRole: 'cashier',
        sessionPermissions: {_discount},
        waiter: _pinWaiter(permissions: {'ventas.orden.agregar_item'}),
      ),
      isFalse,
    );
  });

  testWidgets('supervisor por PIN con el permiso: puede', (tester) async {
    expect(
      await _can(
        tester,
        sessionRole: 'waiter',
        sessionPermissions: const {},
        waiter: _pinWaiter(permissions: {_discount}),
      ),
      isTrue,
    );
  });

  testWidgets('sin PIN: decide la cuenta conectada (cajera con el permiso, '
      'dueño)', (tester) async {
    expect(
      await _can(tester, sessionRole: 'cashier', sessionPermissions: {_discount}),
      isTrue,
    );
    expect(
      await _can(tester, sessionRole: 'owner', sessionPermissions: const {}),
      isTrue,
    );
    expect(
      await _can(tester, sessionRole: 'waiter', sessionPermissions: const {}),
      isFalse,
    );
  });
}
