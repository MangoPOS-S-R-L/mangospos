import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mangopos/app/widgets/mouse_drag_scroll.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mangopos/app/router/routes.dart';
import 'package:mangopos/core/multimesero/active_waiter_provider.dart';
import 'package:mangopos/core/multimesero/multimesero_repository.dart';
import 'package:mangopos/core/multimesero/table_ownership.dart';
import 'package:mangopos/data/repositories/pos_settings_repository.dart';
import 'package:mangopos/core/business/business_resolver.dart';
import 'package:mangopos/presentation/cashier/viewmodel/cashier_viewmodel.dart';
import 'package:mangopos/presentation/cashier/widgets/open_cash_dialog.dart';
import 'package:mangopos/presentation/sales/state/sales_zoom_provider.dart';
import 'package:mangopos/presentation/sales/state/sales_table_columns_provider.dart';
import 'package:mangopos/presentation/sales/state/sales_view_mode_provider.dart';
import 'package:mangopos/presentation/sales/state/sales_zone_selector_provider.dart';
import 'package:mangopos/presentation/sales/viewmodel/sales_by_zone_viewmodel.dart';
import 'package:mangopos/presentation/sales/widgets/sales_columns_control.dart';
import 'package:mangopos/presentation/sales/widgets/sales_zoom_control.dart';
import 'package:mangopos/presentation/sales/widgets/zone_floor_map.dart';
import 'package:mangopos/presentation/sales/view/theme/table_status_style.dart';
import 'package:mangopos/presentation/sales/viewmodel/sales_viewmodel.dart';
import 'package:mangopos/presentation/sales/widgets/pin_verification_modal.dart';
import 'package:mangopos/presentation/sales/widgets/transfer_session_dialog.dart';
import 'package:mangopos/presentation/sales/widgets/reassign_waiter_dialog.dart';
import 'package:mangopos/presentation/sales/widgets/review_accounts_sheet.dart';
import 'package:mangopos/core/multimesero/operator_permissions.dart';
import 'package:mangopos/services/session/session_controller.dart';
import 'package:mangopos/data/repositories/table_deposit_repository.dart';
import 'package:mangopos/data/models/table_status.dart';
import 'package:mangopos/presentation/sales/view/theme/sales_theme.dart';
import 'package:mangopos/presentation/sales/widgets/table_card.dart';
import 'package:mangopos/app/widgets/skeleton_loading.dart';
import 'package:mangopos/core/theme/app_breakpoints.dart';
import 'package:mangopos/core/utils/app_snackbar.dart';

/// Delega al helper compartido [isTableEffectivelyEmpty] para que grid y
/// floor map apliquen el mismo criterio de "ocupada fantasma".
bool _isEffectivelyEmpty(TableStatus ts) => isTableEffectivelyEmpty(ts);

/// Cada cuánto se vuelve a pedir el saldo de las mesas mientras el salón está
/// en pantalla.
const Duration _kDepositBalancesRefresh = Duration(seconds: 15);

/// Saldos abonados del negocio activo, para el badge de las mesas del salón
/// (cuadrícula y plano).
///
/// Lo ve todo el que opera el salón, cajera incluida: consultar cuánto le
/// queda a una mesa es operación de caja. Cargar saldo es lo que está
/// restringido a dueño/admin, y eso vive en el servidor.
///
/// Pide directo al repositorio y se refresca solo cada
/// [_kDepositBalancesRefresh]: el abono lo carga el dueño desde OTRO
/// dispositivo, y sin esto la caja seguía viendo el saldo viejo hasta
/// reiniciar la app (el provider cacheado de antes no se invalidaba nunca).
/// Es `autoDispose`, así que fuera del salón no hay polling. El refresh
/// conserva el dato anterior mientras recarga: el badge no parpadea.
final _zoneDepositBalancesProvider =
    FutureProvider.autoDispose<Map<String, TableDepositAccount>>((ref) async {
      // El MISMO negocio con el que el salón pintó las mesas (lo resuelve
      // `load('auto')` con toda la cadena de respaldos del BusinessResolver).
      // Leerlo aparte de la sesión dejaba abierta la puerta a que mesas y
      // saldos salieran de negocios distintos — o a que el badge quedara
      // vacío mientras las mesas sí se veían.
      final businessId =
          ref.watch(byZoneVmProvider.select((s) => s.businessId)) ??
          ref.watch(sessionProvider.select((s) => s.activeBusinessId));
      if (businessId == null || businessId.isEmpty) return const {};

      final timer = Timer(_kDepositBalancesRefresh, ref.invalidateSelf);
      ref.onDispose(timer.cancel);

      return ref
          .read(tableDepositRepositoryProvider)
          .getBalancesByTable(businessId);
    });

class SalesByZoneView extends ConsumerStatefulWidget {
  final String businessId;

  /// Zona inicial a seleccionar al montar la vista. Usado cuando el
  /// usuario regresa desde una mesa abierta — queremos volver a la
  /// misma zona donde estaba (no saltar al index 0). Pasado vía
  /// `?zone=<id>` en el route.
  final String? initialZoneId;

  const SalesByZoneView({
    super.key,
    required this.businessId,
    this.initialZoneId,
  });

  @override
  ConsumerState createState() => _SalesByZoneViewState();
}

