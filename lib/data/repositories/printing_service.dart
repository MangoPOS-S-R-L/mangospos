// lib/data/repositories/printing_service.dart
import 'dart:convert' show utf8;

import 'package:crypto/crypto.dart' show sha1;
import 'package:flutter/foundation.dart'
    show
        debugPrint,
        kIsWeb,
        defaultTargetPlatform,
        TargetPlatform,
        visibleForTesting;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../models/printing_models.dart';
import '../models/order_item_removal_reason.dart';
import '../models/sales_models.dart';
import '../utils/virtual_sale_table_name.dart';
import '../../core/network/connectivity_service.dart';
import '../../core/offline/offline_catalog_service.dart';
import '../../core/offline/business_settings_offline_cache.dart';
import '../../core/offline/offline_pos_service.dart';
import '../../core/offline/pending_kitchen_prints.dart';
import '../../core/storage/storage_service.dart';
import '../../core/printing/bluetooth_print_service.dart';
import '../../core/printing/ble_printer_connection_manager.dart';
import '../../core/printing/device_identity.dart';
import '../../core/printing/kitchen_area_printer_preference.dart';
export '../../core/printing/kitchen_area_printer_preference.dart'
    show KitchenAreaPrinterChooser;
import '../../core/printing/printerless_mode.dart';
import '../../core/printing/star/print_speed.dart';
import '../../services/printing/print_ticket_service.dart';
import '../../services/printing/removal_voucher_ticket.dart';
import '../../presentation/sales/state/sales_state.dart';
import 'pos_settings_repository.dart';
import 'printing_repository.dart';
import 'sales_repository.dart';

/// Resultado del intento de impresión de una comanda por área. Mismo
/// espíritu que [PrintOutcome] pero a nivel cocina:
///   - `directSuccess`: al menos una impresora del área aceptó el job
///     directo (TCP/USB/agent local).
///   - `escalatedToCloud`: todas las impresoras del área fallaron en
///     directo y el job se encoló en Supabase. El worker lo procesará
///     con retry/failover.
enum KitchenPrintOutcome { directSuccess, escalatedToCloud }

/// Guardar la comanda y entregar papel son resultados distintos: sin LAN o
/// sin una impresora preparada, conservamos la orden y mostramos lo pendiente.
class LocalKitchenSendResult {
  const LocalKitchenSendResult({
    required this.dispatchIds,
    required this.pendingAreas,
    this.uncertainAreas = const [],
  });

  final Map<String, String> dispatchIds;
  final List<String> pendingAreas;

  /// Áreas cuyo papel pudo haber salido o no (la impresora no confirmó). No
  /// se reimprimen solas: alguien debe revisar en el área.
  final List<String> uncertainAreas;
}

/// El servidor no tiene `fn_confirm_order_items_to_kitchen`
/// (20261010_0002): no se puede confirmar solo la ronda capturada y no se
/// confirma la orden entera en su lugar. No sale papel; la ronda sigue por
/// confirmar.
class KitchenRoundRpcMissingException implements Exception {
  const KitchenRoundRpcMissingException();
  @override
  String toString() =>
      'Falta actualizar el servidor (migración 20261010_0002) para confirmar '
      'esta ronda en cocina. No se envió nada: los productos siguen por '
      'confirmar.';
}

/// Resultado consolidado de enviar una orden completa a cocina. La UI
/// usa `escalatedAreas` para mostrar el snackbar amigable cuando una o
/// más áreas tuvieron que escalar al worker.
class KitchenSendResult {
  /// areaCode → dispatch id local (legacy).
  final Map<String, String> dispatchIds;

  /// Áreas que imprimieron directo (path feliz).
  final List<String> directAreas;

  /// Áreas donde la(s) impresora(s) no respondió y el job entró al
  /// cloud queue. La UI puede informar al cajero sin alarmas.
  final List<String> escalatedAreas;

  /// Áreas sin papel ni trabajo aceptado por una impresora. La orden puede
  /// estar en KDS o en cola, pero la UI no debe anunciar impresión exitosa.
  final List<String> pendingPrintAreas;

  /// Áreas cuyo papel pudo haber salido o no: la UI pide revisar antes de
  /// reimprimir, nunca anuncia impresión exitosa.
  final List<String> uncertainPrintAreas;

  const KitchenSendResult({
    required this.dispatchIds,
    required this.directAreas,
    required this.escalatedAreas,
    this.pendingPrintAreas = const [],
    this.uncertainPrintAreas = const [],
  });

  bool get hadAnyEscalation => escalatedAreas.isNotEmpty;
  bool get allDirect =>
      escalatedAreas.isEmpty &&
      pendingPrintAreas.isEmpty &&
      uncertainPrintAreas.isEmpty &&
      directAreas.isNotEmpty;
}

/// Resultado de imprimir el ticket LISTO ("Imprimir al marcar listo").
/// Permite que el KDS avise cuando el ticket no salió porque el área no
/// tiene una impresora con la bandera `prints_receipts` activa, en vez de
/// fallar en silencio.
class ReadyPrintReport {
  /// Áreas que sí imprimieron (o escalaron) el ticket de listos.
  final int areasPrinted;

  /// Códigos de área que se saltaron por NO tener impresora de "listos"
  /// configurada (`prints_receipts = true`).
  final List<String> areasWithoutReadyPrinter;

  /// Áreas donde NINGUNA impresora respondió directo y el ticket quedó
  /// ENCOLADO en el cloud queue. No es lo mismo que impreso: el papel sale
  /// cuando otra terminal drene la cola (y nunca, si la impresora es
  /// USB/BT — el worker solo despacha jobs de red). Se reporta aparte para
  /// que la UI no cante "reimpresa" cuando en cocina no salió nada.
  final List<String> areasEscalatedToQueue;

  const ReadyPrintReport({
    required this.areasPrinted,
    required this.areasWithoutReadyPrinter,
    this.areasEscalatedToQueue = const [],
  });

  static const empty = ReadyPrintReport(
    areasPrinted: 0,
    areasWithoutReadyPrinter: [],
  );

  bool get nothingPrinted => areasPrinted == 0;
  bool get missingReadyPrinter => areasWithoutReadyPrinter.isNotEmpty;
  bool get queuedInsteadOfPrinted => areasEscalatedToQueue.isNotEmpty;
}

/// Clave de idempotencia de un ticket de cocina: la comparten la cola BT
/// ([BlePrinterConnectionManager]) y el cloud queue (`print_jobs`, unique por
/// `(business_id, idempotency_key)` donde `status <> 'cancelled'`), y con ella
/// descartan el mismo ticket reencolado tras un glitch de red.
///
/// [suffix] es lo que separa un ticket DISTINTO de la misma orden + área +
/// impresora: una reimpresión o un ticket de LISTO son papel aparte, y sin
/// sello propio las colas los descartaban contra el job de la comanda
/// original —normalmente ya 'done'— sin imprimir nada y sin avisar.
///
/// Cada RONDA también es papel aparte: el envío online pasa
/// [kitchenRoundIdempotencySuffix]. Antes la comanda original iba sin sufijo
/// («clave byte-idéntica a la legacy»), pero esa clave es la misma para TODAS
/// las rondas de la orden: si la ronda 1 llegó alguna vez a `print_jobs`
/// (unique mientras no esté 'cancelled', aunque ya esté impresa), la ronda 2
/// chocaba con 23505, recibía el job viejo y nunca imprimía; la cola BT la
/// descartaba igual. Sin sufijo queda solo para quien no conoce la ronda.
///
/// Null cuando no hay `orderId`: sin él no hay nada estable que deduplicar.
@visibleForTesting
String? kitchenTicketIdempotencyKey({
  required String? orderId,
  required String areaCode,
  required String printerId,
  String? suffix,
}) {
  if (orderId == null || orderId.isEmpty) return null;
  final tail = (suffix == null || suffix.isEmpty) ? '' : '-$suffix';
  return 'kitchen-$orderId-$areaCode-$printerId$tail';
}

/// Sufijo de idempotencia de UNA ronda de comanda: hash corto (sha1, 12 hex)
/// de los ids de las líneas que salen en ese papel, ordenados.
///
/// Determinista a propósito: reintentar la MISMA ronda (mismas líneas) da la
/// misma clave y las colas la siguen deduplicando; otra ronda de la misma
/// orden + área + impresora trae otras líneas y no choca. Corto para no
/// inflar la clave con decenas de UUID.
@visibleForTesting
String kitchenRoundIdempotencySuffix(Iterable<String> itemIds) {
  final sorted = itemIds.toList()..sort();
  final digest = sha1.convert(utf8.encode(sorted.join(',')));
  return 'round-${digest.toString().substring(0, 12)}';
}

/// El envío a cocina online falló por RED antes de imprimir un solo ticket.
///
/// Garantiza que no salió papel, así que el llamador puede repetir el envío
/// por el camino local (imprimir directo + encolar) sin duplicar la comanda.
/// Si el `sendToKitchen` alcanzó a marcar los ítems en el servidor, el replay
/// lo resuelve como "ya estaba enviada" (ver `_OfflineSyncSkip`).
class KitchenSendNetworkException implements Exception {
  final Object cause;

  const KitchenSendNetworkException(this.cause);

  @override
  String toString() => 'KitchenSendNetworkException: $cause';
}

/// 🖨️ Servicio de Impresión con Agrupación por Departamento
/// Maneja la lógica de envío de órdenes a diferentes áreas de impresión
class NoAssignedKitchenPrinterException implements Exception {
  final List<String> areaCodes;

  const NoAssignedKitchenPrinterException(this.areaCodes);

  @override
  String toString() {
    if (areaCodes.isEmpty) {
      return 'NO_ASSIGNED_KITCHEN_PRINTER';
    }
    return 'NO_ASSIGNED_KITCHEN_PRINTER:${areaCodes.join(",")}';
  }
}

/// Lanzada cuando hay items sin `print_area_code` asignado al intentar
/// enviar a cocina. Lleva los nombres de los productos afectados para
/// que el caller pueda mostrar mensaje claro al admin: "Asigna un area
/// de impresion a estos productos en Productos → Editar".
class ItemsWithoutPrintAreaException implements Exception {
  final List<String> productNames;

  const ItemsWithoutPrintAreaException(this.productNames);

  @override
  String toString() {
    if (productNames.isEmpty) {
      return 'Hay productos sin área de impresión asignada. Edítalos y '
          'elige un área en Productos → Editar.';
    }
    final preview = productNames.take(5).join(', ');
    final extra = productNames.length > 5
        ? ' y ${productNames.length - 5} más'
        : '';
    return 'Productos sin área de impresión asignada: $preview$extra. '
        'Edítalos y elige un área en Productos → Editar.';
  }
}

/// Lanzada cuando un item trae un `print_area_code` que no corresponde a
/// ningún area configurada para el negocio. Casos típicos: area renombrada
/// o desactivada después de que el producto fue creado, o el code
/// `kitchen_hot` heredado que ya no existe como area.
class UnknownPrintAreaCodeException implements Exception {
  final String areaCode;

  const UnknownPrintAreaCodeException(this.areaCode);

  @override
  String toString() {
    return 'El area de impresión "$areaCode" no está configurada para '
        'este negocio. Crea esa área en Ajustes → Impresoras → Áreas o '
        'reasigna los productos a un área existente.';
  }
}

class PrintingService {
  final SupabaseClient _client;
  late final PrintingRepository _printingRepo;
  late final SalesRepository _salesRepo;
  final OfflinePosService _offlinePos = OfflinePosService();

