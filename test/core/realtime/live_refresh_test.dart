// LiveRefresh: agrupa cambios en una recarga, no recarga con la sección
// oculta (lo hace al volver), repite si llegó algo mientras recargaba y
// re-sincroniza tras una reconexión o al volver la app al frente.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/core/realtime/live_refresh.dart';

void main() {
  late DateTime clock;
  late int refreshes;
  late Completer<void>? gate;

  LiveRefresh build({bool lifecycle = false}) => LiveRefresh(
    name: 'prueba',
    tables: const [LiveTable('menu_items', businessId: 'b1')],
    onRefresh: () async {
      refreshes++;
      final g = gate;
      if (g != null) await g.future;
    },
    listenAppLifecycle: lifecycle,
    now: () => clock,
  );

  setUp(() {
    clock = DateTime(2026, 11, 28, 10);
    refreshes = 0;
    gate = null;
  });

  testWidgets('una ráfaga de cambios = una sola recarga', (tester) async {
    final live = build()..start();
    live.changed();
    await tester.pump(const Duration(milliseconds: 300));
    live.changed();
    live.changed();
    await tester.pump(const Duration(milliseconds: 799));
    expect(refreshes, 0);
    await tester.pump(const Duration(milliseconds: 1));
    expect(refreshes, 1);
    await live.dispose();
  });

  testWidgets('eventos sin pausa: recarga igual al llegar al tope', (
    tester,
  ) async {
    final live = build()..start();
    // Un cambio cada 500 ms (menos que el debounce de 800) durante 6 s.
    for (var i = 0; i < 12; i++) {
      live.changed();
      await tester.pump(const Duration(milliseconds: 500));
      clock = clock.add(const Duration(milliseconds: 500));
    }
    expect(refreshes, greaterThanOrEqualTo(1));
    await live.dispose();
  });

  testWidgets('sección oculta: no recarga; al volver, recarga una vez', (
    tester,
  ) async {
    final live = build()..start();
    live.setVisible(false);
    live.changed();
    live.changed();
    await tester.pump(const Duration(seconds: 5));
    expect(refreshes, 0);

    live.setVisible(true);
    await tester.pump(const Duration(seconds: 1));
    expect(refreshes, 1);
    await live.dispose();
  });

  testWidgets('ocultar con una recarga en espera la guarda para la vuelta', (
    tester,
  ) async {
    final live = build()..start();
    live.changed();
    await tester.pump(const Duration(milliseconds: 200));
    live.setVisible(false);
    await tester.pump(const Duration(seconds: 2));
    expect(refreshes, 0);

    live.setVisible(true);
    await tester.pump(const Duration(seconds: 1));
    expect(refreshes, 1);
    await live.dispose();
  });

  testWidgets('volver a la sección: recarga solo si lo leído ya es viejo', (
    tester,
  ) async {
    final live = build()..start();
    live.setVisible(false);
    clock = clock.add(const Duration(seconds: 10));
    live.setVisible(true);
    await tester.pump(const Duration(seconds: 1));
    expect(refreshes, 0, reason: 'leído hace 10 s: sigue fresco');

    live.setVisible(false);
    clock = clock.add(const Duration(seconds: 40));
    live.setVisible(true);
    await tester.pump(const Duration(seconds: 1));
    expect(refreshes, 1, reason: 'leído hace 50 s: tablas sin Realtime');
    await live.dispose();
  });

  testWidgets('un cambio durante la recarga la repite al terminar', (
    tester,
  ) async {
    gate = Completer<void>();
    final live = build()..start();
    live.changed();
    await tester.pump(const Duration(seconds: 1));
    expect(refreshes, 1);

    live.changed();
    await tester.pump(const Duration(seconds: 1));
    expect(refreshes, 1, reason: 'no se pisa con la que corre');

    gate!.complete();
    gate = null;
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(refreshes, 2);
    await live.dispose();
  });

  testWidgets('la primera unión del canal no recarga; la re-unión sí', (
    tester,
  ) async {
    final live = build()..start();
    live.debugRejoined();
    await tester.pump(const Duration(seconds: 1));
    expect(refreshes, 0);

    live.debugRejoined();
    await tester.pump(const Duration(seconds: 1));
    expect(refreshes, 1);
    await live.dispose();
  });

  testWidgets('al volver la app al frente recarga', (tester) async {
    final live = build(lifecycle: true)..start();
    for (final s in const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pump(const Duration(seconds: 1));
    expect(refreshes, 1);
    await live.dispose();
  });

  testWidgets('al soltarla no recarga lo pendiente', (tester) async {
    final live = build()..start();
    live.changed();
    await live.dispose();
    await tester.pump(const Duration(seconds: 2));
    expect(refreshes, 0);
  });
}
