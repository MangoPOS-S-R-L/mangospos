import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/presentation/sales/state/payment_flow_provider.dart';

void main() {
  testWidgets(
    'cinco taps comparten un cobro durante preparación, modal y postpago',
    (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final probe = _PaymentFlowProbe();
      await tester.pumpWidget(_PaymentFlowHarness(container, probe));

      // Simula un callback de otra vista que todavía no se ha reconstruido.
      final otherEntry = tester
          .widget<TextButton>(find.byKey(const Key('pay-quick')))
          .onPressed!;

      // No hay pump entre taps: deshabilitar el botón en el siguiente frame
      // por sí solo no evita que se preparen varios modales.
      for (final source in ['table', 'quick', 'table', 'quick', 'table']) {
        await tester.tap(find.byKey(Key('pay-$source')));
      }
      expect(probe.startedSources, ['table']);
      expect(container.read(paymentFlowProvider), isTrue);
      expect(probe.dialogsOpened, 0);

      await tester.pump();
      _expectPaymentEntriesEnabled(tester, false);
      probe.attempt.preparation.complete();
      await tester.pumpAndSettle();
      expect(probe.dialogsOpened, 1);
      expect(_paymentDialogs, findsOneWidget);

      // El cajero puede dejar abierto el cobro mucho tiempo. El bloqueo no
      // vence por un temporizador mientras el modal sigue esperando.
      await tester.pump(const Duration(hours: 1));
      otherEntry();
      await tester.pump();
      expect(probe.startedSources, ['table']);
      expect(_paymentDialogs, findsOneWidget);

      await tester.tap(find.text('Confirmar pago'));
      await tester.pump();
      expect(probe.paymentStarts, 1);
      otherEntry();
      await tester.pump();
      expect(probe.dialogsOpened, 1);
      expect(container.read(paymentFlowProvider), isTrue);

      probe.attempt.payment.complete();
      await tester.pumpAndSettle();
      expect(_paymentDialogs, findsNothing);
      expect(probe.postPayments, 1);
      expect(container.read(paymentFlowProvider), isTrue);
      _expectPaymentEntriesEnabled(tester, false);
      otherEntry();
      await tester.pump();
      expect(probe.startedSources, ['table']);

      probe.attempt.postPayment.complete();
      await tester.pumpAndSettle();
      expect(probe.completedPayments, 1);
      expect(container.read(paymentFlowProvider), isFalse);
      _expectPaymentEntriesEnabled(tester, true);
    },
  );

  testWidgets('cancelar o cerrar permite reabrir sin modales detrás', (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final probe = _PaymentFlowProbe();
    await tester.pumpWidget(_PaymentFlowHarness(container, probe));

    await tester.tap(find.byKey(const Key('pay-table')));
    probe.attempt.preparation.complete();
    await tester.pumpAndSettle();
    expect(_paymentDialogs, findsOneWidget);

    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(_paymentDialogs, findsNothing);
    expect(container.read(paymentFlowProvider), isFalse);
    _expectPaymentEntriesEnabled(tester, true);

    probe.attempt = _PaymentAttempt();
    for (final source in ['quick', 'table', 'quick', 'table', 'quick']) {
      await tester.tap(find.byKey(Key('pay-$source')));
    }
    expect(probe.startedSources, ['table', 'quick']);
    probe.attempt.preparation.complete();
    await tester.pumpAndSettle();
    expect(probe.dialogsOpened, 2);
    expect(_paymentDialogs, findsOneWidget);

    // Cerrar mediante la barrera también resuelve el flujo y su bloqueo.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(_paymentDialogs, findsNothing);
    expect(container.read(paymentFlowProvider), isFalse);
    expect(probe.paymentStarts, 0);
    expect(probe.postPayments, 0);
    _expectPaymentEntriesEnabled(tester, true);

    probe.attempt = _PaymentAttempt();
    await tester.tap(find.byKey(const Key('pay-table')));
    probe.attempt.preparation.complete();
    await tester.pumpAndSettle();
    expect(probe.dialogsOpened, 3);
    expect(_paymentDialogs, findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(_paymentDialogs, findsNothing);
    expect(container.read(paymentFlowProvider), isFalse);
  });

  testWidgets(
    'tras cerrar el modal, el bloqueo dura como máximo el tope aunque el '
    'trabajo con el servidor siga',
    (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final controller = container.read(paymentFlowProvider.notifier);
      final modal = Completer<void>();
      final postPayment = Completer<void>();
      var firstFinished = false;

      final first = controller
          .run(() async {
            await modal.future; // El cajero con el modal abierto.
            controller.modalClosed();
            await postPayment.future; // Cierre en el servidor, red lenta.
          })
          .then((_) => firstFinished = true);

      // Con el modal abierto no hay tope.
      await tester.pump(const Duration(hours: 1));
      expect(container.read(paymentFlowProvider), isTrue);

      modal.complete();
      await tester.pump();
      await tester.pump(
        PaymentFlowController.postPaymentCap - const Duration(seconds: 1),
      );
      expect(container.read(paymentFlowProvider), isTrue);
      await tester.pump(const Duration(seconds: 1));
      expect(container.read(paymentFlowProvider), isFalse);
      expect(firstFinished, isFalse);

      // Otra cuenta ya puede cobrar, y sigue siendo un solo cobro a la vez.
      final second = Completer<void>();
      var starts = 0;
      unawaited(
        controller.run(() async {
          starts++;
          await second.future;
        }),
      );
      unawaited(controller.run(() async => starts++));
      expect(starts, 1);
      expect(container.read(paymentFlowProvider), isTrue);

      // El primero termina tarde: no suelta el bloqueo del segundo.
      postPayment.complete();
      await tester.pump();
      expect(firstFinished, isTrue);
      expect(container.read(paymentFlowProvider), isTrue);

      second.complete();
      await tester.pump();
      expect(container.read(paymentFlowProvider), isFalse);
      await first;
    },
  );

  testWidgets('un tope viejo no suelta el bloqueo del cobro siguiente', (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(paymentFlowProvider.notifier);

    // Trabajo posterior rápido: se suelta en el acto, sin esperar el tope.
    await controller.run(() async => controller.modalClosed());
    expect(container.read(paymentFlowProvider), isFalse);

    final next = Completer<void>();
    unawaited(controller.run(() => next.future));
    await tester.pump(PaymentFlowController.postPaymentCap * 2);
    expect(container.read(paymentFlowProvider), isTrue);

    next.complete();
    await tester.pump();
    expect(container.read(paymentFlowProvider), isFalse);
  });

  test('retorno temprano antes del modal permite un nuevo intento', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(paymentFlowProvider.notifier);
    var attempts = 0;

    await controller.run(() async {
      attempts++;
      return; // Cuenta sin saldo, vista desmontada o preparación cancelada.
    });
    expect(container.read(paymentFlowProvider), isFalse);
    await controller.run(() async {
      attempts++;
    });
    expect(attempts, 2);
    expect(container.read(paymentFlowProvider), isFalse);
  });

  test(
    'errores síncronos y asíncronos liberan el flujo para reintentar',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final controller = container.read(paymentFlowProvider.notifier);

      await expectLater(
        controller.run(() => throw StateError('falló la preparación')),
        throwsStateError,
      );
      expect(container.read(paymentFlowProvider), isFalse);

      final preparation = Completer<void>();
      final running = controller.run(() => preparation.future);
      expect(container.read(paymentFlowProvider), isTrue);
      final failed = expectLater(running, throwsStateError);
      preparation.completeError(StateError('falló el cobro'));
      await failed;
      expect(container.read(paymentFlowProvider), isFalse);

      var retried = false;
      await controller.run(() async {
        retried = true;
      });
      expect(retried, isTrue);
      expect(container.read(paymentFlowProvider), isFalse);
    },
  );

  testWidgets(
    'la preparación vence: «Pagar» vuelve y el cobro vencido no abre modal',
    (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final probe = _PaymentFlowProbe();
      await tester.pumpWidget(
        _PaymentFlowHarness(container, probe, preparationCap: _cap),
      );

      for (final source in ['table', 'quick', 'table', 'quick', 'table']) {
        await tester.tap(find.byKey(Key('pay-$source')));
      }
      expect(probe.startedSources, ['table']);
      final stale = probe.attempt;

      // Red lenta: la recarga no responde. Antes «Pagar» quedaba apagado en
      // todas las cuentas sin límite.
      await tester.pump(_cap - const Duration(seconds: 1));
      expect(container.read(paymentFlowProvider), isTrue);
      expect(probe.expired, 0);
      await tester.pump(const Duration(seconds: 1));
      expect(container.read(paymentFlowProvider), isFalse);
      expect(probe.expired, 1);
      await tester.pump();
      _expectPaymentEntriesEnabled(tester, true);

      // Otro toque empieza un cobro nuevo y sigue siendo uno a la vez.
      probe.attempt = _PaymentAttempt();
      for (final source in ['quick', 'table', 'quick']) {
        await tester.tap(find.byKey(Key('pay-$source')));
      }
      expect(probe.startedSources, ['table', 'quick']);

      // La recarga vencida por fin responde: no abre un segundo modal.
      stale.preparation.complete();
      await tester.pumpAndSettle();
      expect(probe.dialogsOpened, 0);
      expect(probe.staleModalsRefused, 1);
      expect(container.read(paymentFlowProvider), isTrue);

      probe.attempt.preparation.complete();
      await tester.pumpAndSettle();
      expect(probe.dialogsOpened, 1);
      expect(_paymentDialogs, findsOneWidget);

      // Con el modal abierto no hay tope de preparación.
      await tester.pump(const Duration(hours: 1));
      expect(container.read(paymentFlowProvider), isTrue);
      expect(probe.expired, 1);

      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(_paymentDialogs, findsNothing);
      expect(container.read(paymentFlowProvider), isFalse);
      _expectPaymentEntriesEnabled(tester, true);
    },
  );

  testWidgets(
    'con tope de preparación, cinco taps siguen compartiendo un solo cobro',
    (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final probe = _PaymentFlowProbe();
      await tester.pumpWidget(
        _PaymentFlowHarness(container, probe, preparationCap: _cap),
      );
      final otherEntry = tester
          .widget<TextButton>(find.byKey(const Key('pay-quick')))
          .onPressed!;

      for (final source in ['table', 'quick', 'table', 'quick', 'table']) {
        await tester.tap(find.byKey(Key('pay-$source')));
      }
      probe.attempt.preparation.complete();
      await tester.pumpAndSettle();
      expect(probe.dialogsOpened, 1);

      await tester.pump(const Duration(hours: 1));
      otherEntry();
      await tester.pump();
      expect(probe.startedSources, ['table']);
      expect(_paymentDialogs, findsOneWidget);

      await tester.tap(find.text('Confirmar pago'));
      probe.attempt.payment.complete();
      await tester.pumpAndSettle();
      expect(probe.postPayments, 1);
      expect(container.read(paymentFlowProvider), isTrue);

      // Postpago sin respuesta: el bloqueo dura como máximo su tope.
      await tester.pump(PaymentFlowController.postPaymentCap);
      expect(container.read(paymentFlowProvider), isFalse);
      expect(probe.expired, 0);
      probe.attempt.postPayment.complete();
      await tester.pumpAndSettle();
      expect(probe.completedPayments, 1);
      expect(probe.dialogsOpened, 1);
    },
  );

  testWidgets('el tope de preparación no corre mientras el cajero decide', (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(paymentFlowProvider.notifier);
    final decision = Completer<bool>();
    final network = Completer<void>();
    var expired = 0;
    bool? decided;
    bool? opened;

    unawaited(
      controller.runFlow(
        (flow) async {
          // Ej.: buscar o crear el cliente con RNC, o elegir el envío.
          decided = await flow.waitForCashier(() => decision.future);
          await network.future; // Fijar el envío o recargar.
          opened = flow.modalOpened();
        },
        preparationCap: _cap,
        onPreparationExpired: () => expired++,
      ),
    );

    await tester.pump(const Duration(minutes: 5));
    expect(container.read(paymentFlowProvider), isTrue);

    // Tras decidir, el tope vuelve a contar entero.
    decision.complete(true);
    await tester.pump();
    expect(decided, isTrue);
    await tester.pump(_cap - const Duration(seconds: 1));
    expect(container.read(paymentFlowProvider), isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(container.read(paymentFlowProvider), isFalse);
    expect(expired, 1);

    network.complete();
    await tester.pump();
    expect(opened, isFalse);
  });

  testWidgets('un cobro vencido no toca el bloqueo del siguiente', (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(paymentFlowProvider.notifier);
    late PaymentFlowTicket staleFlow;
    final stalePreparation = Completer<void>();

    unawaited(
      controller.runFlow((flow) async {
        staleFlow = flow;
        await stalePreparation.future;
      }, preparationCap: _cap),
    );
    await tester.pump(_cap);
    expect(staleFlow.isActive, isFalse);

    final modal = Completer<void>();
    final printing = Completer<void>();
    late PaymentFlowTicket currentFlow;
    var currentOpened = false;
    unawaited(
      controller.runFlow((flow) async {
        currentFlow = flow;
        currentOpened = flow.modalOpened();
        await modal.future;
        // Venta rápida: el modal cierra antes de imprimir.
        flow.modalClosed();
        await printing.future;
      }, preparationCap: _cap),
    );
    expect(currentOpened, isTrue);
    expect(currentFlow.isActive, isTrue);

    // El vencido despierta: no abre modal ni arma topes sobre el actual.
    expect(staleFlow.modalOpened(), isFalse);
    staleFlow.modalClosed(cap: Duration.zero);
    await tester.pump(const Duration(hours: 1));
    expect(container.read(paymentFlowProvider), isTrue);
    expect(currentFlow.isActive, isTrue);

    // Impresora lenta: «Pagar» vuelve tras el tope aunque siga imprimiendo.
    modal.complete();
    await tester.pump();
    await tester.pump(PaymentFlowController.postPaymentCap);
    expect(container.read(paymentFlowProvider), isFalse);

    stalePreparation.complete();
    printing.complete();
    await tester.pump();
    expect(container.read(paymentFlowProvider), isFalse);
  });
}

