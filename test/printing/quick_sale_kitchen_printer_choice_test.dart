// Revisión 20-oct: la venta rápida no tiene «Enviar Pedido» (la comanda sale
// sola al cobrar), así que nunca preguntaba en qué impresora imprime este
// equipo un área con 2+ y la comanda salía en TODAS. Antes de cobrar se
// pregunta una vez por área sin elección, como en las mesas.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangopos/core/printing/device_identity.dart';
import 'package:mangopos/core/printing/kitchen_area_printer_preference.dart';
import 'package:mangopos/core/storage/storage_service.dart';
import 'package:mangopos/data/models/printing.dart';
import 'package:mangopos/data/models/sales_models.dart';
import 'package:mangopos/data/repositories/printing_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

OrderItem _item(String id, String area) => OrderItem(
  id: id,
  orderId: 'venta-rapida',
  productId: id,
  productName: id,
  quantity: 1,
  unitPrice: 100,
  subtotal: 100,
  discounts: 0,
  tax: 0,
  total: 100,
  isTakeout: false,
  status: 'draft',
  printAreaCode: area,
  createdAt: DateTime(2026, 10, 20),
);

Future<void> _cachePrinters(String biz, String area, int count) async {
  final storage = await StorageService.getInstance();
  await storage.writeList('printing_cached_printers_${biz}_$area', [
    for (var i = 0; i < count; i++)
      PrinterConfig(
        id: 'printer-$area-$i',
        businessId: biz,
        name: 'Térmica $area $i',
        type: 'network',
        ipAddress: '10.0.0.${10 + i}',
        port: 9100,
        isActive: true,
        createdAt: DateTime(2026, 10, 20),
      ).toMap(),
  ]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final secureStore = <String, String>{};

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async {
            final args = (call.arguments as Map?) ?? const {};
            if (call.method == 'write') {
              secureStore[args['key'] as String] = args['value'] as String;
            }
            if (call.method == 'read') return secureStore[args['key']];
            if (call.method == 'containsKey') {
              return secureStore.containsKey(args['key']);
            }
            if (call.method == 'readAll') return Map.of(secureStore);
            if (call.method == 'delete') secureStore.remove(args['key']);
            return null;
          },
        );
  });

  test('pregunta una sola vez, solo por el área con 2+ impresoras, y deja la '
      'elección fijada para la comanda del cobro', () async {
    const biz = 'quick-choice';
    await _cachePrinters(biz, 'cocina', 2);
    await _cachePrinters(biz, 'bar', 1);
    final printing = PrintingService(SupabaseClient('http://localhost', 'k'));
    final asked = <String>[];
    Future<String?> chooser(
      String areaName,
      List<PrinterConfig> printers,
      String? current,
    ) async {
      asked.add(areaName);
      return printers.last.id;
    }

    final items = [_item('pollo', 'cocina'), _item('jugo', 'bar')];
    await printing.ensureKitchenPrintersChosen(
      businessId: biz,
      items: items,
      chooser: chooser,
    );
    expect(asked, hasLength(1), reason: 'solo cocina tiene 2 impresoras');
    final pinned = await KitchenAreaPrinterPreference.read(
      deviceId: await DeviceIdentity.getOrCreateId(biz),
      areaCode: 'cocina',
    );
    expect(pinned, 'printer-cocina-1');

    await printing.ensureKitchenPrintersChosen(
      businessId: biz,
      items: items,
      chooser: chooser,
    );
    expect(asked, hasLength(1), reason: 'ya elegida: no vuelve a preguntar');
  });

  test('si cierran sin elegir, no se fija nada y el cobro sigue', () async {
    const biz = 'quick-no-choice';
    await _cachePrinters(biz, 'cocina', 2);
    final printing = PrintingService(SupabaseClient('http://localhost', 'k'));

    await printing.ensureKitchenPrintersChosen(
      businessId: biz,
      items: [_item('pollo', 'cocina')],
      chooser: (_, _, _) async => null,
    );

    expect(
      await KitchenAreaPrinterPreference.read(
        deviceId: await DeviceIdentity.getOrCreateId(biz),
        areaCode: 'cocina',
      ),
      isNull,
    );
  });
}
