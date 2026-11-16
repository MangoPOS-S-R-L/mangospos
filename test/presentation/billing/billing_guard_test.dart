// Tarjeta obligatoria mientras la suscripción esté en prueba (2026-11-06):
// «cada vez que entre y no la tenga se le pide mientras no esté activo».
// El guard falla abierto (cargando / sin red → deja pasar) y suelta el
// overlay en vivo cuando llega la tarjeta o el panel activa la suscripción.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:mangopos/data/models/billing_payment_method.dart';
import 'package:mangopos/data/models/billing_state.dart';
import 'package:mangopos/data/repositories/billing_repository.dart';
import 'package:mangopos/presentation/billing/providers/billing_providers.dart';
import 'package:mangopos/presentation/billing/widgets/billing_guard.dart';
import 'package:mangopos/services/session/session_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _overlayTitle = 'Registra tu método de pago';

BillingState _state(String status, {DateTime? trialEnds}) =>
    BillingState.fromJson({
      'id': 'm-1',
      'user_id': 'u-1',
      'business_id': 'biz-1',
      'billing_status': status,
      'is_billing_anchor': true,
      'trial_ends_at': trialEnds?.toIso8601String(),
      'created_at': '2026-11-01T00:00:00Z',
    });

BillingPaymentMethod _card(String status, {String id = 'pm-1'}) =>
    BillingPaymentMethod.fromJson({
      'id': id,
      'business_id': 'biz-1',
      'data_vault_brand': 'VISA',
      'card_number_masked': '************0026',
      'data_vault_expiration': '202812',
      'status': status,
      'is_default': true,
      'created_at': '2026-11-06T00:00:00Z',
    });

class _FakeSessionController extends SessionController {
  @override
  SessionState build() => const SessionState(activeBusinessId: 'biz-1');
}

/// Un solo cliente para todo el archivo: construirlo dentro de un testWidgets
/// deja timers de auth pendientes y la prueba falla al cerrar.
late final SupabaseClient _client;

class _FakeBillingRepository extends BillingRepository {
  _FakeBillingRepository({this.state, this.card, this.fail = false})
    : super(_client);

  BillingState? state;
  BillingPaymentMethod? card;
  final bool fail;

  /// Si no es null, la primera lectura espera a que se complete.
  Completer<void>? gate;
  int reads = 0;

  final stateEvents = StreamController<BillingState?>.broadcast();
  final cardEvents = StreamController<BillingPaymentMethod?>.broadcast();

  @override
  Future<BillingState?> getBillingStateForBusiness(String businessId) async {
    reads++;
    final wait = gate;
    if (wait != null) await wait.future;
    if (fail) throw Exception('sin red');
    return state;
  }

  @override
  Future<BillingPaymentMethod?> getDefaultPaymentMethod(
    String businessId,
  ) async {
    if (fail) throw Exception('sin red');
    return card;
  }

  @override
  Stream<BillingState?> watchBillingStateForBusiness(String businessId) async* {
    yield state;
    yield* stateEvents.stream;
  }

  @override
  Stream<BillingPaymentMethod?> watchDefaultPaymentMethod(
    String businessId,
  ) async* {
    yield card;
    yield* cardEvents.stream;
  }
}