  PrintingService(
    this._client, {
    PrintingRepository? printingRepository,
    SalesRepository? salesRepository,
  }) {
    _printingRepo = printingRepository ?? PrintingRepository(_client);
    _salesRepo = salesRepository ?? SalesRepository(_client);
  }

  /// Enviar orden a cocina con agrupación automática por departamento.
  ///
  /// Retorna [KitchenSendResult] con detalle por área para que la UI
  /// pueda diferenciar:
  ///   - Áreas que imprimieron directo (camino feliz).
  ///   - Áreas que escalaron al worker (la impresora no respondió pero
  ///     el ticket está en cola — snackbar amigable, no alarma).
  /// Confirma la ronda capturada de un envío en vivo. Sin la migración
  /// 20261010_0002 en el servidor NO confirma la orden entera (marcaría
  /// enviados productos que no salen en este papel): falla antes de imprimir
  /// con un error visible y la ronda sigue por confirmar. Si otro equipo ya
  /// confirmó la ronda, propaga [KitchenRoundAlreadySentException]: sin papel.
  @visibleForTesting
  Future<({bool merged, DateTime roundStamp})> confirmCapturedRound(
    String orderId,
    List<String> itemIds,
  ) async {
    try {
      return await _salesRepo.confirmRoundToKitchen(orderId, itemIds);
    } catch (e) {
      final missingRpc =
          e.toString().contains('PGRST202') &&
          e.toString().contains('fn_confirm_order_items_to_kitchen');
      if (!missingRpc) rethrow;
      throw const KitchenRoundRpcMissingException();
    }
  }

  Future<KitchenSendResult> sendOrderToKitchen({
    required String orderId,
    required String businessId,
    String? fallbackTableName,
    String? fallbackWaiterName,
    // Ítems que el DEVICE ya sabe enviados aunque el server aún los tenga
    // en draft (se imprimieron por el camino local/offline y su replay no
    // ha corrido). Sin esto, el envío online reimprimía la comanda ENTERA
    // (rondas viejas + nuevas) cuando el server iba atrasado — caso real
    // Android 2026-07-25.
    Set<String> excludeItemIds = const {},
    // Áreas ya impresas localmente (replay offline): se marcan en server
    // pero NO se vuelven a imprimir.
    Set<String> excludeAreaCodes = const {},
    // En false fuerza ronda nueva en el KDS (sin fusionar con la comanda
    // anterior). El replay offline lo apaga: reproduce envíos encolados
    // seguidos y fusionaría rondas que en el salón fueron distintas.
    bool allowKitchenMerge = true,
    // Área con 2+ impresoras sin elección en este dispositivo: se pregunta
    // con esto (solo «Enviar Pedido»). Sin chooser (replay, reimpresión)
    // manda la elección guardada, o todas si no hay.
    KitchenAreaPrinterChooser? choosePrinter,
    // Mantener presionado «Enviar Pedido»: volver a preguntar aunque ya haya
    // una impresora fijada.
    bool forceChoosePrinter = false,
    // Imprime y confirma SOLO estas líneas (20261010_0002), nunca lo agregado
    // a la orden después: la ronda capturada al tocar «Enviar Pedido» o la
    // comanda local que repite el replay. En el envío en vivo
    // ([allowKitchenMerge]) conserva la fusión con la comanda anterior; sin
    // la migración en el servidor falla antes de imprimir, sin ampliar la
    // confirmación a la orden entera.
    Set<String>? onlyItemIds,
    // Áreas que no imprimen tras confirmar: quedan en Salud de impresión. El
    // replay de una comanda local las anota con su propia ronda (false).
    bool recordFailedAreas = true,
  }) async {
    var printingStarted = false;
    try {
      // 1. Obtener información de la orden
      final orderFuture = _salesRepo.getOrder(orderId);
      final itemsFuture = _salesRepo.getOrderItems(
        orderId,
        includeModifiers: true,
      );
      final orderDataFuture = _getOrderDisplayData(
        orderId,
        fallbackTableName: fallbackTableName,
        fallbackWaiterName: fallbackWaiterName,
      );
      final businessNameFuture = _getBusinessName(businessId);
      final receiptItemDisplayModeFuture = PosSettingsRepository(
        _client,
      ).getReceiptItemDisplayMode(businessId);
      final kitchenBannersFuture = PosSettingsRepository(
        _client,
      ).getKitchenBanners(businessId);
      // Observar TODOS los errores desde el inicio. Si cae WAN, esperar
      // primero orderFuture dejaba fallar items/settings sin un listener y
      // generaba errores asíncronos fuera del fallback local.
      final initial = await Future.wait<Object?>([
        orderFuture,
        itemsFuture,
        orderDataFuture,
        businessNameFuture,
        receiptItemDisplayModeFuture,
        kitchenBannersFuture,
      ]);
      final order = initial[0] as Order?;
      if (order == null) {
        throw Exception('Orden no encontrada');
      }

      // 2. Obtener items de la orden
      final items = initial[1] as List<OrderItem>;

      final draftItems = items
          .where((item) => item.status == 'draft' || item.status == 'open')
          .where((item) => !excludeItemIds.contains(item.id))
          .where((item) => onlyItemIds == null || onlyItemIds.contains(item.id))
          .toList(growable: false);

      if (draftItems.isEmpty) {
        throw Exception('No hay items nuevos pendientes de enviar a cocina');
      }

      if (items.isEmpty) {
        throw Exception('La orden no tiene items');
      }

      // 3. Obtener información adicional para el ticket
      final orderData = initial[2] as Map<String, dynamic>;
      final businessName = initial[3] as String?;
      final receiptItemDisplayMode = initial[4] as String;
      final kitchenBanners = initial[5] as ({bool dineIn, bool takeout});

      // 4. Agrupar items por área de impresión
      final itemsByArea = await _groupItemsByPrintArea(
        draftItems,
        businessId: businessId,
      );

      // 5. Resolver áreas e impresoras antes de marcar la orden.
      final printersByAreaCode = <String, List<PrinterConfig>>{};
      final areasByCode = <String, PrintArea>{};
      final resolvedAreas = await Future.wait(
        itemsByArea.keys.map((areaCode) async {
          final area = await _ensureAreaForCode(businessId, areaCode);
          final printers = await _getOrderPrintersWithOfflineFallback(
            businessId: businessId,
            areaId: area.id,
            areaCode: areaCode,
          );
          return (areaCode: areaCode, area: area, printers: printers);
        }),
      );

      for (final resolved in resolvedAreas) {
        areasByCode[resolved.areaCode] = resolved.area;
        printersByAreaCode[resolved.areaCode] = resolved.printers;
      }

      // Modo sin impresora: la orden entra al KDS igual, pero no se manda
      // papel a ninguna área. No abrimos modales aquí a propósito — el
      // mesero envía muchas rondas seguidas y la cocina ya ve todo en el
      // KDS. Ver core/printing/printerless_mode.dart.
      //
      // OJO: acá manda el flag de COCINA del negocio, no el de caja ni el
      // override del device. Son ámbitos aparte: lo normal es tener
      // impresora en caja y cocina solo con KDS. Y la impresora de cocina
      // es compartida — que esta tablet no tenga impresora propia no
      // significa que la cocina no deba recibir su comanda.
      final printerless = await PrinterlessMode.kitchenEnabled(businessId);

      // Áreas con 2+ impresoras: la(s) de ESTE dispositivo. Se pregunta
      // ANTES de marcar la orden: si algo falla acá, nada quedó a medias.
      if (!printerless) {
        for (final areaCode in itemsByArea.keys) {
          if (excludeAreaCodes.contains(areaCode)) continue;
          printersByAreaCode[areaCode] = await _printersForThisDevice(
            businessId: businessId,
            areaCode: areaCode,
            areaName: areasByCode[areaCode]?.name,
            printers: printersByAreaCode[areaCode] ?? const [],
            chooser: choosePrinter,
            forceChoose: forceChoosePrinter,
          );
        }
      }

      // Si no hay impresoras configuradas para "enviar a cocina",
      // la orden igual debe pasar a cocina; simplemente se omite la impresión.

      // 6. Marcar orden como enviada a cocina. `merged` indica que estos
      // ítems se sumaron a la comanda anterior (misma tarjeta del KDS), no
      // que abrieron una ronda nueva → el ticket sale marcado "AGREGADO".
      final ({bool merged, DateTime roundStamp}) sendResult;
      final roundIds = draftItems
          .map((item) => item.id)
          .toList(growable: false);
      if (onlyItemIds != null && allowKitchenMerge) {
        sendResult = await confirmCapturedRound(orderId, roundIds);
      } else if (onlyItemIds != null) {
        await _salesRepo.confirmItemsToKitchen(orderId, roundIds);
        sendResult = (merged: false, roundStamp: DateTime.now().toUtc());
      } else {
        sendResult = await _salesRepo.sendToKitchen(
          orderId,
          allowMerge: allowKitchenMerge,
        );
      }

      final createdJobs = <String, String>{}; // areaCode -> local dispatch id
      final directAreas = <String>[];
      final escalatedAreas = <String>[];
      final pendingPrintAreas = <String>[];
      final uncertainPrintAreas = <String>[];

      printingStarted = true;
      for (final entry in itemsByArea.entries) {
        final areaCode = entry.key;
        final areaItems = entry.value;

        // Área ya impresa localmente (replay): marcada arriba vía
        // sendToKitchen, sin reimpresión.
        if (excludeAreaCodes.contains(areaCode)) {
          continue;
        }

        if (printerless) {
          // Se reporta como "directa" para que la UI no muestre alarma de
          // escalado: no hay nada pendiente, simplemente no hubo papel.
          directAreas.add(areaCode);
          continue;
        }

        areasByCode[areaCode] ??= await _ensureAreaForCode(
          businessId,
          areaCode,
        );

        final printers = printersByAreaCode[areaCode] ?? const [];
        if (printers.isEmpty) {
          pendingPrintAreas.add(areaCode);
          continue;
        }

        final dispatchId = _createLocalDispatchId(areaCode);
        createdJobs[areaCode] = dispatchId;

        // Un ticket POR impresora: el área puede tener una de 80mm y otra
        // de 58mm y cada layout se arma con su ancho.
        List<int> buildKitchenBytes(PrinterConfig printer) =>
            PrintTicketService.generateKitchenTicket(
              order: order,
              items: areaItems,
              tableName: orderData['tableName']?.toString() ?? 'N/A',
              waiterName: orderData['waiterName']?.toString(),
              cashierName: _resolveCashierName(),
              customerName: orderData['customerName']?.toString(),
              businessName: businessName,
              areaCode: areaCode,
              receiptItemDisplayMode: receiptItemDisplayMode,
              showDineInBanner: kitchenBanners.dineIn,
              showTakeoutBanner: kitchenBanners.takeout,
              isAddition: sendResult.merged,
              paperWidth: printer.paperWidth,
            ).escPosCommands;

        // El servidor ya aceptó la ronda: un área que no imprime NO tumba el
        // envío (antes lanzaba y la pantalla quedaba «por confirmar»,
        // invitando a un segundo envío = comanda duplicada en las demás
        // áreas). Se reporta por área: pendiente o incierta.
        final KitchenPrintOutcome outcome;
        try {
          outcome = await _dispatchKitchenTicket(
            printers: printers,
            buildBytes: buildKitchenBytes,
            areaCode: areaCode,
            fallbackData: {
              'title': 'COMANDA ${orderData['tableName'] ?? 'COCINA'}',
              'body':
                  'Orden ${orderData['orderNumber'] ?? ''}\n'
                  'Mesa: ${orderData['tableName'] ?? 'N/A'}\n'
                  'Mesero: ${orderData['waiterName'] ?? 'N/A'}\n'
                  'Cliente: ${orderData['customerName'] ?? 'N/A'}',
            },
            businessId: businessId,
            orderId: orderId,
            // Clave por RONDA: sin ella la ronda 2 reusaba la clave de la 1 y,
            // si las dos caían a la cola, la 2 nunca imprimía. Un reintento de
            // estas mismas líneas conserva la clave (ver
            // [kitchenRoundIdempotencySuffix]).
            idempotencySuffix: kitchenRoundIdempotencySuffix(
              areaItems.map((item) => item.id),
            ),
          );
        } on PrintDeliveryUncertainException catch (e) {
          debugPrint('[kitchen] $areaCode incierta tras confirmar: $e');
          createdJobs.remove(areaCode);
          uncertainPrintAreas.add(areaCode);
          continue;
        } catch (e) {
          debugPrint('[kitchen] $areaCode sin imprimir tras confirmar: $e');
          createdJobs.remove(areaCode);
          pendingPrintAreas.add(areaCode);
          continue;
        }

        if (outcome == KitchenPrintOutcome.escalatedToCloud) {
          escalatedAreas.add(areaCode);
        } else {
          directAreas.add(areaCode);
        }
      }

      final failedAreas = [...pendingPrintAreas, ...uncertainPrintAreas];
      if (recordFailedAreas && failedAreas.isNotEmpty) {
        // Visibles en Salud de impresión para reimprimir o descartar a mano.
        try {
          await PendingKitchenPrints.instance.record(
            businessId: businessId,
            roundId:
                'cloud-$orderId-${sendResult.roundStamp.microsecondsSinceEpoch}',
            orderId: orderId,
            tableName: orderData['tableName']?.toString() ?? 'Mesa',
            itemIdsByArea: {
              for (final areaCode in failedAreas)
                areaCode: [for (final item in itemsByArea[areaCode]!) item.id],
            },
            uncertainAreas: uncertainPrintAreas.toSet(),
          );
        } catch (e) {
          debugPrint('[kitchen] no se guardó el aviso de comanda: $e');
        }
      }

      return KitchenSendResult(
        dispatchIds: createdJobs,
        directAreas: directAreas,
        escalatedAreas: escalatedAreas,
        pendingPrintAreas: pendingPrintAreas,
        uncertainPrintAreas: uncertainPrintAreas,
      );
    } on NoAssignedKitchenPrinterException {
      rethrow;
    } on ItemsWithoutPrintAreaException {
      rethrow;
    } on UnknownPrintAreaCodeException {
      rethrow;
    } on KitchenRoundRpcMissingException {
      // Visible tal cual: no se imprimió ni se confirmó nada.
      rethrow;
    } on KitchenRoundAlreadySentException {
      // Otro equipo ya confirmó la ronda: «Ya estaba en cocina», sin papel.
      rethrow;
    } catch (e) {
      if (!printingStarted && OfflinePosService.isTransportError(e)) {
        throw KitchenSendNetworkException(e);
      }
      throw Exception('Error al enviar orden a cocina: $e');
    }
  }