class _SalesByZoneViewState extends ConsumerState<SalesByZoneView>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  TabController? _tabController;
  int _previousZoneCount = 0;
  Timer? _autoRefreshTimer;
  Timer? _activeZoneRefreshTimer;
  DateTime? _lastGlobalRefreshStartedAt;

  /// Una key por zona para poder desplazar la fila de pestañas hasta la
  /// activa. Sin esto, al volver desde una mesa de la zona 7 de 9 la
  /// pestaña marcada quedaba fuera de vista y parecía que no había
  /// selección.
  final Map<String, GlobalKey> _zoneTabKeys = {};
  String? _lastScrolledZoneId;

  void _ensureActiveZoneTabVisible(String zoneId) {
    if (_lastScrolledZoneId == zoneId) return;
    _lastScrolledZoneId = zoneId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _zoneTabKeys[zoneId]?.currentContext;
      if (ctx == null) return;
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.5,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  // Configuración de actualización automática
  static const Duration _refreshInterval = Duration(seconds: 30);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadData();
      _startAutoRefresh();
    });
  }

  void _loadData() {
    _lastGlobalRefreshStartedAt = DateTime.now();
    // Relee los permisos del usuario logueado junto con el resto del salón.
    // El controller aplica su propio throttle, así que llamarlo en cada
    // refresco (30s) no genera tráfico extra por gesto. Sin esto, un permiso
    // concedido desde Usuarios no surtía efecto hasta cerrar sesión.
    unawaited(ref.read(sessionProvider.notifier).refreshPermissions());

    final cashierVm = ref.read(cashierViewModelProvider);
    if (!cashierVm.isLoading) {
      if (cashierVm.currentRegisterId == null || cashierVm.businessId == null) {
        unawaited(cashierVm.init());
      } else {
        unawaited(cashierVm.ensureCashOpenFast());
      }
    }
    ref.read(byZoneVmProvider.notifier).load(widget.businessId);
  }

  void _startAutoRefresh() {
    _autoRefreshTimer?.cancel();
    _activeZoneRefreshTimer?.cancel();
    _autoRefreshTimer = Timer.periodic(_refreshInterval, (timer) {
      if (mounted) {
        _loadData();
      }
    });
    _activeZoneRefreshTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => _refreshActiveZone(),
    );
  }

  void _refreshActiveZone() {
    if (!mounted) return;
    final lastGlobal = _lastGlobalRefreshStartedAt;
    // Evita el viaje duplicado en el mismo tick, pero permite consultar la
    // zona si la carga global se queda esperando por una red lenta.
    if (lastGlobal != null &&
        DateTime.now().difference(lastGlobal) < const Duration(seconds: 3)) {
      return;
    }
    final zones = ref.read(byZoneVmProvider).zones;
    final index = _tabController?.index;
    if (index == null || index < 0 || index >= zones.length) return;
    unawaited(ref.read(byZoneVmProvider.notifier)
        .loadZoneStatus(zones[index].id, emitError: false));
  }

  void _stopAutoRefresh() {
    _autoRefreshTimer?.cancel();
    _autoRefreshTimer = null;
    _activeZoneRefreshTimer?.cancel();
    _activeZoneRefreshTimer = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _loadData();
      _startAutoRefresh();
    } else if (state == AppLifecycleState.paused) {
      _stopAutoRefresh();
    }
  }

  @override
  void dispose() {
    _stopAutoRefresh();
    WidgetsBinding.instance.removeObserver(this);
    _tabController?.dispose();
    super.dispose();
  }

  void _updateTabController(List zones) {
    final currentZoneCount = zones.length;
    if (currentZoneCount == 0) {
      _tabController?.dispose();
      _tabController = null;
      _previousZoneCount = 0;
      return;
    }

    if (_tabController == null || _previousZoneCount != currentZoneCount) {
      final isFirstBuild = _tabController == null;
      final previousIndex = _tabController?.index ?? 0;
      _tabController?.dispose();

      int initialIndex;
      // En el primer build, respetar `initialZoneId` (viene del route
      // cuando el usuario regresa desde una mesa). En rebuilds, mantener
      // el index actual para no perder selección del usuario.
      if (isFirstBuild && widget.initialZoneId != null) {
        final wantedId = widget.initialZoneId;
        final foundIdx = zones.indexWhere((z) => z.id == wantedId);
        initialIndex = foundIdx >= 0 ? foundIdx : 0;
      } else {
        initialIndex = previousIndex < currentZoneCount
            ? previousIndex
            : currentZoneCount - 1;
      }

      _tabController = TabController(
        length: currentZoneCount,
        vsync: this,
        initialIndex: initialIndex,
      );
      // Añadir listener para actualizar la UI cuando cambie el tab
      _tabController!.addListener(() {
        if (_tabController!.indexIsChanging ||
            _tabController!.index != _tabController!.previousIndex) {
          if (mounted) setState(() {});
        }
      });
      _previousZoneCount = currentZoneCount;
    }
  }

  @override
  Widget build(BuildContext context) {
    // Use .select() to only rebuild when the specific data we need changes
    final zones = ref.watch(byZoneVmProvider.select((s) => s.zones));
    final isZoneLoading = ref.watch(byZoneVmProvider.select((s) => s.loading));
    final zoneError = ref.watch(byZoneVmProvider.select((s) => s.error));
    // Gate de VENTA: cualquier caja abierta de la registradora habilita
    // abrir mesas, no solo la mia (el mesero vende contra la del cajero).
    final canSell = ref.watch(
      cashierViewModelProvider.select((vm) => vm.canSellWithOpenCash),
    );
    final viewMode = ref.watch(salesViewModeProvider);
    final hasZones = zones.isNotEmpty;

    _updateTabController(zones);

    // Calcular contadores de disponibles y ocupadas SOLO para la zona actual
    int availableCount = 0;
    int occupiedCount = 0;

    // Determinamos la zona actual basándonos directamente en el índice del controller
    final currentZoneId =
        (hasZones &&
            _tabController != null &&
            _tabController!.index < zones.length)
        ? zones[_tabController!.index].id
        : null;

    final statusByZone = ref.watch(byZoneVmProvider.select((s) => s.statusByZone));
    if (currentZoneId != null && statusByZone.containsKey(currentZoneId)) {
      final currentZoneTables = statusByZone[currentZoneId]!;
      for (final table in currentZoneTables) {
        // Una mesa con sesion abierta pero sin items+orders es "ocupada
        // fantasma" — el cajero la abrio, no agrego nada y salio. La
        // cuenta como disponible para que el contador refleje el estado
        // real, y la limpieza periodica del viewmodel cierra la sesion
        // huerfana en background.
        if (_isEffectivelyEmpty(table)) {
          availableCount++;
        } else {
          occupiedCount++;
        }
      }
    }

    _updateTabController(zones);

    Widget body;
    if (!hasZones) {
      if (isZoneLoading) {
        body = const ZoneGridSkeleton();
      } else if (zoneError != null) {
        body = _buildErrorState(zoneError);
      } else {
        body = _buildEmptyState(
          'No hay zonas configuradas',
          icon: Icons.location_off,
        );
      }
    } else {
      body = TabBarView(
        controller: _tabController!,
        children: zones
            .map(
              (zone) => viewMode == SalesZoneViewMode.map
                  ? _ZoneFloorMapView(
                      zoneId: zone.id,
                      canOpenTables: canSell,
                    )
                  : _ZoneGrid(zoneId: zone.id, canOpenTables: canSell),
            )
            .toList(),
      );
    }

    final isCompact = ResponsiveHelper.isMobile(context);

    // Presentación del selector de zona. La elige el usuario desde el botón
    // de la barra (persistida por dispositivo en `salesZoneSelectorProvider`):
    //
    // - CARRUSEL: switch segmentado con las zonas una al lado de la otra,
    //   dentro de un scroll horizontal — muchas zonas se deslizan en vez de
    //   aplastarse o desbordar.
    // - DESPLEGABLE: botón con la zona activa; ocupa lo que mide su etiqueta,
    //   útil cuando el ancho aprieta o hay muchísimas zonas.
    //
    // En ambos casos el `TabController` sigue siendo la fuente de verdad de
    // la zona activa: carrusel y menú solo llaman a `animateTo`.
    final zoneSelectorStyle = ref.watch(salesZoneSelectorProvider);
    final useZoneTabs =
        zoneSelectorStyle == SalesZoneSelectorStyle.carousel;

    Widget buildZoneTabs() {
      final activeIndex =
          (_tabController?.index ?? 0).clamp(0, zones.length - 1);
      _ensureActiveZoneTabVisible(zones[activeIndex].id);
      // Carcasa del switch: un solo contenedor con fondo suave y los
      // segmentos dentro. El segmento activo es el que se pinta lleno, como
      // el pulgar de un switch.
      return Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: SalesTheme.secondary,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: SalesTheme.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < zones.length; i++) ...[
              if (i > 0) const SizedBox(width: 2),
              _ZoneTab(
                key: _zoneTabKeys.putIfAbsent(
                  zones[i].id,
                  () => GlobalKey(debugLabel: 'zoneTab-${zones[i].id}'),
                ),
                label: zones[i].name,
                selected: i == activeIndex,
                onTap: () => _tabController?.animateTo(i),
              ),
            ],
          ],
        ),
      );
    }

    Widget buildZoneSelector() {
      final activeIndex =
          (_tabController?.index ?? 0).clamp(0, zones.length - 1);
      final activeZone = zones[activeIndex];

      return PopupMenuButton<int>(
        tooltip: 'Cambiar de zona',
        position: PopupMenuPosition.under,
        onSelected: (index) => _tabController?.animateTo(index),
        itemBuilder: (_) => zones.asMap().entries.map((entry) {
          final selected = entry.key == activeIndex;
          return PopupMenuItem<int>(
            value: entry.key,
            child: Row(
              children: [
                SizedBox(
                  width: 24,
                  child: selected
                      ? const Icon(
                          Icons.check_rounded,
                          size: 18,
                          color: SalesTheme.primary,
                        )
                      : null,
                ),
                Expanded(
                  child: Text(
                    entry.value.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight:
                          selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected
                          ? SalesTheme.foreground
                          : SalesTheme.mutedForeground,
                    ),
                  ),
                ),
              ],
            ),
          );
        }).toList(),
        child: Container(
          // 44 dp de lado menor: criterio de aceptación 7.
          constraints: const BoxConstraints(minHeight: 44, maxWidth: 260),
          padding: EdgeInsets.symmetric(
            horizontal: isCompact ? 12 : 14,
            vertical: 8,
          ),
          decoration: BoxDecoration(
            color: SalesTheme.secondary,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: SalesTheme.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.place_outlined,
                size: 18,
                color: SalesTheme.mutedForeground,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  activeZone.name,
                  maxLines: 1,
                  // §3 del PRD: ninguna etiqueta se parte a mitad de palabra.
                  overflow: TextOverflow.ellipsis,
                  softWrap: false,
                  style: TextStyle(
                    fontSize: isCompact ? 14 : 15,
                    fontWeight: FontWeight.w700,
                    color: SalesTheme.foreground,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
              if (zones.length > 1) ...[
                const SizedBox(width: 6),
                const Icon(
                  Icons.expand_more_rounded,
                  size: 20,
                  color: SalesTheme.mutedForeground,
                ),
              ],
            ],
          ),
        ),
      );
    }

    Widget buildIndicators() {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!canSell) ...[
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 6,
              ),
              decoration: BoxDecoration(
                color: Colors.red.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: Colors.red.withValues(alpha: 0.22),
                ),
              ),
              child: Text(
                isCompact ? 'Cerrada' : 'Caja cerrada',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Colors.red,
                ),
              ),
            ),
            SizedBox(width: isCompact ? 8 : 12),
          ],
          _buildStatusIndicator(
            count: availableCount,
            label: isCompact ? '' : 'disponible',
            color: SalesTheme.success,
          ),
          SizedBox(width: isCompact ? 8 : 16),
          _buildStatusIndicator(
            count: occupiedCount,
            label: isCompact ? '' : 'ocupada',
            color: SalesTheme.warning,
          ),
          // Mesas por fila. Solo tiene sentido sobre la cuadrícula: el plano
          // del salón dibuja las mesas en su posición física.
          if (viewMode == SalesZoneViewMode.grid) ...[
            SizedBox(width: isCompact ? 8 : 16),
            SalesColumnsControl(compact: isCompact),
          ],
          if (!isCompact) ...[
            const SizedBox(width: 12),
            const SalesZoomControl(),
            const SizedBox(width: 12),
          ] else
            const SizedBox(width: 8),
          // Toggle carrusel ↔ desplegable para el selector de zonas.
          // Solo tiene sentido con más de una zona.
          if (zones.length > 1)
            IconButton(
              onPressed: () =>
                  ref.read(salesZoneSelectorProvider.notifier).toggle(),
              icon: Icon(
                useZoneTabs
                    ? Icons.arrow_drop_down_circle_outlined
                    : Icons.view_carousel_outlined,
                size: 20,
                color: SalesTheme.mutedForeground,
              ),
              tooltip: useZoneTabs
                  ? 'Zonas en desplegable'
                  : 'Zonas en carrusel',
              padding: const EdgeInsets.all(8),
              constraints: const BoxConstraints(
                minWidth: 36,
                minHeight: 36,
              ),
            ),
          // Toggle cuadrícula ↔ floor map. Mantiene el grid histórico y
          // permite ver las mesas en su posición física del salón.
          IconButton(
            onPressed: () =>
                ref.read(salesViewModeProvider.notifier).toggle(),
            icon: Icon(
              viewMode == SalesZoneViewMode.map
                  ? Icons.grid_view_rounded
                  : Icons.map_outlined,
              size: 20,
              color: SalesTheme.mutedForeground,
            ),
            tooltip: viewMode == SalesZoneViewMode.map
                ? 'Ver en cuadrícula'
                : 'Ver plano del salón',
            padding: const EdgeInsets.all(8),
            constraints: const BoxConstraints(
              minWidth: 36,
              minHeight: 36,
            ),
          ),
          IconButton(
            onPressed: _loadData,
            icon: const Icon(
              Icons.refresh_rounded,
              size: 20,
              color: SalesTheme.mutedForeground,
            ),
            tooltip: 'Actualizar',
            padding: const EdgeInsets.all(8),
            constraints: const BoxConstraints(
              minWidth: 36,
              minHeight: 36,
            ),
          ),
        ],
      );
    }

    // La cabecera se apila o va en una sola fila según el ancho REAL, no
    // según el breakpoint global.
    //
    // Con `isCompact` (width < 480) la tablet de 600 dp entraba por la rama de
    // una fila, donde el desplegable (~190 dp) y los indicadores con zoom,
    // mapa y refresco (~490 dp) piden 680 dp sobre 552 útiles: el `Spacer`
    // quedaba negativo y reventaba con RenderFlex overflow.
    //
    // 900 dp es el piso donde la fila única entra con holgura incluso con un
    // nombre de zona largo.
    final stackedHeader = MediaQuery.sizeOf(context).width < 900;

    PreferredSizeWidget? appBarWidget;
    if (hasZones && _tabController != null) {
      if (stackedHeader) {
        // El desplegable ocupa una línea fija, así que ya no hay que reservar
        // altura para el wrap de pestañas: 152 → 116 dp recuperados para las
        // mesas.
        appBarWidget = PreferredSize(
          preferredSize: const Size.fromHeight(116),
          child: AppBar(
            backgroundColor: SalesTheme.background,
            elevation: 0,
            automaticallyImplyLeading: false,
            toolbarHeight: 116,
            titleSpacing: 0,
            title: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (useZoneTabs)
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: buildZoneTabs(),
                    )
                  else
                    buildZoneSelector(),
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: buildIndicators(),
                  ),
                ],
              ),
            ),
          ),
        );
      } else {
        // Anti-overflow: las tabs hacen Wrap automático a una 2da fila
        // cuando no caben (pantallas chicas tipo 1024×768 con muchas
        // zonas). Indicadores se quedan fijos a la derecha. Subimos
        // `toolbarHeight` para que cuando se dispare el wrap haya
        // espacio para la 2da fila — si solo hay una fila, queda un
        // poco de aire arriba/abajo, prefiero eso a recortar texto.
        final isCompactDesk = ResponsiveHelper.isCompactDesktop(context);
        final hPadding = isCompactDesk ? 16.0 : 24.0;
        appBarWidget = AppBar(
          backgroundColor: SalesTheme.background,
          elevation: 0,
          automaticallyImplyLeading: false,
          toolbarHeight: 80,
          titleSpacing: 0,
          title: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: hPadding,
              vertical: 8,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // El carrusel toma el espacio que sobre y hace scroll
                // horizontal cuando hay muchas zonas: nunca empuja a los
                // indicadores ni desborda. El desplegable, en cambio, pide
                // solo lo que mide su etiqueta.
                if (useZoneTabs) ...[
                  Expanded(
                    // Con mouse también: muchas zonas en una PC sin pantalla
                    // táctil no se alcanzaban.
                    child: MouseDragScroll(
                      builder: (_, controller) => SingleChildScrollView(
                        controller: controller,
                        scrollDirection: Axis.horizontal,
                        child: buildZoneTabs(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  // Los indicadores se quedan fijos a la derecha con su ancho
                  // natural — son el bloque que no se puede aplastar.
                  buildIndicators(),
                ] else ...[
                  buildZoneSelector(),
                  const SizedBox(width: 12),
                  // Con desplegable el selector es ancho fijo (hasta 260 dp),
                  // así que los indicadores necesitan poder deslizarse: en
                  // 900 dp justos la suma de ambos no entra y sin el scroll
                  // reventaba con RenderFlex overflow.
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        reverse: true,
                        child: buildIndicators(),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      }
    }

    final isOffline = ref.watch(byZoneVmProvider.select((s) => s.isOffline));
    final lastSyncAt =
        ref.watch(byZoneVmProvider.select((s) => s.lastSyncAt));

    return Scaffold(
      backgroundColor: SalesTheme.background,
      appBar: appBarWidget,
      body: RefreshIndicator(
        color: SalesTheme.primary,
        onRefresh: () async {
          await ref.read(byZoneVmProvider.notifier).load(widget.businessId);
        },
        child: Column(
          children: [
            if (isOffline)
              _OfflineBanner(lastSyncAt: lastSyncAt),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(String message, {IconData? icon}) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null)
            Icon(icon, size: 64, color: SalesTheme.mutedForeground),
          const SizedBox(height: 16),
          Text(
            message,
            style: SalesTheme.textTheme.bodyLarge?.copyWith(
              color: SalesTheme.mutedForeground,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState(String error) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.error_outline,
            size: 64,
            color: SalesTheme.destructive,
          ),
          const SizedBox(height: 16),
          Text(
            'Error: $error',
            style: SalesTheme.textTheme.bodyMedium?.copyWith(
              color: SalesTheme.destructive,
            ),
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            onPressed: _loadData,
            icon: const Icon(Icons.refresh),
            label: const Text('Reintentar'),
            style: ElevatedButton.styleFrom(
              backgroundColor: SalesTheme.primary,
              foregroundColor: Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  /// Construye un indicador de estado (disponibles/ocupadas)
  Widget _buildStatusIndicator({
    required int count,
    required String label,
    required Color color,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Dot circular de 12x12px
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6), // gap-2
        // Texto del indicador
        Text(
          label.isEmpty
              ? '$count'
              : '$count $label${count != 1 ? 's' : ''}',
          style: const TextStyle(
            fontSize: 14, // text-sm
            fontWeight: FontWeight.w400, // Regular
            color: SalesTheme.mutedForeground,
            height: 1.25, // line-height 20px
          ),
        ),
      ],
    );
  }
}

/// Segmento del switch de zonas. 32 dp de alto; el activo se pinta lleno
/// (como el pulgar de un switch) y los demás quedan transparentes sobre la
/// carcasa. Vive fuera del `TabBar` de Material a propósito: necesitamos que
/// la fila sea desplazable y que cada etiqueta pida su ancho natural sin
/// repartirse el espacio en partes iguales.
class _ZoneTab extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ZoneTab({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          constraints: const BoxConstraints(minHeight: 32, maxWidth: 200),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? SalesTheme.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: SalesTheme.primary.withValues(alpha: 0.28),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Text(
            label,
            maxLines: 1,
            // §3 del PRD: ninguna etiqueta se parte a mitad de palabra.
            overflow: TextOverflow.ellipsis,
            softWrap: false,
            style: TextStyle(
              fontSize: 13,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
              letterSpacing: -0.1,
              color: selected ? Colors.white : SalesTheme.mutedForeground,
            ),
          ),
        ),
      ),
    );
  }
}

class _ZoneGrid extends ConsumerStatefulWidget {
  final String zoneId;
  final bool canOpenTables;
  const _ZoneGrid({required this.zoneId, required this.canOpenTables});

  @override
  ConsumerState<_ZoneGrid> createState() => _ZoneGridState();
}

class _ZoneGridState extends ConsumerState<_ZoneGrid> {
  @override
  void initState() {
    super.initState();
    _loadInitialStatusIfNeeded();
  }

  void _loadInitialStatusIfNeeded() {
    // La carga global ya trae todas las zonas; solo consulta por separado
    // si todavía no hay datos. El sondeo periódico vive en la vista padre
    // y se limita a la zona activa.
    final vm = ref.read(byZoneVmProvider.notifier);
    final hasData = ref
        .read(byZoneVmProvider)
        .statusByZone
        .containsKey(widget.zoneId);
    if (!hasData && !vm.isBusinessStatusFetchInFlight) {
      unawaited(vm.loadZoneStatus(widget.zoneId));
    }
  }

  @override
  Widget build(BuildContext context) {
    // Only rebuild when this specific zone's tables change
    final tables = ref.watch(
      byZoneVmProvider.select((s) => s.statusByZone[widget.zoneId]),
    );
    final zoneLoading = ref.watch(byZoneVmProvider.select((s) => s.loading));
    final zoneError = ref.watch(
      byZoneVmProvider.select((s) => s.errorByZone[widget.zoneId]),
    );

    if (tables == null) {
      return const ZoneTablesSkeleton();
    }

    if (zoneError != null && !zoneLoading && tables.isEmpty) {
      return Center(
        child: TextButton.icon(
          onPressed: () =>
              ref.read(byZoneVmProvider.notifier).loadZoneStatus(widget.zoneId),
          icon: const Icon(Icons.refresh),
          label: const Text('Reintentar'),
        ),
      );
    }

    if (tables.isEmpty) {
      return const Center(child: Text('No hay mesas en esta zona'));
    }

    return Column(
      children: [
        // 2026-05-13: el control de zoom se mudó al AppBar superior
        // (al lado de los indicadores disponible/ocupada), para que sea
        // accesible globalmente sin duplicarse en cada zone grid.
        if (!widget.canOpenTables)
          Builder(
            builder: (innerContext) {
              // Si el usuario tiene `caja.apertura`, el banner es clickeable
              // y abre el modal directo desde aqui — evita el viaje
              // Caja > Abrir > volver. Owners y cajeros con permiso lo ven
              // como CTA. Sin permiso, queda como aviso pasivo.
              final canOpenCash = ref
                  .read(sessionProvider.notifier)
                  .hasPermission('caja.apertura');
              final card = Container(
                margin: const EdgeInsets.fromLTRB(24, 16, 24, 0),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: Colors.red.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.red.withValues(alpha: 0.2)),
                ),
                child: Row(
                  children: [
                    Icon(
                      canOpenCash ? Icons.lock_open : Icons.lock_outline,
                      size: 16,
                      color: Colors.red,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        canOpenCash
                            ? 'Caja cerrada — toca para abrir'
                            : 'Caja cerrada. Abre caja para abrir mesas.',
                        style: const TextStyle(
                          color: Colors.red,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (canOpenCash) ...[
                      const SizedBox(width: 4),
                      const Icon(
                        Icons.chevron_right,
                        size: 18,
                        color: Colors.red,
                      ),
                    ],
                  ],
                ),
              );
              if (!canOpenCash) return card;
              return InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () {
                  showDialog(
                    context: innerContext,
                    barrierDismissible: false,
                    builder: (_) => const OpenCashDialog(),
                  );
                },
                child: card,
              );
            },
          ),
        // Eliminamos los indicadores de estado aquí, ya que están en el AppBar
        // y se actualizarán dinámicamente según la zona seleccionada
        // Grid
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final isCompact = ResponsiveHelper.isMobile(context);
              // Zoom factor: lee `salesZoomProvider`. Aplica el multiplicador
              // sobre el ancho base 220 para que el cajero pueda ajustar la
              // densidad del grid (mas columnas con zoom out, menos con
              // zoom in). Persistente via shared_preferences.
              final zoom = ref.watch(salesZoomProvider);
              // Monitores cuadrados 1024×768 entran como compactDesktop:
              // padding y gap reducidos respecto al desktop grande, sin
              // forzar el modo mobile (que cambia el shell completo).
              final isCompactDesk = ResponsiveHelper.isCompactDesktop(context);

              // El margen se decide por el ancho REAL del grid, no por el
              // breakpoint global. Al bajar `mobile` a 480 (PRD §6), la
              // tablet de 7" en vertical (533 dp) dejó de ser "compacta" y
              // pasó a los márgenes de 48 dp: con 485 dp útiles ya no caben
              // dos tarjetas de 240 + separación, y el grid colapsaba a UNA
              // mesa por fila. Con el margen estrecho caben dos de 242.
              final isNarrow = constraints.maxWidth < 600;

              // Desktop: 20px vertical / 24px horizontal y separación de 16,
              // como el diseño. Los otros dos buckets conservan los valores
              // afinados en el PRD responsive para que quepan 2 mesas.
              final padding = isNarrow
                  ? const EdgeInsets.fromLTRB(12, 6, 12, 12)
                  : isCompactDesk
                      ? const EdgeInsets.fromLTRB(14, 4, 14, 14)
                      : const EdgeInsets.fromLTRB(24, 20, 24, 20);
              final horizontalPad = isNarrow
                  ? 24.0
                  : isCompactDesk
                      ? 28.0
                      : 48.0;
              final gap = isCompactDesk ? 12.0 : SalesTheme.tableGridGap;
              // compactDesk usaba 110px, pero el TableCard internamente se
              // dibuja a 140 (SalesTheme.tableCardHeight). El delta de 30px
              // hacía que el nombre del mesero/cliente se desbordara por
              // debajo del borde del card en tablets que caen en este bucket.
              // Unificamos a 140 para que el grid y el card hablen el mismo idioma.
              final cardHeight = SalesTheme.tableCardHeight;
              final baseCardWidth = isCompactDesk ? 180.0 : 220.0;
              final availableWidth = constraints.maxWidth - horizontalPad;

              // Preferencia explícita de "mesas por fila" (persistida por
              // dispositivo). En automático se mantiene el cálculo histórico.
              final fixedColumns = ref.watch(salesTableColumnsProvider);

              int columns;
              if (fixedColumns != salesTableColumnsAuto) {
                columns = fixedColumns.clamp(
                  salesTableColumnsMin,
                  salesTableColumnsMax,
                );
                // Piso de seguridad: por debajo de ~110 dp por celda el card
                // deja de ser legible incluso truncando. Solo se activa en
                // pantallas muy angostas con un valor alto guardado desde
                // otro equipo.
                while (columns > 1 &&
                    (availableWidth - ((columns - 1) * gap)) / columns < 110) {
                  columns--;
                }
              } else {
                if (isCompact) {
                  columns = 2;
                } else {
                  columns =
                      ((availableWidth + gap) /
                              ((baseCardWidth * zoom) + gap))
                          .floor()
                          .clamp(1, 10);
                }

                // Ningún mosaico por debajo del mínimo que el propio card
                // declara (PRD responsive, criterio §11.2). El cálculo de
                // arriba parte de un ancho OBJETIVO (220, o 180 en
                // compactDesk) y rendía celdas de 227 dp en horizontal y 234
                // en vertical: como TableCard tiene BoxConstraints(minWidth:
                // 240) no puede encogerse, y lo que se recortaba era el
                // texto. Bajamos columnas hasta que la celda respete el
                // mínimo.
                //
                // El zoom del cajero puede AGRANDAR la celda, no encogerla
                // por debajo de este piso: ahí el card se rompe, no se
                // adapta. Con columnas FIJAS el usuario pidió lo contrario
                // explícitamente, por eso ese caso no pasa por aquí.
                while (columns > 1 &&
                    (availableWidth - ((columns - 1) * gap)) / columns <
                        kTableCardMinWidth) {
                  columns--;
                }
              }

              // Calcular el ancho REAL de cada card
              final totalGaps = (columns - 1) * gap;
              final cardWidth = (availableWidth - totalGaps) / columns;

              // Calcular aspect ratio dinámico: cardWidth / cardHeight
              final aspectRatio = cardWidth / cardHeight;

              return GridView.builder(
                padding: padding,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  childAspectRatio: aspectRatio, // Dinámico
                  crossAxisSpacing: gap,
                  mainAxisSpacing: gap,
                ),
                itemCount: tables.length,
                itemBuilder: (context, index) {
                  final table = tables[index];
                  final opening = ref
                      .watch(byZoneVmProvider.select(
                        (s) => s.openingTables.contains(table.tableId),
                      ));
                  // Abono: el saldo vive en la mesa física, así que se
                  // muestra aunque la mesa esté libre — lo que quedó de
                  // anoche se consume hoy. Fail-soft: sin módulo o sin red
                  // el mapa viene vacío y el salón se ve como siempre.
                  final depositBalance = ref
                      .watch(_zoneDepositBalancesProvider)
                      .maybeWhen(
                        data: (map) => map[table.tableId]?.balance,
                        orElse: () => null,
                      );
                  return TableCard(
                    table: ventasTableFromStatus(table),
                    isOpening: opening,
                    enabled: widget.canOpenTables,
                    depositBalance: depositBalance,
                    onTap: widget.canOpenTables
                        ? () => _handleTableAction(context, ref, table)
                        : null,
                    // PRD-12 F3: long-press en mesa ocupada → unir con
                    // otra mesa ocupada. Solo activo cuando la mesa
                    // tiene sesión abierta (sessionId != null).
                    // No permitir "unir mesas" sobre un borrador local sin
                    // sincronizar: no existe sesión real en el server que
                    // fusionar (rompería). Solo mesas con sesión real.
                    onLongPress:
                        widget.canOpenTables &&
                            table.sessionId != null &&
                            !table.isPendingSync
                        ? () => _handleTableLongPress(
                            context, ref, table, widget.zoneId)
                        : null,
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Vista de floor map de una zona. Espejo de [_ZoneGrid] (mismo estado
/// de la zona activa y handlers de cajero) pero dibujando las mesas en su
/// posición física en vez de en cuadrícula. Reúsa la geometría que el
/// viewmodel cargó en `layoutByZone` y la fusiona con el estado en vivo
/// (`statusByZone`) por `tableId`.
class _ZoneFloorMapView extends ConsumerStatefulWidget {
  final String zoneId;
  final bool canOpenTables;

  /// Cuando es `true` (default) el mapa muestra el botón de expandir. En
  /// la vista a pantalla completa se pasa `false` para no anidar otro.
  final bool allowExpand;

  const _ZoneFloorMapView({
    required this.zoneId,
    required this.canOpenTables,
    this.allowExpand = true,
  });

  @override
  ConsumerState<_ZoneFloorMapView> createState() => _ZoneFloorMapViewState();
}

class _ZoneFloorMapViewState extends ConsumerState<_ZoneFloorMapView> {
  @override
  void initState() {
    super.initState();
    // Geometría fresca al montar (refleja ediciones hechas en Ajustes).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref
          .read(byZoneVmProvider.notifier)
          .loadZoneLayout(widget.zoneId, force: true);
    });
    _loadInitialStatusIfNeeded();
  }

  void _loadInitialStatusIfNeeded() {
    // Mismo criterio que _ZoneGrid: no duplicar la carga global en vuelo.
    final vm = ref.read(byZoneVmProvider.notifier);
    final hasData = ref
        .read(byZoneVmProvider)
        .statusByZone
        .containsKey(widget.zoneId);
    if (!hasData && !vm.isBusinessStatusFetchInFlight) {
      unawaited(vm.loadZoneStatus(widget.zoneId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(
      byZoneVmProvider.select((s) => s.statusByZone[widget.zoneId]),
    );
    final layout = ref.watch(
      byZoneVmProvider.select((s) => s.layoutByZone[widget.zoneId]),
    );
    final openingTables = ref.watch(
      byZoneVmProvider.select((s) => s.openingTables),
    );

    // Esperamos a tener la geometría (fuente de las posiciones). El
    // estado puede llegar después; las mesas sin fila de estado se pintan
    // como disponibles.
    if (layout == null || status == null) {
      return const ZoneTablesSkeleton();
    }

    if (layout.isEmpty) {
      return const Center(child: Text('No hay mesas en esta zona'));
    }

    final statusByTableId = {for (final ts in status) ts.tableId: ts};

    // Mismo saldo que la cuadrícula. `.value` conserva el dato anterior
    // mientras el provider se refresca, así el badge no parpadea.
    final deposits = ref.watch(_zoneDepositBalancesProvider).value ?? const {};
    final depositByTableId = {
      for (final e in deposits.entries) e.key: e.value.balance,
    };

    return Column(
      children: [
        if (!widget.canOpenTables)
          Container(
            margin: const EdgeInsets.fromLTRB(24, 16, 24, 0),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.red.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.red.withValues(alpha: 0.2)),
            ),
            child: const Row(
              children: [
                Icon(Icons.lock_outline, size: 16, color: Colors.red),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Caja cerrada. Abre caja para abrir mesas.',
                    style: TextStyle(
                      color: Colors.red,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: ZoneFloorMap(
            tables: layout,
            statusByTableId: statusByTableId,
            openingTableIds: openingTables,
            enabled: widget.canOpenTables,
            onTapTable: (ts) => _handleTableAction(context, ref, ts),
            onLongPressTable: (ts) =>
                _handleTableLongPress(context, ref, ts, widget.zoneId),
            onExpand: widget.allowExpand ? () => _openFullscreen() : null,
            depositByTableId: depositByTableId,
          ),
        ),
      ],
    );
  }

  /// Abre el plano a pantalla completa en una ruta nueva. Reusa la misma
  /// vista (con su realtime y handlers) pero sin el botón de expandir.
  void _openFullscreen() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          backgroundColor: SalesTheme.background,
          appBar: AppBar(
            backgroundColor: SalesTheme.background,
            elevation: 0,
            title: const Text(
              'Plano del salón',
              style: TextStyle(
                color: SalesTheme.foreground,
                fontWeight: FontWeight.w700,
              ),
            ),
            iconTheme: const IconThemeData(color: SalesTheme.foreground),
          ),
          body: _ZoneFloorMapView(
            zoneId: widget.zoneId,
            canOpenTables: widget.canOpenTables,
            allowExpand: false,
          ),
        ),
      ),
    );
  }
}

/// Long-press en una mesa ocupada → qué se puede hacer con ella.
///
/// Antes el long-press iba DIRECTO a "Unir mesas". Ahora hay dos cosas que se
/// resuelven mirando el salón, así que se pregunta cuál. Si el operador no
/// puede reasignar meseros, se salta el menú y se va derecho a unir: no tiene
/// sentido una hoja de una sola opción.
Future<void> _handleTableLongPress(
  BuildContext context,
  WidgetRef ref,
  TableStatus ts,
  String zoneId,
) async {
  final canReassign = operatorIsOwner(ref) ||
      operatorHasPermission(ref, 'ventas.mesas.reasignar_mesero');
  if (!canReassign) {
    return _handleMergeTable(context, ref, ts, zoneId);
  }

  final action = await showModalBottomSheet<String>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Row(
              children: [
                Text(
                  'Mesa ${ts.code}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                  ),
                ),
                if ((ts.waiterName ?? '').trim().isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Text(
                    '· ${ts.waiterName}',
                    style: const TextStyle(
                      color: Color(0xFF64748B),
                      fontSize: 14,
                    ),
                  ),
                ],
              ],
            ),
          ),
          ListTile(
            leading: const Icon(Icons.person_search_outlined),
            title: const Text('Asignar a otro mesero'),
            subtitle: const Text(
              'Lo ya consumido queda con quien lo digitó',
            ),
            onTap: () => Navigator.of(ctx).pop('reassign'),
          ),
          ListTile(
            leading: const Icon(Icons.merge_type_rounded),
            title: const Text('Unir con otra mesa'),
            onTap: () => Navigator.of(ctx).pop('merge'),
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );

  if (action == null || !context.mounted) return;
  if (action == 'merge') {
    return _handleMergeTable(context, ref, ts, zoneId);
  }
  return _handleReassignWaiter(context, ref, ts, zoneId);
}

/// Abre el diálogo de reasignación y refresca la zona si cambió algo: la
/// tarjeta tiene que pasar a decir el nombre nuevo de inmediato, que es la
/// señal de que funcionó.
Future<void> _handleReassignWaiter(
  BuildContext context,
  WidgetRef ref,
  TableStatus ts,
  String zoneId,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final sessionId = ts.sessionId;
  if (sessionId == null || sessionId.isEmpty) {
    messenger.showAppSnackBar(
      const SnackBar(
        content: Text('Esta mesa no tiene cuenta abierta para asignar.'),
      ),
    );
    return;
  }

  final String businessId;
  try {
    businessId = await BusinessResolver.ensure('auto');
  } catch (e) {
    if (!context.mounted) return;
    messenger.showAppSnackBar(
      SnackBar(content: Text('No se pudo identificar el negocio: $e')),
    );
    return;
  }
  if (!context.mounted) return;

  final changed = await showReassignWaiterDialog(
    context,
    ref,
    businessId: businessId,
    sessionId: sessionId,
    tableLabel: 'Mesa ${ts.code}',
    currentWaiterName: ts.waiterName,
  );

  if (!changed || !context.mounted) return;
  await ref
      .read(byZoneVmProvider.notifier)
      .loadZoneStatus(zoneId, emitError: false);
}

/// PRD-12 F3: long-press en mesa ocupada → abre dialog "Unir mesas"
/// en modo `mergeOnly`. Solo lista mesas también ocupadas como
/// destino. Tras un merge exitoso refresca la zona [zoneId] (mesa
/// origen quedó vacía) — la zona destino se refresca al volver.
///
/// Top-level para compartirse entre el grid ([_ZoneGrid]) y el floor
/// map ([_ZoneFloorMapView]) sin duplicar el flujo de cajero.
Future<void> _handleMergeTable(
  BuildContext context,
  WidgetRef ref,
  TableStatus ts,
  String zoneId,
) async {
    final messenger = ScaffoldMessenger.of(context);
    final sessionId = ts.sessionId;
    if (sessionId == null || sessionId.isEmpty) {
      messenger.showAppSnackBar(
        const SnackBar(
          content: Text('Esta mesa no tiene cuenta abierta para unir.'),
        ),
      );
      return;
    }

    // Resolver businessId vía resolver canónico.
    final String businessId;
    try {
      businessId = await BusinessResolver.ensure('auto');
    } catch (e) {
      if (!context.mounted) return;
      messenger.showAppSnackBar(
        SnackBar(
          content: Text('No se pudo identificar el negocio: $e'),
        ),
      );
      return;
    }
    if (!context.mounted) return;

    final tableLabel = ts.code;

    final merged = await showTransferSessionDialog(
      context,
      ref,
      businessId: businessId,
      sourceSessionId: sessionId,
      sourceTableId: ts.tableId,
      sourceTableLabel: tableLabel,
      // En modo merge no mostramos items individuales — siempre va
      // toda la cuenta. Pasamos lista vacía para no cargar nada extra.
      items: const [],
      mergeOnly: true,
    );

    if (!merged) return;
    if (!context.mounted) return;

    // Refrescar la zona actual: la mesa origen ya no tiene cuenta.
    await ref
        .read(byZoneVmProvider.notifier)
        .loadZoneStatus(zoneId, emitError: false);
  }

  Future<void> _handleTableAction(
    BuildContext context,
    WidgetRef ref,
    TableStatus ts,
  ) async {
    // Cuentas en revisión (20261010_0020): se resuelven o se elige abrir la
    // cuenta de la mesa ANTES de abrirla. Nunca se cobran ni se mezclan solas.
    if (ts.reviewOrdersCount > 0) {
      final openTable = await showReviewAccountsSheet(context, ref, ts);
      if (!openTable || !context.mounted) return;
    }

    final cashierVm = ref.read(cashierViewModelProvider);
    final isCashOpen = await cashierVm.ensureCashOpenFast();
    if (!isCashOpen) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showAppSnackBar(
        const SnackBar(
          content: Text('Debes abrir la caja antes de abrir una mesa.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    final byZone = ref.read(byZoneVmProvider.notifier);
    final opening = ref
        .read(byZoneVmProvider)
        .openingTables
        .contains(ts.tableId);
    if (opening) return;

    byZone.setOpening(ts.tableId, true);

    final session = ref.read(sessionProvider);
    final businessIdForGate = ref.read(byZoneVmProvider).businessId ??
        session.activeBusinessId;

    // ── Multimesero gate ──────────────────────────────────────────────
    // Si el negocio tiene multimesero activo, este flujo identifica al
    // mesero ANTES de navegar a la mesa. Reemplaza al check legacy de
    // "otro mesero" (que pide PIN del usuario logueado) por uno que
    // valida CUALQUIER PIN de empleado activo y guarda el "active waiter"
    // del dispositivo.
    //   - Mesa nueva → siempre pide PIN para identificar al opener.
    //   - Mesa existente abierta por el activeWaiter → pasa directo.
    //   - Mesa existente abierta por otro → pide PIN para identificar al
    //     que entra (sin cambiar el opened_by original).
    //
    // SOLO APLICA AL ROL `mesero`. Owner/admin/manager/cajero operan en
    // nombre del negocio y no necesitan identificarse vía PIN —
    // entran a cualquier mesa directo. El cajero también porque suele
    // hacer cobros en cualquier mesa sin importar qué mesero la abrió.
    bool multimeseroEnabled = false;
    // Sub-opción "cada mesero es dueño de su mesa" (solo con multimesero).
    bool tableOwnerOnly = false;
    final isWaiterRole = session.activeRole == PosRole.mesero;
    if (isWaiterRole && businessIdForGate != null && businessIdForGate.isNotEmpty) {
      try {
        // timeout: sin internet esta lectura podía colgar y dejar el tap de
        // la mesa muerto (con `openingTables` marcado). 3s y default OFF.
        final modes = await ref
            .read(multimeseroRepositoryProvider)
            .readModes(businessIdForGate)
            .timeout(const Duration(seconds: 3));
        multimeseroEnabled = modes.enabled;
        tableOwnerOnly = modes.tableOwnerOnly;
      } catch (_) {
        // Sin respuesta a tiempo: lo último guardado en este equipo. Suponer
        // OFF saltaba el PIN y la mesa quedaba a nombre de la cuenta logueada
        // (y su comanda y su factura con ella). Solo sin nada guardado se
        // asume OFF, para no romper el flujo operativo.
        try {
          final cached = await ref
              .read(multimeseroRepositoryProvider)
              .readCachedModes(businessIdForGate);
          multimeseroEnabled = cached.enabled;
          tableOwnerOnly = cached.tableOwnerOnly;
        } catch (_) {
          multimeseroEnabled = false;
          tableOwnerOnly = false;
        }
      }
      // Sin multimesero no hay PIN que identifique a nadie: un mesero que
      // quedó de una entrada anterior (o de cuando el modo estaba prendido)
      // no puede firmar esta mesa ni sus productos.
      if (!multimeseroEnabled) {
        ref.read(activeWaiterProvider.notifier).clear();
      }
    }

    if (multimeseroEnabled && businessIdForGate != null) {
      // Siempre pedir PIN cuando el rol del device es mesero y multimesero
      // está activo. Antes había un short-circuit que comparaba el
      // `activeWaiter` cacheado contra el `opened_by_employee_id` de la
      // sesión y si coincidía, dejaba pasar sin PIN. Eso causaba el bug
      // de "a veces pide, a veces no" porque el cache sobrevivía entre
      // taps. El feature de multimesero existe para AUDITAR quién accede
      // a cada mesa — la única forma de garantizar la auditoría es
      // pedir PIN en cada entrada.
      if (!context.mounted) {
        byZone.setOpening(ts.tableId, false);
        return;
      }
      final waiter = await showWaiterPinModal(
        context,
        ref,
        businessId: businessIdForGate,
        title: ts.sessionId == null
            ? 'Identifícate'
            : 'Identifícate para entrar',
        subtitle: ts.sessionId == null
            ? 'Ingresa tu PIN para abrir la mesa ${ts.code}'
            : 'Ingresa tu PIN para registrar tu actividad en la mesa ${ts.code}',
      );
      if (waiter == null) {
        byZone.setOpening(ts.tableId, false);
        return;
      }

      final sessionId = ts.sessionId;
      if (tableOwnerOnly && sessionId != null && sessionId.isNotEmpty) {
        if (!context.mounted) {
          byZone.setOpening(ts.tableId, false);
          return;
        }
        final canEnter = await _checkTableOwnership(
          context,
          ref,
          ts: ts,
          sessionId: sessionId,
          waiter: waiter,
        );
        if (!canEnter) {
          byZone.setOpening(ts.tableId, false);
          return;
        }
      }
    }

    // Mesa ocupada por otro mesero (LEGACY — solo cuando multimesero está OFF):
    // - el dueño entra sin PIN
    // - admin/supervisor/cajero pueden abrir cualquier mesa sin PIN extra
    // - otro mesero puede entrar, usando SU propio PIN
    final isOtherWaiterTable =
        !multimeseroEnabled && ts.sessionId != null && !ts.isOwn;
    final canBypassPin =
        session.activeRole == PosRole.administrador ||
        session.activeRole == PosRole.supervisor ||
        session.activeRole == PosRole.cajero;
    final isWaiter = session.activeRole == PosRole.mesero;
    if (isOtherWaiterTable && !isWaiter && !canBypassPin) {
      if (!context.mounted) {
        byZone.setOpening(ts.tableId, false);
        return;
      }
      ScaffoldMessenger.of(context).showAppSnackBar(
        const SnackBar(
          content: Text(
            'Solo administradores, supervisores, cajeros u otro mesero con PIN pueden abrir esta mesa.',
          ),
          backgroundColor: Colors.red,
        ),
      );
      byZone.setOpening(ts.tableId, false);
      return;
    }
    if (isOtherWaiterTable && isWaiter && !canBypassPin) {
      if (!context.mounted) {
        byZone.setOpening(ts.tableId, false);
        return;
      }
      final authorized = await showCurrentUserPinVerificationModal(
        context,
        ref,
        title: 'Mesa de otro mesero',
        subtitle:
            'Ingresa tu PIN para abrir esta mesa. El acceso quedará registrado con tu usuario.',
      );
      if (!authorized) {
        byZone.setOpening(ts.tableId, false);
        return;
      }

      final sessionId = ts.sessionId;
      if (sessionId != null && sessionId.isNotEmpty) {
        try {
          final repo = ref.read(salesRepositoryProvider);
          final actorName = session.userName?.trim().isNotEmpty == true
              ? session.userName!.trim()
              : 'Usuario';
          final ownerName = ts.waiterName?.trim().isNotEmpty == true
              ? ts.waiterName!.trim()
              : 'otro mesero';
          final stamp = DateTime.now().toLocal().toIso8601String();
          await repo.appendSessionNoteLine(
            sessionId: sessionId,
            line:
                '[ACCESO_MESA][$stamp] $actorName accedió a la mesa ${ts.code} asignada a $ownerName',
            businessId: session.activeBusinessId,
          );
        } catch (_) {
          // No bloqueamos la operación si falla la auditoría.
        }
      }
    }

    int peopleCount = 1;
    if (ts.sessionId == null) {
      final businessId =
          ref.read(byZoneVmProvider).businessId ??
          ref.read(sessionProvider).activeBusinessId;
      if (businessId != null && businessId.isNotEmpty) {
        // timeout + catch: esta lectura tiene fallback a cache pero puede
        // COLGAR sin internet (router sin WAN). Si no responde en 3s,
        // seguimos sin prompt (1 persona) — nunca dejar la mesa sin abrir.
        bool promptEnabled = false;
        try {
          promptEnabled = await ref
              .read(posSettingsRepositoryProvider)
              .getPromptPeopleCountOnTableOpen(businessId)
              .timeout(const Duration(seconds: 3));
        } catch (_) {}
        if (promptEnabled) {
          if (!context.mounted) {
            byZone.setOpening(ts.tableId, false);
            return;
          }
          final requestedCount = await _promptPeopleCount(context, ts.code);
          if (requestedCount == null) {
            byZone.setOpening(ts.tableId, false);
            return;
          }
          peopleCount = requestedCount;
        }
      }
    }

    // La apertura de mesa ocurre en TableOrderScreen; evitar doble openTable.
    byZone.setOpening(ts.tableId, false);
    if (!context.mounted) return;
    context.go(
      Uri(
        path: '${AppRoutes.sales}/table/${ts.tableId}',
        queryParameters: {
          'code': ts.code,
          'zone': ts.zoneId,
          'guests': peopleCount.toString(),
        },
      ).toString(),
    );
  }

  /// "Cada mesero es dueño de su mesa": solo quien abrió la mesa entra (el
  /// mesero con PIN, o la cuenta de admin/cajero que la abrió). Otro mesero ve
  /// de quién es y puede pedir a un supervisor que autorice con su PIN (cambio
  /// de turno, el dueño ya se fue). Devuelve true si puede entrar. Regla en
  /// `core/multimesero/table_ownership.dart`.
  Future<bool> _checkTableOwnership(
    BuildContext context,
    WidgetRef ref, {
    required TableStatus ts,
    required String sessionId,
    required ActiveWaiter waiter,
  }) async {
    // Se ve libre (cuenta huérfana sin órdenes): ni se consulta el dueño.
    if (_isEffectivelyEmpty(ts)) return true;

    ({String? employeeId, String? userId}) opener;
    try {
      opener = await ref
          .read(multimeseroRepositoryProvider)
          .tableOpener(sessionId)
          .timeout(const Duration(seconds: 3));
    } catch (e) {
      // Sin red no se sabe de quién es la mesa. Se deja entrar: una lectura
      // fallida nunca debe dejar una mesa sin atender.
      debugPrint('[multimesero] dueño de la mesa ${ts.code} no resuelto: $e');
      return true;
    }

    final decision = decideTableEntry(
      tableOwnerOnly: true,
      sessionId: sessionId,
      openerEmployeeId: opener.employeeId,
      openerUserId: opener.userId,
      waiter: waiter,
    );
    if (decision == TableEntryDecision.allowed) return true;
    if (!context.mounted) return false;

    final owner = ts.waiterName?.trim().isNotEmpty == true
        ? ts.waiterName!.trim()
        : 'otra persona';
    final wantsOverride = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: Text('La mesa ${ts.code} es de $owner'),
        content: Text(
          'Solo $owner puede abrir esta mesa. Si necesitas entrar (cambio de '
          'turno, $owner ya no está), pide a un supervisor que autorice con '
          'su PIN.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dctx, false),
            child: const Text('Entendido'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dctx, true),
            child: const Text('Autorizar con supervisor'),
          ),
        ],
      ),
    );
    if (wantsOverride != true || !context.mounted) return false;

    final approverId = await showSupervisorApprovalPinModal(
      context,
      ref,
      title: 'Autorizar entrada',
      subtitle:
          'PIN de supervisor para que ${waiter.displayName} entre a la mesa '
          '${ts.code}',
    );
    return approverId != null;
  }

  Future<int?> _promptPeopleCount(
    BuildContext context,
    String tableCode,
  ) async {
    final controller = TextEditingController(text: '1');
    final focusNode = FocusNode();

    final result = await showDialog<int>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (focusNode.canRequestFocus) {
            focusNode.requestFocus();
            controller.selection = TextSelection(
              baseOffset: 0,
              extentOffset: controller.text.length,
            );
          }
        });
        return AlertDialog(
          title: Text('Abrir Mesa $tableCode'),
          content: SizedBox(
            width: 320,
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              autofocus: false,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: 'Cantidad de personas',
                hintText: 'Ej. 4',
                border: OutlineInputBorder(),
              ),
              onSubmitted: (_) {
                final parsed = int.tryParse(controller.text.trim());
                if (parsed != null && parsed > 0) {
                  Navigator.of(dialogContext).pop(parsed);
                }
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () {
                final parsed = int.tryParse(controller.text.trim());
                if (parsed == null || parsed <= 0) return;
                Navigator.of(dialogContext).pop(parsed);
              },
              child: const Text('Abrir mesa'),
            ),
          ],
        );
      },
    );

    controller.dispose();
    focusNode.dispose();
    return result;
  }

class _OfflineBanner extends StatelessWidget {
  final DateTime? lastSyncAt;

  const _OfflineBanner({this.lastSyncAt});

  String _formatLastSync(DateTime ts) {
    final diff = DateTime.now().difference(ts);
    if (diff.inSeconds < 60) return 'hace unos segundos';
    if (diff.inMinutes < 60) return 'hace ${diff.inMinutes} min';
    if (diff.inHours < 24) {
      final h = diff.inHours;
      return 'hace $h ${h == 1 ? 'hora' : 'horas'}';
    }
    final d = diff.inDays;
    return 'hace $d ${d == 1 ? 'dia' : 'dias'}';
  }

  @override
  Widget build(BuildContext context) {
    final syncLabel = lastSyncAt == null
        ? 'Sin conexion'
        : 'Sin conexion — datos guardados ${_formatLastSync(lastSyncAt!)}';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: SalesTheme.warning.withValues(alpha: 0.12),
        border: Border(
          bottom: BorderSide(
            color: SalesTheme.warning.withValues(alpha: 0.35),
          ),
        ),
      ),
      child: Row(
        children: [
          Icon(Icons.cloud_off_outlined,
              size: 18, color: SalesTheme.warning),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              syncLabel,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: SalesTheme.warning,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
