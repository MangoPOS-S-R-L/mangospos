// Revisión 20-oct: en Android un sondeo suelto que fallaba (Wi-Fi en ahorro,
// la impresora ocupada imprimiendo para otra tablet) marcaba la impresora
// «desconectada». Ahora hacen falta 3 fallos seguidos.

import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/core/printing/printer_heartbeat_provider.dart';

PrinterStatus _status(bool online) => PrinterStatus(
  printerId: 'cocina',
  name: 'Cocina',
  ipAddress: '192.168.1.80',
  online: online,
  checkedAt: DateTime(2026, 10, 20),
);

void main() {
  test('un fallo suelto no la apaga; el tercero seguido sí', () {
    final misses = <String, int>{};
    var shown = applyHeartbeatHysteresis(_status(true), null, misses);
    expect(shown.online, isTrue);

    for (var i = 1; i < heartbeatOfflineAfterMisses; i++) {
      shown = applyHeartbeatHysteresis(_status(false), shown, misses);
      expect(shown.online, isTrue, reason: 'fallo $i de $heartbeatOfflineAfterMisses');
    }
    shown = applyHeartbeatHysteresis(_status(false), shown, misses);
    expect(shown.online, isFalse);
  });

  test('un sondeo bueno reinicia la cuenta', () {
    final misses = <String, int>{};
    var shown = applyHeartbeatHysteresis(_status(true), null, misses);
    shown = applyHeartbeatHysteresis(_status(false), shown, misses);
    shown = applyHeartbeatHysteresis(_status(false), shown, misses);
    shown = applyHeartbeatHysteresis(_status(true), shown, misses);
    shown = applyHeartbeatHysteresis(_status(false), shown, misses);
    expect(shown.online, isTrue);
  });

  test('sin un estado bueno anterior, el fallo se muestra tal cual', () {
    final shown = applyHeartbeatHysteresis(_status(false), null, {});
    expect(shown.online, isFalse);
  });
}