Widget _app(_FakeBillingRepository repo, {String at = '/dashboard'}) {
  final router = GoRouter(
    initialLocation: at,
    routes: [
      GoRoute(
        path: '/dashboard',
        builder: (_, _) => const BillingGuard(child: Text('POS')),
      ),
      GoRoute(
        path: '/settings/billing',
        builder: (_, _) => const BillingGuard(child: Text('AJUSTES DE PAGO')),
      ),
    ],
  );
  return ProviderScope(
    overrides: [
      sessionProvider.overrideWith(_FakeSessionController.new),
      billingRepositoryProvider.overrideWithValue(repo),
    ],
    child: MaterialApp.router(routerConfig: router),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await initializeDateFormatting('es');
    _client = SupabaseClient(
      'http://localhost:54321',
      'test-key',
      httpClient: MockClient(
        (request) async => http.Response(jsonEncode(<Object>[]), 200),
      ),
    );
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('la regla', () {
    test('en prueba sin tarjeta: se pide', () {
      expect(paymentMethodRequired(_state('trial'), null), isTrue);
    });

    test('en prueba con tarjeta verificada: no', () {
      expect(paymentMethodRequired(_state('trial'), _card('verified')), isFalse);
    });

    test('una tarjeta que no pasó la verificación no cuenta', () {
      for (final status in ['failed_verification', 'expired', 'revoked']) {
        expect(
          paymentMethodRequired(_state('trial'), _card(status)),
          isTrue,
          reason: status,
        );
      }
    });

    test('activa, en mora, suspendida o cancelada: no la pide este guard', () {
      for (final status in ['active', 'past_due', 'suspended', 'cancelled']) {
        expect(
          paymentMethodRequired(_state(status), null),
          isFalse,
          reason: status,
        );
      }
    });

    test('sin membership ancla: no hay suscripción, no se pide', () {
      expect(paymentMethodRequired(null, null), isFalse);
    });
  });

  group('al entrar', () {
    testWidgets('en prueba sin tarjeta: el POS queda tapado', (tester) async {
      final repo = _FakeBillingRepository(
        state: _state(
          'trial',
          trialEnds: DateTime.now().add(const Duration(days: 5)),
        ),
      );
      await tester.pumpWidget(_app(repo));
      await tester.pumpAndSettle();

      expect(find.text(_overlayTitle), findsOneWidget);
      expect(find.text('Registrar tarjeta · RD\$1'), findsOneWidget);
      expect(find.text('Cerrar sesión'), findsOneWidget);
      expect(find.text('POS'), findsNothing);
    });

    testWidgets('en prueba con tarjeta verificada: entra', (tester) async {
      final repo = _FakeBillingRepository(
        state: _state('trial'),
        card: _card('verified'),
      );
      await tester.pumpWidget(_app(repo));
      await tester.pumpAndSettle();

      expect(find.text('POS'), findsOneWidget);
      expect(find.text(_overlayTitle), findsNothing);
    });

    testWidgets('suscripción activa sin tarjeta: entra', (tester) async {
      final repo = _FakeBillingRepository(state: _state('active'));
      await tester.pumpWidget(_app(repo));
      await tester.pumpAndSettle();

      expect(find.text('POS'), findsOneWidget);
    });

    testWidgets('sin membership ancla: entra', (tester) async {
      final repo = _FakeBillingRepository();
      await tester.pumpWidget(_app(repo));
      await tester.pumpAndSettle();

      expect(find.text('POS'), findsOneWidget);
    });

    testWidgets('sin red: deja pasar, nunca vara al cajero', (tester) async {
      final repo = _FakeBillingRepository(state: _state('trial'), fail: true);
      await tester.pumpWidget(_app(repo));
      await tester.pumpAndSettle();

      expect(find.text('POS'), findsOneWidget);
      expect(find.text(_overlayTitle), findsNothing);
    });

    testWidgets('mientras carga deja pasar, sin splash', (tester) async {
      final repo = _FakeBillingRepository(state: _state('trial'))
        ..gate = Completer<void>();
      await tester.pumpWidget(_app(repo));
      await tester.pump();

      expect(find.text('POS'), findsOneWidget);

      repo.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.text(_overlayTitle), findsOneWidget);
    });

    testWidgets('en la pantalla de pagos no tapa nada', (tester) async {
      final repo = _FakeBillingRepository(state: _state('trial'));
      await tester.pumpWidget(_app(repo, at: '/settings/billing'));
      await tester.pumpAndSettle();

      expect(find.text('AJUSTES DE PAGO'), findsOneWidget);
      expect(find.text(_overlayTitle), findsNothing);
      expect(repo.reads, 0);
    });
  });

  group('en vivo', () {
    testWidgets('al llegar la tarjeta verificada se suelta solo', (
      tester,
    ) async {
      final repo = _FakeBillingRepository(state: _state('trial'));
      await tester.pumpWidget(_app(repo));
      await tester.pumpAndSettle();
      expect(find.text(_overlayTitle), findsOneWidget);

      repo.cardEvents.add(_card('verified', id: 'pm-nueva'));
      await tester.pumpAndSettle();

      expect(find.text('POS'), findsOneWidget);
      expect(find.text(_overlayTitle), findsNothing);
    });

    testWidgets('si el panel activa la suscripción se suelta solo', (
      tester,
    ) async {
      final repo = _FakeBillingRepository(state: _state('trial'));
      await tester.pumpWidget(_app(repo));
      await tester.pumpAndSettle();
      expect(find.text(_overlayTitle), findsOneWidget);

      repo.stateEvents.add(_state('active'));
      await tester.pumpAndSettle();

      expect(find.text('POS'), findsOneWidget);
    });
  });
}
