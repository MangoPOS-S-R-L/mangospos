// Incidente 17-10: connectivity_plus reporta «none» en falso en algunos
// equipos. Antes, con el adaptador en «none» no se sondeaba nunca por HTTP:
// la caja quedaba sin conexión para siempre (comandas solo por la LAN, la
// cola sin subir) y «Sincronizar ahora» (forceReachabilityCheck) no podía
// arreglarlo. Ahora el sondeo HTTP corre igual y, si el servidor responde, la
// caja queda conectada aunque el adaptador diga «none».

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangopos/core/network/connectivity_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final svc = ConnectivityService();
  MockStreamHandlerEventSink? adapterEvents;
  var serverUp = true;
  var probes = 0;
  final server = MockClient((request) async {
    probes++;
    if (!serverUp) {
      throw const SocketException('Failed host lookup: supabase.mangopos.do');
    }
    return http.Response('{"status":"ok"}', 200, request: request);
  });

  Future<T> withServer<T>(Future<T> Function() body) =>
      http.runWithClient(body, () => server);

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  setUpAll(() async {
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (call) async => call.method == 'check' ? <String>['none'] : null,
    );
    messenger.setMockStreamHandler(
      const EventChannel('dev.fluttercommunity.plus/connectivity_status'),
      MockStreamHandler.inline(
        onListen: (arguments, events) => adapterEvents = events,
      ),
    );
    // El adaptador arranca diciendo «none».
    await withServer(svc.initialize);
  });

  tearDownAll(svc.dispose);

  test('arranca con el adaptador en «none» y el servidor responde: queda '
      'conectada', () async {
    await until(() => svc.isConnected);
    expect(svc.isAdapterUp, isFalse);
    expect(svc.isConnected, isTrue);
    expect(svc.isKnownOffline, isFalse);
    expect(probes, greaterThan(0), reason: 'sondeó por HTTP');
  });

  test('un aviso de adaptador caído en falso: «Sincronizar ahora» lo '
      'desmiente con el sondeo HTTP', () async {
    adapterEvents!.success(<String>['none']);
    await until(() => !svc.isConnected);
    expect(svc.isConnected, isFalse, reason: 'el aviso baja al instante');

    expect(await withServer(svc.forceReachabilityCheck), isTrue);
    expect(svc.isConnected, isTrue);
    expect(svc.diagnostics.isConnected, isTrue);
  });

  test('adaptador en «none» y el servidor tampoco responde: sin conexión, con '
      'evidencia HTTP para isKnownOffline; al volver, se recupera', () async {
    serverUp = false;
    expect(await withServer(svc.forceReachabilityCheck), isFalse);
    expect(svc.isConnected, isFalse, reason: 'un solo fallo basta sin adaptador');
    expect(svc.isKnownOffline, isTrue);

    serverUp = true;
    expect(await withServer(svc.forceReachabilityCheck), isTrue);
    expect(svc.isKnownOffline, isFalse);
  });

  test('la desconexión simulada no la deshace un sondeo', () async {
    svc.simulateDisconnect();
    final before = probes;
    expect(await withServer(svc.forceReachabilityCheck), isFalse);
    expect(probes, before);
    svc.simulateReconnect();
    expect(svc.isConnected, isTrue);
  });
}
