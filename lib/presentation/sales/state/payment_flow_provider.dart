import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Un solo cobro visible por sesión, incluso entre distintas vistas o cuentas.
final paymentFlowProvider = NotifierProvider<PaymentFlowController, bool>(
  PaymentFlowController.new,
);

class PaymentFlowController extends Notifier<bool> {
  /// Tope del trabajo posterior al cierre del modal de pago (cerrar la venta
  /// en el servidor, recargar la cuenta, abrir la siguiente venta, imprimir).
  /// Con internet lento ese trabajo podía tardar minutos y «Pagar» quedaba
  /// apagado en TODAS las cuentas (17-oct).
  static const Duration postPaymentCap = Duration(seconds: 30);

  /// Tope de la preparación previa al modal (subir la venta local, recargar
  /// la cuenta, fijar el envío...). Solo cuenta el tiempo de red: mientras un
  /// diálogo espera al cajero ([PaymentFlowTicket.waitForCashier]) el reloj se
  /// detiene y vuelve a empezar al cerrarse. Sin tope, una red lenta dejaba
  /// «Pagar» apagado en todas las cuentas sin abrir nunca el cobro (20-oct).
  static const Duration preparationCap = Duration(seconds: 45);

  /// Contador de cobros. Cada cobro tiene su número y nunca se reutiliza.
  int _flow = 0;

  /// Cobro dueño del bloqueo, o null si no hay ninguno. Un cobro cuyo bloqueo
  /// ya venció no suelta el del siguiente cuando por fin termina, ni puede
  /// abrir su modal ([PaymentFlowTicket.modalOpened] devuelve false).
  int? _activeFlow;
  Timer? _timer;

  /// Tope de preparación del cobro activo; null cuando ya abrió su modal o
  /// cuando quien cobra no pidió tope ([run]).
  Duration? _preparationCap;
  void Function()? _onPreparationExpired;
  int _cashierWaits = 0;

  @override
  bool build() {
    ref.onDispose(() => _timer?.cancel());
    return false;
  }

  /// Adquiere el bloqueo antes de cargar la cuenta y lo conserva hasta que
  /// cierre el modal y termine el flujo posterior al pago. Sin tope en la
  /// preparación ni mientras el cajero elige el método; después del modal
  /// dura como máximo [postPaymentCap] si quien cobra llama a [modalClosed].
  Future<void> run(Future<void> Function() action) =>
      runFlow((_) => action());

  /// Como [run], pero entrega el [PaymentFlowTicket] de este cobro.
  ///
  /// Con [preparationCap], si el modal no abre dentro de ese tope (sin contar
  /// las esperas del cajero), el bloqueo se suelta, se llama a
  /// [onPreparationExpired] y este cobro ya no puede abrir su modal aunque la
  /// preparación termine después: otro toque de «Pagar» empieza uno nuevo.
  Future<void> runFlow(
    Future<void> Function(PaymentFlowTicket flow) action, {
    Duration? preparationCap,
    void Function()? onPreparationExpired,
  }) async {
    if (state) return;
    final flow = ++_flow;
    _activeFlow = flow;
    _preparationCap = preparationCap;
    _onPreparationExpired = onPreparationExpired;
    _cashierWaits = 0;
    state = true;
    _armPreparation(flow);
    try {
      await action(PaymentFlowTicket._(this, flow));
    } finally {
      _release(flow);
    }
  }

  /// El modal de pago ya cerró: lo que sigue es trabajo con el servidor o la
  /// impresora que no debe dejar «Pagar» apagado indefinidamente. El bloqueo
  /// se suelta al terminar ese trabajo o a los [cap], lo que ocurra primero;
  /// el trabajo sigue corriendo aunque el bloqueo venza.
  void modalClosed({Duration cap = postPaymentCap}) {
    final flow = _activeFlow;
    if (flow == null || !state) return;
    _modalClosed(flow, cap);
  }

  bool _isActive(int flow) => _activeFlow == flow && state;

  void _armPreparation(int flow) {
    _timer?.cancel();
    _timer = null;
    final cap = _preparationCap;
    if (cap == null || _cashierWaits > 0 || !_isActive(flow)) return;
    _timer = Timer(cap, () {
      if (!_isActive(flow)) return;
      final onExpired = _onPreparationExpired;
      _release(flow);
      onExpired?.call();
    });
  }

  bool _modalOpened(int flow) {
    if (!_isActive(flow)) return false;
    _preparationCap = null;
    _onPreparationExpired = null;
    _timer?.cancel();
    _timer = null;
    return true;
  }

  void _modalClosed(int flow, Duration cap) {
    if (!_isActive(flow)) return;
    _preparationCap = null;
    _onPreparationExpired = null;
    _timer?.cancel();
    _timer = Timer(cap, () => _release(flow));
  }

  Future<T> _waitForCashier<T>(int flow, Future<T> Function() decision) async {
    final pauses = _isActive(flow) && _preparationCap != null;
    if (pauses) {
      _cashierWaits++;
      _timer?.cancel();
      _timer = null;
    }
    try {
      return await decision();
    } finally {
      if (pauses && _isActive(flow)) {
        _cashierWaits--;
        // El tope vuelve a contar entero desde que el cajero decidió.
        _armPreparation(flow);
      }
    }
  }

  void _release(int flow) {
    if (flow != _activeFlow) return;
    _activeFlow = null;
    _preparationCap = null;
    _onPreparationExpired = null;
    _cashierWaits = 0;
    _timer?.cancel();
    _timer = null;
    if (ref.mounted && state) state = false;
  }
}

/// Identidad de UN cobro dentro de [PaymentFlowController]. Las comprobaciones
/// usan el número de este cobro, nunca el «cobro actual»: un cobro vencido
/// que despierta tarde no puede confundirse con el siguiente.
class PaymentFlowTicket {
  PaymentFlowTicket._(this._controller, this._flow);

  final PaymentFlowController _controller;
  final int _flow;

  /// False si el bloqueo de este cobro ya venció o se soltó.
  bool get isActive => _controller._isActive(_flow);

  /// Llamar justo antes de mostrar el modal de cobro, sin esperas de por
  /// medio. Detiene el tope de preparación: el cajero puede tener el modal
  /// abierto el tiempo que necesite. False si este cobro ya venció: NO se
  /// debe abrir el modal (otro cobro puede estar en curso).
  bool modalOpened() => _controller._modalOpened(_flow);

  /// Ver [PaymentFlowController.modalClosed]. No hace nada si este cobro ya
  /// no es el dueño del bloqueo.
  void modalClosed({Duration cap = PaymentFlowController.postPaymentCap}) =>
      _controller._modalClosed(_flow, cap);

  /// Diálogo que espera una decisión del cajero durante la preparación
  /// (monto del envío, asignar cliente, confirmar un total nuevo): el tope de
  /// preparación no corre mientras tanto.
  Future<T> waitForCashier<T>(Future<T> Function() decision) =>
      _controller._waitForCashier(_flow, decision);
}