  /// [buildBytes] arma la comanda para UNA impresora concreta. Es una
  /// función y no una lista de bytes fija porque el área puede tener una
  /// térmica de 80mm y otra de 58mm: cada una necesita su propio layout
  /// (ver `PrintTicketService.generateKitchenTicket(paperWidth:)`).
  Future<KitchenPrintOutcome> _dispatchKitchenTicket({
    required List<PrinterConfig> printers,
    required List<int> Function(PrinterConfig printer) buildBytes,
    required String areaCode,
    required Map<String, dynamic> fallbackData,
    // Sprint 1.3.b: necesarios para fallback al cloud queue cuando los
    // intentos directos fallan. Si NO se pasan, el comportamiento es el
    // legacy (los errores se propagan sin escalado a cloud).
    String? businessId,
    String? orderId,
    // Distingue este ticket de OTROS tickets de la misma orden+área+impresora
    // dentro de las colas de reintento (cloud queue y cola BT), que
    // deduplican por clave. Sin él, una REIMPRESIÓN o un ticket de LISTO
    // reusan la clave de la comanda original y la cola los descarta en
    // silencio. La comanda original también lo pasa: su ronda
    // ([kitchenRoundIdempotencySuffix]) o la local. Null = clave legacy, que
    // comparten todas las rondas de la orden.
    String? idempotencySuffix,
    bool localOnly = false,
  }) async {
    final errors = <String>[];
    String? firstDirectPrinterId;
    bool anyEscalated = false;
    bool anyUncertain = false;

    for (final printer in printers) {
      try {
        final outcome = await _printKitchenTicketToPrinter(
          printer: printer,
          bytes: buildBytes(printer),
          areaCode: areaCode,
          fallbackData: fallbackData,
          businessId: businessId,
          orderId: orderId,
          idempotencySuffix: idempotencySuffix,
          localOnly: localOnly,
        );
        if (outcome == KitchenPrintOutcome.directSuccess) {
          firstDirectPrinterId ??= printer.id;
        } else {
          anyEscalated = true;
        }
      } catch (e) {
        if (e is PrintDeliveryUncertainException) anyUncertain = true;
        errors.add('${printer.name}: $e');
      }
    }

    if (firstDirectPrinterId != null) {
      if (errors.isNotEmpty) {
        debugPrint(
          '⚠️ Impresión parcial en área $areaCode. Impresora exitosa: $firstDirectPrinterId. Errores: ${errors.join(' | ')}',
        );
      }
      return KitchenPrintOutcome.directSuccess;
    }

    if (anyEscalated) {
      // Nadie imprimió directo pero al menos una pudo escalar al cloud
      // queue. El cajero verá un snackbar amigable.
      return KitchenPrintOutcome.escalatedToCloud;
    }

    // Alguna impresora pudo haber sacado el papel: se avisa como INCIERTO
    // (tipado) para que nadie lo reimprima a ciegas. Antes se aplanaba a un
    // error genérico y el área quedaba como «no salió».
    if (anyUncertain) {
      throw PrintDeliveryUncertainException(errors.join(' | '));
    }

    if (errors.isNotEmpty) {
      throw Exception(errors.join(' | '));
    }

    // No había impresoras configuradas pero tampoco hubo errores. Tratamos
    // como directo (la orden se envió a cocina sin imprimir físicamente
    // — caso típico de "área sin impresora asignada").
    return KitchenPrintOutcome.directSuccess;
  }

