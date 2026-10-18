import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../data/models/table_status.dart';
import '../../../data/models/dining_table.dart';
import '../../../data/models/zone.dart';
import '../../../data/repositories/zones_repository.dart';
import '../../../data/utils/business_id_resolver.dart';
import '../../../core/offline/offline_pos_service.dart';
import '../../../core/offline/hub/hub_client.dart';
import '../../../core/offline/hub/hub_config.dart';
import '../../../core/offline/hub/hub_event_stream.dart';
import '../../../core/offline/hub/hub_mode_controller.dart';
import '../../../core/utils/sorting_utils.dart';
import '../logic/hub_order_closure_guard.dart';
import '../logic/hub_zone_refresh_scope.dart';
import '../state/by_zone_state.dart';

final zonesRepoProvider = Provider(
  (ref) => ZonesRepository(Supabase.instance.client),
);

final byZoneVmProvider = NotifierProvider<ByZoneViewModel, ByZoneState>(
  ByZoneViewModel.new,
);

typedef _DraftsByTable =
    Map<
      String,
      ({
        String tableId,
        int itemsCount,
        double total,
        int pendingItems,
        double pendingTotal,
      })
    >;
typedef _HubTablesByTable = Map<String, Map<String, dynamic>>;

/// Un snapshot fresco de Supabase sin sesión desmiente una orden con ID del
/// servidor que el Hub todavía proyecta: esa op es stale tras el autocierre.
/// Las órdenes locales sí se conservan, porque aún no existen en Supabase.
bool shouldOverlayHubTable(
  TableStatus row,
  Map<String, dynamic> hubTable, {
  required bool freshServerStatus,
  Set<String> confirmedClosedOrderIds = const {},
  Set<String> unsettledOrderIds = const {},
}) {
  if (row.sessionId != null) return false;
  if (!freshServerStatus) return true;
  final orderId = hubTable['order_id']?.toString() ?? '';
  if (unsettledOrderIds.contains(orderId)) return true;
  if (confirmedClosedOrderIds.contains(orderId)) return false;
  return orderId.startsWith('local-order-') ||
      ((hubTable['items_count'] as num?)?.toInt() ?? 0) > 0 ||
      ((hubTable['items'] as List?)?.isNotEmpty ?? false);
}

