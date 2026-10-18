// Incidente 17-10 («sin conexión» que no se recupera, subida que no se
// dispara al reconectar): el modal de cobro (autoDispose) apagaba al cerrarse
// el ConnectivityService de toda la app. Se cancelaban su sondeo y su escucha
// del adaptador y se cerraba su stream; como ya estaba inicializado, nadie lo
// volvía a arrancar.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/core/network/connectivity_service.dart';
import 'package:mangopos/data/repositories/cashier_repository.dart';
import 'package:mangopos/data/repositories/sales_repository.dart';
import 'package:mangopos/presentation/payments/viewmodel/payment_viewmodel.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('cerrar el modal de cobro no apaga el monitor de conexión de la app', () async {
    final svc = ConnectivityService();
    final client = SupabaseClient('http://localhost:54321', 'test');
    final container = ProviderContainer();
    final payment = Provider<PaymentViewModel>((ref) {
      final vm = PaymentViewModel(
        CashierRepository(client),
        SalesRepository(client),
        ref,
      );
      ref.onDispose(vm.dispose);
      return vm;
    });
    container.read(payment);
    container.dispose(); // el modal se cerró
    await svc.forceReachabilityCheck(); // termina el sondeo del arranque

    final events = <bool>[];
    var closed = false;
    final sub = svc.connectionStream.listen(
      events.add,
      onDone: () => closed = true,
    );
    svc.simulateDisconnect();
    svc.simulateReconnect();
    await Future<void>.delayed(Duration.zero);

    expect(closed, isFalse, reason: 'el stream de la app sigue abierto');
    expect(events, [false, true], reason: 'los cambios siguen llegando');
    await sub.cancel();
    await client.dispose();
  });
}