  /// Convierte bytes ESC/POS a hex string para almacenar en print_jobs.
  String _bytesToHex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  Future<KitchenPrintOutcome> _printKitchenTicketToPrinter({
    required PrinterConfig printer,
    required List<int> bytes,
    required String areaCode,
    required Map<String, dynamic> fallbackData,
    String? businessId,
    String? orderId,
    String? idempotencySuffix,
    bool localOnly = false,
  }) async {
    // Velocidad elegida para esta impresora. Las comandas no pasan por
    // `StarPrintAdapter` (salen directo por TCP/agente/BT), así que se aplica
    // aquí; si más abajo sí lo cruzan (USB directo) no se duplica.
    bytes = applyPrintSpeed(bytes, resolvePrintSpeed(printer));
    // Clave de idempotencia del ticket, compartida por la cola BT y el cloud
    // queue. Ver [kitchenTicketIdempotencyKey].
    final ticketKey = kitchenTicketIdempotencyKey(
      orderId: orderId,
      areaCode: areaCode,
      printerId: printer.id,
      suffix: idempotencySuffix,
    );
    // Sprint 1.3.b: el switch interno mantiene los 3 niveles de intento
    // directo (TCP/agent HTTP, USB directo/agent, BT directo). Si TODOS
    // los caminos directos fallan, el catch general escala el job al
    // cloud queue — el agent (Sprint 1.2) lo retomará con backoff
    // exponencial. Solo aplica si tenemos businessId (comportamiento
    // legacy preservado cuando se llama sin contexto).
    try {
      switch (printer.type) {
        case 'network':
          final ip = printer.effectiveIp?.trim();
          if (ip == null || ip.isEmpty) {
            throw Exception('La impresora de red no tiene IP configurada.');
          }
          debugPrint(
            '🖨️ Ruta seleccionada -> NETWORK assigned printer ${printer.name} (${printer.id}) @ $ip:${printer.effectivePort ?? 9100}',
          );
          final targetIp = await _printingRepo.resolveReachableNetworkIp(
            printer: printer,
            cachedIp: ip,
          );
          if (kIsWeb) {
            await _printingRepo.printRawViaAgent(
              ip: targetIp,
              port: printer.effectivePort ?? 9100,
              mac:
                  printer.effectiveMac ??
                  _printingRepo.getKnownNetworkMac(printer),
              printerId: printer.id,
              data: bytes,
            );
            return KitchenPrintOutcome.directSuccess;
          }
          try {
            // attempts:4 (vs 2 por defecto) — en un setup multi-tablet a una
            // impresora de cocina COMPARTIDA, el puerto 9100 puede estar
            // ocupado varios segundos por otra tablet. Con jitter + lock por
            // IP (ver printRawDirectTcp), 4 intentos dan margen para ganar el
            // puerto y que la comanda NO se pierda antes de caer al fallback
            // de agente/cloud (que en solo-tablets no existe / no se drena).
            await _printingRepo.printRawDirectTcp(
              ip: targetIp,
              port: printer.effectivePort ?? 9100,
              data: bytes,
              attempts: 4,
            );
            // Print OK: capturar el MAC si falta. CRÍTICO para que el
            // recovery de abajo pueda funcionar — una impresora de cocina
            // normalmente NO imprime facturas, así que sin esto su `mac`
            // quedaba null para siempre (solo lo llenaba `printEscPos` o el
            // "Probar impresión" de Settings) y el auto-update por MAC era
            // código muerto justo en las impresoras que más lo necesitan.
            // Usa targetIp, no ip: es la que de verdad respondió.
            if (!localOnly) {
              _printingRepo.captureMacForPrinterIfMissing(
                printerId: printer.id,
                ipAddress: targetIp,
                existingMac: printer.effectiveMac,
                port: printer.effectivePort ?? 9100,
              );
            }
          } on PrintLikelyDeliveredException catch (e) {
            // Los bytes se enviaron (RST post-flush, normal en térmicas): la
            // comanda muy probablemente ya imprimió. NO usar el agente como
            // fallback — re-imprimiría la MISMA comanda (era el doble print).
            debugPrint(
              'ℹ️ ${printer.name}: conexión cerrada tras enviar (post-flush); '
              'no se reintenta para evitar comanda duplicada: $e',
            );
            // La impresora respondió (aceptó conexión y bytes), así que la
            // IP es buena para capturar MAC aunque cerrara al final.
            if (!localOnly) {
              _printingRepo.captureMacForPrinterIfMissing(
                printerId: printer.id,
                ipAddress: targetIp,
                existingMac: printer.effectiveMac,
                port: printer.effectivePort ?? 9100,
              );
            }
          } catch (e) {
            if (e is PrintDeliveryUncertainException) rethrow;
            debugPrint(
              '⚠️ Direct TCP failed for ${printer.name}, using LAN agent fallback: $e',
            );
            try {
              await _printingRepo.printRawViaAgent(
                ip: targetIp,
                port: printer.effectivePort ?? 9100,
                data: bytes,
                mac:
                    printer.effectiveMac ??
                    _printingRepo.getKnownNetworkMac(printer),
                printerId: printer.id,
              );
            } catch (agentError) {
              if (agentError is PrintDeliveryUncertainException) rethrow;
              if (localOnly) rethrow;
              // Último recurso antes del cloud queue: la impresora pudo
              // haber cambiado de IP por DHCP. A esta altura ya fallaron
              // los 4 intentos directos Y el agente, así que NO es
              // contención del puerto 9100 (el motivo por el que el
              // preflight de arriba va con includeMacRecovery:false) —
              // acá sí vale pagar el escaneo LAN. El repo trae cooldown
              // de 60s por impresora para no barrer la subred en cada
              // comanda con una impresora apagada, y si la encuentra
              // persiste la IP nueva en Supabase: las comandas
              // siguientes ya salen directo sin pagar nada de esto.
              //
              // Sin riesgo de comanda doble: solo se llega acá desde el
              // catch general, donde los bytes NO se enviaron. Los casos
              // de "probablemente entregado" salen por
              // PrintLikelyDeliveredException arriba y nunca entran.
              final recoveredIp = await _printingRepo.recoverNetworkIpByMac(
                printer: printer,
                currentIp: targetIp,
              );
              if (recoveredIp == null) rethrow;
              debugPrint(
                '🔁 ${printer.name}: IP recuperada por MAC '
                '$targetIp → $recoveredIp; reintentando comanda.',
              );
              try {
                await _printingRepo.printRawDirectTcp(
                  ip: recoveredIp,
                  port: printer.effectivePort ?? 9100,
                  data: bytes,
                  attempts: 2,
                );
              } on PrintLikelyDeliveredException catch (postFlush) {
                debugPrint(
                  'ℹ️ ${printer.name}: comanda enviada a $recoveredIp '
                  '(cierre post-flush): $postFlush',
                );
              }
            }
          }
          return KitchenPrintOutcome.directSuccess;
        case 'usb':
          debugPrint(
            '🖨️ Ruta seleccionada -> LOCAL/USB assigned printer ${printer.name} (${printer.id}) path=${printer.devicePath ?? 'n/a'}',
          );
          if (kIsWeb) {
            if (!await _printingRepo.isAgentUp()) {
              throw Exception(
                'La impresora USB está asignada, pero este flujo necesita el Agente Local activo en la PC donde está conectada.',
              );
            }
            await _printingRepo.printRawViaAgentToPrinter(
              printer: printer,
              data: bytes,
              meta: const {'source': 'kitchen_order'},
            );
            return KitchenPrintOutcome.directSuccess;
          }

          try {
            await _printingRepo.printRawDirectUsb(
              printer: printer,
              data: bytes,
            );
          } catch (e) {
            if (e is PrintDeliveryUncertainException) rethrow;
            debugPrint(
              '⚠️ Direct USB failed for ${printer.name}, using local agent fallback: $e',
            );
            if (!await _printingRepo.isAgentUp()) rethrow;
            await _printingRepo.printRawViaAgentToPrinter(
              printer: printer,
              data: bytes,
              meta: const {'source': 'kitchen_order'},
            );
          }
          return KitchenPrintOutcome.directSuccess;
        case 'bluetooth':
          debugPrint(
            '🖨️ Ruta seleccionada -> BLUETOOTH direct GATT ${printer.name} (${printer.id})',
          );
          // PRD 5 F3: impresión BT directa via flutter_blue_plus.
          if (kIsWeb) {
            throw Exception(
              'La impresión Bluetooth no está disponible desde la Web.',
            );
          }
          final btId = (printer.mac ?? printer.devicePath ?? '').trim();
          if (btId.isEmpty) {
            throw Exception(
              'La impresora Bluetooth no tiene identificador para conectarse.',
            );
          }
          // En Android/iOS usamos la conexión PERSISTENTE (PRD BT — Fase 1/2 +
          // transporte Classic): reutiliza el enlace vivo (Classic/RFCOMM o
          // BLE, auto-elegido) en vez de conectar/desconectar por ticket, y
          // encola el job si la impresora está reconectando. En macOS/Windows
          // se mantiene el camino per-job de printRaw.
          if (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS) {
            // Misma clave de idempotencia que el cloud fallback → si el ticket
            // se reintenta, la cola lo deduplica y no se duplica el papel.
            final jobId =
                ticketKey ??
                'kitchen-${DateTime.now().microsecondsSinceEpoch}'
                    '-$areaCode-${printer.id}';
            final result = await BlePrinterConnectionManager.instance
                .printOrEnqueue(address: btId, data: bytes, jobId: jobId);
            if (result == BlePrintResult.failed) {
              throw Exception(
                'No se pudo enviar el ticket a la impresora Bluetooth.',
              );
            }
            // printed o queued: aceptado. El manager es dueño del reintento y
            // del vaciado, así que NO caemos al fallback de cloud (que para
            // impresoras BT en solo-tablets no se drena, y evita doble print).
            return KitchenPrintOutcome.directSuccess;
          }
          await BluetoothPrintService.printRaw(remoteId: btId, data: bytes);
          return KitchenPrintOutcome.directSuccess;
        default:
          throw Exception('Tipo de impresora no soportado: ${printer.type}.');
      }
    } catch (e) {
      // FALLBACK FINAL: si tenemos businessId, escalamos al cloud queue.
      if (e is PrintDeliveryUncertainException) rethrow;
      // El agent retomará con retry/backoff. Si no, propagamos error
      // legacy.
      if (localOnly || businessId == null || businessId.isEmpty) {
        rethrow;
      }
      try {
        final idempotencyKey = ticketKey;
        await _printingRepo.enqueuePrintJobToCloud(
          businessId: businessId,
          dataHex: _bytesToHex(bytes),
          kind: 'kitchen_order',
          areaCode: areaCode,
          printerId: printer.id,
          ip: _printingRepo.getKnownNetworkIp(printer) ?? printer.effectiveIp,
          port: printer.effectivePort,
          idempotencyKey: idempotencyKey,
        );
        debugPrint(
          '🆘 Cloud queue fallback OK para ${printer.name}: agent retomará. (original: $e)',
        );
        // Importante: NO rethrow. El job ya está encolado; el cajero NO
        // ve error. Se imprimirá cuando la impresora vuelva o falla tras
        // 5 retries (entonces aparece en dashboard como failed).
        return KitchenPrintOutcome.escalatedToCloud;
      } catch (cloudErr) {
        debugPrint(
          '❌ Cloud queue fallback FALLÓ: $cloudErr (intento directo: $e)',
        );
        // Propagamos el error original (es más informativo para el cajero).
        rethrow;
      }
    }
  }

  /// Agrupa items por su `print_area_code` para enrutarlos a las
  /// impresoras correctas.
  ///
  /// Printing v2 (Slice 4.C): un producto puede tener MÚLTIPLES áreas
  /// asignadas vía `menu_item_print_areas` (N:M). Lookup batch para no
  /// hacer N queries.
  ///
  /// Estrategia de resolución por item:
  ///   1. Si productId está poblado, mirar el mapa N:M (solo online; sin
  ///      red se salta para no colgar).
  ///   2. Fallback legacy: `item.printAreaCode` (1-de-1). Si está poblado,
  ///      usarlo como única área del item.
  ///   3. Catálogo OFFLINE (ítems optimistas agregados sin red, que no
  ///      traen área): N:M del snapshot o `print_area_code` del producto.
  ///   4. Último recurso: 'kitchen_hot' — el mismo default que aplica
  ///      `fn_add_item_from_menu` en el server al insertar el item.
  Future<Map<String, List<OrderItem>>> _groupItemsByPrintArea(
    List<OrderItem> items, {
    String? businessId,
    bool localOnly = false,
  }) async {
    final productIds = items
        .map((i) => i.productId)
        .whereType<String>()
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList(growable: false);

    // Lookup batch del N:M. Si la query falla o la tabla está vacía,
    // el map queda vacío y todo cae al legacy print_area_code. Offline se
    // salta directo (colgaría sin timeout); el fallback al catálogo local
    // de abajo cubre el ruteo.
    final nmCodesByMenuItemId = <String, List<String>>{};
    if (!localOnly &&
        productIds.isNotEmpty &&
        ConnectivityService().isConnected) {
      try {
        final rows = await _client
            .from('menu_item_print_areas')
            .select('menu_item_id, print_areas!inner(code, is_active)')
            .inFilter('menu_item_id', productIds)
            .timeout(const Duration(seconds: 8));

        for (final row in (rows as List<dynamic>)) {
          final r = Map<String, dynamic>.from(row as Map);
          final mid = r['menu_item_id']?.toString();
          final areaMap = r['print_areas'] as Map?;
          if (mid == null || areaMap == null) continue;
          final isActive = areaMap['is_active'] != false;
          if (!isActive) continue;
          final code = areaMap['code']?.toString();
          if (code == null || code.isEmpty) continue;
          nmCodesByMenuItemId.putIfAbsent(mid, () => <String>[]).add(code);
        }
      } catch (e) {
        debugPrint(
          'groupItemsByPrintArea: N:M lookup falló, fallback '
          'a print_area_code legacy: $e',
        );
      }
    }

    final itemsByArea = <String, List<OrderItem>>{};
    final unresolved = <OrderItem>[];

    // Una ruta N:M cacheada tiene prioridad sobre el área legacy también
    // offline: un producto puede necesitar ticket en cocina Y en bar.
    if (localOnly || !ConnectivityService().isConnected) {
      nmCodesByMenuItemId.addAll(
        await _printAreaCodesFromCatalog(
          businessId: businessId,
          productIds: productIds.toSet(),
        ),
      );
    }

    for (final item in items) {
      List<String> codesForItem;

      // 1) N:M (preferido si hay asignaciones).
      final pid = item.productId;
      if (pid != null &&
          pid.isNotEmpty &&
          (nmCodesByMenuItemId[pid]?.isNotEmpty ?? false)) {
        codesForItem = nmCodesByMenuItemId[pid]!;
      } else {
        // 2) Legacy print_area_code (1-de-1).
        final legacyCode = item.printAreaCode?.trim();
        if (legacyCode != null && legacyCode.isNotEmpty) {
          codesForItem = [legacyCode];
        } else {
          // 3) Sin dato en el item (típico: ítem OPTIMISTA agregado
          //    offline — nunca pasó por el server que le copia el área).
          //    Se resuelve abajo contra el catálogo offline.
          unresolved.add(item);
          continue;
        }
      }

      for (final code in codesForItem) {
        itemsByArea.putIfAbsent(code, () => <OrderItem>[]).add(item);
      }
    }

    // Fallback catálogo offline: el snapshot guarda print_area_code y las
    // áreas N:M de cada menu_item. Último recurso: 'kitchen_hot', el MISMO
    // default que aplica fn_add_item_from_menu en el server al insertar —
    // así el ruteo offline es fiel al online. Antes estos ítems lanzaban
    // ItemsWithoutPrintAreaException y "Enviar a cocina" offline moría
    // completo (sin comanda y sin marcar los ítems como enviados).
    if (unresolved.isNotEmpty) {
      final catalogCodes = await _printAreaCodesFromCatalog(
        businessId: businessId,
        productIds: unresolved
            .map((i) => i.productId)
            .whereType<String>()
            .toSet(),
      );
      for (final item in unresolved) {
        final codes = catalogCodes[item.productId] ?? const ['kitchen_hot'];
        for (final code in codes) {
          itemsByArea.putIfAbsent(code, () => <OrderItem>[]).add(item);
        }
      }
    }

    return itemsByArea;
  }

