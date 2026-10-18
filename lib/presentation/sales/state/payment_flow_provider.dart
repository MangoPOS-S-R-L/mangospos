import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Un solo cobro visible por sesión, incluso entre distintas vistas o cuentas.
final paymentFlowProvider = NotifierProvider<PaymentFlowController, bool>(
  PaymentFlowController.new,
);

class PaymentFlowController extends Notifier<bool> {
  /// Tope del trabajo posterior al cierre del modal de pago (cerrar la venta
  /// en el servidor, recargar la cuenta, abrir la siguiente venta). Con
  /// internet lento ese trabajo podía tardar minutos y «Pagar» quedaba
  /// apagado en TODAS las cuentas (17-oct).
  static const Duration postPaymentCap = Duration(seconds: 30);

  /// Cobro dueño del bloqueo. Un cobro cuyo bloqueo ya venció no suelta el
  /// del siguiente cuando por fin termina.
  int _flow = 0;
  Timer? _postPaymentTimer;

  @override
  bool build() {
    ref.onDispose(() => _postPaymentTimer?.cancel());
    return false;
  }

  /// Adquiere el bloqueo antes de cargar la cuenta y lo conserva hasta que
  /// cierre el modal y termine el flujo posterior al pago. No expira mientras
  /// el cajero elige el método o espera la impresión; después del modal dura
  /// como máximo [postPaymentCap] si quien cobra llama a [modalClosed].
  Future<void> run(Future<void> Function() action) async {
    if (state) return;
    final flow = ++_flow;
    state = true;
    try {
      await action();
    } finally {
      _release(flow);
    }
  }

  /// El modal de pago ya cerró: lo que sigue es trabajo con el servidor que
  /// no debe dejar «Pagar» apagado indefinidamente. El bloqueo se suelta al
  /// terminar ese trabajo o a los [postPaymentCap], lo que ocurra primero; el
  /// trabajo sigue corriendo aunque el bloqueo venza.
  void modalClosed({Duration cap = postPaymentCap}) {
    if (!state) return;
    final flow = _flow;
    _postPaymentTimer?.cancel();
    _postPaymentTimer = Timer(cap, () => _release(flow));
  }

  void _release(int flow) {
    if (flow != _flow) return;
    _postPaymentTimer?.cancel();
    _postPaymentTimer = null;
    if (ref.mounted && state) state = false;
  }
}
