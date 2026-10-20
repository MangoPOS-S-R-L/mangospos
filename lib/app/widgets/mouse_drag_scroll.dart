import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Fila desplazable que también se mueve con mouse, en equipos sin pantalla
/// táctil: arrastrar con el mouse, la rueda la mueve de lado y la barra se
/// ve en escritorio. Flutter de escritorio no arrastra con mouse por
/// defecto: en Windows no se llegaba a la subcuenta C5 (20-oct).
///
/// Solo para filas de la venta: en toda la app, arrastrar con mouse chocaría
/// con lo que se arrastra y suelta (editor de mesas, orden de categorías).
class MouseDragScroll extends StatefulWidget {
  const MouseDragScroll({super.key, required this.builder});

  /// Arma el desplazable con [controller] (el mismo para la barra y la rueda).
  final Widget Function(BuildContext context, ScrollController controller)
  builder;

  @override
  State<MouseDragScroll> createState() => _MouseDragScrollState();
}

class _MouseDragScrollState extends State<MouseDragScroll> {
  final _controller = ScrollController();

  static bool get _isDesktop => switch (defaultTargetPlatform) {
    TargetPlatform.windows ||
    TargetPlatform.macOS ||
    TargetPlatform.linux => true,
    _ => false,
  };

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  // La rueda vertical mueve la fila de lado. Si la fila no puede moverse más
  // hacia ese lado, la rueda sigue moviendo la página.
  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_controller.hasClients) return;
    final delta = event.scrollDelta.dy != 0
        ? event.scrollDelta.dy
        : event.scrollDelta.dx;
    if (delta == 0) return;
    final position = _controller.position;
    final target = (position.pixels + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (target == position.pixels) return;
    GestureBinding.instance.pointerSignalResolver.register(
      event,
      (_) => _controller.jumpTo(target),
    );
  }

  @override
  Widget build(BuildContext context) {
    final behavior = ScrollConfiguration.of(context).copyWith(
      dragDevices: PointerDeviceKind.values.toSet(),
      scrollbars: false,
    );
    return Listener(
      onPointerSignal: _onPointerSignal,
      child: Scrollbar(
        controller: _controller,
        thumbVisibility: _isDesktop,
        child: ScrollConfiguration(
          behavior: behavior,
          child: widget.builder(context, _controller),
        ),
      ),
    );
  }
}