  /// Resuelve áreas de impresión por producto desde el snapshot del catálogo
  /// offline: primero las N:M (`menu_item_print_areas`), si no el legacy
  /// `print_area_code`. Best-effort: mapa vacío si no hay snapshot.
  Future<Map<String, List<String>>> _printAreaCodesFromCatalog({
    required String? businessId,
    required Set<String> productIds,
  }) async {
    final result = <String, List<String>>{};
    if (businessId == null || businessId.isEmpty || productIds.isEmpty) {
      return result;
    }
    try {
      final snapshot = await OfflineCatalogService().loadSnapshot(businessId);
      if (snapshot == null) return result;
      for (final product in snapshot.products) {
        final pid = product['id']?.toString();
        if (pid == null || !productIds.contains(pid)) continue;

        final nmCodes = <String>[];
        final nmRaw = product['menu_item_print_areas'];
        if (nmRaw is List) {
          for (final entry in nmRaw) {
            if (entry is! Map) continue;
            final areaMap = entry['print_areas'];
            if (areaMap is! Map) continue;
            if (areaMap['is_active'] == false) continue;
            final code = areaMap['code']?.toString();
            if (code != null && code.isNotEmpty) nmCodes.add(code);
          }
        }
        if (nmCodes.isNotEmpty) {
          result[pid] = nmCodes;
          continue;
        }
        final legacy = product['print_area_code']?.toString().trim();
        if (legacy != null && legacy.isNotEmpty) {
          result[pid] = [legacy];
        }
      }
    } catch (e) {
      debugPrint('printAreaCodesFromCatalog: fallo leyendo snapshot: $e');
    }
    return result;
  }

  /// Datos de cabecera del ticket tal como los arma [_getOrderDisplayData].
  /// Solo para pruebas.
  @visibleForTesting
  Future<Map<String, dynamic>> debugOrderDisplayData(
    String orderId, {
    String? fallbackWaiterName,
  }) => _getOrderDisplayData(orderId, fallbackWaiterName: fallbackWaiterName);

  /// Obtener datos de la orden para mostrar en el ticket
  Future<Map<String, dynamic>> _getOrderDisplayData(
    String orderId, {
    String? fallbackTableName,
    String? fallbackWaiterName,
  }) async {
    try {
      final data = await _client
          .from('orders')
          .select('''
            *,
            table_sessions(
              people_count,
              customer_name,
              opened_by_employee_id,
              dining_tables(code, label),
              waiter:profiles!waiter_user_id(full_name),
              opener:profiles!opened_by(full_name)
            )
          ''')
          .eq('id', orderId)
          .maybeSingle();

      if (data == null) {
        throw Exception('Orden no encontrada');
      }

      final tableSession = data['table_sessions'] as Map<String, dynamic>?;
      final diningTable =
          tableSession?['dining_tables'] as Map<String, dynamic>?;

      // Cliente de la mesa (table_sessions.customer_name). El mesero lo
      // captura al abrir la mesa; se muestra en la comanda para que
      // cocina identifique el cliente.
      final customerName = (tableSession?['customer_name'] as String?)?.trim();

      // Resolver nombre de la mesa. Mesa virtual de venta rápida/manual: su
      // código es una identidad interna (`quick#2`, `manual-<id>`), así que va
      // la etiqueta. Mesas reales: el código, como siempre.
      String? resolvedTableName;
      final tableCode = diningTable?['code']?.toString().trim();
      final tableLabel = diningTable?['label']?.toString().trim();
      final virtualTableName = virtualSaleTableName(
        code: tableCode,
        label: tableLabel,
      );
      if (virtualTableName != null) {
        resolvedTableName = virtualTableName;
      } else if (tableCode != null && tableCode.isNotEmpty) {
        resolvedTableName = tableCode;
      } else if (tableLabel != null && tableLabel.isNotEmpty) {
        resolvedTableName = tableLabel;
      }

      // Resolver mesero. Llamamos la RPC `fn_order_opener_name` que
      // prioriza `table_sessions.opened_by_employee_id` (PIN multimesero)
      // sobre `opened_by` (auth user) y bypassa RLS — los SELECTs
      // embebidos arriba pueden fallar en lecturas de `profiles` para
      // cajeros con permisos restringidos. Si la RPC devuelve null,
      // caemos a los datos embebidos como segundo nivel y al fallback
      // del caller como tercero.
      //
      // Importante para multimesero: la regla del producto es "el ticket
      // siempre dice quién ABRIÓ la mesa, no quién está agregando items
      // ahora", para que precuenta/factura/comanda sean consistentes.
      String? resolvedWaiterName;
      try {
        final rpcResult = await _client.rpc(
          'fn_order_opener_name',
          params: {'p_order_id': orderId},
        );
        final rpcName = rpcResult?.toString().trim();
        if (rpcName != null && rpcName.isNotEmpty) {
          resolvedWaiterName = rpcName;
        }
      } catch (e) {
        debugPrint('[audit] fn_order_opener_name falló en printing: $e');
      }

      // Mesa abierta con PIN: el mesero es ese empleado. Los perfiles de
      // abajo son la CUENTA del equipo (compartida en multimesero), así que
      // sin la RPC se lee el empleado directo y, si tampoco, queda el
      // respaldo del caller (datos de la orden, nunca la sesión).
      final openerEmployeeId = tableSession?['opened_by_employee_id']
          ?.toString()
          .trim();
      if (resolvedWaiterName == null &&
          openerEmployeeId != null &&
          openerEmployeeId.isNotEmpty) {
        try {
          final employee = await _client
              .from('employees')
              .select('first_name, last_name')
              .eq('id', openerEmployeeId)
              .maybeSingle();
          final name = [
            employee?['first_name']?.toString().trim() ?? '',
            employee?['last_name']?.toString().trim() ?? '',
          ].where((part) => part.isNotEmpty).join(' ');
          if (name.isNotEmpty) resolvedWaiterName = name;
        } catch (e) {
          debugPrint('[audit] mesero $openerEmployeeId no resuelto: $e');
        }
      } else if (resolvedWaiterName == null) {
        final waiterUser = tableSession?['waiter'] as Map<String, dynamic>?;
        final openerUser = tableSession?['opener'] as Map<String, dynamic>?;
        final waiterFullName = waiterUser?['full_name']?.toString().trim();
        final openerFullName = openerUser?['full_name']?.toString().trim();
        if (openerFullName != null && openerFullName.isNotEmpty) {
          resolvedWaiterName = openerFullName;
        } else if (waiterFullName != null && waiterFullName.isNotEmpty) {
          resolvedWaiterName = waiterFullName;
        }
      }

      return {
        'orderNumber':
            data['order_number']?.toString() ??
            data['id'].toString().substring(0, 8).toUpperCase(),
        'tableName': resolvedTableName ?? fallbackTableName,
        'waiterName': resolvedWaiterName ?? fallbackWaiterName,
        'customerName': (customerName != null && customerName.isNotEmpty)
            ? customerName
            : null,
        'peopleCount': tableSession?['people_count'] ?? 1,
        'createdAt': data['created_at'] != null
            ? DateTime.tryParse(data['created_at'].toString())
            : DateTime.now(),
      };
    } catch (e) {
      debugPrint('Error al obtener datos de orden: $e');
      return {
        'orderNumber': '',
        'tableName': null,
        'waiterName': null,
        'customerName': null,
        'peopleCount': 1,
        'createdAt': DateTime.now().toIso8601String(),
      };
    }
  }

  /// Resuelve el nombre del cajero/usuario activo para imprimir en el
  /// header y footer de la comanda. Cascada: metadata.full_name →
  /// metadata.name → metadata.display_name. Si nada de eso existe,
  /// devolvemos null y el ticket omite el bloque CAJERO.
  ///
  /// NO usamos email como fallback: los tickets impresos son
  /// documentos físicos que pueden quedar a la vista del cliente,
  /// y exponer info sensible del personal (email corporativo) no
  /// corresponde. Si no hay nombre, mejor omitir la línea.
  String? _resolveCashierName() {
    try {
      final user = _client.auth.currentUser;
      if (user == null) return null;
      final metadata = user.userMetadata ?? const <String, dynamic>{};
      final raw =
          (metadata['full_name'] ??
                  metadata['name'] ??
                  metadata['display_name'] ??
                  '')
              .toString()
              .trim();
      return raw.isEmpty ? null : raw;
    } catch (_) {
      return null;
    }
  }

  /// Nombre del negocio para el encabezado del ticket, con cache en disco:
  /// cada lectura online lo persiste y sin internet (o con la red colgada)
  /// se usa el último valor. Antes devolvía null offline y el ticket salía
  /// sin nombre — o peor, el fetch colgaba la comanda entera.
  Future<String?> _getBusinessName(String businessId) async {
    final cacheKey = 'printing_business_name_$businessId';
    Future<String?> cached() async {
      try {
        final storage = await StorageService.getInstance();
        final value = await storage.read(cacheKey);
        return (value == null || value.isEmpty) ? null : value;
      } catch (_) {
        return null;
      }
    }

    if (!ConnectivityService().isConnected) return cached();
    try {
      final data = await _client
          .from('businesses')
          .select('business_name, branch_name')
          .eq('id', businessId)
          .maybeSingle()
          .timeout(const Duration(seconds: 8));

      final businessName = data?['business_name']?.toString().trim();
      final branchName = data?['branch_name']?.toString().trim();
      final resolved = (businessName != null && businessName.isNotEmpty)
          ? businessName
          : ((branchName != null && branchName.isNotEmpty) ? branchName : null);
      if (resolved != null) {
        try {
          final storage = await StorageService.getInstance();
          await storage.write(cacheKey, resolved);
        } catch (_) {}
      }
      return resolved;
    } catch (_) {
      return cached();
    }
  }

  /// Resuelve un area de impresión por código. Solo lookup — no crea
  /// areas automáticamente (el admin debe crearlas explícitamente en
  /// Ajustes → Impresoras → Áreas). Si no existe, lanza
  /// [UnknownPrintAreaCodeException] con el código ofensivo.
  Future<PrintArea> _ensureAreaForCode(
    String businessId,
    String areaCode,
  ) async {
    final existing = await _printingRepo.getPrintAreaByCode(
      businessId: businessId,
      code: areaCode,
    );
    if (existing != null) return existing;
    throw UnknownPrintAreaCodeException(areaCode);
  }