const _cap = PaymentFlowController.preparationCap;

Finder get _paymentDialogs =>
    find.byKey(const Key('payment-dialog'), skipOffstage: false);

void _expectPaymentEntriesEnabled(WidgetTester tester, bool enabled) {
  for (final source in ['table', 'quick']) {
    final button = tester.widget<TextButton>(find.byKey(Key('pay-$source')));
    expect(button.onPressed, enabled ? isNotNull : isNull);
  }
}

class _PaymentAttempt {
  final preparation = Completer<void>();
  final payment = Completer<void>();
  final postPayment = Completer<void>();
}

class _PaymentFlowProbe {
  _PaymentAttempt attempt = _PaymentAttempt();
  final startedSources = <String>[];
  int dialogsOpened = 0;
  int paymentStarts = 0;
  int postPayments = 0;
  int completedPayments = 0;
  int expired = 0;
  int staleModalsRefused = 0;
}

class _PaymentFlowHarness extends StatelessWidget {
  const _PaymentFlowHarness(this.container, this.probe, {this.preparationCap});

  final ProviderContainer container;
  final _PaymentFlowProbe probe;

  /// Con tope: las entradas cobran como la pantalla de mesa (tope de
  /// preparación, `modalOpened` antes del modal y `modalClosed` después).
  final Duration? preparationCap;

