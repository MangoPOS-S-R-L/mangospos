// test/printing/kitchen_ticket_idempotency_test.dart
//
// Una REIMPRESIÓN de comanda es un duplicado deliberado del mismo papel. Si
// reusa la clave de idempotencia de la comanda original, la cola BT y el
// cloud queue (unique por business + idempotency_key donde status <>
// 'cancelled') la descartan contra el job viejo: no sale papel y el KDS
// igual dice "Comanda reimpresa". Estas pruebas fijan que cada tipo de
// ticket lleve su propia clave.
//
// 17-oct: la comanda original ya NO va sin sufijo. «Sufijo null = clave
// legacy» era la misma clave para TODAS las rondas de la orden: si la ronda 1
// llegó alguna vez a `print_jobs`, la ronda 2 chocaba (23505), recibía el job
// viejo y nunca imprimía (la cola BT la descartaba igual). Ahora cada ronda
// lleva `kitchenRoundIdempotencySuffix` de sus líneas: un reintento de la
// MISMA ronda sigue deduplicando (ese dedupe sí lo queremos) y otra ronda no.
import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/data/repositories/printing_service.dart';

void main() {
  const orderId = '8f2e6a5c-0000-4000-8000-000000000001';
  const areaCode = 'kitchen_hot';
  const printerId = 'printer-1';

  String? key({String? suffix, String? order = orderId}) =>
      kitchenTicketIdempotencyKey(
        orderId: order,
        areaCode: areaCode,
        printerId: printerId,
        suffix: suffix,
      );

  group('kitchenTicketIdempotencyKey', () {
    test('sin sufijo queda la clave legacy (quien no conoce la ronda)', () {
      expect(key(), 'kitchen-$orderId-$areaCode-$printerId');
      // Sufijo vacío = sin sufijo.
      expect(key(suffix: ''), key());
    });

    test('una reimpresión NO comparte clave con la comanda', () {
      expect(key(suffix: 'reprint-123'), isNot(key()));
    });

    test('dos reimpresiones distintas no se deduplican entre sí', () {
      expect(key(suffix: 'reprint-123'), isNot(key(suffix: 'reprint-124')));
    });

    test(
      'el ticket de LISTO no colisiona con la comanda ni con la reimpresión',
      () {
        final ready = key(suffix: 'ready-123');
        expect(ready, isNot(key()));
        expect(ready, isNot(key(suffix: 'reprint-123')));
      },
    );

    test('sin orderId no hay clave estable que deduplicar', () {
      expect(key(order: null), isNull);
      expect(key(order: '', suffix: 'reprint-1'), isNull);
    });

    test('cada área e impresora mantienen su propia clave', () {
      expect(
        kitchenTicketIdempotencyKey(
          orderId: orderId,
          areaCode: 'bar',
          printerId: printerId,
          suffix: 'reprint-1',
        ),
        isNot(key(suffix: 'reprint-1')),
      );
      expect(
        kitchenTicketIdempotencyKey(
          orderId: orderId,
          areaCode: areaCode,
          printerId: 'printer-2',
          suffix: 'reprint-1',
        ),
        isNot(key(suffix: 'reprint-1')),
      );
    });
  });

  group('kitchenRoundIdempotencySuffix', () {
    const a = '4e000000-0000-4000-8000-00000000000a';
    const b = '4e000000-0000-4000-8000-00000000000b';
    const c = '4e000000-0000-4000-8000-00000000000c';

    test(
      'dos rondas de la misma orden + área + impresora NO comparten clave',
      () {
        final round1 = key(suffix: kitchenRoundIdempotencySuffix([a, b]));
        final round2 = key(suffix: kitchenRoundIdempotencySuffix([c]));
        expect(round1, isNot(round2));
        expect(round1, isNot(key()), reason: 'ni la clave legacy');
      },
    );

    test('reintentar la MISMA ronda conserva la clave (dedupe)', () {
      expect(
        kitchenRoundIdempotencySuffix([a, b]),
        kitchenRoundIdempotencySuffix([b, a]),
        reason: 'el orden de las líneas no importa',
      );
    });

    test('es corta y no colisiona con reimpresión ni LISTO', () {
      final round = kitchenRoundIdempotencySuffix([a, b, c]);
      expect(round, matches(RegExp(r'^round-[0-9a-f]{12}$')));
      expect(key(suffix: round), isNot(key(suffix: 'reprint-123')));
      expect(key(suffix: round), isNot(key(suffix: 'ready-123')));
    });
  });
}