  Future<LocalKitchenSendResult> sendLocalOrderToKitchen({
    required String businessId,
    required CurrentOrderState localState,
    String tableName = 'LOCAL',
    String? waiterName,
    String? businessName,
    KitchenAreaPrinterChooser? choosePrinter,
    bool forceChoosePrinter = false,
  }) async {
    final order = localState.order;
    if (order == null) throw Exception('No hay orden local para imprimir');
    final draftItems = localState.items
        .where((item) => item.status == 'draft' || item.status == 'open')
        .toList(growable: false);
    if (draftItems.isEmpty) {
      throw Exception('No hay items locales pendientes de imprimir');
    }

    // Este camino NO consulta Supabase, incluso si el detector todavía cree
    // que hay internet. También sirve a una orden local creada antes del corte.
    final itemsByArea = await _groupItemsByPrintArea(
      draftItems,
      businessId: businessId,
      localOnly: true,
    );
    final settings = await BusinessSettingsOfflineCache().loadRow(businessId);
    final storage = await StorageService.getInstance();
    final resolvedBusinessName =
        businessName ??
        await storage.read('printing_business_name_$businessId');
    final receiptMode =
        settings?['receipt_item_display_mode'] ==
            PosSettingsRepository.receiptItemsSeparate
        ? PosSettingsRepository.receiptItemsSeparate
        : PosSettingsRepository.receiptItemsGrouped;
    final printerless = settings?['printerless_kitchen'] == true;
    final createdJobs = <String, String>{};
    final pendingAreas = <String>[];
    final uncertainAreas = <String>[];

    // La ronda queda en la cola ANTES del primer papel, reclamada por este
    // proceso (el replay no la toca mientras imprime). Antes se encolaba al
    // final: si la app moría a mitad, la comanda impresa no dejaba rastro y
    // el siguiente «Enviar» la reimprimía entera. Si el registro falla, no
    // se imprime.
    final roundId = const Uuid().v4();
    final claimId = await _offlinePos.beginLocalKitchenRound(
      businessId: businessId,
      roundId: roundId,
      orderId: order.id,
      origin: localState.origin,
      tableName: tableName,
      itemIdsByArea: {
        for (final entry in itemsByArea.entries)
          entry.key: entry.value.map((item) => item.id).toList(growable: false),
      },
      itemQuantities: {for (final item in draftItems) item.id: item.quantity},
    );
    // Sin la anotación, el área cuenta como no intentada (o incierta si ya
    // decía «imprimiendo»): nunca como entregada. False también si la
    // comanda dejó de ser de este envío (su reclamo venció y la tomó el
    // replay).
    Future<bool> recordArea(String areaCode, String result) =>
        _offlinePos.recordLocalKitchenArea(
          businessId: businessId,
          roundId: roundId,
          claimId: claimId,
          areaCode: areaCode,
          result: result,
        );

    // El envío se detiene si pierde la comanda: lo que falte lo imprime el
    // replay, que la tomó. Nunca imprimen los dos la misma área.
    var stopped = false;
    for (final entry in itemsByArea.entries) {
      final areaCode = entry.key;
      if (stopped) {
        pendingAreas.add(areaCode);
        continue;
      }
      if (printerless) {
        createdJobs[areaCode] = _createLocalDispatchId(areaCode);
        await recordArea(areaCode, OfflinePosService.kitchenAreaDelivered);
        continue;
      }
      try {
        final printers = await _printersForThisDevice(
          businessId: businessId,
          areaCode: areaCode,
          printers: await _readCachedOrderPrinters(
            businessId: businessId,
            areaCode: areaCode,
          ),
          chooser: choosePrinter,
          forceChoose: forceChoosePrinter,
        );
        if (printers.isEmpty) {
          pendingAreas.add(areaCode);
          await recordArea(areaCode, OfflinePosService.kitchenAreaPending);
          continue;
        }
        // Justo antes del papel: si la app muere ahora, el área queda
        // INCIERTA (pudo salir), nunca «no salió». Si la marca no quedó
        // guardada a nombre de este envío, NO sale papel: la cola vería el
        // área como no impresa y la volvería a mandar.
        if (!await recordArea(areaCode, OfflinePosService.kitchenAreaPrinting)) {
          debugPrint('[kitchen-local] $areaCode sin marca: se detiene el envío');
          stopped = true;
          pendingAreas.add(areaCode);
          continue;
        }
        final outcome = await _dispatchKitchenTicket(
          printers: printers,
          buildBytes: (printer) => PrintTicketService.generateKitchenTicket(
            order: order,
            items: entry.value,
            tableName: tableName,
            waiterName: waiterName,
            cashierName: _resolveCashierName(),
            customerName: localState.customerName,
            businessName: resolvedBusinessName,
            areaCode: areaCode,
            receiptItemDisplayMode: receiptMode,
            showDineInBanner: settings?['kitchen_banner_dine_in'] != false,
            showTakeoutBanner: settings?['kitchen_banner_takeout'] != false,
            paperWidth: printer.paperWidth,
          ).escPosCommands,
          areaCode: areaCode,
          fallbackData: {
            'title': 'COMANDA $tableName',
            'body': 'Orden local ${order.id}',
          },
          businessId: businessId,
          orderId: order.id,
          // Las rondas de una mesa son trabajos distintos. Un reintento de
          // estos mismos ítems conserva la clave; la siguiente ronda no.
          idempotencySuffix:
              'local-${(entry.value.map((i) => i.id).toList()..sort()).join(",")}',
          localOnly: true,
        );
        // Solo registrar entrega después del éxito, nunca antes del await.
        createdJobs[areaCode] = _createLocalDispatchId(areaCode);
        await recordArea(
          areaCode,
          outcome == KitchenPrintOutcome.escalatedToCloud
              ? OfflinePosService.kitchenAreaQueued
              : OfflinePosService.kitchenAreaDelivered,
        );
      } on PrintDeliveryUncertainException catch (e) {
        debugPrint('[kitchen-local] $areaCode incierta: $e');
        uncertainAreas.add(areaCode);
        await recordArea(areaCode, OfflinePosService.kitchenAreaUncertain);
      } catch (e) {
        debugPrint('[kitchen-local] $areaCode pendiente: $e');
        pendingAreas.add(areaCode);
        await recordArea(areaCode, OfflinePosService.kitchenAreaPending);
      }
    }

    // El fallo de una impresora no descarta la comanda ni las áreas que sí
    // salieron. El replay conserva las pendientes, excluye las entregadas y
    // deja las inciertas para que alguien revise.
    final failedAreas = [...pendingAreas, ...uncertainAreas];
    if (failedAreas.isNotEmpty) {
      try {
        await PendingKitchenPrints.instance.record(
          businessId: businessId,
          roundId: roundId,
          orderId: order.id,
          tableName: tableName,
          itemIdsByArea: {
            for (final areaCode in failedAreas)
              areaCode: itemsByArea[areaCode]!
                  .map((item) => item.id)
                  .toList(growable: false),
          },
          uncertainAreas: uncertainAreas.toSet(),
        );
      } catch (error) {
        // El aviso es auxiliar: la acción de cocina conserva los IDs por área.
        debugPrint('[kitchen-local] no se guardó el aviso: $error');
      }
    }
    // Suelta el reclamo: la confirmación sube en el acto. Si esto falla, el
    // reclamo vence solo y el replay usa lo anotado por área.
    try {
      await _offlinePos.finishLocalKitchenRound(
        businessId: businessId,
        roundId: roundId,
        claimId: claimId,
      );
    } catch (e) {
      debugPrint('[kitchen-local] no se cerró la ronda $roundId: $e');
    }
    return LocalKitchenSendResult(
      dispatchIds: createdJobs,
      pendingAreas: pendingAreas,
      uncertainAreas: uncertainAreas,
    );
  }

  /// Reimprimir orden en un área específica
  /// Reimprimir items específicos
  Future<void> reprintItems({
    required String orderId,
    required String businessId,
    required List<OrderItem> items,
    Set<String>? onlyAreaCodes,
    bool requirePrinter = false,
  }) async {
    try {
      final order = await _salesRepo.getOrder(orderId);
      if (order == null) throw Exception('Orden no encontrada');

      final businessName = await _getBusinessName(businessId);
      final receiptItemDisplayMode = await PosSettingsRepository(
        _client,
      ).getReceiptItemDisplayMode(businessId);
      final kitchenBanners = await PosSettingsRepository(
        _client,
      ).getKitchenBanners(businessId);
      final orderData = await _getOrderDisplayData(orderId);
      final itemsByArea = await _groupItemsByPrintArea(
        items,
        businessId: businessId,
      );
      // Duplicado deliberado: sello único para que las colas de reintento no
      // lo dedupliquen contra la comanda original (ver `ticketKey`).
      final reprintTag = 'reprint-${DateTime.now().microsecondsSinceEpoch}';
      var dispatchedAreas = 0;

      for (final entry in itemsByArea.entries) {
        final areaCode = entry.key;
        if (onlyAreaCodes != null && !onlyAreaCodes.contains(areaCode)) {
          continue;
        }
        final areaItems = entry.value;

        final area = await _ensureAreaForCode(businessId, areaCode);
        final printers = await _printersForThisDevice(
          businessId: businessId,
          areaCode: areaCode,
          printers: await _getOrderPrintersWithOfflineFallback(
            businessId: businessId,
            areaId: area.id,
            areaCode: areaCode,
          ),
        );

        if (printers.isEmpty) {
          if (requirePrinter) {
            throw StateError('No hay impresora para $areaCode.');
          }
          continue;
        }

        List<int> buildKitchenBytes(PrinterConfig printer) =>
            PrintTicketService.generateKitchenTicket(
              order: order,
              items: areaItems,
              tableName: orderData['tableName']?.toString() ?? 'N/A',
              waiterName: orderData['waiterName']?.toString(),
              cashierName: _resolveCashierName(),
              customerName: orderData['customerName']?.toString(),
              businessName: businessName,
              areaCode: areaCode,
              isReprint: true,
              receiptItemDisplayMode: receiptItemDisplayMode,
              showDineInBanner: kitchenBanners.dineIn,
              showTakeoutBanner: kitchenBanners.takeout,
              paperWidth: printer.paperWidth,
            ).escPosCommands;

        await _dispatchKitchenTicket(
          printers: printers,
          buildBytes: buildKitchenBytes,
          areaCode: areaCode,
          fallbackData: {
            'title': 'REIMPRESIÓN ${orderData['tableName'] ?? 'COCINA'}',
            'body': 'Orden ${orderData['orderNumber'] ?? ''}',
          },
          businessId: businessId,
          orderId: orderId,
          idempotencySuffix: reprintTag,
        );
        dispatchedAreas++;
      }
      if (requirePrinter && dispatchedAreas == 0) {
        throw StateError('El área pendiente ya no corresponde a estos ítems.');
      }
    } on ItemsWithoutPrintAreaException {
      rethrow;
    } on UnknownPrintAreaCodeException {
      rethrow;
    } catch (e) {
      throw Exception('Error al reimprimir items: $e');
    }
  }

  /// Avisa a la estación (bar o cocina) que un producto se quitó de la
  /// cuenta: imprime el mismo comprobante en versión "CANCELAR ESTE
  /// PRODUCTO", en las impresoras del área a la que salió ese producto.
  ///
  /// POR QUÉ EXISTE: la comanda ya está en la mano del bar. Borrar el
  /// producto lo saca de la pantalla del KDS, pero el papel sigue ahí y
  /// nadie les avisa: siguen preparando algo que ya no está en la cuenta.
  /// Es lo que hacen Toast y Micros al anular un ítem ya enviado.
  ///
  /// NO lanza: el producto YA se quitó. Devuelve las áreas donde salió.
  Future<List<String>> printRemovalNotice({
    required String orderId,
    required String businessId,
    required OrderItem item,
    required double quantity,
    required String reasonLabel,
    String? note,
    required bool isWaste,
    String? operatorName,
    String? approverName,
    bool approvedWithPin = false,
  }) async {
    final avisadas = <String>[];
    try {
      final businessName = await _getBusinessName(businessId);
      final orderData = await _getOrderDisplayData(orderId);
      final itemsByArea = await _groupItemsByPrintArea([
        item,
      ], businessId: businessId);
      // Sello propio: con la clave de la comanda original, las colas de
      // reintento lo descartarían por duplicado y el bar nunca se entera.
      final tag = 'removal-${DateTime.now().microsecondsSinceEpoch}';

      for (final entry in itemsByArea.entries) {
        final areaCode = entry.key;
        final area = await _ensureAreaForCode(businessId, areaCode);
        final printers = await _printersForThisDevice(
          businessId: businessId,
          areaCode: areaCode,
          printers: await _getOrderPrintersWithOfflineFallback(
            businessId: businessId,
            areaId: area.id,
            areaCode: areaCode,
          ),
        );
        if (printers.isEmpty) continue;

        List<int> buildBytes(PrinterConfig printer) =>
            RemovalVoucherTicket.generate(
              businessName: businessName ?? 'MangoPOS',
              productName: item.productName,
              quantity: quantity,
              decision: OrderItemRemovalDecision(
                reason: OrderItemRemovalReason(
                  code: 'notice',
                  label: reasonLabel,
                  isWaste: isWaste,
                ),
                isWaste: isWaste,
                note: note,
              ),
              tableName: orderData['tableName']?.toString(),
              orderNumber: orderData['orderNumber']?.toString(),
              operatorName: operatorName,
              approverName: approverName,
              approvedWithPin: approvedWithPin,
              paperWidth: printer.paperWidth,
              forStation: true,
            ).escPosCommands;

        await _dispatchKitchenTicket(
          printers: printers,
          buildBytes: buildBytes,
          areaCode: areaCode,
          fallbackData: {
            'title': 'CANCELAR ${item.productName}',
            'body': 'Orden ${orderData['orderNumber'] ?? ''}',
          },
          businessId: businessId,
          orderId: orderId,
          idempotencySuffix: tag,
        );
        avisadas.add(areaCode);
      }
    } catch (e) {
      // El producto ya se quitó: un fallo acá no puede tumbar nada.
      debugPrint('[removals] no se pudo avisar a la estación: $e');
    }
    return avisadas;
  }