  @override
  Widget build(BuildContext context) => UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      home: Scaffold(
        body: Row(
          children: [
            for (final source in ['table', 'quick'])
              if (preparationCap == null)
                _PaymentEntry(source: source, probe: probe)
              else
                _CappedPaymentEntry(
                  source: source,
                  probe: probe,
                  preparationCap: preparationCap!,
                ),
          ],
        ),
      ),
    ),
  );
}

class _PaymentEntry extends ConsumerWidget {
  const _PaymentEntry({required this.source, required this.probe});

  final String source;
  final _PaymentFlowProbe probe;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final busy = ref.watch(paymentFlowProvider);
    return TextButton(
      key: Key('pay-$source'),
      onPressed: busy
          ? null
          : () => unawaited(
              ref.read(paymentFlowProvider.notifier).run(() async {
                final attempt = probe.attempt;
                probe.startedSources.add(source);
                await attempt.preparation.future;
                if (!context.mounted) return;
                probe.dialogsOpened++;
                final paid = await showDialog<bool>(
                  context: context,
                  builder: (dialogContext) => AlertDialog(
                    key: const Key('payment-dialog'),
                    title: const Text('Pago'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(dialogContext).pop(false),
                        child: const Text('Cancelar'),
                      ),
                      TextButton(
                        onPressed: () async {
                          probe.paymentStarts++;
                          await attempt.payment.future;
                          if (dialogContext.mounted) {
                            Navigator.of(dialogContext).pop(true);
                          }
                        },
                        child: const Text('Confirmar pago'),
                      ),
                    ],
                  ),
                );
                if (paid != true) return;
                probe.postPayments++;
                await attempt.postPayment.future;
                probe.completedPayments++;
              }),
            ),
      child: Text('Pagar $source'),
    );
  }
}