class ByZoneViewModel extends Notifier<ByZoneState> {
  static final RegExp _serverOrderId = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );
  late final SupabaseClient sb;
  RealtimeChannel? _rt;
  String? _rtBusinessId;
  Timer? _realtimeDebounceTimer;
  bool _realtimeFlushInProgress = false;
  bool _reloadAllPending = false;
  final Set<String> _dirtyZoneIds = <String>{};
  final Set<String> _dirtyOrderIds = <String>{};
  final Map<String, String> _tableToZoneIndex = <String, String>{};
  final Map<String, String> _sessionToZoneIndex = <String, String>{};
  final Map<String, String> _hubOrderToTableIndex = <String, String>{};
  final Map<String, String> _hubClosureConflictsByTable = <String, String>{};
  final OfflinePosService _offlinePos = OfflinePosService();

  // PERF: consulta business-wide (todas las zonas en 1 viaje) en vuelo.
  // Los grids la consultan vía [isBusinessStatusFetchInFlight] para no
  // disparar su consulta por zona duplicada al montar.
  Future<Map<String, List<TableStatus>>?>? _businessStatusFetch;
  bool get isBusinessStatusFetchInFlight => _businessStatusFetch != null;

  // H4 m2c: feed en vivo del Hub (modo cliente). Reemplaza el Realtime de
  // Supabase dentro de la LAN: cada op del Hub dispara un reload debounced del
  // grid para que la mesa del mesero aparezca al instante (no en 30s).
  HubEventStream? _hubEvents;
  StreamSubscription<Map<String, dynamic>>? _hubEventsSub;
  String? _hubEventsUrl;
  String? _hubEventsBusinessId;
  Timer? _hubEventDebounce;
  final Set<String> _hubDirtyZoneIds = <String>{};
  bool _hubReloadAllPending = false;
  bool _hubFlushInProgress = false;

  // Throttle del barrido de mesas fantasma: la vista llama load() cada ~30s,
  // pero no queremos disparar el RPC tan seguido.
  DateTime? _lastSweepAt;
  static const _sweepThrottle = Duration(minutes: 3);

  static const _realtimeDebounce = Duration(milliseconds: 450);

  @override
  ByZoneState build() {
    sb = Supabase.instance.client;
    ref.onDispose(() {
      _rt?.unsubscribe();
      _rt = null;
      _rtBusinessId = null;
      _realtimeDebounceTimer?.cancel();
      _realtimeDebounceTimer = null;
      _disconnectHubEvents();
      _dirtyZoneIds.clear();
      _dirtyOrderIds.clear();
      _tableToZoneIndex.clear();
      _sessionToZoneIndex.clear();
      _hubOrderToTableIndex.clear();
    });

    return const ByZoneState();
  }

  Future<void> load(String businessId) async {
    state = state.copyWith(loading: true, error: null);

    try {
      final bizId = await resolveBusinessIdOrNull(sb, businessId);
      if (bizId == null) {
        state = state.copyWith(
          loading: false,
          error:
              'No se pudo resolver el negocio del usuario (businessId=auto).',
        );
        return;
      }
      if (state.businessId != null && state.businessId != bizId) {
        _hubOrderToTableIndex.clear();
        _hubClosureConflictsByTable.clear();
      }

      final repo = ref.read(zonesRepoProvider);

      // PERF: zonas + estado de TODAS las mesas del negocio viajan en
      // PARALELO (antes: zonas primero y luego 1 consulta por zona
      // disparada al montar cada grid → 2 viajes en serie hasta ver mesas).
      // El flag in-flight lo consultan los grids para no duplicar la
      // consulta por zona mientras esta respuesta viene en camino.
      final zonesFetch = repo.fetchZonesWithCache(bizId);
      final statusFetch = repo
          .fetchStatusByBusiness(bizId)
          .then<Map<String, List<TableStatus>>?>((v) => v)
          .catchError((_) => null);
      _businessStatusFetch = statusFetch;

      // Pintado instantáneo en arranque frío: mientras la red responde,
      // hidrata zonas y mesas desde los snapshots locales. La respuesta
      // fresca lo pisa en cuanto llega.
      if (state.zones.isEmpty) {
        await _hydrateFromCache(repo, bizId);
      }

      final result = await zonesFetch;
      final zones = _visibleZones(result.zones);

      final validZoneIds = zones.map((z) => z.id).toSet();
      final filteredStatus = Map<String, List<TableStatus>>.fromEntries(
        state.statusByZone.entries.where(
          (entry) => validZoneIds.contains(entry.key),
        ),
      );
      final filteredLayout = Map<String, List<DiningTable>>.fromEntries(
        state.layoutByZone.entries.where(
          (entry) => validZoneIds.contains(entry.key),
        ),
      );

      state = state.copyWith(
        zones: zones,
        statusByZone: filteredStatus,
        layoutByZone: filteredLayout,
        loading: false,
        businessId: bizId,
        isOffline: result.fromCache,
        lastSyncAt: result.cachedAt ?? DateTime.now(),
      );

      _pruneIndexes(validZoneIds);
      // H4 m2c: engancha (o suelta) el feed en vivo del Hub según el modo.
      _ensureHubEventStream();
      // Realtime no funciona offline; solo lo enganchamos cuando hubo
      // respuesta fresca de Supabase. Cuando el internet vuelva, el
      // siguiente _loadData periodico re-suscribe.
      if (!result.fromCache) {
        _subscribeRealtime(bizId);
        // Red de seguridad: barrer mesas fantasma del negocio (vacías y
        // abandonadas) por si la limpieza al salir falló por crash/red.
        // Throttled y fire-and-forget para no pegar el RPC en cada refresh.
        _maybeSweepEmptyTables(bizId);
      }

      final statusMap = await statusFetch;
      if (statusMap != null) {
        await _applyBusinessStatus(statusMap, validZoneIds);
      } else {
        // La consulta business-wide falló (p.ej. sin red): carga por zona
        // solo las que quedaron sin datos; fetchByZoneWithCache cae al
        // snapshot offline si tampoco hay red.
        for (final zone in zones) {
          if (!state.statusByZone.containsKey(zone.id)) {
            unawaited(loadZoneStatus(zone.id, emitError: false));
          }
        }
      }
    } catch (e) {
      state = state.copyWith(loading: false, error: '$e');
    } finally {
      _businessStatusFetch = null;
    }
  }

  /// Mismo filtro/orden que siempre aplicó el salón: fuera zonas virtuales
  /// de venta y orden por sort_index + nombre.
  List<Zone> _visibleZones(List<Zone> all) {
    final zones = all.where((z) {
      final name = z.name.toLowerCase();
      return name != 'ventas manuales' &&
          name != 'ventas rápidas' &&
          name != 'delivery';
    }).toList();
    zones.sort((a, b) {
      final sortCompare = a.sortIndex.compareTo(b.sortIndex);
      return sortCompare != 0 ? sortCompare : a.name.compareTo(b.name);
    });
    return zones;
  }

  /// Pintado cache-first en arranque frío: hidrata zonas + mesas desde los
  /// snapshots locales para que el salón aparezca al instante. No toca
  /// `loading` (la red sigue en vuelo) ni `isOffline` (esto no es un fallo
  /// de red). Best-effort: sin snapshot se espera a la red como antes.
  Future<void> _hydrateFromCache(ZonesRepository repo, String bizId) async {
    try {
      final cached = await repo.loadCachedZones(bizId);
      if (cached == null || cached.zones.isEmpty) return;
      final zones = _visibleZones(cached.zones);
      if (zones.isEmpty) return;

      // Overlays también en el pintado cache-first: el snapshot de zona
      // contiene SOLO datos del server, así que sin esto una mesa abierta
      // offline aparecía libre tras reiniciar la app sin red (hasta que el
      // timer de la zona visible corriera loadZoneStatus).
      final drafts = await _fetchDraftsByTable(businessId: bizId);
      final hubTables = await _fetchHubTablesByTableId(businessId: bizId);

      final statusByZone = <String, List<TableStatus>>{};
      await Future.wait(
        zones.map((zone) async {
          final snap = await repo.loadCachedZoneStatus(zone.id);
          if (snap == null) return;
          final rows = List.of(snap.rows)
            ..sort((a, b) => SortingUtils.naturalCompare(a.code, b.code));
          statusByZone[zone.id] = _applyHubOverlay(
            _applyDraftOverlay(rows, drafts),
            hubTables,
            freshServerStatus: false,
          );
        }),
      );

      // Si otra carga concurrente ya llenó el estado, no pisar lo fresco.
      if (state.zones.isNotEmpty) return;

      state = state.copyWith(
        zones: zones,
        statusByZone: statusByZone,
        businessId: bizId,
        lastSyncAt: cached.savedAt,
      );
      for (final entry in statusByZone.entries) {
        _indexZone(entry.key, entry.value);
      }
    } catch (_) {}
  }

  /// Aplica el resultado de la consulta business-wide: ordena por zona,
  /// overlaya borradores locales y mesas del Hub (UNA sola lectura de cada
  /// fuente para todas las zonas, antes era por zona) y actualiza el estado.
  /// Las zonas sin filas reciben lista vacía para salir del skeleton.
  Future<void> _applyBusinessStatus(
    Map<String, List<TableStatus>> statusMap,
    Set<String> validZoneIds,
  ) async {
    final drafts = await _fetchDraftsByTable();
    final hubTables = await _fetchHubTablesByTableId();
    final closedHubOrders = await _confirmedClosedHubOrders(
      statusMap.values.expand((rows) => rows),
      hubTables,
    );

    final updatedStatus = {...state.statusByZone};
    final updatedErrors = {...state.errorByZone};
    for (final zoneId in validZoneIds) {
      final rows = List.of(statusMap[zoneId] ?? const <TableStatus>[])
        ..sort((a, b) => SortingUtils.naturalCompare(a.code, b.code));
      final overlaid = _applyHubOverlay(
        _applyDraftOverlay(rows, drafts),
        hubTables,
        freshServerStatus: true,
        confirmedClosedOrderIds: closedHubOrders.keys.toSet(),
      );
      updatedStatus[zoneId] = overlaid;
      updatedErrors[zoneId] = _closureConflictForRows(rows);
      _indexZone(zoneId, overlaid);
    }

    state = state.copyWith(
      statusByZone: updatedStatus,
      errorByZone: updatedErrors,
      isOffline: false,
      lastSyncAt: DateTime.now(),
    );
  }

  void _maybeSweepEmptyTables(String businessId) {
    final now = DateTime.now();
    if (_lastSweepAt != null &&
        now.difference(_lastSweepAt!) < _sweepThrottle) {
      return;
    }
    _lastSweepAt = now;
    unawaited(
      ref
          .read(zonesRepoProvider)
          .releaseEmptyTables(businessId, graceMinutes: 15)
          .catchError((_) {}),
    );
  }

  Future<void> loadZoneStatus(String zoneId, {bool emitError = true}) =>
      _loadZoneStatus(zoneId, emitError: emitError);

  Future<void> _loadZoneStatus(
    String zoneId, {
    required bool emitError,
    Future<_DraftsByTable>? sharedDrafts,
    Future<_HubTablesByTable>? sharedHubTables,
  }) async {
    final repo = ref.read(zonesRepoProvider);
    // Geometría para el floor map (perezosa: solo si aún no se cargó). El
    // grid no la necesita; un fallo aquí no debe tumbar la carga de estado.
    unawaited(loadZoneLayout(zoneId));
    try {
      final result = await repo.fetchByZoneWithCache(
        zoneId,
        businessId: state.businessId,
      );
      final rows = result.rows;
      // Natural Sort (Mesa 1, Mesa 2, ..., Mesa 10)
      rows.sort((a, b) => SortingUtils.naturalCompare(a.code, b.code));

      // Overlay de mesas con borrador LOCAL sin sincronizar: el server no las
      // conoce (orden local-order-…), así que el grid las perdería al recargar
      // (ese es el síntoma de "limpiar caché borra las mesas"). Las marcamos
      // ocupadas+pendientes para que no desaparezcan del salón de ESTE
      // dispositivo. La visibilidad entre cajas la aporta el Hub Local (F3).
      final overlaidRows = await _overlayPendingDrafts(
        rows,
        sharedDrafts: sharedDrafts,
      );
      // H4c: en modo Hub, overlayamos también las mesas que el HUB conoce (las
      // que abrió OTRA caja) para que sean visibles en este equipo. Es lo que
      // hace aparecer la mesa del mesero en la caja principal.
      final hubRows = await _overlayHubSalon(
        overlaidRows,
        freshServerStatus: !result.fromCache,
        sharedHubTables: sharedHubTables,
      );

      state = state.copyWith(
        statusByZone: {...state.statusByZone, zoneId: hubRows},
        isOffline: result.fromCache,
        lastSyncAt: result.cachedAt ?? DateTime.now(),
        errorByZone: {
          ...state.errorByZone,
          zoneId: _closureConflictForRows(rows),
        },
      );
      _indexZone(zoneId, hubRows);
    } catch (e) {
      developer.log(
        'Error loading zone status',
        name: 'ByZoneViewModel',
        error: e,
      );
      // Conservar lo último pintado: antes se asignaba lista vacía y TODAS
      // las mesas de la zona (incluidas las cuentas abiertas) desaparecían
      // del grid justo al caerse la red. Solo si nunca hubo datos dejamos
      // la lista vacía para que la zona salga del skeleton.
      final previousRows = state.statusByZone[zoneId] ?? const <TableStatus>[];
      if (emitError) {
        state = state.copyWith(
          statusByZone: {...state.statusByZone, zoneId: previousRows},
          error: '$e',
          errorByZone: {...state.errorByZone, zoneId: '$e'},
        );
      } else {
        state = state.copyWith(
          statusByZone: {...state.statusByZone, zoneId: previousRows},
          errorByZone: {...state.errorByZone, zoneId: '$e'},
        );
      }
    }
  }

  /// Overlaya las mesas con borrador local sin sincronizar sobre las filas del
  /// server. Solo toca mesas que el server muestra LIBRES (sin sesión) y que
  /// tienen un borrador local en ESTE dispositivo: las convierte en ocupadas +
  /// `isPendingSync` para que la tarjeta las muestre y no se pierdan al
  /// recargar. Best-effort: si algo falla, devuelve las filas del server tal
  /// cual. `ordersCount:1` e `itemsCount>=1` garantizan que cuenten como
  /// ocupadas (no "fantasma") de forma consistente con el conteo del grid.
  Future<List<TableStatus>> _overlayPendingDrafts(
    List<TableStatus> rows, {
    Future<_DraftsByTable>? sharedDrafts,
  }) async {
    return _applyDraftOverlay(
      rows,
      await (sharedDrafts ?? _fetchDraftsByTable()),
    );
  }

  /// Lee los borradores locales pendientes UNA vez, indexados por tableId.
  /// [businessId] permite usarlo antes de que `state.businessId` esté seteado
  /// (pintado cache-first en arranque frío). Best-effort: ante fallo devuelve
  /// mapa vacío (sin overlay).
  Future<_DraftsByTable> _fetchDraftsByTable({String? businessId}) async {
    final bizId = businessId ?? state.businessId;
    if (bizId == null || bizId.isEmpty) return const {};
    try {
      final drafts = await _offlinePos.listPendingTableDrafts(bizId);
      return {for (final d in drafts) d.tableId: d};
    } catch (_) {
      return const {};
    }
  }

  List<TableStatus> _applyDraftOverlay(
    List<TableStatus> rows,
    _DraftsByTable byTable,
  ) {
    if (byTable.isEmpty) return rows;
    return rows.map((r) {
      final d = byTable[r.tableId];
      if (d == null) return r;
      // Overlay si el server la muestra LIBRE o con una sesión VACÍA. El
      // segundo caso es la ventana de sync parcial: el replay de open_table
      // ya creó la sesión real pero los ítems siguen en cola → sin overlay
      // la tarjeta contaría como "disponible" pese a tener cuenta en vuelo.
      final serverShowsContent =
          r.sessionId != null && (r.itemsCount > 0 || r.ordersCount > 0);
      if (serverShowsContent) {
        // La mesa ya está en el servidor, pero ESTE equipo tiene líneas cuya
        // alta sigue en la cola: el servidor no las cuenta y la tarjeta
        // mostraba menos que la cuenta (18-oct, CAJA4: 225 con 2 Miller por
        // 450). Se SUMAN al total del servidor —no se reemplaza: otro equipo
        // pudo agregar lo suyo— y la tarjeta queda marcada pendiente.
        if (d.pendingItems <= 0 || d.pendingTotal <= 0.004) return r;
        return TableStatus(
          tableId: r.tableId,
          zoneId: r.zoneId,
          code: r.code,
          sessionId: r.sessionId,
          ordersCount: r.ordersCount,
          minutesOpen: r.minutesOpen,
          openedAt: r.openedAt,
          itemsCount: r.itemsCount + d.pendingItems,
          total: r.total + d.pendingTotal,
          peopleCount: r.peopleCount,
          status: r.status,
          tableState: r.tableState,
          waiterName: r.waiterName,
          customerName: r.customerName,
          isOwn: r.isOwn,
          isPendingSync: true,
          reviewOrdersCount: r.reviewOrdersCount,
          reviewTotal: r.reviewTotal,
        );
      }
      return TableStatus(
        tableId: r.tableId,
        zoneId: r.zoneId,
        code: r.code,
        // Si el server ya tiene sesión (vacía), conservamos su id real para
        // que la hidratación cache-first de la mesa siga casando por sesión.
        sessionId: r.sessionId ?? 'local-draft',
        ordersCount: 1,
        minutesOpen: r.minutesOpen,
        openedAt: r.openedAt,
        itemsCount: d.itemsCount > 0 ? d.itemsCount : 1,
        total: d.total,
        peopleCount: r.peopleCount,
        status: r.status,
        waiterName: r.waiterName,
        customerName: r.customerName,
        isOwn: true,
        isPendingSync: true,
      );
    }).toList();
  }

  /// H4c: overlay de las mesas que el HUB conoce (modo hub). El equipo Hub lee
  /// su propio op-log (sin HTTP); las cajas cliente leen `GET /hub/salon` del
  /// Hub alcanzable. Marca como ocupadas las mesas del Hub que el server aún
  /// muestra libres (las que abrió OTRA caja y no llegaron a Supabase). No pisa
  /// una fila ya marcada (sesión real o borrador local de este equipo).
  /// Best-effort: ante cualquier fallo devuelve las filas sin tocar.
  Future<List<TableStatus>> _overlayHubSalon(
    List<TableStatus> rows, {
    required bool freshServerStatus,
    Future<_HubTablesByTable>? sharedHubTables,
  }) async {
    final hubTables = await (sharedHubTables ?? _fetchHubTablesByTableId());
    final closedHubOrders = freshServerStatus
        ? await _confirmedClosedHubOrders(rows, hubTables)
        : const <String, String>{};
    return _applyHubOverlay(
      rows,
      hubTables,
      freshServerStatus: freshServerStatus,
      confirmedClosedOrderIds: closedHubOrders.keys.toSet(),
    );
  }

  /// Una fila paid/void solo retira la proyección después de conciliar sus
  /// operaciones pendientes. El barrido puede marcar void una orden cuyo
  /// contenido todavía está en la cola local o en el Hub.
  Future<Map<String, String>> _confirmedClosedHubOrders(
    Iterable<TableStatus> rows,
    Map<String, Map<String, dynamic>> hubTables,
  ) async {
    final businessId = state.businessId;
    if (businessId == null || businessId.isEmpty || hubTables.isEmpty) {
      return const {};
    }
    final remoteOrderIds = <String, String>{};
    final tableByHubOrder = <String, String>{};
    for (final row in rows) {
      _hubClosureConflictsByTable.remove(row.tableId);
      if (row.sessionId != null) continue;
      final hubOrderId = hubTables[row.tableId]?['order_id']?.toString();
      if (hubOrderId == null || hubOrderId.isEmpty) continue;
      final remoteOrderId = hubOrderId.startsWith('local-order-')
          ? await _offlinePos.mappedRemoteOrderId(
              businessId: businessId,
              localOrderId: hubOrderId,
            )
          : hubOrderId;
      if (remoteOrderId != null && _serverOrderId.hasMatch(remoteOrderId)) {
        remoteOrderIds[hubOrderId] = remoteOrderId;
        tableByHubOrder[hubOrderId] = row.tableId;
      }
    }
    if (remoteOrderIds.isEmpty) return const {};
    try {
      final remoteStatuses = await fetchClosedHubOrderStatuses(
        sb,
        businessId: businessId,
        orderIds: remoteOrderIds.values,
      );
      final closed = {
        for (final entry in remoteOrderIds.entries)
          if (remoteStatuses[entry.value] != null)
            entry.key: remoteStatuses[entry.value]!,
      };
      final decision = await reconcileHubOrderClosures(
        remoteClosures: closed,
        remoteOrderIds: remoteOrderIds,
        ordersWithHubContent: {
          for (final entry in tableByHubOrder.entries)
            if (_hubTableHasContent(hubTables[entry.value]!)) entry.key,
        },
        // El cliente no conoce los acuses cloud del host. Sin metadata no
        // puede fabricar un cierre que descarte su proyección con productos.
        canVerifyHubUploads: ref.read(hubModeProvider) == TerminalMode.hubHost,
        readQueueActions: () => _offlinePos.unsettledActions(businessId),
        readHubActions: () => _offlinePos.unsettledHubActions(businessId),
        mappedOrderId: (id) => _offlinePos.mappedRemoteOrderId(
          businessId: businessId,
          localOrderId: id,
        ),
      );
      for (final id in decision.conflicts) {
        final tableId = tableByHubOrder[id];
        if (tableId != null) {
          _hubClosureConflictsByTable[tableId] =
              'La cuenta figura cerrada en el servidor, pero su contenido '
              'offline aún requiere conciliación. Se conserva visible.';
        }
      }
      if (decision.confirmed.isNotEmpty) {
        _mirrorConfirmedClosures(businessId, decision.confirmed);
      }
      return decision.confirmed;
    } catch (error) {
      for (final tableId in tableByHubOrder.values) {
        _hubClosureConflictsByTable[tableId] =
            'No se pudo verificar el cierre de la cuenta. '
            'Se conserva el contenido del Hub hasta conciliarlo.';
      }
      developer.log(
        'No se pudo conciliar el cierre del Hub',
        name: 'ByZoneViewModel',
        error: error,
      );
      return const {};
    }
  }

  bool _hubTableHasContent(Map<String, dynamic> table) =>
      ((table['items_count'] as num?)?.toInt() ?? 0) > 0 ||
      ((table['items'] as List?)?.isNotEmpty ?? false);

  String? _closureConflictForRows(Iterable<TableStatus> rows) {
    final messages = rows
        .map((row) => _hubClosureConflictsByTable[row.tableId])
        .whereType<String>()
        .toSet();
    return messages.isEmpty ? null : messages.join(' ');
  }

  void _mirrorConfirmedClosures(String businessId, Map<String, String> closed) {
    final mode = ref.read(hubModeProvider);
    final url = mode == TerminalMode.hubClient
        ? ref.read(hubModeProvider.notifier).reachableHubUrl
        : null;
    for (final entry in closed.entries) {
      final op = <String, dynamic>{
        'type': entry.value == 'void' ? 'void_order' : 'process_payment',
        'order_id': entry.key,
        if (entry.value == 'paid') 'close_order': true,
        'hub_applied': true,
        'op_id': 'reconciled-closed-${entry.key}',
      };
      if (mode == TerminalMode.hubHost) {
        unawaited(_offlinePos.publishHostOp(businessId, op));
      } else if (url != null) {
        unawaited(HubClient().postOp(url, {...op, 'business_id': businessId}));
      }
    }
  }

  /// Lee el salón del Hub UNA vez, indexado por tableId. [businessId] permite
  /// usarlo antes de que `state.businessId` esté seteado (cache-first).
  /// Devuelve mapa vacío si este equipo no está en modo hub, el Hub no es
  /// alcanzable o la lectura falla (sin overlay).
  Future<_HubTablesByTable> _fetchHubTablesByTableId({
    String? businessId,
  }) async {
    final mode = ref.read(hubModeProvider);
    if (mode != TerminalMode.hubClient && mode != TerminalMode.hubHost) {
      return const {};
    }
    final bizId = businessId ?? state.businessId;
    if (bizId == null || bizId.isEmpty) return const {};
    try {
      List<Map<String, dynamic>> hubTables;
      if (mode == TerminalMode.hubHost) {
        hubTables = await _offlinePos.localHubSalon(bizId);
      } else {
        final url = ref.read(hubModeProvider.notifier).reachableHubUrl;
        if (url == null) return const {};
        final hubClient = HubClient();
        try {
          hubTables =
              await hubClient.getSalon(url, businessId: bizId) ?? const [];
        } finally {
          hubClient.dispose();
        }
      }
      for (final table in hubTables) {
        final orderId = _toStringOrNull(table['order_id']);
        final tableId = _toStringOrNull(table['table_id']);
        if (orderId != null && tableId != null) {
          _hubOrderToTableIndex[orderId] = tableId;
        }
      }
      return {
        for (final t in hubTables)
          if (t['table_id'] != null) t['table_id'].toString(): t,
      };
    } catch (_) {
      return const {};
    }
  }

  List<TableStatus> _applyHubOverlay(
    List<TableStatus> rows,
    _HubTablesByTable byTable, {
    required bool freshServerStatus,
    Set<String> confirmedClosedOrderIds = const {},
  }) {
    if (byTable.isEmpty) return rows;
    return rows.map((r) {
      final t = byTable[r.tableId];
      if (t == null ||
          !shouldOverlayHubTable(
            r,
            t,
            freshServerStatus: freshServerStatus,
            confirmedClosedOrderIds: confirmedClosedOrderIds,
            unsettledOrderIds: {
              if (_hubClosureConflictsByTable.containsKey(r.tableId))
                t['order_id']?.toString() ?? '',
            },
          )) {
        return r;
      }
      final itemsCount = (t['items_count'] as num?)?.toInt() ?? 1;
      final total = (t['total'] as num?)?.toDouble() ?? 0;
      return TableStatus(
        tableId: r.tableId,
        zoneId: r.zoneId,
        code: r.code,
        sessionId: 'hub',
        ordersCount: 1,
        minutesOpen: r.minutesOpen,
        openedAt: r.openedAt,
        itemsCount: itemsCount > 0 ? itemsCount : 1,
        total: total,
        peopleCount: r.peopleCount,
        status: r.status,
        waiterName: r.waiterName,
        customerName: r.customerName,
        isOwn: false,
        isPendingSync: _hubClosureConflictsByTable.containsKey(r.tableId),
      );
    }).toList();
  }

  /// H4 m2c: conecta/reconecta el feed en vivo del Hub cuando este equipo es
  /// una caja cliente en modo hub. Cada op del Hub dispara un reload debounced
  /// del grid (para que la mesa del mesero aparezca al instante). Se desconecta
  /// si el modo cambia o el Hub deja de ser alcanzable. Idempotente: no
  /// reconecta si ya está enganchado a la misma URL.
  void _ensureHubEventStream() {
    final mode = ref.read(hubModeProvider);
    if (mode != TerminalMode.hubClient) {
      _disconnectHubEvents();
      return;
    }
    final url = ref.read(hubModeProvider.notifier).reachableHubUrl;
    final businessId = state.businessId;
    if (url == null || businessId == null || businessId.isEmpty) {
      _disconnectHubEvents();
      return;
    }
    if (_hubEventsUrl == url &&
        _hubEventsBusinessId == businessId &&
        _hubEvents != null) {
      return;
    }
    _disconnectHubEvents();
    _hubEventsUrl = url;
    _hubEventsBusinessId = businessId;
    final stream = HubEventStream(baseUrl: url, businessId: businessId);
    _hubEvents = stream;
    _hubEventsSub = stream.ops.listen(_onHubEvent);
    stream.connect();
  }

  void _onHubEvent(Map<String, dynamic> event) {
    final zones = zonesForHubEvent(
      event,
      tableToZone: _tableToZoneIndex,
      orderToTable: _hubOrderToTableIndex,
    );
    if (zones == null) {
      _hubReloadAllPending = true;
    } else {
      _hubDirtyZoneIds.addAll(zones);
    }
    _hubEventDebounce?.cancel();
    _hubEventDebounce = Timer(const Duration(milliseconds: 400), () {
      unawaited(_flushHubEventQueue());
    });
  }

  Future<void> _flushHubEventQueue() async {
    if (_hubFlushInProgress) return;
    _hubFlushInProgress = true;
    try {
      while (_hubReloadAllPending || _hubDirtyZoneIds.isNotEmpty) {
        final zoneIds = _hubReloadAllPending
            ? state.statusByZone.keys.toSet()
            : Set<String>.from(_hubDirtyZoneIds);
        _hubReloadAllPending = false;
        _hubDirtyZoneIds.clear();
        if (zoneIds.isEmpty) continue;
        final sharedDrafts = _fetchDraftsByTable();
        final sharedHubTables = _fetchHubTablesByTableId();
        await Future.wait(
          zoneIds.map(
            (zoneId) => _loadZoneStatus(
              zoneId,
              emitError: false,
              sharedDrafts: sharedDrafts,
              sharedHubTables: sharedHubTables,
            ),
          ),
        );
      }
    } finally {
      _hubFlushInProgress = false;
      if (_hubReloadAllPending || _hubDirtyZoneIds.isNotEmpty) {
        unawaited(_flushHubEventQueue());
      }
    }
  }

  void _disconnectHubEvents() {
    _hubEventDebounce?.cancel();
    _hubEventDebounce = null;
    _hubReloadAllPending = false;
    _hubDirtyZoneIds.clear();
    _hubEventsSub?.cancel();
    _hubEventsSub = null;
    final s = _hubEvents;
    _hubEvents = null;
    _hubEventsUrl = null;
    _hubEventsBusinessId = null;
    if (s != null) unawaited(s.dispose());
  }

  /// Carga la geometría (posición/forma/tamaño/capacidad) de las mesas de
  /// una zona para el floor map. Perezosa por defecto: si ya está en
  /// [ByZoneState.layoutByZone] no vuelve a consultar (el layout cambia
  /// rara vez). El floor map pasa `force: true` al montar para reflejar
  /// ediciones hechas en Ajustes. Best-effort: un fallo no afecta al grid
  /// ni al estado en vivo; el mapa simplemente usa su fallback.
  Future<void> loadZoneLayout(String zoneId, {bool force = false}) async {
    if (!force && state.layoutByZone.containsKey(zoneId)) return;
    try {
      final repo = ref.read(zonesRepoProvider);
      // Con fallback a cache: sin red el floor map se quedaba sin geometría y
      // caía a su representación por defecto aunque el layout ya se hubiera
      // descargado antes.
      final result = await repo.fetchTablesByZoneWithCache(zoneId);
      state = state.copyWith(
        layoutByZone: {...state.layoutByZone, zoneId: result.tables},
      );
    } catch (e) {
      developer.log(
        'Error loading zone layout',
        name: 'ByZoneViewModel',
        error: e,
      );
    }
  }

  void _subscribeRealtime(String businessId) {
    if (_rt != null && _rtBusinessId == businessId) return;
    _rt?.unsubscribe();

    // PRD 7 Fase 4.1 — Realtime con debounce e invalidación incremental
    // por zona. `filter: business_id=eq.X` server-side donde la columna
    // existe (table_sessions, payments). orders/order_items/order_checks
    // dependen de RLS + el filter manual ya implementado en cada callback.
    _rt = sb
        .channel('sales_by_zone_$businessId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'table_sessions',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'business_id',
            value: businessId,
          ),
          callback: (payload) {
            final newRecord = payload.newRecord;
            final oldRecord = payload.oldRecord;
            final changedBusinessId =
                _toStringOrNull(newRecord['business_id']) ??
                _toStringOrNull(oldRecord['business_id']);

            if (changedBusinessId != null && changedBusinessId != businessId) {
              return;
            }

            final tableId =
                _toStringOrNull(newRecord['table_id']) ??
                _toStringOrNull(oldRecord['table_id']);
            final sessionId =
                _toStringOrNull(newRecord['id']) ??
                _toStringOrNull(oldRecord['id']);

            if (tableId == null) {
              _queueRealtimeRefresh(fullReload: true);
              return;
            }

            final zoneId = _tableToZoneIndex[tableId];
            if (zoneId == null) {
              _queueRealtimeRefresh(fullReload: true);
              return;
            }

            if (sessionId != null) {
              _sessionToZoneIndex[sessionId] = zoneId;
            }
            _queueRealtimeRefresh(zoneId: zoneId);
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'orders',
          callback: (payload) {
            final newRecord = payload.newRecord;
            final oldRecord = payload.oldRecord;
            final sessionId =
                _toStringOrNull(newRecord['session_id']) ??
                _toStringOrNull(oldRecord['session_id']);

            if (sessionId == null) {
              _queueRealtimeRefresh(fullReload: true);
              return;
            }

            final zoneId = _sessionToZoneIndex[sessionId];
            if (zoneId == null) {
              _queueRealtimeRefresh(fullReload: true);
              return;
            }

            _queueRealtimeRefresh(zoneId: zoneId);
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'order_items',
          callback: (payload) {
            final newRecord = payload.newRecord;
            final oldRecord = payload.oldRecord;
            final orderId =
                _toStringOrNull(newRecord['order_id']) ??
                _toStringOrNull(oldRecord['order_id']);

            if (orderId == null) {
              _queueRealtimeRefresh(fullReload: true);
              return;
            }

            _queueRealtimeRefresh(orderId: orderId);
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'order_checks',
          callback: (payload) {
            final newRecord = payload.newRecord;
            final oldRecord = payload.oldRecord;
            final orderId =
                _toStringOrNull(newRecord['order_id']) ??
                _toStringOrNull(oldRecord['order_id']);

            if (orderId == null) {
              _queueRealtimeRefresh(fullReload: true);
              return;
            }

            _queueRealtimeRefresh(orderId: orderId);
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'payments',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'business_id',
            value: businessId,
          ),
          callback: (payload) {
            final newRecord = payload.newRecord;
            final oldRecord = payload.oldRecord;
            final orderId =
                _toStringOrNull(newRecord['order_id']) ??
                _toStringOrNull(oldRecord['order_id']);

            if (orderId == null) {
              _queueRealtimeRefresh(fullReload: true);
              return;
            }

            _queueRealtimeRefresh(orderId: orderId);
          },
        )
        .subscribe();

    _rtBusinessId = businessId;
  }

  void _queueRealtimeRefresh({
    String? zoneId,
    String? orderId,
    bool fullReload = false,
  }) {
    if (fullReload) {
      _reloadAllPending = true;
    }
    if (zoneId != null && zoneId.isNotEmpty) {
      _dirtyZoneIds.add(zoneId);
    }
    if (orderId != null && orderId.isNotEmpty) {
      _dirtyOrderIds.add(orderId);
    }

    _realtimeDebounceTimer?.cancel();
    _realtimeDebounceTimer = Timer(_realtimeDebounce, () {
      unawaited(_flushRealtimeQueue());
    });
  }

  Future<void> _flushRealtimeQueue() async {
    if (_realtimeFlushInProgress) return;
    _realtimeFlushInProgress = true;

    try {
      final businessId = _rtBusinessId ?? state.businessId;
      if (businessId == null) return;

      while (true) {
        final reloadAll = _reloadAllPending;
        final zonesToReload = Set<String>.from(_dirtyZoneIds);
        final orderIds = Set<String>.from(_dirtyOrderIds);

        _reloadAllPending = false;
        _dirtyZoneIds.clear();
        _dirtyOrderIds.clear();

        if (reloadAll) {
          await load(businessId);
        } else {
          if (orderIds.isNotEmpty) {
            final resolved = await _resolveZonesFromOrderIds(orderIds);
            zonesToReload.addAll(resolved.zones);
            if (resolved.requiresFullReload) {
              await load(businessId);
              // Ya recargamos todo; evita llamadas extra de zonas en esta vuelta.
              zonesToReload.clear();
            }
          }

          if (zonesToReload.isNotEmpty) {
            await Future.wait(
              zonesToReload.map(
                (zoneId) => loadZoneStatus(zoneId, emitError: false),
              ),
            );
          }
        }

        final hasNewPending =
            _reloadAllPending ||
            _dirtyZoneIds.isNotEmpty ||
            _dirtyOrderIds.isNotEmpty;
        if (!hasNewPending) break;
      }
    } finally {
      _realtimeFlushInProgress = false;
      if (_reloadAllPending ||
          _dirtyZoneIds.isNotEmpty ||
          _dirtyOrderIds.isNotEmpty) {
        unawaited(_flushRealtimeQueue());
      }
    }
  }

  Future<({Set<String> zones, bool requiresFullReload})>
  _resolveZonesFromOrderIds(Set<String> orderIds) async {
    if (orderIds.isEmpty) {
      return (zones: <String>{}, requiresFullReload: false);
    }

    try {
      final rows = await sb
          .from('orders')
          .select('id, session_id, table_sessions!inner(business_id)')
          .inFilter('id', orderIds.toList(growable: false));

      final zones = <String>{};
      var requiresFullReload = false;

      for (final row in rows) {
        final session = row['table_sessions'] as Map<String, dynamic>?;
        final rowBusinessId = _toStringOrNull(session?['business_id']);
        if (state.businessId != null &&
            rowBusinessId != null &&
            rowBusinessId != state.businessId) {
          continue;
        }

        final sessionId = _toStringOrNull(row['session_id']);
        if (sessionId == null) {
          requiresFullReload = true;
          continue;
        }
        final zoneId = _sessionToZoneIndex[sessionId];
        if (zoneId == null) {
          requiresFullReload = true;
          continue;
        }
        zones.add(zoneId);
      }

      return (zones: zones, requiresFullReload: requiresFullReload);
    } catch (_) {
      return (zones: <String>{}, requiresFullReload: true);
    }
  }

  void _pruneIndexes(Set<String> validZoneIds) {
    _tableToZoneIndex.removeWhere(
      (_, zoneId) => !validZoneIds.contains(zoneId),
    );
    _sessionToZoneIndex.removeWhere(
      (_, zoneId) => !validZoneIds.contains(zoneId),
    );
  }

  void _indexZone(String zoneId, List<TableStatus> rows) {
    _tableToZoneIndex.removeWhere((_, z) => z == zoneId);
    _sessionToZoneIndex.removeWhere((_, z) => z == zoneId);

    for (final row in rows) {
      _tableToZoneIndex[row.tableId] = zoneId;
      final sessionId = row.sessionId;
      if (sessionId != null && sessionId.isNotEmpty) {
        _sessionToZoneIndex[sessionId] = zoneId;
      }
    }
  }

  String? _toStringOrNull(dynamic value) {
    if (value == null) return null;
    final text = value.toString().trim();
    return text.isEmpty ? null : text;
  }

  // 👇 Nuevo: marcar/desmarcar una mesa como "abriendo"
  void setOpening(String tableId, bool value) {
    final set = {...state.openingTables};
    if (value) {
      set.add(tableId);
    } else {
      set.remove(tableId);
    }
    state = state.copyWith(openingTables: set);
  }
}