  Future<String> reprintOrderInArea({
    required String orderId,
    required String businessId,
    required String areaCode,
  }) async {
    await reprintItems(
      orderId: orderId,
      businessId: businessId,
      items: await _salesRepo.getOrderItems(orderId, includeModifiers: true),
      onlyAreaCodes: {areaCode},
      requirePrinter: true,
    );
    return _createLocalDispatchId(areaCode);
  }

  Future<void> retryPendingKitchenPrint({
    required String businessId,
    required String pendingId,
  }) async {
    final entries = await PendingKitchenPrints.instance.list(businessId);
    final pending = entries.where((entry) => entry.id == pendingId).firstOrNull;
    if (pending == null) throw StateError('La comanda ya no está pendiente.');
    if (pending.itemIds.isEmpty) {
      throw StateError(
        'Faltan los IDs de la ronda; revisa la comanda manualmente.',
      );
    }
    final unsettled = await _offlinePos.unsettledActions(businessId);
    final round = unsettled
        .where((action) => action['id'] == pending.roundId)
        .firstOrNull;
    if (round != null && round['kitchen_uncertain'] == true) {
      // Comanda local INCIERTA: alguien revisó y no salió. La reimprime y la
      // confirma el replay de esa misma ronda (sube en el acto).
      await _offlinePos.resolveUncertainKitchenRound(
        businessId: businessId,
        roundId: pending.roundId,
        printed: false,
      );
      return;
    }
    if (round != null) {
      throw StateError('Sincroniza esta ronda antes de reimprimirla.');
    }
    final orderId = pending.orderId.startsWith('local-order-')
        ? await _offlinePos.mappedRemoteOrderId(
            businessId: businessId,
            localOrderId: pending.orderId,
          )
        : pending.orderId;
    if (orderId == null || orderId.isEmpty) {
      throw StateError('La orden aún no está sincronizada.');
    }
    final ids = await _offlinePos.resolveKitchenPrintItemIds(
      businessId: businessId,
      itemIds: pending.itemIds,
    );
    final allItems = await _salesRepo.getOrderItems(
      orderId,
      includeModifiers: true,
    );
    final selected = allItems
        .where((item) => ids.contains(item.id))
        .toList(growable: false);
    if (selected.length != ids.toSet().length) {
      throw StateError(
        'La ronda cambió; revisa los productos antes de imprimir.',
      );
    }
    await reprintItems(
      orderId: orderId,
      businessId: businessId,
      items: selected,
      onlyAreaCodes: {pending.areaCode},
      requirePrinter: true,
    );
    await PendingKitchenPrints.instance.dismiss(
      businessId: businessId,
      id: pendingId,
    );
  }

  String _createLocalDispatchId(String areaCode) {
    return 'LAN-$areaCode-${DateTime.now().microsecondsSinceEpoch}';
  }

  Future<ReadyPrintReport> printReadyOrderTicket({
    required String orderId,
    required String businessId,
    required List<String> itemIds,
    // Impresión a petición explícita del usuario (modal del KDS al completar
    // la comanda círculo a círculo): si el área no tiene impresora con
    // "Imprimir al marcar listo" activo, cae a sus impresoras normales de
    // comanda en vez de saltarse el área. El despacho automático ("Marcar
    // todo listo") NO usa este fallback — ahí manda la configuración.
    bool fallbackToAreaPrinters = false,
  }) async {
    try {
      final order = await _salesRepo.getOrder(orderId);
      if (order == null) throw Exception('Orden no encontrada');

      final items = await _salesRepo.getOrderItems(
        orderId,
        includeModifiers: true,
      );
      final readyItems = items
          .where((item) => itemIds.contains(item.id))
          .toList(growable: false);
      if (readyItems.isEmpty) return ReadyPrintReport.empty;

      final orderData = await _getOrderDisplayData(orderId);
      final businessName = await _getBusinessName(businessId);
      final receiptItemDisplayMode = await PosSettingsRepository(
        _client,
      ).getReceiptItemDisplayMode(businessId);
      final kitchenBanners = await PosSettingsRepository(
        _client,
      ).getKitchenBanners(businessId);
      final itemsByArea = await _groupItemsByPrintArea(
        readyItems,
        businessId: businessId,
      );
      // El ticket de LISTO es un papel DISTINTO de la comanda de esa misma
      // orden+área+impresora. Sin sello propio compartía la clave de
      // idempotencia con ella y las colas de reintento lo descartaban.
      final readyTag = 'ready-${DateTime.now().microsecondsSinceEpoch}';

      var areasPrinted = 0;
      final areasWithoutReadyPrinter = <String>[];

      for (final entry in itemsByArea.entries) {
        final areaCode = entry.key;
        final areaItems = entry.value;
        final area = await _ensureAreaForCode(businessId, areaCode);
        var printers = await _getReadyPrintersWithOfflineFallback(
          businessId: businessId,
          areaId: area.id,
          areaCode: areaCode,
        );
        if (printers.isEmpty && fallbackToAreaPrinters) {
          try {
            printers = await _printingRepo.getPrintersForArea(area.id);
          } catch (_) {
            // Se reporta abajo como área sin impresora.
          }
        }
        if (printers.isEmpty) {
          // El área no tiene impresora con "Imprimir al marcar listo" activo
          // (ni impresora normal, si se pidió el fallback).
          areasWithoutReadyPrinter.add(areaCode);
          continue;
        }

        List<int> buildKitchenBytes(PrinterConfig printer) =>
            PrintTicketService.generateKitchenTicket(
              order: order,
              items: areaItems,
              tableName: orderData['tableName']?.toString() ?? 'N/A',
              waiterName: orderData['waiterName']?.toString(),
              cashierName: _resolveCashierName(),
              customerName: orderData['customerName']?.toString(),
              businessName: businessName,
              areaCode: areaCode,
              isReprint: true,
              receiptItemDisplayMode: receiptItemDisplayMode,
              showDineInBanner: kitchenBanners.dineIn,
              showTakeoutBanner: kitchenBanners.takeout,
              paperWidth: printer.paperWidth,
            ).escPosCommands;

        await _dispatchKitchenTicket(
          printers: printers,
          buildBytes: buildKitchenBytes,
          areaCode: areaCode,
          idempotencySuffix: readyTag,
          fallbackData: {
            'title': 'LISTO ${orderData['tableName'] ?? 'COCINA'}',
            'body':
                'Orden ${orderData['orderNumber'] ?? ''}\n'
                'Mesa: ${orderData['tableName'] ?? 'N/A'}\n'
                'Estado: LISTO',
          },
          businessId: businessId,
          orderId: orderId,
        );
        areasPrinted++;
      }

      return ReadyPrintReport(
        areasPrinted: areasPrinted,
        areasWithoutReadyPrinter: areasWithoutReadyPrinter,
      );
    } on ItemsWithoutPrintAreaException {
      rethrow;
    } on UnknownPrintAreaCodeException {
      rethrow;
    } catch (e) {
      throw Exception('Error al imprimir comandas de listos: $e');
    }
  }