/// Entrada que cobra como `_CartView._openPaymentModal`: tope de preparación,
/// el modal solo abre si el cobro sigue vigente y el postpago tiene su tope.
class _CappedPaymentEntry extends ConsumerWidget {
  const _CappedPaymentEntry({
    required this.source,
    required this.probe,
    required this.preparationCap,
  });

  final String source;
  final _PaymentFlowProbe probe;
  final Duration preparationCap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final busy = ref.watch(paymentFlowProvider);
    return TextButton(
      key: Key('pay-$source'),
      onPressed: busy
          ? null
          : () => unawaited(
              ref
                  .read(paymentFlowProvider.notifier)
                  .runFlow(
                    (flow) async {
                      final attempt = probe.attempt;
                      probe.startedSources.add(source);
                      await attempt.preparation.future;
                      if (!context.mounted) return;
                      if (!flow.modalOpened()) {
                        probe.staleModalsRefused++;
                        return;
                      }
                      probe.dialogsOpened++;
                      final paid = await showDialog<bool>(
                        context: context,
                        builder: (dialogContext) => AlertDialog(
                          key: const Key('payment-dialog'),
                          title: const Text('Pago'),
                          actions: [
                            TextButton(
                              onPressed: () =>
                                  Navigator.of(dialogContext).pop(false),
                              child: const Text('Cancelar'),
                            ),
                            TextButton(
                              onPressed: () async {
                                probe.paymentStarts++;
                                await attempt.payment.future;
                                if (dialogContext.mounted) {
                                  Navigator.of(dialogContext).pop(true);
                                }
                              },
                              child: const Text('Confirmar pago'),
                            ),
                          ],
                        ),
                      );
                      flow.modalClosed();
                      if (paid != true) return;
                      probe.postPayments++;
                      await attempt.postPayment.future;
                      probe.completedPayments++;
                    },
                    preparationCap: preparationCap,
                    onPreparationExpired: () => probe.expired++,
                  ),
            ),
      child: Text('Pagar $source'),
    );
  }
}