  /// Reimprime la COMANDA de una tarjeta del KDS (los ítems dados) en las
  /// impresoras NORMALES de comanda de cada área, con la marca REIMPRESIÓN.
  /// A diferencia de [printReadyOrderTicket] (ticket de "listo"), esto
  /// re-saca la comanda de cocina tal cual — para cuando el papel se perdió
  /// o hay dudas de qué llevaba, sin re-enviar la orden (que crearía otra
  /// ronda). Funciona también con ítems ya despachados/pagados (reimpresión
  /// desde "Completados hoy"). Devuelve el mismo reporte: áreas impresas +
  /// áreas sin impresora asignada.
  Future<ReadyPrintReport> reprintComandaTicket({
    required String orderId,
    required String businessId,
    required List<String> itemIds,
    // Área de la TARJETA que se está reimprimiendo (el KDS separa una tarjeta
    // por estación). Si viene y el agrupado la contiene, la reimpresión sale
    // SOLO por esa área — reimprimir la comanda del Bar no debe re-sacar el
    // papel de Cocina. Null (p. ej. desde "Completados hoy", que agrupa la
    // orden completa) = todas las áreas de los ítems.
    String? onlyAreaCode,
    // En false el ticket sale como comanda ORIGINAL, sin el sello de
    // REIMPRESION. Lo usa la cola de pedidos de canales externos (Pincer): sus
    // ítems ya entraron a cocina en la ingesta, y `sendOrderToKitchen` solo
    // mira los que están en 'draft', así que la primera impresión tiene que
    // salir por este camino. Para quien reimprime desde el KDS sigue en true.
    bool asReprint = true,
    // Clave de idempotencia. La reimpresión manual usa una por microsegundo
    // (es un duplicado deliberado); la cola externa pasa una por pedido+intento,
    // para que dos tablets no saquen el mismo papel y un reintento SÍ pueda
    // volver a encolarse.
    String? idempotencyTag,
  }) async {
    try {
      final order = await _salesRepo.getOrder(orderId);
      if (order == null) throw Exception('Orden no encontrada');

      final items = await _salesRepo.getOrderItems(
        orderId,
        includeModifiers: true,
      );
      final targetItems = items
          .where((item) => itemIds.contains(item.id))
          .toList(growable: false);
      if (targetItems.isEmpty) return ReadyPrintReport.empty;

      final orderData = await _getOrderDisplayData(orderId);
      final businessName = await _getBusinessName(businessId);
      final receiptItemDisplayMode = await PosSettingsRepository(
        _client,
      ).getReceiptItemDisplayMode(businessId);
      final kitchenBanners = await PosSettingsRepository(
        _client,
      ).getKitchenBanners(businessId);
      var itemsByArea = await _groupItemsByPrintArea(
        targetItems,
        businessId: businessId,
      );
      // Fail-open: si el área pedida no aparece en el agrupado (resolución
      // N:M distinta a la del tablero), se reimprime en todas antes que en
      // ninguna.
      if (onlyAreaCode != null && itemsByArea.containsKey(onlyAreaCode)) {
        itemsByArea = {onlyAreaCode: itemsByArea[onlyAreaCode]!};
      }
      // La reimpresión es un duplicado DELIBERADO de la comanda: necesita su
      // propia clave de idempotencia. Con la de la comanda original, tanto el
      // cloud queue (unique por business+idempotency_key donde status <>
      // 'cancelled', ver mig 20260513_0008) como la cola BT la descartaban
      // contra el job viejo —normalmente ya 'done'— y no salía papel, pero el
      // dispatch reportaba éxito y el KDS decía "Comanda reimpresa".
      final reprintTag =
          idempotencyTag ?? 'reprint-${DateTime.now().microsecondsSinceEpoch}';

      var areasPrinted = 0;
      final areasWithoutPrinter = <String>[];
      final areasEscalated = <String>[];

      for (final entry in itemsByArea.entries) {
        final areaCode = entry.key;
        final areaItems = entry.value;
        // Un área con problema (código sin fila en print_areas, impresora
        // inalcanzable) NO debe tumbar la reimpresión de las demás áreas:
        // se reporta y se sigue con la siguiente.
        try {
          final area = await _ensureAreaForCode(businessId, areaCode);
          final printers = await _printersForThisDevice(
            businessId: businessId,
            areaCode: areaCode,
            printers: await _getOrderPrintersWithOfflineFallback(
              businessId: businessId,
              areaId: area.id,
              areaCode: areaCode,
            ),
          );
          if (printers.isEmpty) {
            areasWithoutPrinter.add(areaCode);
            continue;
          }

          List<int> buildKitchenBytes(PrinterConfig printer) =>
              PrintTicketService.generateKitchenTicket(
                order: order,
                items: areaItems,
                tableName: orderData['tableName']?.toString() ?? 'N/A',
                waiterName: orderData['waiterName']?.toString(),
                cashierName: _resolveCashierName(),
                customerName: orderData['customerName']?.toString(),
                businessName: businessName,
                areaCode: areaCode,
                isReprint: asReprint,
                receiptItemDisplayMode: receiptItemDisplayMode,
                showDineInBanner: kitchenBanners.dineIn,
                showTakeoutBanner: kitchenBanners.takeout,
                paperWidth: printer.paperWidth,
              ).escPosCommands;

          final outcome = await _dispatchKitchenTicket(
            printers: printers,
            buildBytes: buildKitchenBytes,
            areaCode: areaCode,
            fallbackData: {
              'title': asReprint
                  ? 'REIMPRESION ${orderData['tableName'] ?? 'COCINA'}'
                  : (orderData['tableName']?.toString() ?? 'COCINA'),
              'body':
                  'Orden ${orderData['orderNumber'] ?? ''}\n'
                  'Mesa: ${orderData['tableName'] ?? 'N/A'}'
                  '${asReprint ? '\nREIMPRESION de comanda' : ''}',
            },
            businessId: businessId,
            orderId: orderId,
            idempotencySuffix: reprintTag,
          );
          // Escalado ≠ impreso. Quien reimprime está parado frente a la
          // impresora esperando el papel: si ninguna respondió directo y el
          // ticket quedó en la cola, hay que decirlo en vez de cantar éxito.
          if (outcome == KitchenPrintOutcome.escalatedToCloud) {
            areasEscalated.add(areaCode);
          } else {
            areasPrinted++;
          }
        } catch (e) {
          debugPrint('⚠️ Reimpresión de comanda falló en área $areaCode: $e');
          areasWithoutPrinter.add(areaCode);
        }
      }

      return ReadyPrintReport(
        areasPrinted: areasPrinted,
        areasWithoutReadyPrinter: areasWithoutPrinter,
        areasEscalatedToQueue: areasEscalated,
      );
    } on ItemsWithoutPrintAreaException {
      rethrow;
    } on UnknownPrintAreaCodeException {
      rethrow;
    } catch (e) {
      throw Exception('Error al reimprimir la comanda: $e');
    }
  }

  /// Precarga el cache de impresoras de TODAS las print_areas del business.
  /// Pensado para llamarse al login/online-startup: garantiza que, si el
  /// cajero pierde la red después, [sendLocalOrderToKitchen] encuentre
  /// impresoras cacheadas para cada área sin importar si ya había impreso
  /// a ese área antes desde este device.
  ///
  /// Fail-safe: si la red falla a mitad del prewarm, las áreas ya
  /// procesadas quedan cacheadas y las restantes se intentarán en el
  /// próximo prewarm. No lanza — devuelve la lista de areaCodes que
  /// quedaron cacheados con éxito para que el caller pueda log/notify.
  /// Con [failOnError], la preparación explícita recibe el fallo agregado.
  Future<List<String>> prewarmPrinterCache({
    required String businessId,
    bool failOnError = false,
  }) async {
    final cached = <String>[];
    var failed = false;
    try {
      final areas = await _printingRepo.getPrintAreas(businessId);
      for (final area in areas) {
        try {
          final orderPrinters = await _printingRepo.getOrderPrintersForArea(
            area.id,
          );
          await _cacheOrderPrinters(
            businessId: businessId,
            areaCode: area.code,
            printers: orderPrinters,
          );
          final readyPrinters = await _printingRepo.getReadyPrintersForArea(
            area.id,
          );
          await _cacheReadyPrinters(
            businessId: businessId,
            areaCode: area.code,
            printers: readyPrinters,
          );
          cached.add(area.code);
        } catch (e) {
          failed = true;
          debugPrint(
            '⚠️ prewarmPrinterCache: falló para área ${area.code}: $e',
          );
        }
      }
    } catch (e) {
      failed = true;
      debugPrint('⚠️ prewarmPrinterCache: no se pudo listar áreas: $e');
    }
    if (failOnError && failed) {
      throw StateError('No se descargaron todas las impresoras.');
    }
    return cached;
  }

  /// Impresoras de comanda que usa ESTE dispositivo en un área con 2+
  /// (ver [KitchenAreaPrinterPreference.resolve]). Sin elección: todas, como
  /// antes. Nunca deja un área sin impresora por esto — cualquier fallo
  /// devuelve la lista completa.
  Future<List<PrinterConfig>> _printersForThisDevice({
    required String businessId,
    required String areaCode,
    required List<PrinterConfig> printers,
    String? areaName,
    KitchenAreaPrinterChooser? chooser,
    bool forceChoose = false,
  }) async {
    if (printers.length < 2) return printers;
    try {
      return await KitchenAreaPrinterPreference.resolve(
        deviceId: await DeviceIdentity.getOrCreateId(businessId),
        areaCode: areaCode,
        areaLabel: (areaName?.trim().isNotEmpty ?? false)
            ? areaName!.trim()
            : areaCode.replaceAll('_', ' ').toUpperCase(),
        printers: printers,
        chooser: chooser,
        forceChoose: forceChoose,
      );
    } catch (e) {
      debugPrint('[kitchen] elección por dispositivo de $areaCode falló: $e');
      return printers;
    }
  }

  /// Venta rápida: no tiene «Enviar Pedido» (la comanda sale sola al
  /// cobrar), así que nunca preguntaba en qué impresora imprime este equipo
  /// un área con 2+ y la comanda salía en TODAS (revisión 20-oct). Antes de
  /// cobrar se pregunta UNA vez por área sin elección fijada, igual que
  /// «Enviar Pedido» en las mesas; la comanda del cobro usa esa elección.
  /// Nunca lanza: si algo falla, la comanda sale como antes.
  Future<void> ensureKitchenPrintersChosen({
    required String businessId,
    required List<OrderItem> items,
    required KitchenAreaPrinterChooser chooser,
  }) async {
    try {
      final toPrint = items
          .where((i) => i.status != 'void' && i.status != 'paid')
          .toList(growable: false);
      if (toPrint.isEmpty) return;
      final byArea = await _groupItemsByPrintArea(
        toPrint,
        businessId: businessId,
        localOnly: true,
      );
      for (final areaCode in byArea.keys) {
        final printers = await _readCachedOrderPrinters(
          businessId: businessId,
          areaCode: areaCode,
        );
        if (printers.length < 2) continue;
        await _printersForThisDevice(
          businessId: businessId,
          areaCode: areaCode,
          printers: printers,
          chooser: chooser,
        );
      }
    } catch (e) {
      debugPrint('[kitchen] elección de impresora antes de cobrar: $e');
    }
  }

  Future<List<PrinterConfig>> _getOrderPrintersWithOfflineFallback({
    required String businessId,
    required String areaId,
    required String areaCode,
  }) async {
    try {
      final printers = await _printingRepo.getOrderPrintersForArea(areaId);
      await _cacheOrderPrinters(
        businessId: businessId,
        areaCode: areaCode,
        printers: printers,
      );
      return printers;
    } catch (e) {
      debugPrint('⚠️ Usando cache local de impresoras para $areaCode: $e');
      return _readCachedOrderPrinters(
        businessId: businessId,
        areaCode: areaCode,
      );
    }
  }

  Future<void> _cacheOrderPrinters({
    required String businessId,
    required String areaCode,
    required List<PrinterConfig> printers,
  }) async {
    final storage = await StorageService.getInstance();
    await storage.writeList(
      'printing_cached_printers_${businessId}_$areaCode',
      printers.map((printer) => printer.toMap()).toList(growable: false),
    );
  }

  Future<List<PrinterConfig>> _getReadyPrintersWithOfflineFallback({
    required String businessId,
    required String areaId,
    required String areaCode,
  }) async {
    try {
      final printers = await _printingRepo.getReadyPrintersForArea(areaId);
      await _cacheReadyPrinters(
        businessId: businessId,
        areaCode: areaCode,
        printers: printers,
      );
      return printers;
    } catch (e) {
      debugPrint(
        '⚠️ Usando cache local de impresoras READY para $areaCode: $e',
      );
      return _readCachedReadyPrinters(
        businessId: businessId,
        areaCode: areaCode,
      );
    }
  }

  Future<List<PrinterConfig>> _readCachedOrderPrinters({
    required String businessId,
    required String areaCode,
  }) async {
    final storage = await StorageService.getInstance();
    final cached = await storage.readList(
      'printing_cached_printers_${businessId}_$areaCode',
    );
    if (cached == null) return const [];
    return cached
        .map(
          (row) => PrinterConfig.fromMap(Map<String, dynamic>.from(row as Map)),
        )
        .toList(growable: false);
  }

  Future<void> _cacheReadyPrinters({
    required String businessId,
    required String areaCode,
    required List<PrinterConfig> printers,
  }) async {
    final storage = await StorageService.getInstance();
    await storage.writeList(
      'printing_cached_ready_printers_${businessId}_$areaCode',
      printers.map((printer) => printer.toMap()).toList(growable: false),
    );
  }

  Future<List<PrinterConfig>> _readCachedReadyPrinters({
    required String businessId,
    required String areaCode,
  }) async {
    final storage = await StorageService.getInstance();
    final cached = await storage.readList(
      'printing_cached_ready_printers_${businessId}_$areaCode',
    );
    if (cached == null) return const [];
    return cached
        .map(
          (row) => PrinterConfig.fromMap(Map<String, dynamic>.from(row as Map)),
        )
        .toList(growable: false);
  }

  /// Obtener resumen de impresión de una orden
  Future<Map<String, dynamic>> getOrderPrintSummary(String orderId) async {
    try {
      final items = await _salesRepo.getOrderItems(orderId);
      final itemsByArea = await _groupItemsByPrintArea(items);

      final summary = <String, dynamic>{};

      for (final entry in itemsByArea.entries) {
        summary[entry.key] = {
          'itemCount': entry.value.length,
          'items': entry.value.map((i) => i.productName).toList(),
        };
      }

      return summary;
    } on ItemsWithoutPrintAreaException {
      rethrow;
    } on UnknownPrintAreaCodeException {
      rethrow;
    } catch (e) {
      throw Exception('Error al obtener resumen: $e');
    }
  }
}
