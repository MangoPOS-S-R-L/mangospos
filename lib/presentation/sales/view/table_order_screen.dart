import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:mangopos/app/router/routes.dart';
import 'package:mangopos/app/theme/breakpoints.dart';
import 'package:mangopos/app/widgets/mouse_drag_scroll.dart';
import 'package:mangopos/presentation/sales/logic/removal_authorization.dart';
import 'package:mangopos/app/theme/sizes.dart';
import 'package:mangopos/core/fiscal/ncf_types.dart';
import 'package:mangopos/core/network/connectivity_service.dart';
import 'package:mangopos/core/offline/hub/hub_client.dart';
import 'package:mangopos/core/offline/hub/hub_config.dart';
import 'package:mangopos/core/offline/hub/hub_mode_controller.dart';
import 'package:mangopos/core/offline/offline_pos_service.dart';
import 'package:mangopos/core/utils/device_utils.dart';
import 'package:mangopos/core/offline/pos_lookup_offline_cache.dart';
import 'package:mangopos/core/theme/app_breakpoints.dart';
import 'package:mangopos/core/widgets/min_extent_grid_delegate.dart';
import 'package:mangopos/presentation/sales/layout/sales_surface.dart';
import 'package:mangopos/core/currency/business_currency_provider.dart';
import 'package:mangopos/core/business/business_features_provider.dart';
import 'package:mangopos/core/business/business_model.dart';
import 'package:mangopos/core/multimesero/operator_permissions.dart';
import 'package:mangopos/presentation/sales/widgets/edit_conflict_dialog.dart';
import 'package:mangopos/presentation/sales/widgets/reassign_waiter_dialog.dart';
import 'package:mangopos/presentation/sales/viewmodel/retail_carts_provider.dart';
import 'package:mangopos/core/utils/display_name_utils.dart';
import 'package:mangopos/data/models/printing.dart';
import 'package:mangopos/data/models/sales_models.dart';
import 'package:mangopos/data/repositories/ecf_documents_repository.dart';
import 'package:mangopos/data/models/sales_note.dart';
import 'package:mangopos/data/models/fiscal_models.dart';
import 'package:mangopos/data/models/bank_account.dart';
import 'package:mangopos/data/models/business_profile.dart';
import 'package:mangopos/data/repositories/bank_accounts_repository.dart';
import 'package:mangopos/data/repositories/business_profile_repository.dart';
import 'package:mangopos/data/repositories/pos_settings_repository.dart';
import 'package:mangopos/data/repositories/sales_repository.dart';
import 'package:mangopos/data/repositories/printing_repository.dart'
    show PrintOutcome;
import 'package:mangopos/data/repositories/printing_service.dart';
import 'package:mangopos/data/utils/order_pricing_utils.dart';
import 'package:mangopos/data/utils/offer_deal_pricing.dart';
import 'package:mangopos/data/utils/loyalty_reward_utils.dart';
import 'package:mangopos/presentation/loyalty/widgets/order_loyalty_strip.dart';
import 'package:mangopos/presentation/sales/viewmodel/menu_browser_viewmodel.dart';
import 'package:mangopos/presentation/sales/state/sales_state.dart';
import 'package:mangopos/presentation/sales/state/payment_flow_provider.dart';
import 'package:mangopos/presentation/sales/state/sales_zoom_provider.dart';
import 'package:mangopos/presentation/sales/state/catalog_view_prefs.dart';
import 'package:mangopos/presentation/sales/widgets/catalog_product_list.dart';
import 'package:mangopos/presentation/sales/widgets/catalog_view_controls.dart';
import 'package:mangopos/presentation/sales/widgets/sales_zoom_control.dart';
import 'package:mangopos/presentation/sales/viewmodel/sales_viewmodel.dart';
import 'package:mangopos/presentation/settings/more%20settings/printing/printers/viewmodel/printers_viewmodel.dart';
import 'package:mangopos/presentation/split_bill/widgets/split_bill_modal.dart';
import 'package:mangopos/presentation/customers/viewmodel/customers_viewmodel.dart';
import 'package:mangopos/services/dgii_lookup_service.dart';

import 'package:mangopos/presentation/cashier/services/cash_drawer_service.dart';
import 'package:mangopos/presentation/cashier/viewmodel/cashier_viewmodel.dart';
import 'package:mangopos/services/printing/print_destination.dart';
import 'package:mangopos/services/printing/print_ticket_service.dart';
import 'package:mangopos/services/printing/qr_esc_pos_builder.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:mangopos/app/widgets/skeleton_loading.dart';
import 'package:mangopos/presentation/sales/widgets/precheck/pre_check_dialog.dart';
import 'package:mangopos/data/utils/precheck_item_payload.dart';
import 'package:mangopos/presentation/sales/widgets/precheck/print_destination_picker.dart';
import 'package:mangopos/core/printing/device_identity.dart';
import 'package:mangopos/core/printing/printerless_mode.dart';
import 'package:mangopos/presentation/printing/widgets/ticket_preview_dialog.dart';
import 'package:mangopos/services/session/session_controller.dart';
import 'package:mangopos/presentation/sales/viewmodel/sales_by_zone_viewmodel.dart';
import 'package:mangopos/core/business/business_resolver.dart';
import 'package:mangopos/presentation/sales/widgets/payment_success_dialog.dart';
import 'package:mangopos/presentation/sales/logic/cashier_print_idempotency.dart';
import 'package:mangopos/presentation/sales/logic/kitchen_send_errors.dart';
import 'package:mangopos/presentation/sales/logic/paid_sale_server_close.dart';
import 'package:mangopos/presentation/sales/widgets/precheck/unsent_items_precheck_dialog.dart';
import 'package:mangopos/presentation/sales/logic/payment_completion_gate.dart';
import 'package:mangopos/presentation/sales/logic/payment_fresh_total.dart';
import 'package:mangopos/presentation/sales/logic/precheck_snapshot.dart';
import 'package:mangopos/presentation/sales/logic/catalog_product_tap.dart';
import 'package:mangopos/presentation/sales/logic/unit_removal_plan.dart';
import 'package:mangopos/presentation/sales/widgets/pin_verification_modal.dart';
import 'package:mangopos/data/repositories/table_deposit_repository.dart';
import 'package:mangopos/presentation/sales/widgets/table_deposit_dialog.dart';
import 'package:mangopos/presentation/sales/widgets/transfer_session_dialog.dart';
import 'package:mangopos/data/models/table_status.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:mangopos/core/multimesero/active_waiter_provider.dart';
import 'package:mangopos/data/models/order_item_removal_reason.dart';
import 'package:mangopos/presentation/sales/utils/removal_voucher_printing.dart';
import 'package:mangopos/presentation/sales/view/widgets/product_detail_modal.dart';
import 'package:mangopos/presentation/sales/view/table_selector_modal.dart';
import 'package:mangopos/presentation/sales/widgets/order_taxes_dialog.dart';
import 'payment_split_screen.dart';
import 'package:mangopos/presentation/payments/widgets/payment_modal.dart';
import 'package:mangopos/core/utils/app_snackbar.dart';

const Color _salesSurface = Color(0xFFFFFFFF);
const Color _salesDivider = Color(0xFFE9E6E2);
const Color _salesTextPrimary = Color(0xFF2C2C2C);
const Color _salesTextSecondary = Color(0xFF7A7A7A);
const Color _salesTextHint = Color(0xFF9A9A9A);
const Color _salesKitchenButton = Color(0xFFFB8A3C); // naranja cocina sólido
const Color _salesPayButton = Color(0xFF22C55E); // verde puro (success)
const Color _salesTotalColor = Color(0xFFF97316); // mango fuerte
const Color _salesTabActiveBg = Color(0xFFF3F0ED);

const double _salesRadiusCard = 14;
const double _salesRadiusButton = 12; // botones pill
const double _salesRadiusField = 14;
const double _salesRadiusTab = 12;

/// Locks de acciones por orden (envío a cocina, impresión, etc.) — el
/// valor es el timestamp en ms cuando se adquirió el lock. Permite que
/// `_isActionLocked` ignore locks expirados aunque el timer failsafe no
/// haya llegado a correr (ej: app en background, frame skip).
final _salesActionLocksProvider = StateProvider<Map<String, int>>(
  (ref) => const {},
);

final _catalogProductTapsProvider = Provider(
  (ref) => CatalogProductTapTracker(
    sameAccount: (captured, current) => ref
        .read(currentOrderProvider.notifier)
        .isSameAccount(captured, current),
  ),
);

/// Vida máxima de un lock antes de considerarse stale y permitir
/// reintento. Si la acción legítimamente puede tomar más tiempo, hay que
/// pasar `failsafeTimeout` mayor en `_runLockedAction`.
const Duration _kLockMaxAge = Duration(seconds: 15);

/// Lo que pasa DESPUÉS de sacar un producto de la cuenta, se haya borrado o
/// se le haya bajado la cantidad: el comprobante en caja y el aviso a la
/// estación. Es un solo sitio porque los dos caminos son el mismo hecho y,
/// con dos copias, la segunda se queda atrás en el primer cambio.
Future<void> _afterRemoval(
  BuildContext context,
  WidgetRef ref, {
  required OrderItem item,
  required double quantity,
  required OrderItemRemovalDecision decision,
  required bool alreadySent,
  String? tableName,

  /// PIN del supervisor que autorizó (null si no hizo falta: dueño, permiso
  /// propio o draft). Se manda al servidor para sellar quién autorizó.
  String? approverPin,

  /// Las líneas que salieron de la cuenta, para sellar cada retiro.
  List<String> removedItemIds = const [],
}) async {
  final session = ref.read(sessionProvider);
  final businessId = session.activeBusinessId ?? '';
  final waiter = ref.read(activeWaiterProvider);
  final orderId = ref.read(currentOrderProvider).order?.id ?? '';

  // 0. Quién autorizó: el servidor valida el PIN y lo sella en
  //    order_item_removals (20261005_0003). Va antes del papel para que el
  //    comprobante lleve el nombre. Sin red o con el retiro aún en cola no
  //    hay qué sellar: el papel dice igual que hubo PIN.
  String? approverName;
  if (approverPin != null && removedItemIds.isNotEmpty) {
    final repo = ref.read(salesRepositoryProvider);
    try {
      final results = await Future.wait([
        for (final id in removedItemIds.toSet())
          repo.approveItemRemoval(itemId: id, approverPin: approverPin),
      ]).timeout(const Duration(seconds: 4));
      for (final result in results) {
        approverName ??= result.approverName;
      }
    } catch (e) {
      debugPrint('[removals] sello del aprobador sin respuesta: $e');
    }
  }

  // Con PIN de supervisor, el operador es quien LO QUITÓ: si no hay mesero
  // con PIN, la cuenta logueada (el cajero).
  final waiterName = waiter == null
      ? null
      : '${waiter.firstName} ${waiter.lastName ?? ''}'.trim();
  final sessionName = session.userName?.trim();
  final operatorName =
      waiterName ??
      (approverPin != null && sessionName != null && sessionName.isNotEmpty
          ? sessionName
          : null);
  if (!context.mounted) return;

  // 1. El comprobante sale SIEMPRE: es el papel que queda del hecho.
  await RemovalVoucherPrinting.print(
    context,
    ref,
    businessId: businessId,
    businessName: session.activeBusinessName ?? 'MangoPOS',
    productName: item.productName,
    quantity: quantity,
    decision: decision,
    tableName: tableName,
    orderNumber: orderId.length >= 8
        ? orderId.substring(0, 8).toUpperCase()
        : null,
    unitPrice: item.unitPrice,
    operatorName: operatorName,
    approverName: approverName,
    approvedWithPin: approverPin != null,
  );

  // 2. Aviso a la estación solo si la comanda YA salió: el bar tiene el papel
  //    en la mano y borrarlo del sistema no se lo quita.
  if (!alreadySent || businessId.isEmpty || orderId.isEmpty) return;
  unawaited(
    ref
        .read(printingServiceProvider)
        .printRemovalNotice(
          orderId: orderId,
          businessId: businessId,
          item: item,
          quantity: quantity,
          reasonLabel: decision.reason.label,
          note: decision.note,
          isWaste: decision.isWaste,
          operatorName: operatorName,
          approverName: approverName,
          approvedWithPin: approverPin != null,
        ),
  );
}

Future<bool> _ensureCanDeleteOrderItem(
  BuildContext context,
  WidgetRef ref, {

  /// `true` cuando el item aun esta en estado `draft` (todavia no se
  /// envio a cocina). Mesero/cajero puede eliminarlo sin PIN — es como
  /// quitar algo del carrito antes de confirmar. La proteccion con PIN
  /// solo aplica cuando el item ya salio impreso a cocina/bar.
  required bool isDraft,
}) async => (await _requestRemovalAuthorization(
  context,
  ref,
  isDraft: isDraft,
)).allowed;

/// Igual que [_ensureCanDeleteOrderItem], pero devuelve también el PIN del
/// supervisor que autorizó (null si no hizo falta PIN). El PIN se manda
/// después al servidor, que lo vuelve a validar y deja constancia de quién
/// autorizó (`fn_approve_order_item_removal`, 20261005_0003).
Future<({bool allowed, String? approverPin})> _requestRemovalAuthorization(
  BuildContext context,
  WidgetRef ref, {
  required bool isDraft,
}) async {
  const noPin = (allowed: true, approverPin: null);
  if (isDraft) return noPin;

  // El owner pasa directo, igual que quien tenga `ventas.orden.eliminar_item`
  // concedido en su perfil de acceso. Cualquier otro debe escribir PIN de
  // supervisor/admin para reducir la cantidad o eliminar un item que YA salió
  // impreso a cocina/bar.
  //
  // El chequeo de permiso faltaba acá aunque el mismo gate en cuentas
  // divididas (split_bill_modal.dart) sí lo hacía: borrar un item desde la
  // mesa pedía PIN y borrarlo desde la subcuenta no.
  if (!removalNeedsSupervisorPin(
    operatorIsOwner: operatorIsOwner(ref),
    operatorCan: operatorHasPermission(ref, 'ventas.orden.eliminar_item'),
    accountCan: accountCanRemoveSent(
      ref.read(sessionProvider),
      ref.read(sessionProvider.notifier),
    ),
  )) {
    return noPin;
  }

  // Valida igual que antes (Supervisor/Administrador) y además devuelve el
  // PIN: el servidor lo vuelve a validar y autoriza el borrado aunque la
  // cuenta conectada (p. ej. la de un mesero) no tenga el permiso.
  final pin = await showSupervisorPinCaptureModal(
    context,
    ref,
    title: 'Autorización para eliminar',
    subtitle:
        'Se requiere PIN de Supervisor o Administrador para reducir o eliminar este producto.',
  );
  return (allowed: pin != null, approverPin: pin);
}

const List<BoxShadow> _salesSoftShadow = [
  BoxShadow(color: Color(0x10000000), blurRadius: 6, offset: Offset(0, 2)),
];

Color _parseHexColor(String? hex, {Color fallback = _salesDivider}) {
  if (hex == null || hex.isEmpty) return fallback;
  try {
    final buffer = StringBuffer();
    if (hex.length == 6 || hex.length == 7) buffer.write('ff');
    buffer.write(hex.replaceFirst('#', ''));
    return Color(int.parse(buffer.toString(), radix: 16));
  } catch (_) {
    return fallback;
  }
}

class _BusinessReceiptProfile {
  final String name;
  final String? businessName;
  final String? legalName;
  final String? address;
  final String? phone;
  final String? rnc;

  const _BusinessReceiptProfile({
    required this.name,
    this.businessName,
    this.legalName,
    this.address,
    this.phone,
    this.rnc,
  });
}

Future<_BusinessReceiptProfile> _loadBusinessReceiptProfile(
  WidgetRef ref,
) async {
  final session = ref.read(sessionProvider);
  final businessId = session.activeBusinessId;
  final fallbackName = (session.activeBusinessName?.trim().isNotEmpty ?? false)
      ? session.activeBusinessName!.trim()
      : 'Negocio';

  if (businessId == null || businessId.isEmpty) {
    return _BusinessReceiptProfile(name: fallbackName, phone: null);
  }

  final client = Supabase.instance.client;
  String? name = fallbackName;
  String? businessName;
  String? address;
  String? phone;
  String? rnc;
  String? legalName;

  try {
    // Sin red (o si la consulta falla) se usa la última copia en disco: sin
    // ella la precuenta y la factura salían sin RNC ni dirección, y antes de
    // eso cada impresión esperaba a que la consulta muriera por timeout.
    Map<String, dynamic>? business;
    if (ConnectivityService().isConnected) {
      try {
        business = await client
            .from('businesses')
            .select(
              'business_name, branch_name, address, phone, fiscal_rnc, fiscal_name',
            )
            .eq('id', businessId)
            .maybeSingle()
            .timeout(const Duration(seconds: 6));
        if (business != null) {
          unawaited(
            PosLookupOfflineCache().saveReceiptBusinessRow(
              businessId,
              business,
            ),
          );
        }
      } catch (e) {
        debugPrint('[recibo] perfil del negocio sin red, uso caché: $e');
      }
    }
    business ??= await PosLookupOfflineCache().loadReceiptBusinessRow(
      businessId,
    );

    final branchName = business?['branch_name']?.toString().trim();
    final businessName = business?['business_name']?.toString().trim();
    final fiscalNameVal = business?['fiscal_name']?.toString().trim();

    // Prefer fiscal_name if available for receipts
    name = fiscalNameVal?.isNotEmpty == true
        ? fiscalNameVal
        : (branchName?.isNotEmpty == true
              ? branchName
              : (businessName?.isNotEmpty == true
                    ? businessName
                    : fallbackName));

    address = business?['address']?.toString().trim();
    phone = business?['phone']?.toString().trim();
    rnc = business?['fiscal_rnc']?.toString().trim();
    legalName = fiscalNameVal;
  } catch (_) {}

  return _BusinessReceiptProfile(
    name: name ?? fallbackName,
    businessName: businessName,
    legalName: legalName,
    address: address,
    phone: phone,
    rnc: rnc,
  );
}

/// Extrae el porcentaje numérico de una label de impuesto tipo
/// "ITBIS (18%)" / "Propina Ley (10%)" / "ITBIS (16.5%)". Devuelve null
/// si la label no encaja con el patrón — el caller cae al fallback de
/// usar `summary.subtotal` / `summary.tax` directos del backend.
final RegExp _cartRateInLabelRegex = RegExp(r'\((\d+(?:[.,]\d+)?)\s*%\)');

double? _parseCartRatePercent(String label) {
  final match = _cartRateInLabelRegex.firstMatch(label);
  if (match == null) return null;
  final raw = match.group(1)?.replaceAll(',', '.') ?? '';
  return double.tryParse(raw);
}

/// Resuelve el nombre del mesero para mostrar en precuenta/factura.
///
/// Orden de prioridad:
/// 1. **`opened_by_employee_id`** (multimesero) → empleado que metió PIN
///    al abrir la mesa. Este es el "mesero real" cuando varios meseros
///    comparten un mismo dispositivo (modo multimesero).
/// 2. **`opened_by` + employees** → empleado vinculado al user_id que
///    abrió la mesa (modo single-mesero, cada mesero loguea su propia
///    cuenta).
/// 3. **`opened_by` + auth.users.full_name** → si no hay registro de
///    empleado, usar el full_name del auth user.
///
/// Sin red, con la orden aún local o sin respuesta del servidor: lo que ESTE
/// equipo sabe de la orden — quién la abrió sin red (anotado al abrirla) o el
/// mozo que el salón ya muestra en la tarjeta de la mesa. Si nada de eso hay,
/// `null` y el papel sale sin nombre.
///
/// NUNCA cae al usuario logueado: el que imprime no es quien abrió la mesa
/// (la caja cobra mesas de todos; en multimesero la cuenta del equipo es
/// compartida). Ese respaldo era el que sacaba comandas y facturas a nombre
/// de quien tenía la sesión iniciada cada vez que la consulta fallaba.
///
/// El que abrió la mesa no cambia en la vida de la orden: se memoriza para no
/// consultarlo en cada envío a cocina, precuenta y factura.
final Map<String, String> _waiterNameByOrder = {};

Future<String?> _loadWaiterName(WidgetRef ref, String orderId) async {
  final known = _waiterNameByOrder[orderId];
  if (known != null) return known;
  // Orden local (el servidor no la conoce) o sin red: la consulta solo
  // retrasaría el envío a cocina y la impresión. Corre ANTES de cada una.
  if (orderId.startsWith('local-order-') ||
      !ConnectivityService().isConnected) {
    return _knownWaiterNameLocally(ref, orderId);
  }
  final client = Supabase.instance.client;

  // Resolvemos el nombre del mesero que ABRIÓ la mesa (no quien agregó
  // cada item). Esa identidad se preserva en `table_sessions.opened_by`
  // y `opened_by_employee_id` y NO cambia cuando otro mesero agrega
  // productos — exactamente lo que necesitamos para "MESERO:" en
  // comanda / precuenta / factura.
  //
  // Llamamos a la RPC `fn_order_opener_name` en vez de hacer SELECTs
  // directos a `employees` porque RLS bloqueaba esos SELECTs para
  // cajeros sin permisos especiales.
  try {
    final result = await client
        .rpc('fn_order_opener_name', params: {'p_order_id': orderId})
        .timeout(const Duration(seconds: 4));
    final name = result?.toString().trim();
    if (name != null && name.isNotEmpty) {
      return _waiterNameByOrder[orderId] = preferredDisplayName(fullName: name);
    }
  } catch (e) {
    debugPrint('[audit] fn_order_opener_name falló: $e');
  }

  return _knownWaiterNameLocally(ref, orderId);
}

/// Respaldo sin servidor de [_loadWaiterName]: datos de la ORDEN que este
/// equipo ya tiene, nunca la sesión. No se memoriza: en cuanto haya red, la
/// respuesta del servidor manda.
Future<String?> _knownWaiterNameLocally(WidgetRef ref, String orderId) async {
  final businessId = ref.read(sessionProvider).activeBusinessId ?? '';
  final opener = await OfflinePosService().localOrderOpener(
    businessId: businessId,
    orderId: orderId,
  );
  if (opener?.name != null) return opener!.name;

  // La tarjeta del salón ya trae el mozo resuelto por el servidor con la
  // misma prioridad (`v_zone_table_status.waiter_name`).
  final order = ref.read(currentOrderProvider).order;
  final sessionId = order?.id == orderId ? order?.sessionId : null;
  if (sessionId == null || sessionId.isEmpty) return null;
  for (final tables in ref.read(byZoneVmProvider).statusByZone.values) {
    for (final table in tables) {
      if (table.sessionId != sessionId) continue;
      final name = table.waiterName?.trim();
      return (name == null || name.isEmpty)
          ? null
          : preferredDisplayName(fullName: name);
    }
  }
  return null;
}

/// Bloque de totales de la pre-cuenta EN PANTALLA, con el mismo criterio que
/// el ticket impreso: un renglón por impuesto (ITBIS y Ley separados) más la
/// línea de descuento, de modo que Subtotal + impuestos − descuento = TOTAL.
///
/// Antes el modal recibía solo `subtotal` y `tax` (los dos impuestos sumados,
/// rotulados "ITBIS (18%)") y ninguna línea de descuento: con una oferta
/// aplicada mostraba "2,109.38 + 590.62" contra un "TOTAL 1,470.00" que no
/// cuadraba con nada (mesa A21, 2026-08-24).
///
/// Fail-soft: si algo falla devuelve lista vacía y el modal cae a su bloque
/// legacy en vez de quedarse sin totales.
Future<List<Map<String, dynamic>>> _buildPrecheckTotalsPayload(
  WidgetRef ref,
  Order order,
  List<OrderItem> items, {
  String? forcedOrigin,
}) async {
  try {
    final summary = summarizeOrderPricing(
      order,
      items,
      forcedOrigin: forcedOrigin,
    );
    final configuredBreakdown = ref
        .read(currentOrderProvider.notifier)
        .getTaxBreakdown(summary.subtotal);
    final taxBreakdown = buildOrderTaxBreakdown(
      order,
      items,
      forcedOrigin: forcedOrigin,
      configuredBreakdown: configuredBreakdown,
    );

    // Mismo ajuste del negocio que usan carrito y ticket
    // (`business_settings.discount_display_mode`).
    var postDiscountMode = false;
    final businessId = ref.read(sessionProvider).activeBusinessId ?? '';
    if (businessId.isNotEmpty) {
      final mode = await ref
          .read(posSettingsRepositoryProvider)
          .getDiscountDisplayMode(businessId);
      postDiscountMode = mode == PosSettingsRepository.discountPostDiscount;
    }

    return buildReceiptTotalsRows(
          summary: summary,
          taxBreakdown: taxBreakdown,
          postDiscountMode: postDiscountMode,
        )
        .map(
          (row) => <String, dynamic>{
            'label': row.label,
            'amount': row.amount,
            'isNegative': row.isNegative,
          },
        )
        .toList(growable: false);
  } catch (e) {
    debugPrint('precheck: no se pudo armar el bloque de totales: $e');
    return const <Map<String, dynamic>>[];
  }
}

Future<FiscalDocument?> _loadFiscalDocument(
  WidgetRef ref,
  String orderId, {
  String? fiscalDocumentId,
  String? checkId,
}) async {
  try {
    // Si conocemos el fd_id (vino con el payment recién cobrado), lo
    // cargamos directo por id — único camino fiable cuando la orden
    // tiene múltiples fds (split bill, multi-method).
    if (fiscalDocumentId != null && fiscalDocumentId.isNotEmpty) {
      return await ref
          .read(salesRepositoryProvider)
          .getFiscalDocumentById(fiscalDocumentId);
    }
    return await ref
        .read(salesRepositoryProvider)
        .getFiscalDocumentForScope(orderId: orderId, checkId: checkId);
  } catch (_) {
    return null;
  }
}

/// Nota de venta del contenedor cobrado, si el cobro se hizo con documento NO
/// fiscal. Fail-soft: sin ella el ticket sale igual (solo que sin el número de
/// nota), y en un servidor sin la migración siempre devuelve null.
Future<SalesNote?> _loadSalesNote(
  WidgetRef ref,
  String orderId, {
  String? checkId,
}) async {
  try {
    return await ref
        .read(salesRepositoryProvider)
        .getSalesNote(orderId: orderId, checkId: checkId);
  } catch (_) {
    return null;
  }
}

Future<void> _showMissingKitchenPrinterDialog(
  BuildContext context,
  NoAssignedKitchenPrinterException error,
) {
  final areas = error.areaCodes.isEmpty
      ? 'cocina'
      : error.areaCodes.join(', ').replaceAll('_', ' ').toUpperCase();

  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const Row(
        children: [
          Icon(Icons.print_disabled_outlined, color: Colors.orange),
          SizedBox(width: 10),
          Expanded(child: Text('Impresora no configurada')),
        ],
      ),
      content: Text(
        'No hay una impresora asignada para $areas.\n\nConfigura una impresora en Ajustes > Impresion de comandas antes de enviar esta orden a cocina.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('Cerrar'),
        ),
        FilledButton.icon(
          onPressed: () {
            Navigator.of(dialogContext).pop();
            context.go(AppRoutes.printingOrders);
          },
          icon: const Icon(Icons.settings_outlined, size: 18),
          label: const Text('Configurar ahora'),
        ),
      ],
    ),
  );
}

double _effectiveItemTotal(Order? order, OrderItem item) {
  return itemDisplayTotal(order, item);
}

double _uiItemDisplayAmount(Order? order, OrderItem item) {
  return itemDisplayTotal(order, item);
}

enum OrderOrigin { table, manual, quick, delivery }

class OrderScreen extends ConsumerStatefulWidget {
  final OrderOrigin origin;
  final String? tableId;
  final String? tableCode;
  final String? zoneId;
  final String? deliveryType;
  final int initialPeopleCount;

  const OrderScreen({
    super.key,
    this.origin = OrderOrigin.table,
    this.tableId,
    this.tableCode,
    this.zoneId,
    this.deliveryType,
    this.initialPeopleCount = 1,
  });

  @override
  ConsumerState<OrderScreen> createState() => _OrderScreenState();
}

class _OrderScreenState extends ConsumerState<OrderScreen> {
  String? _currentTableCode;

  /// Toggle business_settings.delivery_address_enabled, cargado una vez al
  /// montar cuando el origin es delivery. Controla si el header muestra el
  /// campo opcional de dirección de entrega.
  bool _deliveryAddressEnabled = false;

  // Snapshot del estado para la limpieza en dispose(). Se mantienen al día en
  // build() vía ref.listen / ref.read para poder liberar la mesa al salir por
  // CUALQUIER ruta (atrás, gesto del sistema, context.go, etc.) sin depender de
  // `ref` después del dispose.
  String? _activeOrderId;
  bool _activeOrderEmpty = false;
  String? _activeBusinessId;
  SalesRepository? _salesRepoRef;
  SalesViewModel? _orderNotifierRef;
  bool _localReleaseScheduledByBack = false;
  TerminalMode? _terminalModeAtBuild;
  String? _hubUrlAtBuild;
  bool _isRetailAtBuild = false;
  Object? _tableOpeningVisitId;
  bool _leavingScreen = false;

  void _abandonTableOpening() {
    final visitId = _tableOpeningVisitId;
    _tableOpeningVisitId = null;
    if (visitId != null) {
      _orderNotifierRef?.abandonTableOpening(visitId);
    }
  }

  void _mirrorEmptyReleaseToHub({
    required bool released,
    required String orderId,
    required String? tableId,
    required String? businessId,
    required TerminalMode? terminalMode,
    required String? hubUrl,
  }) {
    if (!released || businessId == null || businessId.isEmpty) return;
    final op = <String, dynamic>{
      'type': 'release_empty_order',
      'order_id': orderId,
      ...?(tableId == null ? null : {'table_id': tableId}),
      'op_id': 'auto-release-$orderId',
      'hub_applied': true,
    };
    if (terminalMode == TerminalMode.hubHost) {
      unawaited(OfflinePosService().publishHostOp(businessId, op));
    } else if (terminalMode == TerminalMode.hubClient && hubUrl != null) {
      unawaited(HubClient().postOp(hubUrl, {...op, 'business_id': businessId}));
    }
  }

  Future<bool> _releaseEmptyWithFallback({
    required SalesRepository repo,
    required String orderId,
    required String? tableId,
    required String? businessId,
    required TerminalMode? terminalMode,
    required String? hubUrl,
  }) async {
    if (terminalMode != TerminalMode.hubClient &&
        ConnectivityService().isConnected) {
      try {
        // T02: el equipo que sale confirma con lo que tenga de esa cuenta.
        final offline = OfflinePosService();
        final released = await repo.releaseEmptyTableIfNeeded(
          orderId,
          businessId: businessId,
          deviceId: await DeviceUtils.getDeviceId(),
          hasPendingWork: businessId == null || businessId.isEmpty
              ? true
              : await offline.hasPendingWorkForOrders(
                  businessId,
                  {orderId},
                  includeHubOpLog: terminalMode == TerminalMode.hubHost,
                ),
        );
        _mirrorEmptyReleaseToHub(
          released: released,
          orderId: orderId,
          tableId: tableId,
          businessId: businessId,
          terminalMode: terminalMode,
          hubUrl: hubUrl,
        );
        return released;
      } catch (error) {
        if (!OfflinePosService.isTransportError(error)) rethrow;
      }
    }

    if (businessId == null || businessId.isEmpty) {
      throw StateError('No se puede liberar una mesa sin negocio activo.');
    }
    final offline = OfflinePosService();
    await offline.enqueueAction(
      businessId: businessId,
      action: {
        'type': 'release_empty_order',
        'order_id': orderId,
        ...?(tableId == null ? null : {'table_id': tableId}),
      },
    );
    await offline.removeOrderSnapshots(
      businessId: businessId,
      orderId: orderId,
    );
    if (terminalMode == TerminalMode.hubHost ||
        terminalMode == TerminalMode.hubClient) {
      await offline.flushPendingToHub(businessId);
    }
    return true;
  }

  bool _isOpenItem(OrderItem item) {
    return item.status != 'paid' && item.status != 'void';
  }

  @override
  void dispose() {
    _leavingScreen = true;
    _abandonTableOpening();
    // Catch-all: si se sale de una MESA o de una VENTA RÁPIDA sin productos
    // (orden vacía) por cualquier vía, liberarla de inmediato. El _handleBack
    // ya lo intenta para refrescar la zona al volver; esto garantiza que
    // también ocurra cuando se sale por otra ruta (el riel lateral, otro modo
    // de venta) o se destruye la pantalla abruptamente. Venta rápida: regla
    // del dueño (11-oct), sin productos se libera; antes quedaba abierta y los
    // carriles se llenaban (50) hasta no poder vender. Retail no: sus carritos
    // son pestañas que el cajero administra.
    // Usa una referencia capturada (no `ref`) y el cliente global de Supabase,
    // así sigue siendo válida durante el teardown. releaseEmptyTableIfNeeded es
    // idempotente: si ya se cerró/liberó, no hace nada.
    final releasesOnExit =
        widget.origin == OrderOrigin.table ||
        (widget.origin == OrderOrigin.quick && !_isRetailAtBuild);
    if (releasesOnExit && _activeOrderEmpty && _activeOrderId != null) {
      final repo = _salesRepoRef ?? SalesRepository(Supabase.instance.client);
      final orderId = _activeOrderId!;
      final tableId = widget.tableId;
      final businessId = _activeBusinessId;
      if (orderId.startsWith('local-order-')) {
        final orderNotifier = _orderNotifierRef;
        if (!_localReleaseScheduledByBack && orderNotifier != null) {
          unawaited(
            Future.microtask(
              () => orderNotifier.cancelCurrentOrder(
                releaseOnlyIfEmpty: true,
                expectedOrderId: orderId,
              ),
            ).catchError((Object error) {
              debugPrint('No se pudo liberar la orden local vacia: $error');
            }),
          );
        }
        super.dispose();
        return;
      }
      // Programada, no inmediata. Cuando la ruta se REEMPLAZA, este dispose y
      // el initState de la instancia nueva caen en frames contiguos: liberar
      // aquí mismo mataba la mesa que la pantalla entrante acababa de abrir
      // (caso MESA9 del 2026-08-13, 73 ms entre una cosa y la otra). La
      // reapertura cancela esta liberación; ver
      // SalesRepository.emptyTableReleaseDelay.
      repo.scheduleEmptyTableRelease(
        orderId,
        tableId: widget.tableId,
        businessId: businessId,
        release: () => _releaseEmptyWithFallback(
          repo: repo,
          orderId: orderId,
          tableId: tableId,
          businessId: businessId,
          terminalMode: _terminalModeAtBuild,
          hubUrl: _hubUrlAtBuild,
        ),
      );
    }
    super.dispose();
  }

  /// Construye la URL de vuelta a `/sales/by-zone` preservando la zona
  /// donde el usuario estaba. Si no hay zoneId disponible (origen
  /// manual/quick), regresa al path plano y la vista arranca en index 0.
  String _salesByZoneBackUrl() {
    final zoneId = widget.zoneId?.trim();
    if (zoneId == null || zoneId.isEmpty) {
      return AppRoutes.salesByZone;
    }
    return Uri(
      path: AppRoutes.salesByZone,
      queryParameters: {'zone': zoneId},
    ).toString();
  }

  Future<void> _handleBack(BuildContext context) async {
    // Capture state needed for background cleanup before navigating.
    final orderState = ref.read(currentOrderProvider);
    final order = orderState.order;
    final hasEmptyOrder = order != null && orderState.items.isEmpty;
    final businessId = ref.read(sessionProvider).activeBusinessId;
    final zoneId = widget.zoneId;
    final salesRepo = ref.read(salesRepositoryProvider);
    final zoneVm = ref.read(byZoneVmProvider.notifier);
    final orderNotifier = ref.read(currentOrderProvider.notifier);
    final terminalMode = ref.read(hubModeProvider);
    final hubUrl = ref.read(hubModeProvider.notifier).reachableHubUrl;
    // La apertura puede seguir esperando al servidor sin haber publicado una
    // orden todavía. Su respuesta también debe liberarse después de salir.
    _leavingScreen = true;
    _abandonTableOpening();
    if (hasEmptyOrder && order.id.startsWith('local-order-')) {
      _localReleaseScheduledByBack = true;
    }

    // 1. Navigate IMMEDIATELY — user sees instant response.
    if (context.mounted) {
      if (widget.origin == OrderOrigin.delivery) {
        context.go(
          Uri(
            path: AppRoutes.salesReact,
            queryParameters: const {'mode': 'delivery'},
          ).toString(),
        );
      } else {
        // Preservar la zona donde el mesero estaba antes de entrar a la
        // mesa. Sin este `?zone=<id>` el TabController arranca en index
        // 0 y el mesero queda en "Salón Principal" — un click extra cada
        // vez que sale de una mesa.
        context.go(_salesByZoneBackUrl());
      }
    }

    // 2. Cleanup in background — release empty table + refresh zone.
    if (hasEmptyOrder) {
      Future<void> refreshZone() async {
        // Refresh zone status so tables update via realtime fallback.
        try {
          if (zoneId != null && zoneId.isNotEmpty) {
            await zoneVm.loadZoneStatus(zoneId, emitError: false);
          } else if (businessId != null && businessId.isNotEmpty) {
            await zoneVm.load(businessId);
          }
        } catch (_) {}
      }

      if (order.id.startsWith('local-order-')) {
        // Una orden local puede existir ya en el Hub aunque todavía no tenga
        // mapping a la nube. La liberación condicional decide si descartar el
        // borrador o enviar el cierre durable al Hub.
        unawaited(
          Future.microtask(() async {
            try {
              await orderNotifier.cancelCurrentOrder(
                releaseOnlyIfEmpty: true,
                expectedOrderId: order.id,
              );
            } catch (error) {
              debugPrint('No se pudo liberar la orden local vacia: $error');
            }
            await refreshZone();
          }),
        );
      } else {
        // Misma clave (la mesa) que la liberación del dispose(): se deduplican
        // en vez de dispararse dos veces como antes. El refresco del salón va
        // en `onReleased`, o sea en el instante EXACTO en que la mesa quedó
        // libre — antes salía en paralelo con la liberación y a veces repintaba
        // la mesa todavía ocupada, que es por qué parecía tardar en soltarse.
        salesRepo.scheduleEmptyTableRelease(
          order.id,
          tableId: widget.tableId,
          businessId: businessId,
          release: () => _releaseEmptyWithFallback(
            repo: salesRepo,
            orderId: order.id,
            tableId: widget.tableId,
            businessId: businessId,
            terminalMode: terminalMode,
            hubUrl: hubUrl,
          ),
          onReleased: () => unawaited(refreshZone()),
        );
      }
    }
  }

  /// PRD-12 F2: abre el dialog de transferencia de cuenta. El dialog
  /// orquesta los pasos (qué transferir → mesa destino → PIN supervisor)
  /// y devuelve `true` si la transferencia se completó. Cuando esto
  /// pasa, regresamos al grid de zonas — la cuenta ya no está en esta
  /// mesa.
  ///
  /// Enforcement de `ventas.mesas.mover_unir`: si el usuario tiene el
  /// permiso en su rol, procede directo. Si no, pide PIN de supervisor
  /// (mismo patrón que anular orden). Antes el dialog se abría sin
  /// chequear permiso de rol — solo dependía del PIN final, lo que
  /// dejaba la puerta abierta para que cualquier mesero/cajero iniciara
  /// el flujo.
  Future<void> _handleTransferSession(BuildContext context) async {
    final orderState = ref.read(currentOrderProvider);
    final order = orderState.order;
    final messenger = ScaffoldMessenger.of(context);

    if (order == null || order.sessionId.isEmpty) {
      messenger.showAppSnackBar(
        const SnackBar(content: Text('No hay cuenta activa para transferir.')),
      );
      return;
    }
    if (widget.origin != OrderOrigin.table) {
      messenger.showAppSnackBar(
        const SnackBar(
          content: Text('La transferencia solo aplica a cuentas de mesa.'),
        ),
      );
      return;
    }

    // El gate de PIN vive dentro del diálogo (_submit), que es el punto
    // único de ejecución para ambos flujos (transferir y unir mesas). No
    // lo duplicamos aquí para no pedir el PIN dos veces.

    // Resolver businessId vía el resolver canónico (mismo patrón que
    // otras pantallas — Order no expone business_id directo).
    final businessId = await BusinessResolver.ensure('auto');
    if (!context.mounted) return;

    final tableLabel = _currentTableCode ?? widget.tableCode ?? 'Mesa';
    final sourceTableId = widget.tableId ?? '';
    if (sourceTableId.isEmpty) {
      messenger.showAppSnackBar(
        const SnackBar(content: Text('No se pudo identificar la mesa origen.')),
      );
      return;
    }

    final transferred = await showTransferSessionDialog(
      context,
      ref,
      businessId: businessId,
      sourceSessionId: order.sessionId,
      sourceTableId: sourceTableId,
      sourceTableLabel: tableLabel,
      items: orderState.items,
    );

    if (!transferred) return;
    if (!context.mounted) return;
    // Volver al grid: la cuenta ya está en otra mesa.
    context.go(AppRoutes.salesByZone);
  }

  /// Solo para cuentas de MESA y con el permiso: la reasignación mueve a quién
  /// pertenece la mesa en el salón, en la precuenta, en la factura y en el
  /// reporte de mozos. Un mesero no se regala ni se quita mesas solo.
  bool get _canReassignWaiter {
    if (widget.origin != OrderOrigin.table) return false;
    if (operatorIsOwner(ref)) return true;
    return operatorHasPermission(ref, 'ventas.mesas.reasignar_mesero');
  }

  /// Le asigna esta mesa a otro mesero. A diferencia de transferir la cuenta,
  /// acá NO se navega fuera: la cuenta sigue en la misma mesa, solo cambia de
  /// dueño. Se recarga la orden para que el nombre del mesero salga bien en la
  /// precuenta que se imprima después.
  Future<void> _handleReassignWaiter(BuildContext context) async {
    final orderState = ref.read(currentOrderProvider);
    final order = orderState.order;
    final messenger = ScaffoldMessenger.of(context);

    if (order == null || order.sessionId.isEmpty) {
      messenger.showAppSnackBar(
        const SnackBar(content: Text('No hay cuenta activa para asignar.')),
      );
      return;
    }

    final businessId = await BusinessResolver.ensure('auto');
    if (!context.mounted) return;

    final changed = await showReassignWaiterDialog(
      context,
      ref,
      businessId: businessId,
      sessionId: order.sessionId,
      tableLabel: _currentTableCode ?? widget.tableCode ?? 'Esta mesa',
    );
    if (!changed || !context.mounted) return;

    // El "MESERO:" de la precuenta sale del opener que resuelve el servidor:
    // sin releer (y sin olvidar el memorizado), la próxima impresión seguiría
    // con el nombre viejo.
    _waiterNameByOrder.remove(order.id);
    await ref.read(currentOrderProvider.notifier).reloadOrderNow();
  }

  Future<void> _handleReleaseTable(BuildContext context) async {
    await _handleVoidCurrentOrder(
      context,
      title: 'Liberar mesa',
      content:
          'Esto anulará la orden actual y liberará la mesa. ¿Deseas continuar?',
      confirmLabel: 'Liberar',
      goToZonesOnSuccess: true,
      bypassPermission: 'ventas.mesas.liberar',
    );
  }

  /// Visibilidad de "Cobrar a crédito": solo owner/admin (wildcard) o quien
  /// tenga `creditos.vender` (preset de gerente/supervisor). Sin PIN de
  /// respaldo a propósito: el modal de cobro filtra el método Crédito por el
  /// permiso del usuario LOGUEADO, así que autorizar con PIN ajeno dejaría
  /// al cajero en un modal sin la opción.
  bool get _canSellCredit {
    if (operatorIsOwner(ref)) return true;
    return operatorHasPermission(ref, 'creditos.vender');
  }

  /// Visibilidad de "Abono": necesita mesa (el saldo vive en la mesa física)
  /// y el permiso de registrar o al menos de ver el saldo.
  bool get _canManageTableDeposit {
    if (widget.origin != OrderOrigin.table) return false;
    if ((widget.tableId ?? '').isEmpty) return false;
    if (operatorIsOwner(ref)) return true;
    return operatorHasPermission(ref, 'ventas.abono_mesa.registrar') ||
        operatorHasPermission(ref, 'ventas.abono_mesa.ver');
  }

  /// Abre el abono (saldo prepagado) de la mesa: registrar dinero adelantado,
  /// ver el saldo y su historial. Lo que se cobre en esta mesa después se
  /// descuenta de ahí.
  Future<void> _handleTableDeposit(BuildContext context) async {
    final tableId = widget.tableId;
    if (tableId == null || tableId.isEmpty) return;
    await showTableDepositDialog(
      context,
      tableId: tableId,
      tableLabel: widget.tableCode?.isNotEmpty == true
          ? widget.tableCode!
          : 'Mesa',
    );
  }

  /// "Cobrar a crédito" (riel/menú de opciones de la mesa): abre el cobro de
  /// todo lo pendiente de la cuenta con el método Crédito preseleccionado.
  /// Reusa el flujo completo de `_openPaymentModal` (reload fresco, gate
  /// fiscal, guard de cobertura, impresión y cierre de mesa).
  void _handleChargeToCredit(BuildContext context) {
    final orderState = ref.read(currentOrderProvider);
    final order = orderState.order;
    if (order == null) {
      ScaffoldMessenger.of(context).showAppSnackBar(
        const SnackBar(content: Text('No hay una orden activa.')),
      );
      return;
    }
    // Mismo criterio que "Pagar todo lo pendiente": ítems abiertos que no
    // pertenezcan a una sub-cuenta ya cerrada.
    final pendingItems = orderState.items.where((i) {
      if (i.status == 'paid' || i.status == 'void') return false;
      final inClosedCheck = orderState.checks.any(
        (c) => c.id == i.checkId && c.isClosed,
      );
      return !inClosedCheck;
    }).toList();
    if (pendingItems.isEmpty) {
      ScaffoldMessenger.of(context).showAppSnackBar(
        const SnackBar(content: Text('No hay productos pendientes de cobrar.')),
      );
      return;
    }
    final total = summarizeOrderPricing(order, pendingItems).total;
    if (total <= 0) {
      ScaffoldMessenger.of(context).showAppSnackBar(
        const SnackBar(content: Text('La cuenta no tiene monto a cobrar.')),
      );
      return;
    }
    // `_openPaymentModal` vive en _CartView (usa origin/tableCode/
    // onAssignClient de la instancia); construimos uno equivalente al del
    // build para reusar el flujo sin duplicarlo.
    final cart = _CartView(
      origin: widget.origin,
      tableCode: _currentTableCode ?? '',
      zoneId: widget.zoneId,
      onAssignClient: () => _handleAssignClient(context),
    );
    cart._openPaymentModal(
      context,
      ref,
      order,
      total,
      checkId: null,
      customerId: orderState.customerId,
      customerName: orderState.customerName,
      creditMode: true,
    );
  }

  /// Autoriza una acción sensible: el dueño y quien tenga [permission] pasan
  /// directo; cualquier otro puede autorizar con PIN de Supervisor/Administrador
  /// como respaldo. Devuelve false si el usuario cancela el PIN.
  Future<bool> _authorizeWithPermissionOrPin(
    BuildContext context, {
    required String permission,
    required String pinTitle,
    required String pinSubtitle,

    /// Descuentos y cortesías: un mesero por PIN sin permisos conocidos no
    /// hereda los del equipo (ver [operatorHasStrictPermission]).
    bool strict = false,
  }) async {
    if (strict) {
      if (operatorHasStrictPermission(ref, permission)) return true;
    } else {
      if (operatorIsOwner(ref)) return true;
      if (operatorHasPermission(ref, permission)) return true;
    }
    return showPinVerificationModal(
      context,
      ref,
      level: PinAccessLevel.supervisor,
      title: pinTitle,
      subtitle: pinSubtitle,
    );
  }

  /// Toggle inteligente: si TODOS los items abiertos ya están como takeout,
  /// los marca como NO takeout. Si no, marca todos como takeout. Pide
  /// confirmación porque cambia muchas líneas de un solo paso.
  Future<void> _handleMarkAllTakeout(BuildContext context) async {
    final orderState = ref.read(currentOrderProvider);
    if (orderState.order == null) {
      ScaffoldMessenger.of(context).showAppSnackBar(
        const SnackBar(content: Text('No hay una orden activa.')),
      );
      return;
    }
    final openItems = orderState.items
        .where((i) => i.status != 'paid' && i.status != 'void')
        .toList(growable: false);
    if (openItems.isEmpty) {
      ScaffoldMessenger.of(context).showAppSnackBar(
        const SnackBar(content: Text('La orden no tiene items para marcar.')),
      );
      return;
    }
    final allAlready = openItems.every((i) => i.isTakeout);
    final newValue = !allAlready;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          newValue ? 'Marcar todo para llevar' : 'Quitar "para llevar"',
        ),
        content: Text(
          newValue
              ? '${openItems.length} item(s) quedarán marcados como "para '
                    'llevar". Los impuestos pueden cambiar si tu negocio tiene '
                    'reglas específicas para takeout.'
              : '${openItems.length} item(s) volverán a "consumo en local".',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(newValue ? 'Marcar todo' : 'Quitar'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    try {
      await ref.read(currentOrderProvider.notifier).toggleTakeout(newValue);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text(
            newValue
                ? 'Todos los items marcados para llevar.'
                : 'Todos los items vuelven a consumo en local.',
          ),
          backgroundColor: _salesPayButton,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showAppSnackBar(SnackBar(content: Text('No se pudo actualizar: $e')));
    }
  }

  Future<void> _handleVoidCurrentOrder(
    BuildContext context, {
    required String title,
    required String content,
    required String confirmLabel,
    bool goToZonesOnSuccess = false,
    String? bypassPermission,
  }) async {
    final orderState = ref.read(currentOrderProvider);
    if (orderState.order == null) return;

    // Cuenta cobrada sin internet: anularla borraba su cobro. Se anula el
    // pago desde el Historial cuando haya subido, como cualquier venta.
    if (await ref
        .read(currentOrderProvider.notifier)
        .currentOrderHasQueuedPayment()) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showAppSnackBar(
        const SnackBar(
          backgroundColor: Color(0xFFF59E0B),
          content: Text(
            'Esta cuenta ya se cobró sin internet y no se puede anular aquí. '
            'Cuando suba, anula el pago desde el Historial de ventas.',
          ),
        ),
      );
      return;
    }
    if (!context.mounted) return;

    // El owner del negocio se salta el PIN. Quien tenga [bypassPermission]
    // (p. ej. un mesero con 'ventas.mesas.liberar') también pasa directo.
    // Cualquier otro rol debe escribir PIN de Supervisor/Administrador
    // como respaldo para anular o liberar la mesa.
    final isOwner = operatorIsOwner(ref);
    final hasBypassPermission =
        bypassPermission != null &&
        operatorHasPermission(ref, bypassPermission);
    // El PIN aceptado viaja a cancelCurrentOrder para que el servidor deje
    // constancia de quién autorizó (historial, 20261020_0004).
    String? approverPin;
    if (!isOwner && !hasBypassPermission) {
      approverPin = await showPinVerificationCaptureModal(
        context,
        ref,
        level: PinAccessLevel.supervisor,
        title: 'Autorización para anular',
        subtitle:
            'Se requiere PIN de Supervisor o Administrador para anular esta orden.',
      );
      if (approverPin == null) return;
      if (!context.mounted) return;
    }

    final openItems = orderState.items
        .where(_isOpenItem)
        .toList(growable: false);
    final dialogResult = await showDialog<_VoidOrderDialogResult>(
      context: context,
      builder: (dialogContext) => _VoidOrderDialog(
        title: title,
        content: content,
        confirmLabel: confirmLabel,
        openItemsCount: openItems.length,
        openItemsQty: openItems.fold<double>(
          0,
          (sum, item) => sum + item.quantity,
        ),
        totalAmount: summarizeOrderPricing(orderState.order, openItems).total,
      ),
    );

    if (dialogResult == null) return;
    if (!mounted) return;

    await ref
        .read(currentOrderProvider.notifier)
        .cancelCurrentOrder(
          reason: dialogResult.reason,
          approverPin: approverPin,
        );
    if (!context.mounted) return;

    final reasonText = dialogResult.reason.trim();
    ScaffoldMessenger.of(context).showAppSnackBar(
      SnackBar(
        content: Text(
          reasonText.isEmpty
              ? 'Orden anulada correctamente.'
              : 'Orden anulada. Motivo: $reasonText',
        ),
      ),
    );

    if (goToZonesOnSuccess) {
      context.go(AppRoutes.salesByZone);
      return;
    }

    // Delivery vuelve a su lista: un pedido anulado no se reemplaza por otro
    // vacío (al salir nadie lo liberaría; eso solo existe para mesas).
    if (widget.origin == OrderOrigin.delivery) {
      context.go(
        Uri(
          path: AppRoutes.salesReact,
          queryParameters: const {'mode': 'delivery'},
        ).toString(),
      );
      return;
    }

    // Venta nueva en la misma pantalla, igual que al entrar. Antes quedaba
    // "MESA70 · 0 productos" sin orden detrás y cada producto tocado decía
    // "No hay una orden activa". Si el mesero sale sin agregar nada, la mesa
    // vacía se libera como siempre (dispose/_handleBack).
    _initializeOrder();
  }

  String? _parseLegalName(String? notes) {
    if (notes == null) return null;
    final parts = notes.split(' | ');
    for (final part in parts) {
      if (part.trim().startsWith('business_name: ')) {
        return part.substring('business_name: '.length).trim();
      }
    }
    return null;
  }

  Future<void> _handleProductTap(
    BuildContext context,
    MenuProduct product,
  ) async {
    final vm = ref.read(currentOrderProvider.notifier);
    CatalogProductTapSelection currentSelection() => CatalogProductTapSelection(
      orderId: ref.read(currentOrderProvider).order?.id,
      businessId: ref.read(sessionProvider).activeBusinessId,
      origin: widget.origin.name,
      tableId: widget.tableId,
      visitId: _tableOpeningVisitId,
    );
    final selection = currentSelection();
    bool stillSelected() =>
        context.mounted &&
        !_leavingScreen &&
        selection.matches(currentSelection(), sameAccount: vm.isSameAccount);
    if (!stillSelected()) return;

    await ref.read(_catalogProductTapsProvider).track(
      businessId: selection.businessId!,
      orderId: selection.orderId!,
      action: () async {
        // Tile de OFERTA vendible: UNA línea (cantidad N) a precio original con el
        // descuento del deal (se ve abajo en los totales), optimista e instantánea.
        if (product.itemType == 'offer') {
          await vm.addOfferDeal(
            menuItemId: product.id,
            lineQty: product.offerLineQty ?? 1,
            discount: product.offerDiscount ?? 0,
            name: product.name,
            originalPrice: product.price,
            promotionId: product.offerPromoId,
            productTaxMode: product.taxMode,
            productTaxRate: product.taxRate,
          );
          return;
        }

        await runCatalogProductTap<Map<String, dynamic>, SelectedModifierInput>(
          isCombo: product.itemType == 'combo',
          selectionStillCurrent: stillSelected,
          loadComboGroups: () => vm.getMenuItemComboGroups(product.id),
          chooseCombo: (groups) => showDialog<List<SelectedModifierInput>>(
            context: context,
            builder: (_) => _ComboSelectionDialog(product: product, groups: groups),
          ),
          loadModifierGroups: () => vm.getMenuItemModifierGroups(product.id),
          chooseModifiers: (groups) => showDialog<List<SelectedModifierInput>>(
            context: context,
            builder: (_) =>
                _ModifiersSelectionDialog(product: product, groups: groups),
          ),
          addItem: (selectedModifiers) async {
            // La guarda se comprueba antes de consumir N×: un toque abandonado
            // tampoco puede cambiar la cantidad armada en la nueva mesa.
            if (!stillSelected()) return;
            final orderTakeout = vm.defaultTakeoutForNewItem();
            final qty = ref.read(quantityMultiplierProvider.notifier).consume();
            await vm.addItem(
              menuItemId: product.id,
              qty: qty.toDouble(),
              productName: product.name,
              productPrice: product.price,
              productTaxMode: product.taxMode,
              productTaxRate: product.calculateTaxRate(
                ref.read(currentOrderProvider).origin ?? 'table',
              ),
              productFullTaxRate: product.calculateFullTaxRate(),
              productTaxes: product.associatedTaxes,
              selectedModifiers: selectedModifiers,
              takeout: orderTakeout,
            );
          },
        );
      },
    );
  }

  Future<void> _handleAssignClient(BuildContext context) async {
    // Asignar cliente a la cuenta define a quién se le factura (y con qué
    // RNC): va bajo `clientes.asignar_a_mesa`, que hasta acá nadie leía.
    if (!operatorHasPermission(ref, 'clientes.asignar_a_mesa')) {
      ScaffoldMessenger.of(context).showAppSnackBar(
        const SnackBar(
          content: Text('No tienes permiso para asignar clientes a la cuenta.'),
        ),
      );
      return;
    }
    final selected = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => const _AssignCustomerDialog(),
    );

    if (selected == null) return;

    final customerId = selected['id'] as String?;
    final customerName = (selected['name'] as String?)?.trim();
    final customerTaxId = selected['tax_id'] as String?;
    final notes = selected['notes'] as String?;
    final customerLegalName = _parseLegalName(notes);

    if (customerId == null || customerId.isEmpty) return;
    if (customerName == null || customerName.isEmpty) return;
    if (!mounted) return;

    // Si hay una sub-cuenta seleccionada en el header, el cliente va a ESE
    // check (order_checks), no a la sesión general. Así cada sub-cuenta
    // conserva su propio nombre en vez de quedarse con el general.
    final selectedCheckId = ref.read(currentOrderProvider).selectedCheckId;
    if (selectedCheckId != null) {
      await ref
          .read(currentOrderProvider.notifier)
          .assignCustomerToCheck(
            checkId: selectedCheckId,
            customerId: customerId,
            customerName: customerName,
            customerTaxId: customerTaxId,
          );
    } else {
      // Se aplica desde que se elige (también sin red). En venta rápida/manual
      // sin orden todavía (abriéndose tras el cobro anterior) va a la nueva.
      final error = await ref
          .read(currentOrderProvider.notifier)
          .assignCustomerToCurrentOrder(
            customerId: customerId,
            customerName: customerName,
            customerLegalName: customerLegalName,
            customerTaxId: customerTaxId,
            // Retail no abre la venta siguiente por openQuick (cambia de
            // carrito), así que ahí no se guarda para "la próxima".
            nextOrderOrigin: ref.read(currentBusinessModelProvider).isRetail
                ? null
                : switch (widget.origin) {
                    OrderOrigin.quick => 'quick',
                    OrderOrigin.manual => 'manual',
                    _ => null,
                  },
          );
      if (!context.mounted) return;
      if (error != null) {
        ScaffoldMessenger.of(context).showAppSnackBar(
          SnackBar(content: Text(error), backgroundColor: Colors.redAccent),
        );
        return;
      }
    }

    if (!context.mounted) return;
    final scopeLabel = selectedCheckId != null ? ' a la subcuenta' : '';
    ScaffoldMessenger.of(context).showAppSnackBar(
      SnackBar(content: Text('Cliente asignado$scopeLabel: $customerName')),
    );
  }

  Future<void> _handleApplyDiscount(BuildContext context) async {
    final orderState = ref.read(currentOrderProvider);
    final openItems = orderState.items
        .where(_isOpenItem)
        .toList(growable: false);
    if (orderState.order == null || openItems.isEmpty) {
      ScaffoldMessenger.of(context).showAppSnackBar(
        const SnackBar(
          content: Text('No hay productos abiertos para descontar.'),
        ),
      );
      return;
    }

    final authorized = await _authorizeWithPermissionOrPin(
      context,
      permission: 'ventas.orden.descuento_aplicar',
      pinTitle: 'Autorización para descuento',
      pinSubtitle:
          'Se requiere PIN de Supervisor o Administrador para aplicar descuentos.',
      strict: true,
    );
    if (!authorized || !context.mounted) return;

    final result = await showDialog<_DiscountDialogResult>(
      context: context,
      builder: (_) =>
          _DiscountDialog(items: openItems, order: orderState.order),
    );
    if (result == null) return;

    final targetIds = result.scope == _DiscountScope.table
        ? openItems.map((e) => e.id).toList(growable: false)
        : result.selectedItemIds;
    if (targetIds.isEmpty) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showAppSnackBar(
        const SnackBar(content: Text('Selecciona al menos un producto.')),
      );
      return;
    }

    try {
      if (!mounted) return;
      final notifier = ref.read(currentOrderProvider.notifier);
      if (result.mode == _DiscountMode.percent) {
        await notifier.applyDiscountPercentToItems(
          itemIds: targetIds,
          percent: result.value,
          preAuthorized: true,
        );
      } else {
        await notifier.applyDiscountAmountToItems(
          itemIds: targetIds,
          amount: result.value,
          preAuthorized: true,
        );
      }
      if (!context.mounted) return;
      final appliedLabel = result.mode == _DiscountMode.percent
          ? 'Descuento ${result.value.toStringAsFixed(0)}% aplicado.'
          : 'Descuento de ${currentBusinessCurrencyOrFallback(ref).formatAmount(result.value)} aplicado.';
      ScaffoldMessenger.of(
        context,
      ).showAppSnackBar(SnackBar(content: Text(appliedLabel)));
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(content: Text('No se pudo aplicar descuento: $e')),
      );
    }
  }

  Future<void> _handleCourtesyByProduct(BuildContext context) async {
    final orderState = ref.read(currentOrderProvider);
    final openItems = orderState.items
        .where(_isOpenItem)
        .toList(growable: false);
    if (orderState.order == null || openItems.isEmpty) {
      ScaffoldMessenger.of(context).showAppSnackBar(
        const SnackBar(
          content: Text('No hay productos abiertos para cortesía.'),
        ),
      );
      return;
    }

    final authorized = await _authorizeWithPermissionOrPin(
      context,
      permission: 'ventas.orden.descuento_aplicar',
      pinTitle: 'Autorización para cortesía',
      pinSubtitle:
          'Se requiere PIN de Supervisor o Administrador para aplicar cortesías.',
      strict: true,
    );
    if (!authorized || !context.mounted) return;

    final result = await showDialog<_CourtesyDialogResult>(
      context: context,
      builder: (_) =>
          _CourtesyDialog(items: openItems, order: orderState.order),
    );
    if (result == null || result.selectedItemIds.isEmpty) return;

    try {
      if (!mounted) return;
      await ref
          .read(currentOrderProvider.notifier)
          .applyCourtesyToItems(
            itemIds: result.selectedItemIds,
            reason: result.reason,
            preAuthorized: true,
          );
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text(
            result.reason.trim().isEmpty
                ? 'Cortesía aplicada.'
                : 'Cortesía aplicada: ${result.reason.trim()}',
          ),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(content: Text('No se pudo aplicar cortesía: $e')),
      );
    }
  }

  void _initializeOrder() {
    if (!mounted || _leavingScreen) return;
    final notifier = ref.read(currentOrderProvider.notifier);
    _abandonTableOpening();
    _orderNotifierRef = notifier;
    // Primero de todo: si la instancia anterior de esta pantalla dejó una
    // liberación programada para ESTA mesa, cancelarla ya. Se hace aquí,
    // síncrono y antes de cualquier RPC, para que la ventana de gracia solo
    // tenga que cubrir el salto entre frames (ver emptyTableReleaseDelay).
    SalesRepository.cancelPendingEmptyTableRelease(widget.tableId);
    if (widget.origin == OrderOrigin.table && widget.tableId != null) {
      final visitId = _tableOpeningVisitId = Object();
      notifier.openTable(
        widget.tableId!,
        peopleCount: widget.initialPeopleCount,
        visitId: visitId,
      );
    } else if (widget.origin == OrderOrigin.manual) {
      notifier.ensureManualOrder();
    } else if (widget.origin == OrderOrigin.quick) {
      // La venta rápida vacía que la salida anterior programó liberar es la
      // que se va a retomar (va por id de orden, no tiene mesa propia).
      SalesRepository.cancelPendingEmptyTableRelease(
        ref.read(currentOrderProvider).order?.id,
      );
      notifier.ensureQuickOrder();
    } else if (widget.origin == OrderOrigin.delivery &&
        widget.tableId != null) {
      notifier.openDeliveryOrder(
        tableId: widget.tableId!,
        deliveryType: widget.deliveryType,
      );
    }
  }

  @override
  void didUpdateWidget(OrderScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.origin != oldWidget.origin ||
        widget.tableId != oldWidget.tableId) {
      _abandonTableOpening();
      _leavingScreen = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _initializeOrder();
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _currentTableCode = widget.tableCode;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _leavingScreen) return;
      _initializeOrder();
      _loadDeliveryAddressSetting();
    });
  }

  /// Carga el toggle "pedir dirección de entrega" cuando el pedido es
  /// delivery. Best-effort: si falla, el campo simplemente no se muestra.
  Future<void> _loadDeliveryAddressSetting() async {
    if (widget.origin != OrderOrigin.delivery) return;
    final businessId = ref.read(sessionProvider).activeBusinessId;
    if (businessId == null || businessId.isEmpty) return;
    try {
      final enabled = await ref
          .read(posSettingsRepositoryProvider)
          .getDeliveryAddressEnabled(businessId);
      if (mounted && enabled != _deliveryAddressEnabled) {
        setState(() => _deliveryAddressEnabled = enabled);
      }
    } catch (_) {
      // Best-effort: dirección es opcional.
    }
  }

  // T04: aviso de conflicto abierto (uno a la vez; el siguiente se muestra
  // al cerrar este).
  bool _editConflictDialogOpen = false;

  /// Otro equipo cambió lo que el operador editaba: decide si se queda con
  /// lo de ahora o aplica su cambio (ver SalesViewModel.resolveEditConflict).
  Future<void> _showEditConflicts() async {
    if (_editConflictDialogOpen) return;
    _editConflictDialogOpen = true;
    try {
      final notifier = ref.read(currentOrderProvider.notifier);
      String? shownId;
      while (mounted) {
        final notice = ref.read(currentOrderProvider).editConflict;
        if (notice == null || notice.id == shownId) return;
        shownId = notice.id;
        final applyMine = await showEditConflictDialog(
          context,
          notice: notice,
          canApplyMine: notifier.canApplyConflictingEdit,
        );
        if (!mounted) return;
        await notifier.resolveEditConflict(
          applyMine: applyMine,
          noticeId: notice.id,
        );
      }
    } finally {
      _editConflictDialogOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<EditConflictNotice?>(
      currentOrderProvider.select((s) => s.editConflict),
      (prev, next) {
        if (next != null && next.id != prev?.id) {
          unawaited(_showEditConflicts());
        }
      },
    );
    // Mantener al día el snapshot que usa dispose() para liberar la mesa vacía.
    // ref.listen no provoca rebuild; solo actualiza los campos cuando cambia la
    // orden. El repo y el businessId se capturan por lectura directa.
    ref.listen<CurrentOrderState>(currentOrderProvider, (prev, next) {
      _activeOrderId = next.order?.id;
      _activeOrderEmpty = next.order != null && next.items.isEmpty;
    });
    final orderSnapshot = ref.read(currentOrderProvider);
    _activeOrderId = orderSnapshot.order?.id;
    _activeOrderEmpty =
        orderSnapshot.order != null && orderSnapshot.items.isEmpty;
    _salesRepoRef = ref.read(salesRepositoryProvider);
    _orderNotifierRef = ref.read(currentOrderProvider.notifier);
    _activeBusinessId = ref.read(sessionProvider).activeBusinessId;
    _terminalModeAtBuild = ref.read(hubModeProvider);
    _hubUrlAtBuild = ref.read(hubModeProvider.notifier).reachableHubUrl;
    // Retail: sin mesas ni zonas, el rail de herramientas (que en venta
    // rápida solo lleva "Regresar") no aplica. Se observa aquí (fuera del
    // LayoutBuilder, que corre en fase de layout) para registrar bien la
    // dependencia de rebuild.
    final isRetail = ref.watch(currentBusinessModelProvider).isRetail;
    _isRetailAtBuild = isRetail;

    return Scaffold(
      backgroundColor: _salesSurface,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;

            // Único punto de verdad de la geometría del módulo (DDT capa 3).
            // Cuántas superficies caben lo decide el espacio que le SOBRA al
            // catálogo, no el ancho total: en la tablet de campo (600 dp en
            // vertical) el reparto fijo dejaba 192 dp, y de ahí salían la
            // columna única de producto, las categorías como bloques y las
            // pestañas partidas a mitad de palabra.
            //
            // Con menos de `minCatalog` la comanda se colapsa a la hoja
            // inferior — que ya existe y conserva total y acción primaria — y
            // el riel a «Más opciones» en la cabecera.
            //
            // Nota: `resolve` descuenta el riel siempre, también en retail,
            // donde no se dibuja. Es conservador a propósito: preferimos un
            // único cálculo compartido con los tests antes que una segunda
            // rama que pueda divergir.
            final surface = SalesSurfaceMetrics.resolve(width);
            final cartWidth = surface.cartWidth;
            final isMobile = !surface.isThreePanel;

            final cart = _CartView(
              origin: widget.origin,
              tableCode: _currentTableCode ?? '',
              zoneId: widget.zoneId,
              onAssignClient: () => _handleAssignClient(context),
              deliveryAddressEnabled: _deliveryAddressEnabled,
            );
            // Solo el catálogo necesita las métricas (para su padding lateral,
            // que es lo que iguala el mosaico en las dos orientaciones), así
            // que el scope se monta aquí y no sobre toda la pantalla.
            final catalog = _CatalogArea(
              surface: surface,
              origin: widget.origin,
              tableCode: _currentTableCode ?? 'Venta Libre',
              onProductTap: (product) {
                final orderState = ref.read(currentOrderProvider);
                if (orderState.loading) {
                  ScaffoldMessenger.of(context).showAppSnackBar(
                    const SnackBar(
                      content: Text('Cargando orden. Intenta de nuevo.'),
                    ),
                  );
                  return;
                }
                if (orderState.order == null) {
                  final errorMsg =
                      orderState.error ?? 'No hay una orden activa.';
                  ScaffoldMessenger.of(context).showAppSnackBar(
                    SnackBar(
                      content: Text(
                        'Error: $errorMsg\nPor favor envíame una captura de este mensaje.',
                        maxLines: 4,
                      ),
                    ),
                  );
                  return;
                }
                // Sin el permiso, addItem guarda el error en el estado y esta
                // pantalla no lo muestra: el toque «no hacía nada».
                if (!operatorHasPermission(ref, 'ventas.orden.agregar_item')) {
                  ScaffoldMessenger.of(context).showAppSnackBar(
                    const SnackBar(
                      content: Text(
                        'No tienes permiso para agregar productos a la orden. '
                        'Pídele al dueño que lo active en Roles y permisos.',
                      ),
                    ),
                  );
                  return;
                }
                _handleProductTap(context, product);
              },
            );

            if (isMobile) {
              // Layout móvil portrait: catálogo a pantalla completa, ticket
              // en bottom sheet draggable accesible desde la barra inferior.
              // El _CartView (que tiene los botones Pagar/Pre-Cuenta/Dividir)
              // se monta dentro del sheet sin duplicar lógica.
              return Column(
                children: [
                  _MobileSalesHeader(
                    title: widget.tableCode?.isNotEmpty == true
                        ? widget.tableCode!
                        : 'Venta libre',
                    // Delivery también tiene menú de opciones (anular,
                    // descuento, cortesía, crédito); transferir/liberar
                    // quedan solo para mesa (van null → ocultos).
                    showTableActions:
                        widget.origin == OrderOrigin.table ||
                        widget.origin == OrderOrigin.delivery,
                    onBack: () => _handleBack(context),
                    onTransferSession: widget.origin == OrderOrigin.table
                        ? () => _handleTransferSession(context)
                        : null,
                    onReassignWaiter: _canReassignWaiter
                        ? () => _handleReassignWaiter(context)
                        : null,
                    onReleaseTable: widget.origin == OrderOrigin.table
                        ? () => _handleReleaseTable(context)
                        : null,
                    onVoidOrder: () => _handleVoidCurrentOrder(
                      context,
                      title: 'Anular orden',
                      content: widget.origin == OrderOrigin.delivery
                          ? 'Esta acción anulará la orden de delivery actual. '
                                '¿Deseas continuar?'
                          : 'Esta acción anulará la orden actual. Si la mesa no tiene más órdenes activas, también quedará liberada. ¿Deseas continuar?',
                      confirmLabel: 'Anular',
                    ),
                    onApplyDiscount: () => _handleApplyDiscount(context),
                    onApplyCourtesy: () => _handleCourtesyByProduct(context),
                    onMarkAllTakeout: () => _handleMarkAllTakeout(context),
                    onChargeCredit: _canSellCredit
                        ? () => _handleChargeToCredit(context)
                        : null,
                    onTableDeposit: _canManageTableDeposit
                        ? () => _handleTableDeposit(context)
                        : null,
                  ),
                  Container(height: 1, color: _salesDivider),
                  if (isRetail) const _RetailCartTabs(),
                  Expanded(
                    child: Stack(
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(bottom: 72),
                          child: catalog,
                        ),
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: _MobileCartBar(
                            onOpenCart: () => _openMobileCartSheet(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            }

            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!isRetail)
                  _SalesToolsRail(
                    width: surface.railWidth,
                    onBack: () => _handleBack(context),
                    // Delivery también tiene OPCIONES (anular, descuento,
                    // cortesía, takeout, crédito); transferir/liberar
                    // quedan solo para mesa (van null → ocultos).
                    showTableActions:
                        widget.origin == OrderOrigin.table ||
                        widget.origin == OrderOrigin.delivery,
                    onReleaseTable: widget.origin == OrderOrigin.table
                        ? () => _handleReleaseTable(context)
                        : null,
                    onVoidOrder: () => _handleVoidCurrentOrder(
                      context,
                      title: 'Anular orden',
                      content: widget.origin == OrderOrigin.delivery
                          ? 'Esta acción anulará la orden de delivery actual. '
                                '¿Deseas continuar?'
                          : 'Esta acción anulará la orden actual. Si la mesa no tiene más órdenes activas, también quedará liberada. ¿Deseas continuar?',
                      confirmLabel: 'Anular',
                    ),
                    onApplyDiscount: () => _handleApplyDiscount(context),
                    onApplyCourtesy: () => _handleCourtesyByProduct(context),
                    onTransferSession: widget.origin == OrderOrigin.table
                        ? () => _handleTransferSession(context)
                        : null,
                    onReassignWaiter: _canReassignWaiter
                        ? () => _handleReassignWaiter(context)
                        : null,
                    onMarkAllTakeout: () => _handleMarkAllTakeout(context),
                    onChargeCredit: _canSellCredit
                        ? () => _handleChargeToCredit(context)
                        : null,
                    onTableDeposit: _canManageTableDeposit
                        ? () => _handleTableDeposit(context)
                        : null,
                  ),
                // Usamos ancho fijo según especificación (400px o 320px)
                SizedBox(
                  width: cartWidth,
                  child: isRetail
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const _RetailCartTabs(),
                            Expanded(child: cart),
                          ],
                        )
                      : cart,
                ),
                Container(width: 1, color: _salesDivider),
                Expanded(child: catalog), // Resto disponible
              ],
            );
          },
        ),
      ),
    );
  }
}

class _VoidOrderDialogResult {
  final String reason;

  const _VoidOrderDialogResult({required this.reason});
}

// =============================================================================
// Mobile shell: header compacto + bottom bar persistente + sheet del cart.
// Solo se usa cuando el ancho es <600dp. El layout desktop no se toca.
// =============================================================================

extension _MobileSalesShell on _OrderScreenState {
  Future<void> _openMobileCartSheet(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      barrierColor: Colors.black54,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        return FractionallySizedBox(
          heightFactor: 0.92,
          child: Column(
            children: [
              // Drag handle
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFFE5E7EB),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Expanded(
                child: _CartView(
                  origin: widget.origin,
                  tableCode: widget.tableCode ?? 'Venta libre',
                  zoneId: widget.zoneId,
                  isStacked: true,
                  onAssignClient: () => _handleAssignClient(context),
                  deliveryAddressEnabled: _deliveryAddressEnabled,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MobileSalesHeader extends StatelessWidget {
  final String title;

  /// Muestra el menú de opciones. True para cuentas de mesa Y delivery;
  /// las acciones específicas de mesa (transferir/liberar) se controlan
  /// aparte con sus callbacks nullables.
  final bool showTableActions;
  final VoidCallback onBack;

  /// Solo cuentas de mesa. Null = opción oculta (delivery no tiene mesa).
  final VoidCallback? onTransferSession;

  /// Asignarle la mesa a otro mesero. Null cuando no aplica (no es mesa)
  /// o el operador no tiene `ventas.mesas.reasignar_mesero`.
  final VoidCallback? onReassignWaiter;

  /// Solo cuentas de mesa. Null = opción oculta (delivery no tiene mesa).
  final VoidCallback? onReleaseTable;
  final VoidCallback onVoidOrder;
  final VoidCallback onApplyDiscount;
  final VoidCallback onApplyCourtesy;

  /// Marca toda la cuenta como para llevar. Está en el riel de tres paneles;
  /// sin esto se perdía al colapsar a dos superficies. Null = opción oculta.
  final VoidCallback? onMarkAllTakeout;

  /// Cobrar la cuenta completa a crédito. Null = usuario sin permiso
  /// `creditos.vender` (mínimo supervisor) → la opción no se muestra.
  final VoidCallback? onChargeCredit;

  /// Abono (saldo prepagado) de la mesa. Null = no es mesa o sin permiso.
  final VoidCallback? onTableDeposit;

  const _MobileSalesHeader({
    required this.title,
    required this.showTableActions,
    required this.onBack,
    this.onTransferSession,
    this.onReassignWaiter,
    this.onReleaseTable,
    required this.onVoidOrder,
    required this.onApplyDiscount,
    required this.onApplyCourtesy,
    this.onMarkAllTakeout,
    this.onChargeCredit,
    this.onTableDeposit,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: const BoxDecoration(color: _salesSurface),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.arrow_back_ios_new_rounded),
            color: _salesTextPrimary,
            tooltip: 'Regresar',
            onPressed: onBack,
          ),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: _salesTextPrimary,
              ),
            ),
          ),
          if (showTableActions)
            PopupMenuButton<_MobileSalesAction>(
              icon: const Icon(
                Icons.more_vert_rounded,
                color: _salesTextPrimary,
              ),
              tooltip: 'Más opciones',
              onSelected: (action) {
                switch (action) {
                  case _MobileSalesAction.transferSession:
                    onTransferSession?.call();
                    break;
                  case _MobileSalesAction.reassignWaiter:
                    onReassignWaiter?.call();
                    break;
                  case _MobileSalesAction.releaseTable:
                    onReleaseTable?.call();
                    break;
                  case _MobileSalesAction.voidOrder:
                    onVoidOrder();
                    break;
                  case _MobileSalesAction.applyDiscount:
                    onApplyDiscount();
                    break;
                  case _MobileSalesAction.applyCourtesy:
                    onApplyCourtesy();
                    break;
                  case _MobileSalesAction.markAllTakeout:
                    onMarkAllTakeout?.call();
                    break;
                  case _MobileSalesAction.chargeCredit:
                    onChargeCredit?.call();
                    break;
                  case _MobileSalesAction.tableDeposit:
                    onTableDeposit?.call();
                    break;
                }
              },
              itemBuilder: (_) => [
                if (onTransferSession != null)
                  const PopupMenuItem(
                    value: _MobileSalesAction.transferSession,
                    child: ListTile(
                      leading: Icon(Icons.swap_horiz_rounded),
                      title: Text('Transferir cuenta'),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                if (onReassignWaiter != null)
                  const PopupMenuItem(
                    value: _MobileSalesAction.reassignWaiter,
                    child: ListTile(
                      leading: Icon(Icons.person_search_outlined),
                      title: Text('Asignar a otro mesero'),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                if (onReleaseTable != null)
                  const PopupMenuItem(
                    value: _MobileSalesAction.releaseTable,
                    child: ListTile(
                      leading: Icon(Icons.logout_rounded),
                      title: Text('Liberar mesa'),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                PopupMenuItem(
                  value: _MobileSalesAction.voidOrder,
                  child: ListTile(
                    leading: Icon(Icons.block_rounded),
                    title: Text('Anular orden'),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
                PopupMenuDivider(),
                PopupMenuItem(
                  value: _MobileSalesAction.applyDiscount,
                  child: ListTile(
                    leading: Icon(Icons.percent_rounded),
                    title: Text('Aplicar descuento'),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
                PopupMenuItem(
                  value: _MobileSalesAction.applyCourtesy,
                  child: ListTile(
                    leading: Icon(Icons.card_giftcard_rounded),
                    title: Text('Cortesía producto'),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
                if (onMarkAllTakeout != null)
                  const PopupMenuItem(
                    value: _MobileSalesAction.markAllTakeout,
                    child: ListTile(
                      leading: Icon(Icons.takeout_dining_rounded),
                      title: Text('Todo para llevar'),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                if (onChargeCredit != null)
                  const PopupMenuItem(
                    value: _MobileSalesAction.chargeCredit,
                    child: ListTile(
                      leading: Icon(Icons.request_quote_outlined),
                      title: Text('Cobrar a crédito'),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                if (onTableDeposit != null)
                  const PopupMenuItem(
                    value: _MobileSalesAction.tableDeposit,
                    child: ListTile(
                      leading: Icon(Icons.account_balance_wallet_outlined),
                      title: Text('Abono de la mesa'),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

enum _MobileSalesAction {
  transferSession,
  reassignWaiter,
  releaseTable,
  voidOrder,
  applyDiscount,
  applyCourtesy,
  markAllTakeout,
  chargeCredit,
  tableDeposit,
}

/// Barra inferior persistente en el layout móvil. Lee `currentOrderProvider`
/// para mostrar items abiertos + total. Tap abre el bottom sheet con el
/// `_CartView` completo (Pagar/Pre-Cuenta/Dividir viven adentro).
class _MobileCartBar extends ConsumerWidget {
  final VoidCallback onOpenCart;
  const _MobileCartBar({required this.onOpenCart});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // PRD 8 Fase 2 fix #3: `.select` granular en lugar de
    // `ref.watch(currentOrderProvider)` entero. Antes, cualquier cambio
    // en loading/error/customerName/fiscalType/taxConfigError/etc.
    // disparaba rebuild del CartBar aunque el total no cambiara. Ahora
    // solo se rebuild cuando uno de estos 5 campos REALMENTE cambia.
    final relevant = ref.watch(
      currentOrderProvider.select(
        (s) => (
          items: s.items,
          selectedCheckId: s.selectedCheckId,
          checks: s.checks,
          order: s.order,
          origin: s.origin,
        ),
      ),
    );
    final openItems = relevant.items
        .where((i) => i.status != 'paid' && i.status != 'void')
        .toList(growable: false);
    final selectedCheckId = relevant.selectedCheckId;
    final allChecks = relevant.checks;
    final displayedItems = selectedCheckId != null
        ? openItems
              .where((i) => i.checkId == selectedCheckId)
              .toList(growable: false)
        : openItems
              .where((i) {
                final checkIsClosed = allChecks.any(
                  (c) => c.id == i.checkId && c.isClosed,
                );
                return !checkIsClosed;
              })
              .toList(growable: false);

    final itemCount = displayedItems.length;
    final pricingSummary = summarizeOrderPricing(
      relevant.order,
      displayedItems,
      forcedOrigin: relevant.origin,
    );
    final total = pricingSummary.total;
    final hasItems = itemCount > 0;
    final currency = currentBusinessCurrencyOrFallback(ref).formatter;

    return Material(
      color: Colors.white,
      elevation: 8,
      child: SafeArea(
        top: false,
        child: InkWell(
          onTap: onOpenCart,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: _salesDivider)),
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: hasItems
                        ? _salesPayButton.withValues(alpha: 0.12)
                        : const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  alignment: Alignment.center,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Icon(
                        Icons.receipt_long_rounded,
                        color: hasItems
                            ? _salesPayButton
                            : const Color(0xFF6B7280),
                        size: 22,
                      ),
                      if (hasItems)
                        Positioned(
                          top: -6,
                          right: -8,
                          child: Container(
                            constraints: const BoxConstraints(
                              minWidth: 18,
                              minHeight: 18,
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: _salesPayButton,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: Colors.white,
                                width: 1.5,
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              itemCount > 99 ? '99+' : '$itemCount',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                height: 1,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        hasItems
                            ? '$itemCount item${itemCount == 1 ? '' : 's'} en el ticket'
                            : 'Sin items',
                        style: const TextStyle(
                          fontSize: 12,
                          color: _salesTextSecondary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        hasItems
                            ? currency.format(total)
                            : 'Toca para ver el ticket',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: hasItems
                              ? _salesTextPrimary
                              : _salesTextSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: hasItems ? _salesPayButton : const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        hasItems ? 'Ver pedido' : 'Agregar',
                        style: TextStyle(
                          color: hasItems
                              ? Colors.white
                              : const Color(0xFF475569),
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        Icons.keyboard_arrow_up_rounded,
                        size: 18,
                        color: hasItems
                            ? Colors.white
                            : const Color(0xFF475569),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _VoidOrderDialog extends ConsumerStatefulWidget {
  final String title;
  final String content;
  final String confirmLabel;
  final int openItemsCount;
  final double openItemsQty;
  final double totalAmount;

  const _VoidOrderDialog({
    required this.title,
    required this.content,
    required this.confirmLabel,
    required this.openItemsCount,
    required this.openItemsQty,
    required this.totalAmount,
  });

  @override
  ConsumerState<_VoidOrderDialog> createState() => _VoidOrderDialogState();
}

class _VoidOrderDialogState extends ConsumerState<_VoidOrderDialog> {
  final TextEditingController _reasonCtrl = TextEditingController();

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final currency = currentBusinessCurrencyOrFallback(ref).formatter;

    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.content),
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF7ED),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFED7AA)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Impacto de la anulación',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Text('Líneas abiertas: ${widget.openItemsCount}'),
                  Text(
                    'Cantidad abierta: ${widget.openItemsQty.toStringAsFixed(widget.openItemsQty % 1 == 0 ? 0 : 2)}',
                  ),
                  Text('Total abierto: ${currency.format(widget.totalAmount)}'),
                ],
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _reasonCtrl,
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Motivo de anulación *',
                hintText:
                    'Ej: cliente desistió, error de captura, duplicada...',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'El motivo se guardará en la nota de la sesión para dejar rastro operativo.',
              style: TextStyle(fontSize: 12, color: _salesTextSecondary),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () {
            final reason = _reasonCtrl.text.trim();
            if (reason.isEmpty) {
              ScaffoldMessenger.of(context).showAppSnackBar(
                const SnackBar(
                  content: Text('Indica el motivo de la anulación.'),
                ),
              );
              return;
            }
            Navigator.pop(context, _VoidOrderDialogResult(reason: reason));
          },
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

String? _extractLatestVoidAudit(String? note) {
  if (note == null || note.trim().isEmpty) return null;
  final lines = note
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.startsWith('[ANULACION]'))
      .toList(growable: false);
  if (lines.isEmpty) return null;
  return lines.last;
}

// -----------------------------------------------------------------------------
// 2. VISTA DE CARRITO
// -----------------------------------------------------------------------------
/// Barra del header de delivery: muestra la dirección de entrega (o un
/// prompt para agregarla) y abre el editor al tocarla. Campo opcional.
class _DeliveryAddressBar extends StatelessWidget {
  final String? address;
  final VoidCallback onEdit;
  const _DeliveryAddressBar({required this.address, required this.onEdit});

  @override
  Widget build(BuildContext context) {
    final hasAddress = address != null && address!.trim().isNotEmpty;
    return InkWell(
      onTap: onEdit,
      borderRadius: BorderRadius.circular(_salesRadiusButton),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          border: Border.all(color: _salesDivider),
          borderRadius: BorderRadius.circular(_salesRadiusButton),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.location_on_outlined,
              size: 18,
              color: _salesTotalColor,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Dirección de entrega',
                    style: TextStyle(
                      fontSize: 11,
                      color: _salesTextSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    hasAddress
                        ? address!.trim()
                        : 'Agregar dirección (opcional)',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: hasAddress
                          ? _salesTextPrimary
                          : _salesTextSecondary,
                      fontWeight: hasAddress
                          ? FontWeight.w600
                          : FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Icon(
              Icons.edit_outlined,
              size: 16,
              color: _salesTextSecondary,
            ),
          ],
        ),
      ),
    );
  }
}

// Cache anti-parpadeo del panel de totales: el modo de descuento
// (pre/post) sale de un FutureProvider keyed por businessId. Si en un
// rebuild transitorio `activeBusinessId` queda vacío (re-key) o el provider
// aún no resolvió, el panel revertía al default (modo A) y el total/impuestos
// PARPADEABAN entre "descuento restado" (A) y "descuento como nota" (B).
// Cacheamos el último businessId no-vacío y el último modo resuelto por
// negocio para que el display nunca revierta una vez conocido.
String? _lastDiscountBiz;
final Map<String, String> _stickyDiscountModeByBiz = {};

// Último toque a «Dividir». Un segundo toque (con la app lenta) apilaba otra
// división encima: dos fondos oscuros, la pantalla casi negra, y las dos
// peleaban por la misma cuenta (20-oct). Con la división abierta su fondo ya
// tapa el botón: basta con ignorar el toque repetido. Por tiempo, nunca queda
// trabado aunque la ventana se cierre de una forma rara.
DateTime? _splitBillTappedAt;

// Último toque a un botón de la cuenta (opciones de la izquierda, Pagar,
// Pre-Cuenta, Dividir…). Un segundo toque rápido —doble clic del mouse o la
// app lenta— repetía la acción o abría dos ventanas (20-oct). Se ignora un
// toque a menos de 700 ms del anterior. Los productos del menú no pasan por
// aquí: tocar dos veces para sumar dos es intencional.
DateTime? _lastAccountActionTapAt;

VoidCallback? _singleTap(VoidCallback? action) {
  if (action == null) return null;
  return () {
    final now = DateTime.now();
    final last = _lastAccountActionTapAt;
    if (last != null &&
        now.difference(last) < const Duration(milliseconds: 700)) {
      return;
    }
    _lastAccountActionTapAt = now;
    action();
  };
}

class _CartView extends ConsumerWidget {
  final OrderOrigin origin;
  final String tableCode;
  final String? zoneId;
  final bool isStacked;
  final Future<void> Function() onAssignClient;

  /// Si true y origin==delivery, el header muestra el campo opcional de
  /// dirección de entrega (toggle business_settings.delivery_address_enabled).
  final bool deliveryAddressEnabled;

  const _CartView({
    required this.origin,
    required this.tableCode,
    this.zoneId,
    required this.onAssignClient,
    this.isStacked = false,
    this.deliveryAddressEnabled = false,
  });

  bool _isOpenItem(OrderItem item) {
    return item.status != 'paid' && item.status != 'void';
  }

  /// Nombre a mostrar en el chip de cliente del header. Si hay una
  /// sub-cuenta seleccionada, muestra el cliente PROPIO de ese check
  /// (order_checks.customer_name); si no, el cliente general de la mesa.
  String _resolveHeaderCustomerName(
    CurrentOrderState orderState, {
    String fallback = 'Cliente',
  }) {
    final selectedCheckId = orderState.selectedCheckId;
    if (selectedCheckId != null) {
      for (final check in orderState.checks) {
        if (check.id == selectedCheckId) {
          final name = check.customerName?.trim();
          return (name != null && name.isNotEmpty) ? name : fallback;
        }
      }
    }
    final generalName = orderState.customerName?.trim();
    return (generalName != null && generalName.isNotEmpty)
        ? generalName
        : fallback;
  }

  /// Abre un diálogo para capturar/editar la dirección de entrega del
  /// delivery. Campo opcional: guardar vacío la limpia. Cancelar no
  /// cambia nada.
  Future<void> _editDeliveryAddress(
    BuildContext context,
    WidgetRef ref,
    CurrentOrderState orderState,
  ) async {
    final controller = TextEditingController(
      text: orderState.deliveryAddress ?? '',
    );
    final result = await showDialog<String?>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        title: const Text(
          'Dirección de entrega',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        content: SizedBox(
          width: 380,
          child: TextField(
            controller: controller,
            autofocus: true,
            minLines: 2,
            maxLines: 4,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              hintText: 'Calle, número, sector, referencia…',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogCtx, controller.text),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result == null) return; // cancelado
    await ref.read(currentOrderProvider.notifier).updateDeliveryAddress(result);
  }

  double _sumItemQty(Iterable<OrderItem> items) {
    return items.fold<double>(0, (sum, item) => sum + item.quantity);
  }

  String _formatQtyBadge(double qty) {
    final normalized = double.parse(qty.toStringAsFixed(2));
    if ((normalized - normalized.roundToDouble()).abs() < 0.001) {
      return normalized.toStringAsFixed(0);
    }
    return normalized.toStringAsFixed(2);
  }

  // --- 🪄 UI HELPERS ----------------------------------------------------

  String _sendKitchenActionKey(String? orderId) {
    return 'send_kitchen:${orderId ?? 'none'}';
  }

  /// La subcuenta a la que pertenecen TODOS [items], o null si son de la
  /// cuenta completa (sin subcuenta o de varias).
  static String? _singleCheckIdOf(List<OrderItem>? items) {
    if (items == null || items.isEmpty) return null;
    final first = items.first.checkId;
    if (first == null || first.isEmpty) return null;
    return items.every((i) => i.checkId == first) ? first : null;
  }

  String _printActionKey(String type, {String? orderId, String? checkId}) {
    return 'print:$type:${orderId ?? 'none'}:${checkId ?? 'all'}';
  }

  String _reprintActionKey(String orderId, List<OrderItem> items) {
    final itemIds = items.map((item) => item.id).toList()..sort();
    return 'reprint:$orderId:${itemIds.join(",")}';
  }

  bool _isActionLocked(WidgetRef ref, String key) {
    return ref.watch(
      _salesActionLocksProvider.select((locks) {
        final ts = locks[key];
        if (ts == null) return false;
        // Lock expirado por edad → ignorado. Permite reintento aunque el
        // timer failsafe no haya corrido (app suspendida, frame skip).
        final age = DateTime.now().millisecondsSinceEpoch - ts;
        return age < _kLockMaxAge.inMilliseconds;
      }),
    );
  }

  /// Tras imprimir la precuenta: comandas de la cuenta que aún no terminan.
  void _showPendingKitchenRounds(
    BuildContext context,
    ({int pendingSync, Set<String> uncertainAreas, Set<String> unprintedAreas})
    rounds,
  ) {
    final String message;
    if (rounds.uncertainAreas.isNotEmpty) {
      message =
          'Revisa la comanda de ${rounds.uncertainAreas.join(', ')}: no se '
          'confirmó si salió (Ajustes › Impresión › Salud).';
    } else if (rounds.unprintedAreas.isNotEmpty) {
      message =
          'La comanda de ${rounds.unprintedAreas.join(', ')} no se imprimió '
          '(Ajustes › Impresión › Salud).';
    } else if (rounds.pendingSync > 0) {
      message =
          'Hay una comanda enviada en local: se confirma en cocina al '
          'sincronizar.';
    } else {
      return;
    }
    ScaffoldMessenger.of(context).showAppSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFFB45309),
        duration: const Duration(seconds: 7),
        content: Text(message),
      ),
    );
  }

  /// Aviso tras mandar una ronda a cocina, según lo que pasó en cada área.
  /// Incierta va primero: nunca se anuncia como impresa ni se invita a
  /// reimprimir sin revisar.
  void _showKitchenSendResult(BuildContext context, KitchenSendResult? result) {
    if (result != null && result.uncertainPrintAreas.isNotEmpty) {
      final areas = result.uncertainPrintAreas.join(', ');
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFB45309),
          duration: const Duration(seconds: 9),
          content: Text(
            'No se pudo confirmar si salió la comanda de: $areas. Revisa en '
            'el área antes de reimprimir (Ajustes › Impresión › Salud).',
          ),
        ),
      );
    } else if (result != null && result.pendingPrintAreas.isNotEmpty) {
      final areas = result.pendingPrintAreas.join(', ');
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFB45309),
          duration: const Duration(seconds: 7),
          content: Text(
            'Orden guardada, pero NO se imprimió la comanda de: $areas. Revisa '
            'la impresora o la ruta de cocina.',
          ),
        ),
      );
    } else if (result != null && result.hadAnyEscalation) {
      final areas = result.escalatedAreas.join(', ');
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFF59E0B),
          duration: const Duration(seconds: 4),
          content: Text(
            'Orden enviada a cocina. Las impresoras de $areas no '
            'respondieron, el sistema lo está intentando de otra forma — las '
            'comandas saldrán en unos segundos.',
          ),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showAppSnackBar(
        const SnackBar(
          backgroundColor: Color(0xFF22C55E),
          content: Text('Orden enviada a cocina'),
        ),
      );
    }
  }

  /// "¿Dónde imprime COCINA?" para un área con 2+ impresoras de comanda:
  /// la misma hoja de la precuenta, con las impresoras del área + "Todas".
  /// Devuelve el `persistKey` elegido o null si se cerró sin elegir.
  Future<String?> _chooseKitchenPrinter(
    BuildContext context,
    WidgetRef ref,
    String areaName,
    List<PrinterConfig> printers,
    String? current,
  ) async {
    final destinations = await ref
        .read(printDestinationResolverProvider)
        .resolveForKitchenArea(printers);
    if (!context.mounted) return null;
    final picked = await showPrintDestinationPicker(
      context,
      destinations: destinations,
      title: '¿Dónde imprime $areaName en este dispositivo?',
      recentlyUsedKey: current,
    );
    return picked?.persistKey;
  }

  Future<void> _runLockedAction(
    WidgetRef ref,
    String key,
    Future<void> Function() action, {
    Duration failsafeTimeout = _kLockMaxAge,
  }) async {
    final notifier = ref.read(_salesActionLocksProvider.notifier);
    final now = DateTime.now().millisecondsSinceEpoch;

    // Si ya hay un lock fresco para esta key, ignorar la nueva invocación.
    // Si el lock está expirado, lo sobrescribimos (timer anterior nunca
    // limpió por algún motivo).
    final current = ref.read(_salesActionLocksProvider);
    final existingTs = current[key];
    if (existingTs != null &&
        now - existingTs < failsafeTimeout.inMilliseconds) {
      debugPrint(
        '[SalesLocks] SKIP "$key": lock fresco existente '
        '(edad ${now - existingTs}ms < TTL ${failsafeTimeout.inMilliseconds}ms). '
        'Click ignorado.',
      );
      return;
    }
    debugPrint(
      '[SalesLocks] ACQUIRE "$key" en ts=$now '
      '(${existingTs == null ? "sin lock previo" : "sobrescribiendo lock viejo de hace ${now - existingTs}ms"}).',
    );
    notifier.state = {...current, key: now};

    // Failsafe: si la acción se cuelga, libera el lock tras
    // [failsafeTimeout] para que el botón vuelva a habilitarse. La acción
    // puede seguir corriendo en background — el `finally` también limpia
    // (idempotente).
    final failsafe = Timer(failsafeTimeout, () {
      // Mismo blindaje que el finally: si el widget murio antes de que
      // el timer dispare, `ref.read` truena. No propagamos — el lock se
      // limpia solo al siguiente provider rebuild.
      try {
        final state = ref.read(_salesActionLocksProvider);
        if (!state.containsKey(key)) return;
        final next = {...state}..remove(key);
        notifier.state = next;
        debugPrint(
          '[SalesLocks] FAILSAFE release "$key" tras '
          '${failsafeTimeout.inSeconds}s sin completar.',
        );
      } catch (e) {
        debugPrint('[SalesLocks] FAILSAFE "$key" SKIP — widget disposed: $e');
      }
    });

    try {
      await action();
    } finally {
      failsafe.cancel();
      // Si el widget se disposo durante `action()` (caso comun en print
      // flows largos donde el cajero navega o el flujo popula dialogs),
      // `ref.read` truena con StateError. Envolvemos el release del
      // lock para no propagar la excepcion: el lock vive en provider
      // global y se autolimpia con el failsafe; perder un release
      // puntual no rompe nada.
      try {
        final next = {...ref.read(_salesActionLocksProvider)};
        final hadKey = next.remove(key) != null;
        notifier.state = next;
        debugPrint(
          '[SalesLocks] RELEASE "$key" tras ${DateTime.now().millisecondsSinceEpoch - now}ms '
          '(finally, ${hadKey ? "lock estaba presente" : "lock ya removido"}).',
        );
      } catch (e) {
        debugPrint(
          '[SalesLocks] RELEASE "$key" SKIP — widget disposed durante action: $e',
        );
      }
    }
  }

  Future<void> _openPaymentModal(
    BuildContext context,
    WidgetRef ref,
    Order order,
    double total, {
    String? checkId,
    String? customerId,
    String? customerName,
    bool creditMode = false,
  }) {
    // Leído antes de cualquier espera: si la preparación vence, el aviso sale
    // aunque esta pantalla ya no esté montada.
    final messenger = ScaffoldMessenger.maybeOf(context);
    return ref
        .read(paymentFlowProvider.notifier)
        .runFlow(
          (flow) => _prepareAndShowPayment(
            context,
            ref,
            order,
            total,
            flow: flow,
            checkId: checkId,
            customerId: customerId,
            customerName: customerName,
            creditMode: creditMode,
          ),
          // Red lenta antes del modal: «Pagar» vuelve a encenderse en todas
          // las cuentas y este cobro ya no abre su modal aunque la recarga
          // termine después (ver PaymentFlowTicket.modalOpened).
          preparationCap: PaymentFlowController.preparationCap,
          onPreparationExpired: () {
            if (messenger == null || !messenger.mounted) return;
            messenger.showAppSnackBar(
              const SnackBar(
                content: Text(
                  'La conexión está lenta y el cobro no se pudo preparar. '
                  'No se cobró nada: vuelve a tocar Pagar.',
                ),
                backgroundColor: Colors.orange,
              ),
            );
          },
        );
  }

  Future<void> _prepareAndShowPayment(
    BuildContext context,
    WidgetRef ref,
    Order order,
    double total, {
    // Este cobro: tras cada espera con la red se comprueba que siga vigente,
    // y solo abre su modal si [PaymentFlowTicket.modalOpened] lo permite.
    required PaymentFlowTicket flow,
    String? checkId,
    String? customerId,
    String? customerName,
    // "Cobrar a crédito" (riel de opciones): en vez del PaymentSplitDialog
    // abre el PaymentModal con el método Crédito preseleccionado — es el
    // único modal con el panel de cliente + situación crediticia. Toda la
    // pre-validación (reload fresco, gate fiscal, guard de cobertura) y el
    // cierre (onFinish) son los mismos del cobro normal.
    bool creditMode = false,
  }) async {
    // Contexto del cobro, fijado al tocar «Pagar» y antes de cualquier espera:
    // las marcas locales de venta cobrada van a este negocio aunque el cajero
    // cambie de sucursal mientras responde el servidor.
    final paymentBusinessId = ref.read(sessionProvider).activeBusinessId ?? '';
    final paymentIsRetail = ref.read(currentBusinessModelProvider).isRetail;
    // `flow` no depende de la pantalla: al cerrarse el modal la pantalla
    // puede desmontarse (volver al salón) y el bloqueo de «Pagar» igual debe
    // soltarse.
    final pendingProducts = ref.read(_catalogProductTapsProvider);
    if (pendingProducts.isPending(
      businessId: paymentBusinessId,
      orderId: order.id,
    )) {
      ScaffoldMessenger.of(context).showAppSnackBar(
        const SnackBar(
          content: Text(
            'Hay un producto cargándose. Espera a que termine antes de cobrar.',
          ),
        ),
      );
      return;
    }
    // Gaveta al tocar "Pagar" (ajuste del negocio). Antes de cualquier await
    // y sin esperar: el cajero tiene el cambio a mano mientras elige el
    // método. El cobro a crédito no mueve efectivo.
    if (!creditMode) {
      unawaited(ref.read(cashDrawerServiceProvider).openOnPayButton());
    }

    // Venta local (abierta sin red, o en venta rápida durante la ventana de
    // 20 s tras una lectura lenta): su cobro va por la cola offline e imprime
    // PRECUENTA. Si ya hay internet, se sube primero y se cobra la orden real
    // con su factura. Va antes del bloque de cocina, que necesita el id real.
    if (checkId == null && order.id.startsWith('local-order-')) {
      final orderNotifier = ref.read(currentOrderProvider.notifier);
      // Segundo toque mientras sube: abriría un cobro offline en paralelo.
      // Con el tope de preparación este toque ya puede llegar (el cobro
      // anterior venció con la subida en curso): se avisa en vez de callar.
      if (orderNotifier.isPromotingLocalOrder) {
        ScaffoldMessenger.of(context).showAppSnackBar(
          const SnackBar(
            content: Text(
              'La venta todavía se está subiendo. Espera unos segundos y '
              'vuelve a tocar Pagar.',
            ),
          ),
        );
        return;
      }
      if (ConnectivityService().isConnected) {
        final remoteId = await orderNotifier.promoteLocalOrderForPayment(
          order.id,
        );
        if (!context.mounted || !flow.isActive) return;
        final promotedState = ref.read(currentOrderProvider);
        final promoted = promotedState.order;
        if (remoteId != null && promoted != null && promoted.id == remoteId) {
          order = promoted;
          // Mismo cálculo que el botón "Pagar", ahora sobre los ítems del
          // servidor (el guard de cobertura de abajo compara contra este).
          total = summarizeOrderPricing(
            promoted,
            promotedState.items.where((i) {
              if (!_isOpenItem(i)) return false;
              return !promotedState.checks.any(
                (c) => c.id == i.checkId && c.isClosed,
              );
            }).toList(),
            forcedOrigin: promotedState.origin,
          ).total;
        }
      }
    }
    final paymentOrderId = order.id;

    // Feature flag `kitchen_enabled`: si la cocina está apagada y hay
    // items draft/pending, los marcamos `ready` antes de abrir el pago
    // para no atascarnos en validaciones de estado. NO imprimimos
    // comanda — el negocio no tiene cocina.
    final features =
        ref.read(businessFeaturesProvider).value ?? BusinessFeatures.defaults;
    // VENTA RÁPIDA: la cocina se dispara AUTOMÁTICAMENTE al cobrar (no hay
    // botón manual). Se imprime desde un snapshot capturado antes del pago.
    final fireKitchenForQuick =
        origin == OrderOrigin.quick && features.kitchenEnabled;
    if (!features.kitchenEnabled) {
      final hasOpenItems = ref
          .read(currentOrderProvider)
          .items
          .any(
            (i) =>
                i.status == 'draft' ||
                i.status == 'pending' ||
                i.status == 'preparing',
          );
      if (hasOpenItems) {
        try {
          await ref
              .read(salesRepositoryProvider)
              .markOrderItemsAsReady(order.id);
          if (!context.mounted || !flow.isActive) return;
          // Marcar ready puede descontar inventario aunque luego se cancele
          // el modal de pago. Actualizar el badge sin esperar a Realtime.
          unawaited(ref.read(menuBrowserVmProvider.notifier).refreshStock());
          await ref.read(currentOrderProvider.notifier).refreshOrder();
        } catch (e) {
          debugPrint('[order] markOrderItemsAsReady falló: $e');
          // No abortamos el cobro; el flujo legacy puede validar abajo.
        }
      }
    }

    // Comprobante por sub-cuenta: capturamos el override del check ANTES del
    // reload. `reloadOrderNow` rehidrata los checks desde el bundle y, si la
    // BD viva no devuelve `requested_ncf_type`, perderíamos la selección que
    // el cajero acaba de hacer en el header (el estado local ya la tiene: la
    // setea el dropdown de forma síncrona). Lo usamos como respaldo abajo.
    String? requestedCheckNcf;
    if (checkId != null) {
      for (final c in ref.read(currentOrderProvider).checks) {
        if (c.id == checkId) {
          final ov = c.requestedNcfType?.trim();
          if (ov != null && ov.isNotEmpty) requestedCheckNcf = ov;
          break;
        }
      }
    }

    // FRESH antes de cobrar: recargamos la orden del server para no cobrar /
    // imprimir factura/precuenta con ítems stale (Realtime pudo perder
    // eventos, u otra caja agregó ítems). No-op offline o en orden local; el
    // estado se re-lee abajo, así prePaymentItems queda fresco.
    await ref.read(currentOrderProvider.notifier).reloadOrderNow();
    // Si la recarga tardó más que el tope, este cobro ya venció: otro toque
    // de «Pagar» pudo empezar uno nuevo y este no muestra nada más.
    if (!context.mounted || !flow.isActive) return;

    var currentOrderState = ref.read(currentOrderProvider);

    // ── GUARD DE IDENTIDAD: la mesa se recicló bajo los pies del cajero ──
    // `order` es el parámetro capturado cuando se tocó "Cobrar"; el reload de
    // arriba acaba de traer la orden VIVA de la mesa, que puede ser OTRA (la
    // anterior se cobró y se abrió una sesión nueva en la misma mesa). Si
    // seguimos, `prePaymentOrder` se queda con la orden VIEJA mientras
    // `prePaymentItems` sale de la NUEVA → la factura mezcla dos órdenes:
    // encabezado, NCF, hora y pagos de una; productos y totales de la otra.
    // Además `total` y `checkId` (parámetros) también quedarían stale, así que
    // cobrar sería cobrar la orden equivocada. Abortamos: el cajero vuelve a
    // entrar a la mesa y cobra lo que de verdad hay.
    // Caso real 2026-08-30: MESA4, ticket con ORDEN/NCF de AA2686EE (537.60,
    // ya cobrada) sobre los ítems de DB5FE207 (710.72, sin cobrar).
    final freshOrder = currentOrderState.order;
    if (freshOrder != null && freshOrder.id != paymentOrderId) {
      // Mientras el cajero lee el aviso no corre el tope de preparación (si
      // venciera, saldría además el aviso de conexión lenta).
      await flow.waitForCashier(
        () => showDialog<void>(
          context: context,
          builder: (dctx) => AlertDialog(
            title: const Text('La mesa cambió'),
            content: const Text(
              'Esta mesa ya no tiene la misma cuenta que cuando abriste el '
              'cobro: se cerró y se abrió una cuenta nueva.\n\n'
              'No se cobró nada. Vuelve a entrar a la mesa para cobrar la '
              'cuenta correcta.',
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(dctx),
                child: const Text('Entendido'),
              ),
            ],
          ),
        ),
      );
      return;
    }

    // ── Gate de FEE DE DELIVERY PROPIO ───────────────────────────────────
    // En un delivery propio (origin 'delivery' + deliveryType 'own') el cajero
    // define el monto del envío como cargo EXENTO antes de cobrar. Obligatorio
    // por defecto (configurable). No aplica a Uber/PedidosYa ni a otros modos.
    // Ver docs/PRD_DELIVERY_FEE_PROPIO.md.
    if (currentOrderState.origin == 'delivery' &&
        currentOrderState.deliveryType == 'own') {
      final oldFee = currentOrderState.order?.deliveryFee ?? 0;
      final feeCurrency = currentBusinessCurrencyOrFallback(ref);
      // El tope de preparación no corre mientras el cajero elige el monto.
      final chosenFee = await flow.waitForCashier(
        () => _promptDeliveryFee(
          context,
          presets: features.deliveryFeePresets,
          min: features.deliveryFeeMin,
          required: features.deliveryFeeRequired,
          currentFee: oldFee,
          formatAmount: feeCurrency.formatter.format,
        ),
      );
      if (!context.mounted || !flow.isActive) return;
      if (chosenFee == null) {
        // Canceló. Si es obligatorio, no se puede cobrar sin fee.
        if (features.deliveryFeeRequired) {
          ScaffoldMessenger.of(context).showAppSnackBar(
            const SnackBar(
              content: Text('Debes indicar el monto del delivery para cobrar.'),
              backgroundColor: Colors.orange,
            ),
          );
          return;
        }
      } else {
        try {
          await ref
              .read(currentOrderProvider.notifier)
              .setDeliveryFee(chosenFee);
        } catch (e) {
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showAppSnackBar(
            SnackBar(
              content: Text('No se pudo fijar el fee de delivery: $e'),
              backgroundColor: Colors.red,
            ),
          );
          return;
        }
        if (!context.mounted || !flow.isActive) return;
        // El fee es aditivo y exento: total nuevo = total − feeAnterior + feeNuevo.
        total = total - oldFee + chosenFee;
        currentOrderState = ref.read(currentOrderProvider);
        // Propagar el fee al `order` que fluye al cobro/impresión: el capturado
        // al tocar Pagar es ANTERIOR al gate (deliveryFee=0). Sin esto, la
        // factura saldría sin la línea Delivery y con el total viejo.
        order = currentOrderState.order ?? order;
      }
    }

    // Tipo de comprobante efectivo para este cobro. En cuentas divididas el
    // override de la sub-cuenta manda: tras el reload preferimos el valor del
    // check ya rehidratado y, si el bundle no lo trajo, el capturado arriba;
    // si no hay override, cae al tipo de la orden. Así una cuenta dividida en
    // 3 puede emitir, p. ej., 2 Crédito Fiscal + 1 Consumidor Final.
    if (checkId != null) {
      for (final c in currentOrderState.checks) {
        if (c.id == checkId) {
          final ov = c.requestedNcfType?.trim();
          if (ov != null && ov.isNotEmpty) requestedCheckNcf = ov;
          break;
        }
      }
    }
    final String finalFiscalType =
        (checkId != null && requestedCheckNcf != null)
        ? requestedCheckNcf
        : currentOrderState.fiscalType;

    // Cliente y RNC EFECTIVOS para validar/emitir. En una sub-cuenta mandan
    // los del propio check (order_checks.customer_id/customer_rnc); si el
    // check no los tiene, caen a los de la orden. Se recalcula tras asignar
    // cliente (onAssignClient puede setearlo en la sub-cuenta o en la orden).
    ({String? id, String? rnc, String? name}) resolveFiscalCustomer(
      CurrentOrderState st,
    ) {
      if (checkId != null) {
        for (final c in st.checks) {
          if (c.id != checkId) continue;
          final rnc = c.customerRnc?.trim();
          return (
            id: (c.customerId?.isNotEmpty ?? false)
                ? c.customerId
                : (customerId ?? st.customerId),
            rnc: (rnc != null && rnc.isNotEmpty) ? rnc : st.customerTaxId,
            name: (c.customerName?.isNotEmpty ?? false)
                ? c.customerName
                : (customerName ?? st.customerName),
          );
        }
      }
      return (
        id: customerId ?? st.customerId,
        rnc: st.customerTaxId,
        name: customerName ?? st.customerName,
      );
    }

    final fiscalConfigError = _buildFiscalConfigError(currentOrderState);
    if (fiscalConfigError != null) {
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text(fiscalConfigError),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    // Decisión de "requiere RNC" sobre el tipo EFECTIVO (override de la
    // sub-cuenta si lo hay), no el de la orden: si un check es Crédito Fiscal
    // aunque la orden sea Consumidor Final, debe exigir cliente con RNC.
    // Misma regla que el cobro (ncfRequiresBuyerRnc): también E44/E45, que
    // la DGII rechaza sin RNC del comprador.
    final isFiscal = ncfRequiresBuyerRnc(finalFiscalType);

    if (isFiscal) {
      // Validamos contra el cliente/RNC EFECTIVO (de la sub-cuenta si aplica).
      var fc = resolveFiscalCustomer(currentOrderState);
      bool customerMissing(({String? id, String? rnc, String? name}) c) =>
          c.id == null ||
          c.id!.isEmpty ||
          c.rnc == null ||
          c.rnc!.trim().isEmpty;
      if (customerMissing(fc)) {
        ScaffoldMessenger.of(context).showAppSnackBar(
          const SnackBar(
            content: Text(
              'Para comprobante fiscal se requiere un cliente con RNC/Cédula.',
            ),
            backgroundColor: Colors.orange,
          ),
        );

        // El tope de preparación no corre mientras el cajero busca o crea
        // el cliente.
        await flow.waitForCashier(onAssignClient);

        if (!context.mounted || !flow.isActive) return;

        // RE-LEER estado después de la asignación y re-resolver (el cliente
        // pudo asignarse a la sub-cuenta o a la orden).
        currentOrderState = ref.read(currentOrderProvider);
        fc = resolveFiscalCustomer(currentOrderState);
        if (customerMissing(fc)) {
          return; // Sigue sin cliente o sin RNC válido
        }
      }
    }

    // Sincronizar estas variables con el estado más reciente.
    // Split bill (2026-05-30): si estamos cobrando una sub-cuenta puntual,
    // `customerId`/`customerName` llegan con el cliente PROPIO del check
    // (order_checks.customer_id/customer_name). Hay que respetarlos en vez
    // de pisarlos con el cliente general de la mesa — antes el recibo/cobro
    // de cada sub-cuenta salía con el nombre general. Fallback al estado
    // general cuando el check no tiene cliente asignado o se paga todo.
    final fiscalCustomer = resolveFiscalCustomer(currentOrderState);
    final finalCustomerId = fiscalCustomer.id;
    final finalCustomerName = fiscalCustomer.name;
    final finalCustomerTaxId = fiscalCustomer.rnc;
    final finalCustomerLegalName = currentOrderState.customerLegalName;
    final freshTotal = freshPaymentScopeTotal(
      expectedOrderId: paymentOrderId,
      order: currentOrderState.order,
      items: currentOrderState.items,
      checks: currentOrderState.checks,
      checkId: checkId,
      forcedOrigin: currentOrderState.origin,
    );
    if (freshTotal == null) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'La cuenta cambió o ya no tiene productos pendientes. '
            'Vuelve a entrar para revisar el monto a cobrar.',
          ),
        ),
      );
      return;
    }
    // Pagar todo puede partir de una subcuenta seleccionada. Normalizamos
    // sólo el alcance para reutilizar la guarda de contenido de la precuenta.
    CurrentOrderState paymentScopeState(CurrentOrderState state) =>
        state.copyWith(
          selectedCheckId: checkId,
          clearSelectedCheck: checkId == null,
        );
    final paymentSnapshot = PrecheckSnapshot.capture(
      paymentScopeState(currentOrderState),
      expectedOrderId: paymentOrderId,
      checkId: checkId,
    );
    List<Object?> billingDetails(CurrentOrderState state) {
      final scopeChecks = state.checks.where((c) => c.id == checkId).toList();
      final check = scopeChecks.isEmpty ? null : scopeChecks.first;
      return [
        state.fiscalType,
        state.customerId,
        state.customerName,
        state.customerTaxId,
        state.customerLegalName,
        state.deliveryAddress,
        check?.customerId,
        check?.customerName,
        check?.customerRnc,
        check?.requestedNcfType,
      ];
    }
    final prePaymentItems = checkId == null
        ? List<OrderItem>.from(currentOrderState.items)
        : currentOrderState.items.where((i) => i.checkId == checkId).toList();
    // VENTA RÁPIDA: la comanda sale sola al cobrar y nunca preguntaba en qué
    // impresora imprime este equipo un área con 2+: salía en TODAS (revisión
    // 20-oct). Se pregunta aquí UNA vez por área sin elección, como «Enviar
    // Pedido» en las mesas; el tope del cobro no corre mientras se elige.
    final quickKitchenBusinessId = ref.read(sessionProvider).activeBusinessId;
    if (fireKitchenForQuick &&
        quickKitchenBusinessId != null &&
        quickKitchenBusinessId.isNotEmpty) {
      await flow.waitForCashier(
        () => ref
            .read(printingServiceProvider)
            .ensureKitchenPrintersChosen(
              businessId: quickKitchenBusinessId,
              items: prePaymentItems,
              chooser: (areaName, printers, current) => _chooseKitchenPrinter(
                context,
                ref,
                areaName,
                printers,
                current,
              ),
            ),
      );
      if (!context.mounted || !flow.isActive) return;
    }
    // Cinturón y tirantes del guard de identidad de arriba: la orden que
    // imprime el comprobante sale del MISMO estado fresco del que salen los
    // ítems (`currentOrderState`), nunca del parámetro capturado. Así las dos
    // mitades del ticket —encabezado/NCF/hora por `order.id`, productos y
    // totales por los ítems— no pueden pertenecer a órdenes distintas.
    var prePaymentOrder = currentOrderState.order ?? order;
    if (checkId != null) {
      OrderCheck? paidCheck;
      for (final c in currentOrderState.checks) {
        if (c.id == checkId) {
          paidCheck = c;
          break;
        }
      }
      if (paidCheck != null) {
        prePaymentOrder = paidCheck.toOrder(createdAt: order.createdAt);
      } else if (paymentSnapshot != null) {
        // Mesa sin subcuentas cargadas (abierta sin red o desde el Hub): los
        // importes salen de los productos de la subcuenta, como los de
        // `toOrder`. Antes caía a la orden entera y el papel de la subcuenta
        // salía con el total de toda la mesa.
        final scopeOrder = paymentSnapshot.order.copyWith(deliveryFee: 0);
        final scope = summarizeOrderPricing(
          scopeOrder,
          paymentSnapshot.items,
          forcedOrigin: currentOrderState.origin,
        );
        prePaymentOrder = scopeOrder.copyWith(
          subtotal: scope.subtotal,
          discounts: scope.discounts,
          serviceFee: 0,
          tax: scope.tax,
          total:
              scope.subtotal + scope.tax + scope.serviceFee - scope.discounts,
        );
      } else {
        prePaymentOrder = order;
      }
    }

    // ── GUARD DE COBERTURA: cobro a nivel de orden ───────────────────────
    // Un cobro full-order (checkId == null) marca TODOS los ítems no anulados
    // como pagados y cierra la orden (server: fn_process_payment_v3, rama
    // full-order). Si el total capturado al tocar "Pagar" quedó stale, o
    // acotado a una sub-cuenta (ej. split donde un ítem quedó SIN check), ese
    // total puede NO cubrir todos los ítems abiertos → el ítem se cerraría
    // como pagado SIN cobrarse (sub-cobro + NCF sub-declarado — caso real:
    // orden de RD$600 cobrada 500, el jugo suelto quedó fuera). Recalculamos
    // el total autoritativo desde los ítems frescos (mismo filtro que la
    // vista global: abiertos y fuera de checks cerrados). Si el capturado se
    // quedó corto, avisamos al cajero y cobramos el correcto. Nada queda
    // fuera de la cuenta.
    if (checkId == null) {
      final coverageTotal = freshTotal;
      // Umbral > RD$1 para tolerar redondeo de centavos; solo dispara ante
      // un ítem realmente ausente del total.
      if (coverageTotal - total > 1.0) {
        if (!context.mounted) return;
        final cov = currentBusinessCurrencyOrFallback(ref).formatter;
        final missing = coverageTotal - total;
        // El tope de preparación no corre mientras el cajero lo revisa.
        final proceed = await flow.waitForCashier(
          () => showDialog<bool>(
            context: context,
            builder: (dctx) => AlertDialog(
              title: const Text('El total de la cuenta cambió'),
              content: Text(
                'El monto mostrado era ${cov.format(total)}. Al actualizar '
                'la cuenta, el total es ${cov.format(coverageTotal)} '
                '(${cov.format(missing)} más).\n\n'
                'Revisa los productos antes de confirmar el cobro.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dctx, false),
                  child: const Text('Revisar cuenta'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dctx, true),
                  child: Text('Cobrar ${cov.format(coverageTotal)}'),
                ),
              ],
            ),
          ),
        );
        if (proceed != true || !flow.isActive) return;
      }
    }

    // El guard anterior conserva el aviso de productos faltantes. También
    // aplicamos reducciones y cambios de una subcuenta: el total capturado
    // al tocar Pagar puede ser mayor que el de los productos recién leídos.
    total = freshTotal;

    if (!context.mounted) return;
    final livePaymentState = ref.read(currentOrderProvider);
    final liveTotal = freshPaymentScopeTotal(
      expectedOrderId: paymentOrderId,
      order: livePaymentState.order,
      items: livePaymentState.items,
      checks: livePaymentState.checks,
      checkId: checkId,
      forcedOrigin: livePaymentState.origin,
    );
    // Una navegación o una edición mientras se mostraba el aviso invalida
    // el snapshot que se va a cobrar e imprimir. El cajero lo revisa de nuevo.
    if (liveTotal == null ||
        (liveTotal - freshTotal).abs() > 0.009 ||
        ref.read(sessionProvider).activeBusinessId != paymentBusinessId ||
        livePaymentState.selectedCheckId != currentOrderState.selectedCheckId ||
        pendingProducts.isPending(
          businessId: paymentBusinessId,
          orderId: paymentOrderId,
        ) ||
        paymentSnapshot == null ||
        !paymentSnapshot.matches(paymentScopeState(livePaymentState)) ||
        !listEquals(
          billingDetails(currentOrderState),
          billingDetails(livePaymentState),
        )) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'La cuenta cambió mientras se preparaba el cobro. '
            'Revisa el monto y vuelve a tocar Pagar.',
          ),
        ),
      );
      return;
    }

    // Usamos el tableCode disponible en la vista
    final tableName = tableCode;

    if (!context.mounted) return;

    // onFinish corre DESPUÉS de que PaymentSplitDialog hace pop —
    // navega/recarga la orden. Definido aquí para que tanto onConfirmed
    // (vía _showReimpresionDialog en error) como el cierre lo puedan
    // invocar.
    void returnToSalon() {
      if (!context.mounted) return;
      final salonZoneId = zoneId?.trim();
      if (salonZoneId != null && salonZoneId.isNotEmpty) {
        unawaited(
          ref
              .read(byZoneVmProvider.notifier)
              .loadZoneStatus(salonZoneId, emitError: false),
        );
      }
      context.go(
        salonZoneId == null || salonZoneId.isEmpty
            ? AppRoutes.salesByZone
            : Uri(
                path: AppRoutes.salesByZone,
                queryParameters: {'zone': salonZoneId},
              ).toString(),
      );
    }

    Future<void>? finishWork;
    // Si el servidor confirmó el cobro en este flujo (ver onServerConfirmed
    // de los dos modales, más abajo). Un cobro encolado offline no cuenta.
    final serverClose = PaidSaleServerClose();
    void onFinish() {
      if (checkId == null) {
        // PRD 4: en Quick/Manual cerramos la orden de forma MANDATORIA,
        // reseteamos el state, y abrimos UNA SESIÓN NUEVA en el mismo
        // modo para que el operador pueda agregar productos
        // inmediatamente sin tener que navegar. Sin el openQuick/Manual
        // final, el cart queda vacío con state.order=null y los taps
        // de producto fallan con "no hay orden activa".
        if (origin == OrderOrigin.quick || origin == OrderOrigin.manual) {
          // Mientras se cierra esta venta y abre la siguiente, un cliente
          // elegido es para la venta NUEVA, no para la ya cobrada. Retail no
          // reabre aquí (cambia de carrito), así que no aplica.
          if (!ref.read(currentBusinessModelProvider).isRetail) {
            ref.read(currentOrderProvider.notifier).markOrderClosing(order.id);
          }
          finishWork = () async {
            // Sin red (o venta local) no hay nada que cerrar en el servidor:
            // el replay del cobro la cierra al sincronizar. Esperar a que
            // esta llamada muriera retrasaba abrir la siguiente venta.
            // Tampoco si el cobro quedó en la cola offline aunque la red ya
            // volvió: cerrarla 'paid' sin su pago impedía aplicar el replay
            // y el cierre de caja salía corto (17-oct).
            final hasQueuedWork = serverClose.serverConfirmed
                ? false
                : await OfflinePosService()
                      .hasUnsettledOrderActions(
                        businessId: paymentBusinessId,
                        orderId: order.id,
                      )
                      .catchError((Object _) => true);
            if (serverClose.shouldCloseOnServer(
              isConnected: ConnectivityService().isConnected,
              orderId: order.id,
              hasQueuedWork: hasQueuedWork,
            )) {
              try {
                await ref
                    .read(salesRepositoryProvider)
                    .closeOrder(orderId: order.id, status: 'paid')
                    .timeout(const Duration(seconds: 8));
              } catch (_) {
                // Si ya estaba cerrada, processPayment lo hizo. OK.
              }
            }
            await ref
                .read(currentOrderProvider.notifier)
                .refreshOrder(clearIfPaid: true);
            // Retail: NO reabrimos una sesión quick única — el hook de
            // refreshOrder(clearIfPaid) ya cierra la pestaña pagada y pasa a
            // otro carrito (o crea uno vacío). Reabrir aquí rompería el
            // sistema de carritos múltiples.
            final isRetail = ref.read(currentBusinessModelProvider).isRetail;
            if (!isRetail) {
              if (origin == OrderOrigin.quick) {
                await ref
                    .read(currentOrderProvider.notifier)
                    .openQuick(forceRestart: true);
              } else {
                await ref
                    .read(currentOrderProvider.notifier)
                    .openManual(forceRestart: true);
              }
            }
          }();
        } else {
          returnToSalon();
        }
      } else {
        // Cobro de una sub-cuenta (split bill). Refrescar y verificar si
        // era la última sub-cuenta abierta: en ese caso el backend ya
        // cerró la orden (fn_process_payment_v3 → fn_close_order_and_table
        // cuando v_open_items_count == 0), así que navegamos afuera para
        // no dejar al cajero atascado en una mesa cerrada vacía.
        finishWork = () async {
          await ref.read(currentOrderProvider.notifier).reloadOrderNow();
          final refreshed = ref.read(currentOrderProvider).order;
          final orderClosed =
              refreshed == null ||
              refreshed.closedAt != null ||
              refreshed.status == 'paid' ||
              refreshed.status == 'closed' ||
              refreshed.status == 'void' ||
              refreshed.status == 'cancelled';
          if (orderClosed && context.mounted) {
            returnToSalon();
          }
        }();
      }
    }

    // Venta rápida/manual cobrada EN LÍNEA: marca local de cerrada. Los dos
    // modales la piden en cuanto el servidor confirma el cobro, antes de la
    // espera del e-CF (hasta ~8 s); handleConfirmed la repite de respaldo y
    // no se escribe dos veces. Con el notifier ya leído: la pantalla puede
    // reconstruirse durante el cobro.
    final salesVm = ref.read(currentOrderProvider.notifier);
    final paidOrderId = order.id;
    Future<void> markPaidLocally(List<Payment> payments) =>
        salesVm.markVirtualSalePaidLocally(
          businessId: paymentBusinessId,
          isRetail: paymentIsRetail,
          orderId: paidOrderId,
          origin: origin.name,
          checkId: checkId,
          payments: payments,
        );

    // Impresión post-pago (factura/precuenta + popup "Imprimir copia").
    // La usan AMBOS flujos: el PaymentSplitDialog vía onConfirmed (corre con
    // el modal de pago AÚN MONTADO — el cajero ve el modal detrás, no un
    // fondo vacío) y el PaymentModal en modo crédito vía onComprobante.
    Future<void> handleConfirmed(
      List<Payment> payments, {
      String? offlineNcf,
    }) async {
      if (!context.mounted) return;

      // El pago confirmado puede haber descontado stock. La lectura no
      // bloquea la impresión y excluye los pagos pendientes de sincronizar.
      if (payments.any((payment) => payment.status == 'completed')) {
        unawaited(ref.read(menuBrowserVmProvider.notifier).refreshStock());
      }

      // Antes de soltar la orden de la pantalla (abajo): la factura la imprime.
      final deliveryAddress = ref.read(currentOrderProvider).deliveryAddress;

      // Venta rápida/manual cobrada sin internet: el servidor no la cierra
      // hasta sincronizar, así que seguía en pantalla como si no se hubiera
      // cobrado mientras abría la siguiente (o para siempre si no abría). Desde
      // ahí "Descartar venta" o "Salir" al cambiar de pantalla la borraban con
      // su cobro. Sale de la pantalla ya, igual que una mesa cobrada. Retail no:
      // su cambio de carrito lo maneja refreshOrder(clearIfPaid).
      final paidOfflineQuickOrManual =
          (origin == OrderOrigin.quick || origin == OrderOrigin.manual) &&
          !paymentIsRetail &&
          payments.isNotEmpty &&
          payments.every((payment) => payment.status == 'pending');
      if (checkId == null &&
          payments.isNotEmpty &&
          (origin == OrderOrigin.table || paidOfflineQuickOrManual)) {
        await salesVm.markPaidOrderLocally(
          paidOrderId,
          businessId: paymentBusinessId,
        );
      }
      // Respaldo de la marca de venta cobrada (ver markPaidLocally): antes
      // de imprimir; la de onFinish llega después de la impresión.
      await markPaidLocally(payments);

      final items = List<OrderItem>.from(prePaymentItems);
      final printOrder = prePaymentOrder;

      // VENTA RÁPIDA: enviar la comanda a cocina al confirmarse el pago,
      // desde el snapshot pre-pago (los ítems ya quedaron `paid`). Best-
      // effort y fire-and-forget: no bloquea ni tumba la impresión de la
      // factura. Solo si la cocina está activa y es venta rápida.
      if (fireKitchenForQuick) {
        unawaited(
          ref
              .read(currentOrderProvider.notifier)
              .fireQuickSaleKitchenSnapshot(
                order: printOrder,
                items: items,
                customerName: finalCustomerName,
              ),
        );
      }

      // Si los pagos vienen con status='pending' significa que
      // PaymentSplitViewModel cayó al fallback offline: no hay NCF
      // todavía, no hay fiscal_document. Imprimimos PRECUENTA en
      // lugar de factura — el cajero entrega un comprobante interno
      // al cliente y, cuando el sync llegue al server, el NCF se
      // emite con la fecha real (paid_at) y la factura puede
      // re-imprimirse desde el historial.
      final isOfflineQueued =
          payments.isNotEmpty && payments.every((p) => p.status == 'pending');

      // PERF: perfil, fiscal doc y mesero no dependen entre sí — los
      // tres futures arrancan JUNTOS y se awaitean después (el tiempo
      // pasa de la suma de 3 viajes de red al del más lento). Los tres
      // helpers capturan sus errores adentro y devuelven fallback
      // (nunca lanzan), así que awaitear futures ya arrancados no deja
      // errores sin manejar.
      final businessProfileFuture = _loadBusinessReceiptProfile(ref);
      // Pasar el fd_id del payment recién cobrado para obtener EL fd
      // correcto. Una orden con split bill o multi-method tiene N fds
      // y getOrderFiscalDocument no puede elegir el correcto solo por
      // order_id. Post migration 0007, el RPC retorna payment con
      // fiscal_document_id seteado correctamente.
      final fdIdFromPayment = payments.isNotEmpty
          ? payments.last.fiscalDocumentId
          : null;
      final fiscalDocFuture = _loadFiscalDocument(
        ref,
        order.id,
        fiscalDocumentId: fdIdFromPayment,
        checkId: payments.isNotEmpty ? payments.last.checkId : checkId,
      );
      final waiterNameFuture = _loadWaiterName(ref, order.id);
      // Nota de venta del mismo scope que se acaba de cobrar. Arranca en
      // paralelo con el resto; si el cobro fue fiscal devuelve null y
      // nada cambia.
      final salesNoteFuture = _loadSalesNote(
        ref,
        order.id,
        checkId: payments.isNotEmpty ? payments.last.checkId : checkId,
      );
      final businessProfile = await businessProfileFuture;
      final fiscalDoc = await fiscalDocFuture;
      final salesNote = await salesNoteFuture;
      // Quien ABRIÓ la mesa; nunca quien está cobrando (ver _loadWaiterName).
      final waiterName = await waiterNameFuture;
      final issuedAt =
          fiscalDoc?.issuedAt ??
          (payments.isNotEmpty
              ? payments
                    .map((payment) => payment.createdAt)
                    .reduce((a, b) => a.isAfter(b) ? a : b)
              : order.createdAt);

      final printedFiscalType = fiscalDoc?.ncfType ?? finalFiscalType;

      if (!context.mounted) return;

      final invoicePrintLockKey = _printActionKey(
        'invoice',
        orderId: printOrder.id,
        checkId: checkId,
      );
      // Nota de venta: el papel se llama distinto y NO lleva datos
      // fiscales. Dejar el NCF aquí imprimiría un comprobante que esta
      // venta nunca emitió.
      final isSalesNoteInvoice = salesNote != null;
      final invoiceData = {
        'title': isSalesNoteInvoice
            ? '*** NOTA DE VENTA ***'
            : '*** FACTURA ***',
        'restaurantName': businessProfile.name,
        'legalName': businessProfile.legalName,
        'rnc': businessProfile.rnc,
        'phone': businessProfile.phone,
        'address': businessProfile.address,
        'salesNote': salesNote?.noteNumber,
        'ncf': isSalesNoteInvoice ? null : fiscalDoc?.ncfNumber,
        'fiscalType': isSalesNoteInvoice ? null : printedFiscalType,
        'customerName': finalCustomerName,
        'customerLegalName': finalCustomerLegalName,
        'customerTaxId': finalCustomerTaxId,
        'deliveryAddress': deliveryAddress,
        'issuedAt': issuedAt.toIso8601String(),
        'tableName': tableName,
        'waiterName': waiterName,
        'items': items
            .map(
              (i) => {
                'quantity': i.quantity,
                'name': i.productName,
                'price': itemDisplayTotal(printOrder, i),
              },
            )
            .toList(),
        'subtotal': printOrder.subtotal,
        'tax': printOrder.tax,
        'serviceFee': printOrder.serviceFee,
        'total': printOrder.total,
      };

      // Cobro offline: imprimimos precuenta (sin NCF) en lugar de
      // la factura. Reusamos el destination picker de precuenta para
      // que respete la impresora fijada del device.
      if (isOfflineQueued) {
        // F4: si el Hub asignó un NCF de papel, imprimimos el COMPROBANTE
        // con ese número en el acto (no la precuenta). _handlePrintFlow es
        // offline-seguro: el fetch del fd remoto da null (no hay QR en
        // papel) y el NCF sale de data['ncf'].
        if (offlineNcf != null) {
          final fiscalInvoiceData = Map<String, dynamic>.from(invoiceData);
          fiscalInvoiceData['ncf'] = offlineNcf;
          try {
            await _runLockedAction(ref, invoicePrintLockKey, () async {
              await _handlePrintFlow(
                context,
                ref,
                'invoice',
                fiscalInvoiceData,
                orderObj: printOrder,
                orderItems: items,
                payments: payments,
                tableName: tableName,
                waiterName: waiterName,
                showSnackBar: false,
                preloadedFiscalDoc: fiscalDoc,
              );
            });
            if (context.mounted) {
              ScaffoldMessenger.of(context).showAppSnackBar(
                SnackBar(
                  backgroundColor: const Color(0xFF10B981),
                  behavior: SnackBarBehavior.floating,
                  content: Text(
                    'Comprobante emitido offline · NCF $offlineNcf. '
                    'Pendiente de sincronizar.',
                  ),
                ),
              );
            }
          } catch (e) {
            if (context.mounted) {
              ScaffoldMessenger.of(context).showAppSnackBar(
                SnackBar(
                  backgroundColor: const Color(0xFFEF4444),
                  content: Text('No se pudo imprimir el comprobante: $e'),
                ),
              );
            }
          }
          return;
        }

        final offlinePrecheckTotals = await _buildPrecheckTotalsPayload(
          ref,
          printOrder,
          items,
        );
        final preCheckData = <String, dynamic>{
          'restaurantName': businessProfile.name,
          'businessName': businessProfile.businessName,
          'legalName': businessProfile.legalName,
          'rnc': businessProfile.rnc,
          'phone': businessProfile.phone,
          'address': businessProfile.address,
          'tableName': tableName,
          'waiterName': waiterName,
          'customerName': finalCustomerName,
          'items': buildPrecheckItemPayload(printOrder, items),
          'subtotal': printOrder.subtotal,
          'tax': printOrder.tax,
          'serviceFee': printOrder.serviceFee,
          'total': printOrder.total,
          'totals': offlinePrecheckTotals,
        };
        if (!context.mounted) return;
        try {
          await _runPrecheckWithDestinationPicker(
            context,
            ref,
            preCheckData: preCheckData,
            orderObj: printOrder,
            orderItems: items,
            forcePicker: false,
          );
          if (context.mounted) {
            ScaffoldMessenger.of(context).showAppSnackBar(
              const SnackBar(
                backgroundColor: Color(0xFFF59E0B),
                behavior: SnackBarBehavior.floating,
                content: Text(
                  'Pago guardado offline. Precuenta impresa. El comprobante fiscal se emitirá al sincronizar.',
                ),
              ),
            );
          }
        } catch (e) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showAppSnackBar(
              SnackBar(
                backgroundColor: const Color(0xFFEF4444),
                content: Text('No se pudo imprimir la precuenta: $e'),
              ),
            );
          }
        }
        return;
      }

      try {
        await _runLockedAction(ref, invoicePrintLockKey, () async {
          await _handlePrintFlow(
            context,
            ref,
            'invoice',
            invoiceData,
            orderObj: printOrder,
            orderItems: items,
            payments: payments,
            tableName: tableName,
            waiterName: waiterName,
            showSnackBar: true,
            preloadedFiscalDoc: fiscalDoc,
          );
        });
        if (context.mounted) {
          await showPaymentSuccessDialog(
            context: context,
            onReprint: () async {
              // Marcamos el ticket como "COPIA" para que se
              // distinga del original y no se confunda con una
              // segunda venta.
              final copyData = Map<String, dynamic>.from(invoiceData);
              copyData['title'] = isSalesNoteInvoice
                  ? '*** COPIA - NOTA DE VENTA ***'
                  : '*** COPIA - FACTURA ***';
              await _handlePrintFlow(
                context,
                ref,
                'invoice',
                copyData,
                orderObj: printOrder,
                orderItems: items,
                payments: payments,
                tableName: tableName,
                waiterName: waiterName,
                showSnackBar: true,
                preloadedFiscalDoc: fiscalDoc,
              );
            },
          );
        }
      } catch (e) {
        if (context.mounted) {
          // AWAIT explicito: este Future no resuelve hasta que el
          // cajero o bien reimprime con exito, o bien elige
          // "Continuar sin imprimir". Esto mantiene el modal de
          // pago abierto mientras tanto — el cajero NO puede salir
          // por accidente sin haber visto el ticket.
          await _showReimpresionDialog(
            context: context,
            ref: ref,
            type: 'invoice',
            data: invoiceData,
            // La MISMA orden del primer intento (la de la subcuenta, si es
            // una): el reintento tiene que imprimir el mismo comprobante, no
            // el `order` capturado al abrir el cobro, que en una subcuenta
            // trae los totales de la mesa entera.
            orderObj: printOrder,
            orderItems: items,
            payments: payments,
            tableName: tableName,
            waiterName: waiterName,
            errorMsg: e.toString(),
            // onFinish ya corre al cerrarse el modal de pago,
            // así que no lo pasamos aquí — evita doble navegación.
          );
        }
      }
    }

    if (creditMode) {
      // Cobro a crédito (riel de opciones, mínimo supervisor): PaymentModal
      // con el método Crédito preseleccionado — es el único modal con panel
      // de cliente + situación crediticia (límite/disponible). onComprobante
      // imprime la factura y RECIÉN después corre onFinish: si navegáramos
      // antes (onPaymentSuccess), el context se desmonta y la factura no
      // llega a imprimirse.
      Future<void>? creditCompletion;
      // Sin esperas entre esta comprobación y el modal: un cobro vencido
      // (otro pudo empezar) nunca abre el suyo.
      if (!flow.modalOpened()) return;
      await _showSmoothDialog(
        context: context,
        barrierDismissible: false,
        builder: (context) => PaymentModal(
          order: prePaymentOrder.copyWith(total: total),
          initialMethodCode: 'credit',
          creditOnly: true,
          initialCustomerId: finalCustomerId,
          initialCustomerName: finalCustomerName,
          onServerConfirmed: (payment) =>
              serverClose.track(markPaidLocally)([payment]),
          onComprobante: (payment, fiscalDoc, modalCustomerName, salesNote) =>
              creditCompletion = () async {
                await handleConfirmed([payment]);
                onFinish();
                await finishWork;
              }(),
          onPaymentSuccess: () {},
        ),
      );
      // Este modal cierra antes de imprimir: la impresión (impresora lenta o
      // apagada) y el cierre en el servidor ya no dejan «Pagar» apagado en
      // todas las cuentas más allá del tope. Siguen corriendo aunque venza.
      flow.modalClosed();
      await creditCompletion;
      return;
    }

    final completionGate = PaymentCompletionGate(onFinish);

    // Sin esperas entre esta comprobación y el modal: un cobro vencido (otro
    // pudo empezar) nunca abre el suyo.
    if (!flow.modalOpened()) return;
    final result = await _showSmoothDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => PaymentSplitDialog(
        orderId: order.id,
        totalAmount: total,
        tableName: tableName,
        checkId: checkId,
        customerId: finalCustomerId,
        customerName: finalCustomerName,
        customerRnc: finalCustomerTaxId,
        fiscalType: finalFiscalType,
        onServerConfirmed: serverClose.track(markPaidLocally),
        // Cuando el Future de onConfirmed resuelve, el modal de pago hace
        // pop y el cierre de abajo dispara onFinish.
        onConfirmed: (payments, {offlineNcf}) async {
          try {
            await handleConfirmed(payments, offlineNcf: offlineNcf);
          } finally {
            completionGate.confirm();
          }
        },
      ),
    );
    // Modal cerrado: cerrar en el servidor, recargar y abrir la siguiente
    // venta ya no deja «Pagar» apagado en todas las cuentas más allá del tope
    // (con internet lento esto tardaba minutos).
    flow.modalClosed();
    completionGate.close(hasPaymentResult: result is List<Payment>);
    await finishWork;
  }

  Future<void> _openSplitBillModal(
    BuildContext context,
    WidgetRef ref,
    Order order,
  ) async {
    final now = DateTime.now();
    final last = _splitBillTappedAt;
    if (last != null && now.difference(last) < const Duration(seconds: 2)) {
      return;
    }
    _splitBillTappedAt = now;
    final notifier = ref.read(currentOrderProvider.notifier);
    await _showSmoothDialog(
      context: context,
      builder: (context) => SplitBillModal(
        order: order,
        onSplitApplied: () {
          // Refrescar la orden actual
          notifier.refreshOrder();
        },
      ),
    );
    // Abrir la división parte las líneas en unidades en el servidor (con ids
    // nuevos) aunque no se aplique nada. La cuenta se relee del servidor: si
    // no, un cambio después nombraba líneas que ya no existían y el servidor
    // lo rechazaba («otro equipo quitó este producto», 20-oct MESA78).
    unawaited(notifier.reloadOrderNow());
  }

  // PRD 4: abre el selector de mesas en flujo Manual.
  // El modal llama internamente a `assignManualOrderToTable`, que convierte
  // la orden a origin=table y refresca el state. OrderScreen reacciona solo.
  void _openTableSelector(BuildContext context, WidgetRef ref, String orderId) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.85,
        child: TableSelectorModal(orderId: orderId),
      ),
    );
  }

  /// Motivo por el que NO se le pueden sumar unidades a un producto que ya
  /// está en la orden. `null` = se puede subir la cantidad.
  ///
  /// Sólo mira `is_active`: el caso real es el producto que se desactiva (o
  /// se agota con 86, que apaga `is_active`) DESPUÉS de que ya salió uno a
  /// cocina. La línea vieja se queda como está — ya se sirvió — pero el "+"
  /// se apaga. Stock en cero NO bloquea acá: eso lo decide el catálogo con
  /// `allow_negative_sale` al tomar el producto.
  ///
  /// Subir la cantidad de una línea ya enviada genera una línea draft nueva
  /// que vuelve a cocina (ver [_addUnitsAsNewDraftLine]), así que es la misma
  /// decisión que tomar el producto del catálogo — donde un inactivo ni
  /// aparece. Acá cerramos la puerta de atrás.
  ///
  /// Falla ABIERTO: sin índice de catálogo cargado (primer arranque, snapshot
  /// vacío) no bloquea nada — preferimos dejar vender a trancar la mesa.
  String? _addMoreBlockedReason(WidgetRef ref, OrderItem item) {
    final productId = item.productId;
    if (productId == null) return null; // línea manual, sin producto de menú

    final activeIds = ref.read(menuBrowserVmProvider).activeProductIds;
    if (activeIds.isEmpty || activeIds.contains(productId)) return null;

    return '${item.productName} ya no está activo en el menú. No se le '
        'pueden agregar más unidades hasta que lo reactiven.';
  }

  /// Unidades que ya salieron impresas a cocina/bar dentro de [scopedItems].
  /// Es el piso del "−" para quien no puede eliminar.
  double _sentQuantity(List<OrderItem> items) => items
      .where((i) => i.status != 'draft')
      .fold<double>(0, (sum, i) => sum + i.quantity);

  /// Cantidad por debajo de la cual quien opera NO puede bajar. `null` = sin
  /// piso (baja hasta 1 y de ahí elimina).
  ///
  /// Mismo criterio que [_ensureCanDeleteOrderItem], adelantado al botón:
  /// sacar de la cuenta algo que YA salió impreso es
  /// `ventas.orden.eliminar_item` — permiso que los presets de mesero y
  /// cajero NO traen. Antes el "−" se dejaba tocar y el PIN se pedía recién
  /// al guardar.
  ///
  /// Es un PISO y no un botón muerto a propósito: si la mesera tiene 8
  /// enviadas y toca "+" dos veces, esas 2 todavía no salieron a cocina y
  /// tiene que poder devolverlas. Baja hasta 8 y ahí se apaga.
  double? _reduceFloor(WidgetRef ref, List<OrderItem> scopedItems) {
    if (operatorIsOwner(ref)) return null;
    if (operatorHasPermission(ref, 'ventas.orden.eliminar_item')) return null;
    final sent = _sentQuantity(scopedItems);
    return sent <= 0 ? null : sent;
  }

  /// True si la línea ya salió a cocina (no es draft/open ni terminal).
  bool _itemAlreadySentToKitchen(OrderItem item) {
    final s = item.status;
    return s != 'draft' && s != 'open' && s != 'void' && s != 'paid';
  }

  void _openProductDetailModal(
    BuildContext context,
    WidgetRef ref,
    OrderItem item, {
    List<OrderItem>? groupedItems,
  }) {
    // Producto desactivado después de enviarse a cocina: el modal deja el "+"
    // apagado y muestra el motivo, en vez de dejar que el mesero mande otra
    // unidad de algo que ya salió del menú.
    final addMoreBlockedReason = _addMoreBlockedReason(ref, item);
    final scopedItems = groupedItems?.isNotEmpty == true
        ? groupedItems!
        : [item];
    final reduceFloor = _reduceFloor(ref, scopedItems);

    // El PIN de supervisor vale para el modal entero: quien lo escribió para
    // bajar la cantidad no lo vuelve a escribir al guardar ni al eliminar.
    // El PIN queda guardado solo mientras el modal está abierto, para que el
    // servidor selle quién autorizó cada retiro.
    var supervisorAuthorized = false;
    String? approverPin;
    Future<bool> authorizeRemoval(
      BuildContext dialogContext, {
      required bool isDraft,
    }) async {
      if (isDraft || supervisorAuthorized) return true;
      final authorization = await _requestRemovalAuthorization(
        dialogContext,
        ref,
        isDraft: false,
      );
      if (authorization.allowed) {
        supervisorAuthorized = true;
        approverPin = authorization.approverPin;
      }
      return authorization.allowed;
    }

    // En «TODAS» el grupo junta líneas de varias subcuentas: el diálogo dice
    // de cuál sale lo que se quita, en vez de tocar las otras a escondidas.
    String? describeRemoval(double quantity) {
      final checks = ref.read(currentOrderProvider).checks;
      return describeRemovalAcrossChecks(
        scopedItems,
        quantity,
        checkName: (checkId) {
          for (final check in checks) {
            if (check.id == checkId) {
              return check.label.isEmpty ? 'C${check.position}' : check.label;
            }
          }
          return 'Sin subcuenta';
        },
      );
    }

    showDialog(
      context: context,
      builder: (context) => ProductDetailModal(
        item: item,
        groupedItems: groupedItems,
        addMoreBlockedReason: addMoreBlockedReason,
        reduceFloor: reduceFloor,
        reduceBlockedReason:
            'Solo un supervisor puede quitar un producto que ya salió a '
            'cocina.',
        onAuthorizeReduce: reduceFloor == null
            ? null
            : () => authorizeRemoval(context, isDraft: false),
        describeRemoval: describeRemoval,
        // Aplicar un descuento manual o cortesía NUEVO requiere el permiso
        // `ventas.orden.descuento_aplicar`; si no, PIN de Supervisor. El mesero
        // (sin el permiso) no puede descontar sin autorización. El descuento
        // automático de ofertas no pasa por aquí.
        onAuthorizeDiscount: () async {
          // Un mesero por PIN sin permisos conocidos no hereda los del
          // equipo (cajero/dueño): pide el PIN de supervisor.
          if (operatorHasStrictPermission(
            ref,
            'ventas.orden.descuento_aplicar',
          )) {
            return true;
          }
          return showPinVerificationModal(
            context,
            ref,
            level: PinAccessLevel.supervisor,
            title: 'Autorización para descuento',
            subtitle:
                'Se requiere PIN de Supervisor o Administrador para aplicar '
                'descuentos.',
          );
        },
        loadModifierGroups: (menuItemId) => ref
            .read(currentOrderProvider.notifier)
            .getMenuItemModifierGroups(menuItemId),
        onReplaceModifiers: (itemId, selectedModifiers) => ref
            .read(currentOrderProvider.notifier)
            .replaceItemModifiers(
              itemId: itemId,
              selectedModifiers: selectedModifiers,
            ),
        onSave: (updatedItem) async {
          final ok=await ref.read(currentOrderProvider.notifier).saveItemGroup(scopedItems,updatedItem);
          if(!ok) throw StateError(ref.read(currentOrderProvider).error ?? 'No se guardaron los cambios.');
        },
        onSaveBatch: (items, updatedItem, reduction) async {
          final orderNotifier = ref.read(currentOrderProvider.notifier);
          final originalTotalQty=items.fold<double>(0,(s,i)=>s+i.quantity);
          final targetTotalQty=updatedItem.quantity;
          if (targetTotalQty < originalTotalQty) {
            // Sólo pedimos PIN cuando la rebaja se come unidades que YA
            // salieron impresas. Quitar lo que todavía está en draft es
            // corregir el carrito antes de enviar, y eso el operador lo
            // hace solo — si no, la mesera que sube de 8 a 10 por error
            // no podría volver a 8 sin llamar a un supervisor.
            final sentQty = _sentQuantity(items);
            final eatsSentUnits = targetTotalQty < sentQty - 0.0001;
            if (!await authorizeRemoval(context, isDraft: !eatsSentUnits)) {
              return;
            }
          }
          final ok=await orderNotifier.saveItemGroup(items,updatedItem,reductionReason:reduction?.text,reasonCode:reduction?.reason.code,isWaste:reduction?.isWaste,removalApproverPin:approverPin);
          if(!ok) throw StateError(ref.read(currentOrderProvider).error ?? 'No se guardó el grupo.');
          final removedQty=(originalTotalQty-targetTotalQty).clamp(0,double.infinity).toDouble();
          final removedIds=planUnitRemoval(items,removedQty).map((s)=>s.item.id).toList();

          // Bajar la cantidad saca unidades de la cuenta igual que borrarlas:
          // mismo comprobante y mismo aviso al bar.
          if (reduction != null && removedQty > 0 && context.mounted) {
            await _afterRemoval(
              context,
              ref,
              item: item,
              quantity: removedQty,
              decision: reduction,
              alreadySent: items.any(_itemAlreadySentToKitchen),
              tableName: tableCode.isEmpty ? null : tableCode,
              approverPin: approverPin,
              removedItemIds: removedIds,
            );
          }
        },
        onDelete: (decision) async {
          // El grupo junta las líneas del producto: desde «TODAS», las de
          // todas las subcuentas; desde una subcuenta, solo las suyas. Se
          // quitan EXACTAMENTE las unidades que se escogieron en el diálogo
          // (1 por defecto). Antes se borraba el grupo entero aunque el
          // cajero quisiera quitar una, y si era lo único de la mesa la
          // cuenta quedaba vacía y se liberaba al salir.
          final orderNotifier = ref.read(currentOrderProvider.notifier);
          final group = groupedItems;
          final rows = group != null && group.length > 1 ? group : [item];
          final total = rows.fold<double>(0, (sum, r) => sum + r.quantity);
          final removedQty=(decision.quantity??total).clamp(0,total).toDouble();
          final steps=planUnitRemoval(rows,removedQty);
          final ok=await orderNotifier.saveItemGroup(rows,item.copyWith(
            quantity:total-removedQty,discounts:discountForGroupQuantity(rows,total-removedQty)),
            reductionReason:decision.text,reasonCode:decision.reason.code,isWaste:decision.isWaste,
            removalApproverPin:approverPin);
          if(!ok) throw StateError(ref.read(currentOrderProvider).error ?? 'No se guardó el retiro.');
          final removedIds=steps.map((s)=>s.item.id).toList();
          final removedSent=steps.any((s)=>_itemAlreadySentToKitchen(s.item));

          // Si nada salió de la cuenta (el servidor lo rechazó), no hay
          // comprobante ni aviso al bar: el error ya está en pantalla.
          if (removedQty <= 0 || !context.mounted) return;
          await _afterRemoval(
            context,
            ref,
            item: item,
            quantity: removedQty,
            decision: decision,
            alreadySent: removedSent,
            tableName: tableCode.isEmpty ? null : tableCode,
            approverPin: approverPin,
            removedItemIds: removedIds,
          );
        },
        onBeforeDelete: () => authorizeRemoval(
          context,
          isDraft: scopedItems.every((i) => i.status == 'draft'),
        ),
        // Agotar (86) esconde el producto del menu de TODAS las tablets y
        // solo se revierte desde Productos, asi que va detras de permiso.
        // `operatorHasPermission` evalua al mesero del PIN cuando lo hay:
        // en una tablet compartida no vale el permiso del usuario logueado.
        onMarkSoldOut:
            item.productId == null ||
                !operatorHasPermission(ref, 'ventas.orden.agotar_producto')
            ? null
            : () async {
                await ref
                    .read(salesRepositoryProvider)
                    .setMenuItemAvailability(
                      menuItemId: item.productId!,
                      isActive: false,
                    );
                await ref
                    .read(menuBrowserVmProvider.notifier)
                    .loadAll(
                      preselectCategoryId: ref
                          .read(menuBrowserVmProvider)
                          .selectedCategoryId,
                    );
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showAppSnackBar(
                  SnackBar(
                    content: Text(
                      '${item.productName} quedó marcado como agotado',
                    ),
                  ),
                );
              },
        // Reimprimir comanda es permiso de KDS ('kds.reimprimir_comanda'):
        // owner/admin/gerente/cajero/cocina lo tienen, el mesero NO. Sin
        // permiso el botón ni se dibuja — antes salía y el viewmodel lo
        // rebotaba con un error después de tocarlo.
        // `operatorHasPermission` evalúa al mesero del PIN cuando lo hay: en
        // una tablet compartida no vale el permiso del usuario logueado.
        onReprint:
            (item.status != 'draft' &&
                operatorHasPermission(ref, 'kds.reimprimir_comanda'))
            ? () {
                final order = ref.read(currentOrderProvider).order;
                final itemsToReprint = groupedItems?.isNotEmpty == true
                    ? groupedItems!
                    : [item];
                if (order == null) return;

                final reprintLockKey = _reprintActionKey(
                  order.id,
                  itemsToReprint,
                );
                // El lock está vivo si tiene timestamp dentro de la
                // ventana _kLockMaxAge. Locks expirados se ignoran y el
                // _runLockedAction posterior los va a sobrescribir.
                final now = DateTime.now().millisecondsSinceEpoch;
                final ts = ref.read(_salesActionLocksProvider)[reprintLockKey];
                if (ts != null && now - ts < _kLockMaxAge.inMilliseconds) {
                  return;
                }

                unawaited(
                  _runLockedAction(ref, reprintLockKey, () async {
                    await ref
                        .read(currentOrderProvider.notifier)
                        .reprintKitchenTicket(
                          orderId: order.id,
                          items: itemsToReprint,
                        );
                  }),
                );
              }
            : null,
      ),
    );
  }

  /// Helper para transiciones suaves
  Future<T?> _showSmoothDialog<T>({
    required BuildContext context,
    required WidgetBuilder builder,
    bool barrierDismissible = true,
  }) {
    return showGeneralDialog<T>(
      context: context,
      barrierDismissible: barrierDismissible,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black54, // Fondo oscuro estándar
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (ctx, anim1, anim2) => builder(ctx),
      transitionBuilder: (ctx, anim1, anim2, child) {
        // Combinación de Fade y Scale para un efecto "Pop" suave
        return FadeTransition(
          opacity: CurvedAnimation(parent: anim1, curve: Curves.easeOut),
          child: ScaleTransition(
            scale: CurvedAnimation(
              parent: anim1,
              curve: Curves.easeOutBack, // Rebote muy sutil
            ),
            child: child,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final orderState = ref.watch(currentOrderProvider); // RESTORED
    // Tablet = ancho lógico < 1200 (mismo corte que el layout principal, que
    // reserva el cart de 400px solo para >= 1200). En tablet bajamos 4px el
    // título de la mesa; en desktop se mantiene en 20.
    final isTablet = MediaQuery.sizeOf(context).width < 1200;
    // Retail: habilita el botón "Pausar venta" (hold) junto a Pagar.
    final isRetail = ref.watch(currentBusinessModelProvider).isRetail;
    final sessionCtrl = ref.read(sessionProvider.notifier);
    final paymentInProgress = ref.watch(paymentFlowProvider);
    final canCharge =
        !paymentInProgress &&
        sessionCtrl.hasAnyPermission([
          'pagos.acceso',
          'pagos.cobrar_efectivo',
          'pagos.cobrar_tarjeta',
          'pagos.cobrar_transferencia',
        ]);
    final allItems = orderState.items; // RESTORED
    final openItems = allItems.where(_isOpenItem).toList();

    final selectedCheckId = orderState.selectedCheckId;
    final allChecks = orderState.checks;
    OrderCheck? selectedCheck;
    if (selectedCheckId != null) {
      for (final check in allChecks) {
        if (check.id == selectedCheckId) {
          selectedCheck = check;
          break;
        }
      }
    }
    final activeChecks = allChecks.where((c) => !c.isClosed).toList();
    final hasChecks =
        activeChecks.length > 1 ||
        (activeChecks.length == 1 && activeChecks.first.position > 1);

    // Filter Items
    final List<OrderItem> displayedItems;
    if (selectedCheckId != null) {
      displayedItems = openItems
          .where((i) => i.checkId == selectedCheckId)
          .toList();
    } else {
      // Global View (TODAS)
      // Filter out items from closed checks (paid subcuentas)
      displayedItems = openItems.where((i) {
        final checkIsClosed = allChecks.any(
          (c) => c.id == i.checkId && c.isClosed,
        );
        return !checkIsClosed;
      }).toList();
    }

    // 2. Summary
    // Con una subcuenta elegida, el envío solo aparece en la que termina de
    // pagar la orden: la misma regla con la que después se cobra (ver
    // orderForPaymentScope). Antes el botón lo sumaba y el cobro no.
    final scopeOrder = orderState.order == null
        ? null
        : orderForPaymentScope(
            order: orderState.order!,
            items: allItems,
            checks: allChecks,
            checkId: selectedCheckId,
          );
    final pricingSummary = summarizeOrderPricing(
      scopeOrder,
      displayedItems,
      forcedOrigin: orderState.origin,
    );
    final displayTotal = pricingSummary.total;

    final vm = ref.read(currentOrderProvider.notifier);
    final taxBreakdown = vm.getTaxBreakdown(pricingSummary.subtotal);
    final rawBreakdown = buildOrderTaxBreakdown(
      orderState.order,
      displayedItems,
      forcedOrigin: orderState.origin,
      configuredBreakdown: taxBreakdown,
    );

    // Aplicamos el modo de presentación del descuento elegido por el
    // negocio (business_settings.discount_display_mode). Ver
    // `discountDisplayModeProvider` y print_ticket_service.generateInvoice
    // para la fuente única de la lógica. Hasta que el provider resuelva
    // la primera lectura usamos el default 'pre_discount' (= modo A,
    // comportamiento histórico).
    final activeBusinessId = ref.watch(sessionProvider).activeBusinessId ?? '';
    // Estabilización anti-parpadeo (ver _lastDiscountBiz arriba):
    //   1) Si el businessId queda vacío en un rebuild transitorio, reusamos
    //      el último no-vacío → el provider no cambia de instancia (key).
    //   2) Cacheamos el último modo resuelto por negocio; mientras el provider
    //      aún no resuelve, reusamos ese último conocido en vez del default.
    // Así el panel renderiza SIEMPRE un solo criterio del descuento.
    if (activeBusinessId.isNotEmpty) _lastDiscountBiz = activeBusinessId;
    final discountBiz = activeBusinessId.isNotEmpty
        ? activeBusinessId
        : (_lastDiscountBiz ?? '');
    final discountModeAsync = ref.watch(
      discountDisplayModeProvider(discountBiz),
    );
    final resolvedMode = discountModeAsync.value;
    if (resolvedMode != null && discountBiz.isNotEmpty) {
      _stickyDiscountModeByBiz[discountBiz] = resolvedMode;
    }
    final discountMode =
        resolvedMode ??
        _stickyDiscountModeByBiz[discountBiz] ??
        PosSettingsRepository.discountPreDiscount;
    final isPostDiscountMode =
        discountMode == PosSettingsRepository.discountPostDiscount;

    // Detección de tasas uniformes: si TODAS las líneas de tax tienen
    // la misma tasa Y la tasa efectiva de la orden coincide con la
    // suma de las tasas declaradas, podemos aplicar el recompute del
    // modo de descuento (subtotal = (total + descuento) / (1 + tasa)).
    //
    // Caso típico donde NO aplica:
    //   - Mezcla takeout + dine-in: items takeout tienen tax_rate=0 y
    //     dine-in tienen tax_rate=10. La tasa efectiva real
    //     (summary.tax / summary.subtotal) es menor que la tasa
    //     declarada en taxBreakdown (10%). Recompute daría números
    //     incorrectos. En ese caso usamos los valores nativos del
    //     summary, que son correctos por item.
    final lineRates = <double?>[];
    for (final entry in rawBreakdown) {
      lineRates.add(_parseCartRatePercent(entry.label));
    }
    final allRatesKnown = rawBreakdown.isNotEmpty && !lineRates.contains(null);
    final declaredRate = allRatesKnown
        ? lineRates.fold<double>(0, (s, r) => s + (r ?? 0)) / 100.0
        : 0.0;
    final actualRate = pricingSummary.subtotal > 0.005
        ? (pricingSummary.tax + pricingSummary.serviceFee) /
              pricingSummary.subtotal
        : 0.0;
    final ratesAreUniform = (actualRate - declaredRate).abs() < 0.001;
    final canRecompute = allRatesKnown && declaredRate > 0 && ratesAreUniform;

    final double displaySubtotal;
    final List<({String label, double amount})> reconciledBreakdown;
    final double displayDiscounts;
    if (canRecompute) {
      final discountForBase = isPostDiscountMode
          ? 0.0
          : pricingSummary.discounts;
      // El fee de delivery es EXENTO: no entra a la base gravable. Lo
      // descontamos del total antes de reconstruir subtotal/impuestos,
      // o inflaríamos la base tratando un cargo exento como tributante.
      final subtotalBase =
          (displayTotal - pricingSummary.deliveryFee + discountForBase) /
          (1 + declaredRate);
      displaySubtotal = subtotalBase;
      reconciledBreakdown = [
        for (var i = 0; i < rawBreakdown.length; i++)
          (
            label: rawBreakdown[i].label,
            amount: subtotalBase * ((lineRates[i] ?? 0) / 100),
          ),
      ];
      // En modo B el descuento sale como nota informativa fuera del
      // sum aditivo: ocultamos la línea sustractiva pasando 0 y
      // dejamos que el subtotal/ITBIS deriven del total post-descuento.
      displayDiscounts = isPostDiscountMode ? 0.0 : pricingSummary.discounts;
    } else {
      // Fallback: tasas mixtas (ej. takeout + dine-in juntos), sin
      // tasa parseable, o no aplicable. Usamos los valores nativos
      // del summary — son correctos porque se computan item por item.
      displaySubtotal = pricingSummary.subtotal;
      reconciledBreakdown = rawBreakdown;
      displayDiscounts = pricingSummary.discounts;
    }

    final pendingOrderItems = openItems.where((i) {
      final checkIsClosed = allChecks.any(
        (c) => c.id == i.checkId && c.isClosed,
      );
      return !checkIsClosed;
    }).toList();

    final pendingOrderTotal = summarizeOrderPricing(
      orderState.order,
      pendingOrderItems,
    ).total;

    final currency = currentBusinessCurrencyOrFallback(ref).formatter;

    // Group items for display.
    // El orden se invierte para que los productos agregados más recientemente
    // aparezcan ARRIBA. Items agrupados (mismo nombre/takeout) toman el orden
    // del más reciente porque la iteración entra primero.
    final sentItems = displayedItems.reversed
        .where((i) => i.status != 'draft')
        .toList(growable: false);
    final draftItems = displayedItems.reversed
        .where((i) => i.status == 'draft')
        .toList(growable: false);
    final itemsCount = _sumItemQty(
      displayedItems,
    ); // Cantidad real, no cantidad de líneas

    final Map<String, _GroupedSentItem> groupedSent = {};
    for (final item in sentItems) {
      final name = item.productName;
      final qty = item.quantity.toDouble();
      final totalItem = _uiItemDisplayAmount(orderState.order, item);
      // La línea con premio de la tarjeta de sellos va en su propia fila: el
      // cajero ve cuál es la gratis, y editar el grupo no reparte el premio
      // entre las demás líneas (el guardado agrupado prorratea descuentos).
      final groupKey =
          '${name.toLowerCase().trim()}|${item.isTakeout}'
          '${hasLoyaltyReward(item.notes) ? '|loyalty:${item.id}' : ''}';
      if (groupedSent.containsKey(groupKey)) {
        groupedSent[groupKey] = groupedSent[groupKey]!.copyWith(
          qty: groupedSent[groupKey]!.qty + qty,
          total: groupedSent[groupKey]!.total + totalItem,
          items: [...groupedSent[groupKey]!.items, item],
        );
      } else {
        groupedSent[groupKey] = _GroupedSentItem(
          name: name,
          qty: qty,
          total: totalItem,
          isTakeout: item.isTakeout,
          items: [item],
        );
      }
    }
    final groupedSentItems = groupedSent.values.toList();
    // Solo mostrar el panel "Última anulación" si la orden actual está
    // anulada/cerrada. Si la orden actual es nueva pero la sesión tiene
    // historial de anulación, no aplica al momento actual.
    final currentOrder = orderState.order;
    final isCurrentOrderVoided =
        currentOrder != null &&
        (currentOrder.status == 'void' ||
            currentOrder.status == 'cancelled' ||
            currentOrder.closedAt != null);
    final latestVoidAudit = isCurrentOrderVoided
        ? _extractLatestVoidAudit(orderState.sessionNote)
        : null;
    final currentOrderId = orderState.order?.id;
    final sendKitchenLockKey = _sendKitchenActionKey(currentOrderId);
    final precheckLockKey = _printActionKey(
      'precheck',
      orderId: currentOrderId,
      checkId: selectedCheckId,
    );
    // Solo bloqueamos por el lock TTL específico de la acción. Antes
    // también dependíamos de `orderState.loading`, pero ese flag puede
    // quedar pegado si un fetch/persist HTTP se cuelga, y dejaba el
    // botón inservible aún cuando la operación de envío a cocina sí
    // podía proceder. El lock TTL (60s) es la única gate confiable.
    final sendKitchenLocked = _isActionLocked(ref, sendKitchenLockKey);
    final precheckLocked = _isActionLocked(ref, precheckLockKey);

    return Column(
      children: [
        if (!isStacked)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Encabezado apilado verticalmente: el título va a todo el
                // ancho del panel (320–400px) y los controles de Cliente /
                // Comprobante debajo, también a ancho completo. Antes iban en
                // un Row lado a lado, lo que en tablet comprimía el título a
                // ~60px y lo rompía carácter por carácter ("Me sa T0 3").
                // Solo en tablet (< 1200) usamos el encabezado apilado en dos
                // filas (Mesa+Cliente / Productos+Comprobante). En desktop
                // (>= 1200) se conserva el layout original de una sola fila.
                if (isTablet) ...[
                  // Fila "Mesa": título + botón Cliente a la derecha.
                  // Fila "Productos": subtítulo + selector de comprobante.
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Text(
                          origin == OrderOrigin.table
                              ? (tableCode.toLowerCase().startsWith('mesa')
                                    ? tableCode
                                    : 'Mesa $tableCode')
                              : origin == OrderOrigin.delivery
                              ? 'Delivery ${tableCode.isNotEmpty ? " • $tableCode" : ""}'
                              : origin == OrderOrigin.manual
                              ? 'Venta Manual ${tableCode.isNotEmpty ? " • $tableCode" : ""}'
                              : 'Venta Rápida',
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: isTablet ? 16 : 20,
                            fontWeight: FontWeight.w600,
                            color: _salesTextPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 168,
                        height: 40,
                        child: OutlinedButton.icon(
                          onPressed: onAssignClient,
                          icon: const Icon(Icons.person_outline, size: 16),
                          label: Text(
                            _resolveHeaderCustomerName(orderState),
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: _salesTotalColor,
                            side: const BorderSide(color: _salesDivider),
                            alignment: Alignment.centerLeft,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                _salesRadiusButton,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Text(
                          '${_formatQtyBadge(itemsCount)} ${itemsCount == 1 ? "producto" : "productos"}',
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                          style: const TextStyle(
                            fontSize: 14,
                            color: _salesTextSecondary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 168,
                        height: 40,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            border: Border.all(color: _salesDivider),
                            borderRadius: BorderRadius.circular(
                              _salesRadiusButton,
                            ),
                          ),
                          child: Builder(
                            builder: (context) {
                              final activeSequences =
                                  _offeredSequences(orderState.fiscalSequences);
                              // En cuentas divididas cada sub-cuenta puede
                              // emitir un comprobante distinto: si hay una
                              // seleccionada con override, ese manda; si no,
                              // cae al tipo de la orden (default del business).
                              final checkNcfOverride =
                                  selectedCheck?.requestedNcfType;
                              final selectedFiscalType = _normalizeFiscalType(
                                (checkNcfOverride != null &&
                                        checkNcfOverride.trim().isNotEmpty)
                                    ? checkNcfOverride
                                    : orderState.fiscalType,
                              );
                              final initialValue =
                                  activeSequences.any(
                                    (sequence) => _matchesFiscalSequenceType(
                                      sequence,
                                      selectedFiscalType,
                                    ),
                                  )
                                  ? selectedFiscalType
                                  : null;

                              return PopupMenuButton<String>(
                                initialValue: initialValue,
                                onSelected: (String newValue) {
                                  final notifier = ref.read(
                                    currentOrderProvider.notifier,
                                  );
                                  if (selectedCheckId != null) {
                                    notifier.setFiscalTypeForCheck(
                                      selectedCheckId,
                                      newValue,
                                    );
                                  } else {
                                    notifier.updateFiscalType(newValue);
                                  }
                                },
                                tooltip: 'Tipo de comprobante',
                                padding: EdgeInsets.zero,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                offset: const Offset(0, 40),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        selectedFiscalType.isEmpty
                                            ? 'Sin configurar'
                                            : '${_getNcfLabel(selectedFiscalType)} ($selectedFiscalType)',
                                        overflow: TextOverflow.ellipsis,
                                        maxLines: 1,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: _salesTextPrimary,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    const Icon(
                                      Icons.arrow_drop_down,
                                      color: _salesTotalColor,
                                      size: 20,
                                    ),
                                  ],
                                ),
                                itemBuilder: (BuildContext context) {
                                  if (activeSequences.isEmpty) {
                                    return const [
                                      PopupMenuItem<String>(
                                        enabled: false,
                                        value: '__no_sequences__',
                                        child: Text(
                                          'Sin secuencias fiscales activas',
                                        ),
                                      ),
                                    ];
                                  }

                                  return activeSequences.map((seq) {
                                    return PopupMenuItem<String>(
                                      value: seq.tipo,
                                      child: Text(
                                        '${_getNcfLabel(seq.tipo)} (${seq.tipo})',
                                      ),
                                    );
                                  }).toList();
                                },
                              );
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (selectedCheckId != null) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.blue.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Text(
                          'Subcuenta',
                          style: TextStyle(
                            fontSize: 10,
                            color: Color(0xFFF97316),
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (orderState.isOfflineMode ||
                      orderState.syncInFlight ||
                      orderState.pendingOfflineActions > 0) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: _OrderSyncStatusChip(orderState: orderState),
                    ),
                  ],
                ] else ...[
                  // Encabezado original (desktop >= 1200): título + bloque de
                  // controles (Cliente / Comprobante) en una sola fila.
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              origin == OrderOrigin.table
                                  ? (tableCode.toLowerCase().startsWith('mesa')
                                        ? tableCode
                                        : 'Mesa $tableCode')
                                  : origin == OrderOrigin.delivery
                                  ? 'Delivery ${tableCode.isNotEmpty ? " • $tableCode" : ""}'
                                  : origin == OrderOrigin.manual
                                  ? 'Venta Manual ${tableCode.isNotEmpty ? " • $tableCode" : ""}'
                                  : 'Venta Rápida',
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w600,
                                color: _salesTextPrimary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${_formatQtyBadge(itemsCount)} ${itemsCount == 1 ? "producto" : "productos"}',
                              style: const TextStyle(
                                fontSize: 14,
                                color: _salesTextSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          if (selectedCheckId != null)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.blue.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Text(
                                'Subcuenta',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: Color(0xFFF97316),
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          const SizedBox(height: 8),
                          if (orderState.isOfflineMode ||
                              orderState.syncInFlight ||
                              orderState.pendingOfflineActions > 0)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: _OrderSyncStatusChip(
                                orderState: orderState,
                              ),
                            ),
                          OutlinedButton.icon(
                            onPressed: onAssignClient,
                            icon: const Icon(Icons.person_outline, size: 16),
                            label: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 148),
                              child: Text(
                                _resolveHeaderCustomerName(orderState),
                                overflow: TextOverflow.ellipsis,
                                maxLines: 1,
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: _salesTotalColor,
                              side: const BorderSide(color: _salesDivider),
                              minimumSize: const Size(0, 36),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  _salesRadiusButton,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Container(
                            height: 36,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            decoration: BoxDecoration(
                              border: Border.all(color: _salesDivider),
                              borderRadius: BorderRadius.circular(
                                _salesRadiusButton,
                              ),
                            ),
                            child: Builder(
                              builder: (context) {
                                final activeSequences = _offeredSequences(
                                  orderState.fiscalSequences,
                                );
                                // En cuentas divididas cada sub-cuenta puede
                                // emitir un comprobante distinto: si hay una
                                // seleccionada con override, ese manda; si no,
                                // cae al tipo de la orden (default del business).
                                final checkNcfOverride =
                                    selectedCheck?.requestedNcfType;
                                final selectedFiscalType = _normalizeFiscalType(
                                  (checkNcfOverride != null &&
                                          checkNcfOverride.trim().isNotEmpty)
                                      ? checkNcfOverride
                                      : orderState.fiscalType,
                                );
                                final initialValue =
                                    activeSequences.any(
                                      (sequence) => _matchesFiscalSequenceType(
                                        sequence,
                                        selectedFiscalType,
                                      ),
                                    )
                                    ? selectedFiscalType
                                    : null;

                                return PopupMenuButton<String>(
                                  initialValue: initialValue,
                                  onSelected: (String newValue) {
                                    final notifier = ref.read(
                                      currentOrderProvider.notifier,
                                    );
                                    if (selectedCheckId != null) {
                                      notifier.setFiscalTypeForCheck(
                                        selectedCheckId,
                                        newValue,
                                      );
                                    } else {
                                      notifier.updateFiscalType(newValue);
                                    }
                                  },
                                  tooltip: 'Tipo de comprobante',
                                  padding: EdgeInsets.zero,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  offset: const Offset(0, 40),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          selectedFiscalType.isEmpty
                                              ? 'Sin configurar'
                                              : '${_getNcfLabel(selectedFiscalType)} ($selectedFiscalType)',
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: _salesTextPrimary,
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        const Icon(
                                          Icons.arrow_drop_down,
                                          color: _salesTotalColor,
                                          size: 20,
                                        ),
                                      ],
                                    ),
                                  ),
                                  itemBuilder: (BuildContext context) {
                                    if (activeSequences.isEmpty) {
                                      return const [
                                        PopupMenuItem<String>(
                                          enabled: false,
                                          value: '__no_sequences__',
                                          child: Text(
                                            'Sin secuencias fiscales activas',
                                          ),
                                        ),
                                      ];
                                    }

                                    return activeSequences.map((seq) {
                                      return PopupMenuItem<String>(
                                        value: seq.tipo,
                                        child: Text(
                                          '${_getNcfLabel(seq.tipo)} (${seq.tipo})',
                                        ),
                                      );
                                    }).toList();
                                  },
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),

        // Dirección de entrega (delivery + setting activo). Campo opcional.
        if (origin == OrderOrigin.delivery && deliveryAddressEnabled)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: _DeliveryAddressBar(
              address: orderState.deliveryAddress,
              onEdit: () => _editDeliveryAddress(context, ref, orderState),
            ),
          ),

        if (orderState.order != null ||
            (orderState.sessionNote?.trim().isNotEmpty ?? false))
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(
              children: [
                if (orderState.order != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (orderState.order!.closedAt != null)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFEFF6FF),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: const Color(0xFFBFDBFE),
                              ),
                            ),
                            child: Text(
                              'Cerrada ${DateFormat('dd/MM HH:mm').format(orderState.order!.closedAt!.toLocal())}',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF1D4ED8),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                if (latestVoidAudit != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFFECACA)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.history_toggle_off,
                          color: Color(0xFFDC2626),
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Última anulación registrada',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF991B1B),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                latestVoidAudit,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF7F1D1D),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),

        // CLIENTE EN MODO APILADO (teléfono / tablet angosta).
        // El encabezado con el botón "Cliente" solo se dibuja cuando NO
        // está apilado, así que en la hoja del ticket no había forma de
        // asignar a quién se le factura: el mesero tenía que buscar una
        // pantalla ancha. Misma acción (onAssignClient) y mismo nombre
        // efectivo (sub-cuenta seleccionada > cliente de la orden).
        if (isStacked)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
            child: SizedBox(
              height: 44,
              width: double.infinity,
              child: OutlinedButton(
                onPressed: onAssignClient,
                style: OutlinedButton.styleFrom(
                  foregroundColor: _salesTotalColor,
                  side: const BorderSide(color: _salesDivider),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(_salesRadiusButton),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.person_outline, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _resolveHeaderCustomerName(
                          orderState,
                          fallback: 'Asignar cliente',
                        ),
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (selectedCheckId != null) ...[
                      const SizedBox(width: 6),
                      const Text(
                        'Subcuenta',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFF97316),
                        ),
                      ),
                    ],
                    const SizedBox(width: 6),
                    const Icon(Icons.edit_outlined, size: 16),
                  ],
                ),
              ),
            ),
          ),

        // CHECK SELECTOR (TABS)
        if (hasChecks)
          Container(
            height: 98,
            width: double.infinity,
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: _salesDivider)),
            ),
            // Con mouse también: arrastrar o la rueda (equipos sin pantalla
            // táctil no llegaban a la última subcuenta).
            child: MouseDragScroll(
              builder: (_, controller) => SingleChildScrollView(
              controller: controller,
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              child: Row(
                children: [
                  _BigCheckSelector(
                    label: 'TODAS',
                    isSelected: selectedCheckId == null,
                    onTap: () => ref
                        .read(currentOrderProvider.notifier)
                        .selectCheck(null),
                    itemCount: _sumItemQty(openItems),
                    isGlobal: true,
                  ),
                  const SizedBox(width: 8),
                  ...activeChecks
                      .where(
                        (c) => !hasChecks || c.position > 1,
                      ) // Ocultar cuenta principal si esta dividida
                      .map((check) {
                        final isSelected = check.id == selectedCheckId;
                        final checkItemsCount = _sumItemQty(
                          openItems.where((i) => i.checkId == check.id),
                        );
                        return Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: _BigCheckSelector(
                            label: check.label.isEmpty
                                ? 'C${check.position}'
                                : check.label,
                            isSelected: isSelected,
                            itemCount: checkItemsCount,
                            onTap: () => ref
                                .read(currentOrderProvider.notifier)
                                .selectCheck(check.id),
                          ),
                        );
                      }),
                ],
              ),
            ),
            ),
          ),

        if (!isStacked && !hasChecks)
          Container(height: 1, color: _salesDivider),

        // Tarjeta de sellos del cliente asignado (subcuenta > mesa): marcas,
        // premios disponibles y «Canjear». Sin cliente o sin tarjetas activas
        // no ocupa lugar.
        const OrderLoyaltyStrip(),

        Expanded(
          child: displayedItems.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'No hay productos',
                        style: TextStyle(
                          fontSize: 14,
                          color: _salesTextSecondary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        selectedCheckId != null
                            ? 'Esta subcuenta está vacía'
                            : 'Selecciona productos del menú',
                        style: const TextStyle(
                          fontSize: 13,
                          color: _salesTextHint,
                        ),
                      ),
                    ],
                  ),
                )
              : ListView(
                  // Solo en tablet subimos "ENVIADOS A COCINA" con un top
                  // reducido (10 vs 24). Desktop conserva el padding original.
                  padding: EdgeInsets.fromLTRB(
                    isStacked ? 12 : 24,
                    isStacked ? 8 : (isTablet ? 10 : 24),
                    isStacked ? 12 : 24,
                    isStacked ? 12 : 24,
                  ),
                  children: [
                    // UX: cuando hay items en draft (POR CONFIRMAR),
                    // ocultamos los ya enviados para reducir ruido visual
                    // — el mesero solo ve lo que está agregando en este
                    // momento. Al confirmar (enviar a cocina) los drafts
                    // pasan a status 'sent' y todo se muestra junto otra
                    // vez en la siguiente render.
                    if (groupedSentItems.isNotEmpty && draftItems.isEmpty) ...[
                      const _SectionLabel(
                        label: 'ENVIADOS A COCINA',
                        color: Color(0xFF22C55E),
                      ),
                      const SizedBox(height: 6),
                      // Encabezado de columnas
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        decoration: const BoxDecoration(
                          border: Border(
                            bottom: BorderSide(color: _salesDivider),
                          ),
                        ),
                        child: Row(
                          children: const [
                            SizedBox(
                              width: 52,
                              child: Text(
                                'Cant.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: _salesTextSecondary,
                                ),
                              ),
                            ),
                            SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'Producto',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: _salesTextSecondary,
                                ),
                              ),
                            ),
                            SizedBox(width: 6),
                            Text(
                              'Precio',
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: _salesTextSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                      Column(
                        children: [
                          for (int i = 0; i < groupedSentItems.length; i++) ...[
                            _SentLineItem(
                              name: groupedSentItems[i].name,
                              qty: groupedSentItems[i].qty,
                              total: groupedSentItems[i].total,
                              isTakeout: groupedSentItems[i].isTakeout,
                              auditItem: groupedSentItems[i].items.first,
                              orderOrigin: orderState.order?.origin,
                              groupSize: groupedSentItems[i].items.length,
                              onTap: () => _openProductDetailModal(
                                context,
                                ref,
                                groupedSentItems[i].items.first,
                                groupedItems: groupedSentItems[i].items,
                              ),
                            ),
                            if (i < groupedSentItems.length - 1)
                              const Divider(
                                height: 12,
                                color: _salesDivider,
                                thickness: 0.8,
                              ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (draftItems.isNotEmpty) ...[
                      const _SectionLabel(
                        label: 'POR CONFIRMAR',
                        color: Color(0xFFF59E0B),
                      ),
                      const SizedBox(height: 8),
                      // Encabezado
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        decoration: const BoxDecoration(
                          border: Border(
                            bottom: BorderSide(color: _salesDivider),
                          ),
                        ),
                        child: Row(
                          children: const [
                            SizedBox(
                              width: 52,
                              child: Text(
                                'Cant.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: _salesTextSecondary,
                                ),
                              ),
                            ),
                            SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'Producto',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: _salesTextSecondary,
                                ),
                              ),
                            ),
                            SizedBox(width: 6),
                            Text(
                              'Precio',
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: _salesTextSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                      ...draftItems.map((item) {
                        final line = _CartLineItem(
                          item: item,
                          isDraft: true,
                          onTap: () =>
                              _openProductDetailModal(context, ref, item),
                          onDelete: () async {
                            // Items en draftItems son por definicion
                            // status='draft' (filtrados arriba), pero
                            // pasamos el chequeo igual por defensa.
                            if (!await _ensureCanDeleteOrderItem(
                              context,
                              ref,
                              isDraft: item.status == 'draft',
                            )) {
                              return;
                            }
                            await ref
                                .read(currentOrderProvider.notifier)
                                .deleteItem(item.id);
                          },
                        );
                        // Animar SOLO el item optimista (tmp) al aparecer →
                        // feedback inmediato. El real reconciliado (y los items
                        // al abrir la mesa) entran SEAMLESS, sin re-flash. La
                        // key estable mantiene la reconciliación correcta.
                        return item.id.startsWith('tmp_')
                            ? line
                                  .animate(
                                    key: ValueKey('cart_anim_${item.id}'),
                                  )
                                  .fadeIn(duration: 160.ms)
                                  .slideX(
                                    begin: -0.04,
                                    end: 0,
                                    duration: 160.ms,
                                    curve: Curves.easeOut,
                                  )
                            : KeyedSubtree(
                                key: ValueKey('cart_${item.id}'),
                                child: line,
                              );
                      }),
                    ],
                  ],
                ),
        ),
        Container(height: 1, color: _salesDivider),
        // PRD 6 F2.1: padding adaptativo en compact para ganar espacio
        // vertical sin perder el pin al bottom (panel sigue al pie del cart).
        Padding(
          padding: EdgeInsets.all(
            isStacked || Breakpoints.isCompact(context) ? 12 : 24,
          ),
          child: Column(
            children: [
              _SummaryRow(
                label: 'Subtotal',
                value: currency.format(displaySubtotal),
              ),
              // Bloque de impuestos: clicable para quitar los que no
              // apliquen a ESTA orden (estilo Square). Se envuelve el grupo
              // entero —y no cada línea— porque la acción es sobre el
              // conjunto: el modal muestra todos y el cajero decide cuáles
              // deja. Cuando no queda ninguno hay que seguir mostrando la
              // fila, o el cajero se queda sin forma de volver a activarlos.
              //
              // SOLO para productos con impuesto EXCLUSIVO. En un producto
              // inclusivo el impuesto ya está dentro del precio de venta:
              // quitarlo no es una rebaja del cargo sino una reescritura de
              // lo que vale el producto, y el cajero no tiene forma de saber
              // cuál de las dos cosas está pidiendo. Si la orden no tiene ni
              // un item exclusivo, el bloque se muestra pero no se toca.
              _TaxSummaryBlock(
                entries: reconciledBreakdown,
                currency: currency,
                subtotal: displaySubtotal,
                onTap: allItems.any((i) => i.taxMode != 'inclusive')
                    ? () => _editOrderTaxes(context, ref, displaySubtotal)
                    : null,
              ),
              if (displayDiscounts > 0) ...[
                const SizedBox(height: 8),
                _SummaryRow(
                  label: 'Descuento',
                  value: '- ${currency.format(displayDiscounts)}',
                  valueColor: const Color(0xFF16A34A),
                  valueWeight: FontWeight.w700,
                ),
              ],
              // Fee de delivery propio: cargo exento (sin impuestos), ya
              // incluido en displayTotal. Se muestra como línea aparte.
              if (pricingSummary.deliveryFee > 0) ...[
                const SizedBox(height: 8),
                _SummaryRow(
                  label: 'Delivery',
                  value: currency.format(pricingSummary.deliveryFee),
                ),
              ],
              const SizedBox(height: 12),
              _SummaryRow(
                label: 'Total',
                value: currency.format(displayTotal),
                valueColor: _salesTotalColor,
                valueWeight: FontWeight.w700,
              ),
              // Modo post_discount: el descuento no está en el sum
              // aditivo (subtotal+ITBIS = total). Lo mostramos como nota
              // informativa debajo del Total para que el cajero sepa
              // que se aplicó un ahorro al cliente.
              if (isPostDiscountMode && pricingSummary.discounts > 0) ...[
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    'Incluye descuento aplicado de '
                    '${currency.format(pricingSummary.discounts)}',
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFF6B7280),
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ),
              ],

              // REMOVED OLD SPLIT PREVIEW PANEL
              if (allItems.isNotEmpty) ...[
                // Use allItems check to keep buttons visible even if view is empty? No prefer items check.
                const SizedBox(height: 16),
                // PRD 4: en Venta Manual ofrecer asignar mesa al final del flujo.
                if (origin == OrderOrigin.manual &&
                    orderState.order != null) ...[
                  _SecondaryActionButton(
                    label: 'Asignar a Mesa',
                    icon: Icons.table_restaurant_outlined,
                    onPressed: orderState.loading
                        ? null
                        : () => _openTableSelector(
                            context,
                            ref,
                            orderState.order!.id,
                          ),
                  ),
                  const SizedBox(height: 8),
                ],
                // Bloque para órdenes con items DRAFT (recién agregados,
                // sin enviar). Muestra:
                //   - Enviar Pedido (sólo si el feature `kitchen_enabled`
                //     está prendido — para kioskos/minimarkets sin cocina
                //     este botón no tiene sentido y los items se marcan
                //     ready en el momento del cobro).
                //   - Pagar (SIEMPRE, independiente de kitchen_enabled —
                //     el cajero tiene que poder cobrar drafts en un
                //     negocio sin cocina sin pasar por "enviar primero").
                //
                // Fix bug 2026-05-27: antes el check de kitchen_enabled
                // envolvía el bloque entero, lo que escondía Pagar en
                // negocios sin cocina y dejaba al usuario sin forma de
                // cobrar drafts.
                if (draftItems.isNotEmpty) ...[
                  // En VENTA RÁPIDA no se envía a cocina manualmente: el envío
                  // es automático al cobrar (ver onConfirmed en _openPaymentModal).
                  // En los demás modos se conserva el botón manual.
                  if (ref.watchBusinessFeatures().kitchenEnabled &&
                      origin != OrderOrigin.quick) ...[
                    Builder(
                      builder: (btnContext) {
                        // Como la Pre-Cuenta: tap usa la impresora fijada en
                        // este dispositivo para cada área con 2+ impresoras
                        // (o pregunta la primera vez); long press vuelve a
                        // preguntar para cambiarla.
                        Future<void> sendKitchen({
                          required bool forceChoosePrinter,
                        }) async {
                          await _runLockedAction(ref, sendKitchenLockKey, () async {
                            try {
                              final waiterName = await _loadWaiterName(
                                ref,
                                orderState.order!.id,
                              );
                              if (!context.mounted) return;
                              final kitchenResult = await ref
                                  .read(currentOrderProvider.notifier)
                                  .confirmOrder(
                                    tableName: tableCode,
                                    waiterName: waiterName,
                                    choosePrinter:
                                        (areaName, printers, current) =>
                                            _chooseKitchenPrinter(
                                              context,
                                              ref,
                                              areaName,
                                              printers,
                                              current,
                                            ),
                                    forceChoosePrinter: forceChoosePrinter,
                                  );
                              if (!context.mounted) return;
                              // Refrescar stock — el trigger auto-86 ya
                              // corrió en backend, queremos que el
                              // badge del catálogo refleje las nuevas
                              // cantidades sin esperar al próximo
                              // loadAll.
                              unawaited(
                                ref
                                    .read(menuBrowserVmProvider.notifier)
                                    .refreshStock(),
                              );
                              _showKitchenSendResult(context, kitchenResult);

                              // Auto-close para delivery externo (ya pagado)
                              final dt = orderState.deliveryType;
                              if (origin == OrderOrigin.delivery &&
                                  (dt == 'uber_eats' || dt == 'pedidos_ya')) {
                                final orderId = orderState.order?.id;
                                if (orderId != null) {
                                  await ref
                                      .read(salesRepositoryProvider)
                                      .closeDeliveryOrder(orderId: orderId);
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(
                                      context,
                                    ).showAppSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Orden cerrada automaticamente (pagada externamente)',
                                        ),
                                      ),
                                    );
                                    context.go(
                                      Uri(
                                        path: AppRoutes.salesReact,
                                        queryParameters: const {
                                          'mode': 'delivery',
                                        },
                                      ).toString(),
                                    );
                                  }
                                }
                              }
                            } on NoAssignedKitchenPrinterException catch (e) {
                              if (!context.mounted) return;
                              await _showMissingKitchenPrinterDialog(
                                context,
                                e,
                              );
                            } catch (e) {
                              if (!context.mounted) return;
                              if (isNothingPendingForKitchen(e)) {
                                // Otro equipo ya los envió y esta pantalla
                                // los seguía viendo «por enviar»: no es un
                                // error que se arregle reintentando.
                                ScaffoldMessenger.of(context).showAppSnackBar(
                                  const SnackBar(
                                    content: Text(kAlreadyInKitchenMessage),
                                  ),
                                );
                                await ref
                                    .read(currentOrderProvider.notifier)
                                    .reloadOrderNow();
                                return;
                              }
                              ScaffoldMessenger.of(context).showAppSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Error al enviar el pedido: ${e.toString()}',
                                  ),
                                  backgroundColor: Colors.red,
                                ),
                              );
                            }
                          });
                        }

                        return _ActionButton(
                          label: 'Enviar Pedido',
                          background: _salesKitchenButton,
                          onPressed: sendKitchenLocked
                              ? null
                              : () => sendKitchen(forceChoosePrinter: false),
                          onLongPress: sendKitchenLocked
                              ? null
                              : () => sendKitchen(forceChoosePrinter: true),
                          icon: Icons.soup_kitchen_outlined,
                        );
                      },
                    ),
                    const SizedBox(height: 12),
                  ], // cierra `if (kitchenEnabled)`
                  // VENTA RÁPIDA: "Descartar venta" — la venta rápida no cobrada
                  // queda abierta y se retoma al volver; este botón permite
                  // anularla a propósito (con permiso). En mesas se usa el
                  // "Anular orden" del riel/header.
                  if (origin == OrderOrigin.quick &&
                      ref
                          .read(sessionProvider.notifier)
                          .hasPermission('ventas.orden.anular')) ...[
                    _ActionButton(
                      label: 'Descartar venta',
                      background: const Color(0xFFEF4444),
                      icon: Icons.delete_outline_rounded,
                      onPressed: orderState.order == null
                          ? null
                          : () async {
                              final confirmed = await showDialog<bool>(
                                context: context,
                                builder: (ctx) => AlertDialog(
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  title: const Text('Descartar venta'),
                                  content: const Text(
                                    'Se anulará esta venta rápida y sus '
                                    'productos. ¿Deseas continuar?',
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () =>
                                          Navigator.of(ctx).pop(false),
                                      child: const Text('Cancelar'),
                                    ),
                                    FilledButton(
                                      style: FilledButton.styleFrom(
                                        backgroundColor: const Color(
                                          0xFFEF4444,
                                        ),
                                      ),
                                      onPressed: () =>
                                          Navigator.of(ctx).pop(true),
                                      child: const Text('Descartar'),
                                    ),
                                  ],
                                ),
                              );
                              if (confirmed != true) return;
                              final notifier = ref.read(
                                currentOrderProvider.notifier,
                              );
                              // Ya cobrada sin internet: no se anula (se
                              // perdía el cobro); cancelCurrentOrder solo la
                              // saca de pantalla y la cola la sube.
                              final alreadyPaid = await notifier
                                  .currentOrderHasQueuedPayment();
                              await notifier.cancelCurrentOrder(
                                reason: 'Venta rápida descartada',
                              );
                              // Reabrir una venta rápida limpia para que el
                              // cajero pueda seguir vendiendo de inmediato.
                              await notifier.openQuick(forceRestart: true);
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showAppSnackBar(
                                  SnackBar(
                                    content: Text(
                                      alreadyPaid
                                          ? 'Esta venta ya se cobró sin '
                                                'internet: no se descartó. Se '
                                                'subirá con su comprobante al '
                                                'volver la conexión.'
                                          : 'Venta descartada',
                                    ),
                                  ),
                                );
                              }
                            },
                    ),
                    const SizedBox(height: 12),
                  ],
                  // Pagar — siempre visible cuando hay drafts, independiente
                  // de kitchen_enabled. Si el negocio no tiene cocina, los
                  // items se marcan ready en el flujo de _openPaymentModal.
                  if (selectedCheckId != null && hasChecks) ...[
                    Row(
                      children: [
                        Expanded(
                          child: _ActionButton(
                            label:
                                'Pagar esta cuenta ${currency.format(displayTotal)}',
                            background: _salesPayButton,
                            onPressed:
                                !canCharge ||
                                    orderState.order == null ||
                                    displayTotal < 0
                                ? null
                                : () => _openPaymentModal(
                                    context,
                                    ref,
                                    orderState.order!,
                                    displayTotal,
                                    checkId: selectedCheckId,
                                    customerId:
                                        selectedCheck?.customerId ??
                                        orderState.customerId,
                                    customerName:
                                        selectedCheck?.customerName ??
                                        orderState.customerName,
                                  ),
                            icon: Icons.payments_outlined,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _ActionButton(
                            label:
                                'Pagar todo lo pendiente ${currency.format(pendingOrderTotal)}',
                            background: _salesPayButton,
                            onPressed:
                                !canCharge ||
                                    orderState.order == null ||
                                    pendingOrderTotal < 0
                                ? null
                                : () => _openPaymentModal(
                                    context,
                                    ref,
                                    orderState.order!,
                                    pendingOrderTotal,
                                    checkId: null,
                                    customerId: orderState.customerId,
                                    customerName: orderState.customerName,
                                  ),
                            icon: Icons.point_of_sale_rounded,
                          ),
                        ),
                      ],
                    ),
                  ] else if (isRetail) ...[
                    // Retail: "Pausar venta" (hold) deja la venta actual como
                    // pestaña y abre un carrito nuevo para atender a otro
                    // cliente, junto al botón de Pagar.
                    Row(
                      children: [
                        Expanded(
                          child: _ActionButton(
                            label: 'Pausar venta',
                            background: const Color(0xFFF97316),
                            onPressed: orderState.order == null
                                ? null
                                : () => ref
                                      .read(currentOrderProvider.notifier)
                                      .newRetailCart(),
                            icon: Icons.pause_circle_outline_rounded,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _ActionButton(
                            label: 'Pagar ${currency.format(displayTotal)}',
                            background: _salesPayButton,
                            onPressed:
                                !canCharge ||
                                    orderState.order == null ||
                                    displayTotal < 0
                                ? null
                                : () => _openPaymentModal(
                                    context,
                                    ref,
                                    orderState.order!,
                                    displayTotal,
                                    checkId: selectedCheckId,
                                    customerId: orderState.customerId,
                                    customerName: orderState.customerName,
                                  ),
                            icon: Icons.payments_outlined,
                          ),
                        ),
                      ],
                    ),
                  ] else
                    _ActionButton(
                      label: 'Pagar ${currency.format(displayTotal)}',
                      background: _salesPayButton,
                      onPressed:
                          !canCharge ||
                              orderState.order == null ||
                              displayTotal < 0
                          ? null
                          : () => _openPaymentModal(
                              context,
                              ref,
                              orderState.order!,
                              displayTotal,
                              checkId: selectedCheckId,
                              customerId: orderState.customerId,
                              customerName: orderState.customerName,
                            ),
                      icon: Icons.payments_outlined,
                    ),
                ] else if (sentItems.isNotEmpty ||
                    (selectedCheckId != null && displayedItems.isNotEmpty)) ...[
                  // If items are sent, show Pre-Check, Split/Edit, Pay
                  // Also if filtered by check and has items (even if sent status is diff?)
                  Row(
                    children: [
                      Expanded(
                        child: Builder(
                          builder: (btnContext) {
                            // Printing v2 (Slice 2): la lógica del Pre-Cuenta
                            // se extrae en una closure local para poder
                            // dispararla tanto desde onPressed (tap normal,
                            // usa fijada si existe) como desde onLongPress
                            // (fuerza el picker para cambiar la fijada).
                            Future<void> runPrecheck({
                              required bool forcePicker,
                            }) async {
                              await _runLockedAction(ref, precheckLockKey, () async {
                                final tappedOrder = orderState.order;
                                if (tappedOrder == null) return;
                                final precheckBusinessId = ref
                                    .read(sessionProvider)
                                    .activeBusinessId;
                                final pendingProducts = ref.read(
                                  _catalogProductTapsProvider,
                                );
                                if (pendingProducts.isPending(
                                  businessId: precheckBusinessId,
                                  orderId: tappedOrder.id,
                                )) {
                                  ScaffoldMessenger.of(context).showAppSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'Hay un producto cargándose. Espera a '
                                        'que termine antes de imprimir la '
                                        'precuenta.',
                                      ),
                                    ),
                                  );
                                  return;
                                }
                                final notifier = ref.read(
                                  currentOrderProvider.notifier,
                                );
                                // FRESH: recargar la orden del server antes
                                // de imprimir, para no sacar una precuenta
                                // con ítems stale (Realtime pudo perder
                                // eventos / otra caja agregó ítems). No-op
                                // offline o en orden local.
                                await notifier.reloadOrderNow();
                                if (!context.mounted) return;
                                // La cuenta que se tocó: si durante la espera
                                // se cambió de mesa o de subcuenta, no se
                                // imprime otra.
                                bool sameAccount(CurrentOrderState s) =>
                                    ref.read(sessionProvider).activeBusinessId ==
                                        precheckBusinessId &&
                                    s.order?.id == tappedOrder.id &&
                                    s.selectedCheckId == selectedCheckId;
                                void accountChanged() =>
                                    ScaffoldMessenger.of(
                                      context,
                                    ).showAppSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'La cuenta cambió mientras se '
                                          'verificaba. Vuelve a tocar '
                                          'Pre-Cuenta.',
                                        ),
                                      ),
                                    );
                                var freshState = ref.read(currentOrderProvider);
                                if (!sameAccount(freshState)) {
                                  accountChanged();
                                  return;
                                }
                                // Productos que la recarga trajo sin enviar a
                                // cocina (otra caja los agregó, o la copia
                                // guardada estaba vieja): antes salían en la
                                // precuenta sin aviso (mesa A26, 10-10).
                                final unsent = freshState.items
                                    .where(
                                      (i) =>
                                          i.status == 'draft' &&
                                          (selectedCheckId == null ||
                                              i.checkId == selectedCheckId),
                                    )
                                    .toList(growable: false);
                                if (unsent.isNotEmpty) {
                                  final canSend =
                                      ref
                                          .read(businessFeaturesProvider)
                                          .value
                                          ?.kitchenEnabled !=
                                      false;
                                  final choice =
                                      await showUnsentItemsPrecheckDialog(
                                        context,
                                        unsent,
                                        canSend: canSend,
                                      );
                                  if (!context.mounted ||
                                      choice == null ||
                                      choice == UnsentPrecheckChoice.cancel) {
                                    return;
                                  }
                                  if (choice == UnsentPrecheckChoice.send) {
                                    try {
                                      final waiter = await _loadWaiterName(
                                        ref,
                                        tappedOrder.id,
                                      );
                                      if (!context.mounted) return;
                                      if (!sameAccount(
                                        ref.read(currentOrderProvider),
                                      )) {
                                        accountChanged();
                                        return;
                                      }
                                      final sent = await notifier.confirmOrder(
                                        tableName: tableCode,
                                        waiterName: waiter,
                                        choosePrinter:
                                            (areaName, printers, current) =>
                                                _chooseKitchenPrinter(
                                                  context,
                                                  ref,
                                                  areaName,
                                                  printers,
                                                  current,
                                                ),
                                      );
                                      if (!context.mounted) return;
                                      _showKitchenSendResult(context, sent);
                                    } catch (e) {
                                      if (!context.mounted) return;
                                      if (!isNothingPendingForKitchen(e)) {
                                        ScaffoldMessenger.of(
                                          context,
                                        ).showAppSnackBar(
                                          SnackBar(
                                            content: Text(
                                              'No se pudo enviar a cocina: $e',
                                            ),
                                            backgroundColor: Colors.red,
                                          ),
                                        );
                                        return;
                                      }
                                      // Otro equipo ya los había enviado:
                                      // nada salió dos veces. Se recarga y
                                      // la precuenta sale igual.
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showAppSnackBar(
                                        const SnackBar(
                                          content: Text(
                                            kAlreadyInKitchenMessage,
                                          ),
                                        ),
                                      );
                                    }
                                    await notifier.reloadOrderNow();
                                    if (!context.mounted) return;
                                  }
                                  // Después de decidir, la misma cuenta.
                                  freshState = ref.read(currentOrderProvider);
                                  if (!sameAccount(freshState)) {
                                    accountChanged();
                                    return;
                                  }
                                }
                                // Comandas de la cuenta que aún no terminan:
                                // se avisa al imprimir, sin ofrecer otro envío
                                // de esas rondas.
                                final rounds = await notifier
                                    .kitchenRoundsOfCurrentOrder();
                                if (!context.mounted) return;
                                freshState = ref.read(currentOrderProvider);
                                if (!sameAccount(freshState)) {
                                  accountChanged();
                                  return;
                                }
                                var freshOrder = freshState.order;
                                if (freshOrder == null) return;
                                // ── Gate de FEE DE DELIVERY PROPIO ──
                                // Mismo prompt que al cobrar: en delivery
                                // propio la precuenta debe salir ya con la
                                // línea DELIVERY y el total final. Si el
                                // fee es obligatorio y el cajero cancela,
                                // no se imprime la precuenta.
                                if (freshState.origin == 'delivery' &&
                                    freshState.deliveryType == 'own') {
                                  final features =
                                      ref
                                          .read(businessFeaturesProvider)
                                          .value ??
                                      BusinessFeatures.defaults;
                                  final oldFee = freshOrder.deliveryFee;
                                  final feeCurrency =
                                      currentBusinessCurrencyOrFallback(ref);
                                  final chosenFee = await _promptDeliveryFee(
                                    context,
                                    presets: features.deliveryFeePresets,
                                    min: features.deliveryFeeMin,
                                    required: features.deliveryFeeRequired,
                                    currentFee: oldFee,
                                    formatAmount: feeCurrency.formatter.format,
                                  );
                                  if (!context.mounted) return;
                                  if (!sameAccount(
                                    ref.read(currentOrderProvider),
                                  )) {
                                    accountChanged();
                                    return;
                                  }
                                  if (chosenFee == null) {
                                    if (features.deliveryFeeRequired) {
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showAppSnackBar(
                                        const SnackBar(
                                          content: Text(
                                            'Debes indicar el monto del delivery para imprimir la precuenta.',
                                          ),
                                          backgroundColor: Colors.orange,
                                        ),
                                      );
                                      return;
                                    }
                                  } else if (chosenFee != oldFee) {
                                    try {
                                      await ref
                                          .read(currentOrderProvider.notifier)
                                          .setDeliveryFee(chosenFee);
                                    } catch (e) {
                                      if (!context.mounted) return;
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showAppSnackBar(
                                        SnackBar(
                                          content: Text(
                                            'No se pudo fijar el fee de delivery: $e',
                                          ),
                                          backgroundColor: Colors.red,
                                        ),
                                      );
                                      return;
                                    }
                                    if (!context.mounted) return;
                                    // Re-leer el estado con el fee aplicado
                                    // para que items/totales de la precuenta
                                    // ya lo incluyan.
                                    freshState = ref.read(currentOrderProvider);
                                    freshOrder = freshState.order ?? freshOrder;
                                  }
                                }
                                // La precuenta usa el mismo alcance del cobro.
                                // Se valida de nuevo después de los metadatos
                                // y del selector, justo antes de despacharla.
                                freshState = ref.read(currentOrderProvider);
                                final snapshot = PrecheckSnapshot.capture(
                                  freshState,
                                  expectedOrderId: tappedOrder.id,
                                  checkId: selectedCheckId,
                                );
                                if (snapshot == null) {
                                  accountChanged();
                                  return;
                                }
                                freshOrder = snapshot.order;
                                final freshItems = snapshot.items;
                                final freshSummary = snapshot.summary;
                                void validatePrecheck() {
                                  if (!context.mounted ||
                                      ref.read(sessionProvider).activeBusinessId !=
                                          precheckBusinessId ||
                                      pendingProducts.isPending(
                                        businessId: precheckBusinessId,
                                        orderId: tappedOrder.id,
                                      ) ||
                                      !snapshot.matches(
                                        ref.read(currentOrderProvider),
                                      )) {
                                    throw const PrecheckChangedException();
                                  }
                                }
                                final businessProfile =
                                    await _loadBusinessReceiptProfile(ref);
                                final waiterName = await _loadWaiterName(
                                  ref,
                                  freshOrder.id,
                                );
                                final precheckTotals =
                                    await _buildPrecheckTotalsPayload(
                                      ref,
                                      freshOrder,
                                      freshItems,
                                      forcedOrigin: freshState.origin,
                                    );
                                // Abono de la mesa: la precuenta dice cuánto
                                // tiene y cuánto es la diferencia a pagar.
                                // Solo en la cuenta COMPLETA: en una
                                // sub-cuenta, cada precuenta mostraría el
                                // saldo entero como si fuera suyo, y dos
                                // sub-cuentas de 6,000 sobre un abono de
                                // 9,000 dirían las dos "a pagar 0".
                                // Misma consulta que el cobro. Fail-soft:
                                // sin saldo o sin red, sale como siempre.
                                double? tableDepositBalance;
                                if (origin == OrderOrigin.table &&
                                    selectedCheckId == null) {
                                  final account = await ref
                                      .read(tableDepositRepositoryProvider)
                                      .getBalanceForOrder(freshOrder.id);
                                  if (account.hasBalance) {
                                    tableDepositBalance = account.balance;
                                  }
                                }
                                if (!context.mounted) return;
                                final preCheckData = {
                                  'restaurantName': businessProfile.name,
                                  'businessName': businessProfile.businessName,
                                  'legalName': businessProfile.legalName,
                                  'rnc': businessProfile.rnc,
                                  'phone': businessProfile.phone,
                                  'address': businessProfile.address,
                                  'tableName':
                                      '$tableCode ${selectedCheckId != null ? "(Cuentas Separadas)" : ""}',
                                  'waiterName': waiterName,
                                  'customerName': freshState.customerName,
                                  'items': buildPrecheckItemPayload(
                                    freshOrder,
                                    freshItems,
                                    forcedOrigin: freshState.origin,
                                  ),
                                  'subtotal': freshSummary.subtotal,
                                  'tax':
                                      freshSummary.tax +
                                      freshSummary.serviceFee,
                                  'total': freshSummary.total,
                                  'totals': precheckTotals,
                                  'tableDepositBalance': ?tableDepositBalance,
                                };

                                try {
                                  await _runPrecheckWithDestinationPicker(
                                    context,
                                    ref,
                                    preCheckData: preCheckData,
                                    orderObj: freshOrder,
                                    orderItems: freshItems,
                                    forcePicker: forcePicker,
                                    validatePrecheck: validatePrecheck,
                                  );
                                  if (context.mounted) {
                                    _showPendingKitchenRounds(context, rounds);
                                  }
                                } on PrecheckChangedException catch (e) {
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showAppSnackBar(
                                    SnackBar(content: Text(e.toString())),
                                  );
                                } catch (e) {
                                  if (context.mounted) {
                                    // Precuenta: no bloquea otra
                                    // operacion, fire-and-forget.
                                    unawaited(
                                      _showReimpresionDialog(
                                        context: context,
                                        ref: ref,
                                        type: 'precheck',
                                        data: preCheckData,
                                        orderObj: freshOrder,
                                        orderItems: freshItems,
                                        tableName:
                                            preCheckData['tableName']
                                                as String?,
                                        waiterName:
                                            preCheckData['waiterName']
                                                as String?,
                                        errorMsg: e.toString(),
                                        validatePrecheck: validatePrecheck,
                                      ),
                                    );
                                  }
                                }
                              });
                            }

                            // Con la copia guardada en pantalla, mientras
                            // responde el servidor, no se imprime: la
                            // recarga podía meter productos sin enviar.
                            final verifying =
                                orderState.accountCheck ==
                                AccountCheck.verifying;
                            return _SecondaryActionButton(
                              label: verifying ? 'Verificando…' : 'Pre-Cuenta',
                              icon: Icons.receipt_long_outlined,
                              onPressed: precheckLocked || verifying
                                  ? null
                                  : () => runPrecheck(forcePicker: false),
                              // Long press → fuerza el picker para cambiar
                              // la impresora fijada (UX de Slice 2).
                              onLongPress: precheckLocked || verifying
                                  ? null
                                  : () => runPrecheck(forcePicker: true),
                            );
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _SecondaryActionButton(
                          label: hasChecks ? 'Editar cuentas' : 'Dividir',
                          onPressed: () => _openSplitBillModal(
                            context,
                            ref,
                            orderState.order!,
                          ),
                          icon: hasChecks
                              ? Icons.edit_note
                              : Icons.call_split_rounded,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (selectedCheckId != null && hasChecks) ...[
                    Row(
                      children: [
                        Expanded(
                          child: _ActionButton(
                            label:
                                'Pagar esta cuenta ${currency.format(displayTotal)}',
                            background: _salesPayButton,
                            onPressed:
                                !canCharge ||
                                    orderState.order == null ||
                                    displayTotal < 0
                                ? null
                                : () => _openPaymentModal(
                                    context,
                                    ref,
                                    orderState.order!,
                                    displayTotal,
                                    checkId: selectedCheckId,
                                    customerId:
                                        selectedCheck?.customerId ??
                                        orderState.customerId,
                                    customerName:
                                        selectedCheck?.customerName ??
                                        orderState.customerName,
                                  ),
                            icon: Icons.payments_rounded,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _ActionButton(
                            label:
                                'Pagar todo lo pendiente ${currency.format(pendingOrderTotal)}',
                            background: _salesPayButton,
                            onPressed:
                                !canCharge ||
                                    orderState.order == null ||
                                    pendingOrderTotal < 0
                                ? null
                                : () => _openPaymentModal(
                                    context,
                                    ref,
                                    orderState.order!,
                                    pendingOrderTotal,
                                    checkId: null,
                                    customerId: orderState.customerId,
                                    customerName: orderState.customerName,
                                  ),
                            icon: Icons.point_of_sale_rounded,
                          ),
                        ),
                      ],
                    ),
                  ] else
                    _ActionButton(
                      label: 'Pagar ${currency.format(displayTotal)}',
                      background: _salesPayButton,
                      onPressed:
                          !canCharge ||
                              orderState.order == null ||
                              displayTotal < 0
                          ? null
                          : () => _openPaymentModal(
                              context,
                              ref,
                              orderState.order!,
                              displayTotal,
                              checkId: selectedCheckId,
                              customerId: orderState.customerId,
                              customerName: orderState.customerName,
                            ),
                      icon: Icons.payments_rounded,
                    ),
                ],
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// Printing v2 — Slice B: imprime la pre-cuenta en TODAS las impresoras
  /// precheck-capable del business simultáneamente. Las llamadas se
  /// disparan en paralelo (Future.wait) para no acumular latencia. Si
  /// alguna falla, las demás siguen — un error individual no aborta el lote.
  Future<void> _printPrecheckOnAll(
    BuildContext context,
    WidgetRef ref, {
    required Map<String, dynamic> preCheckData,
    required Order orderObj,
    required List<OrderItem> orderItems,
    String? tableName,
    String? waiterName,
    required List<PrintDestination> destinations,
    VoidCallback? validatePrecheck,
  }) async {
    final printerDestinations = destinations
        .where(
          (d) => d.kind == PrintDestinationKind.printer && d.printer != null,
        )
        .toList(growable: false);
    if (printerDestinations.isEmpty) return;

    // Mostrar feedback inmediato al usuario.
    if (context.mounted) {
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(
            'Imprimiendo en ${printerDestinations.length} impresoras...',
          ),
        ),
      );
    }

    final futures = printerDestinations.map((d) async {
      try {
        await _handlePrintFlow(
          context,
          ref,
          'precheck',
          preCheckData,
          orderObj: orderObj,
          orderItems: orderItems,
          tableName: tableName,
          waiterName: waiterName,
          showSnackBar: false,
          forcedPrinter: d.printer,
          validatePrecheck: validatePrecheck,
        );
        return null;
      } catch (e) {
        return '${d.displayName}: $e';
      }
    });

    final errors = (await Future.wait(
      futures,
    )).whereType<String>().toList(growable: false);

    if (context.mounted && errors.isNotEmpty) {
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFEF4444),
          duration: const Duration(seconds: 4),
          content: Text('Algunas copias fallaron:\n${errors.join('\n')}'),
        ),
      );
    }
  }

  /// Pre-Cuenta v2: si hay >1 destino configurado, decide entre:
  ///   - Imprimir directo en la impresora "fijada" para este device
  ///     (saltando el picker — UX rápida para alto volumen).
  ///   - Mostrar el bottom sheet si no hay fijada, o si [forcePicker]=true
  ///     (long press en el botón Pre-Cuenta).
  ///
  /// Al elegir una impresora en el picker, queda automáticamente fijada
  /// para próximas veces.
  Future<void> _runPrecheckWithDestinationPicker(
    BuildContext context,
    WidgetRef ref, {
    required Map<String, dynamic> preCheckData,
    required Order orderObj,
    required List<OrderItem> orderItems,
    bool forcePicker = false,
    VoidCallback? validatePrecheck,
  }) async {
    final session = ref.read(sessionProvider);
    final businessId = session.activeBusinessId;
    if (businessId == null || businessId.isEmpty) {
      throw Exception('Negocio no resuelto.');
    }

    final tableName = preCheckData['tableName'] as String?;
    final waiterName = preCheckData['waiterName'] as String?;

    // Modo sin impresora: ni resolver de destinos ni selector — la
    // pre-cuenta se arma y se muestra en pantalla desde _handlePrintFlow.
    if (await PrinterlessMode.isEnabled(businessId)) {
      if (!context.mounted) return;
      await _handlePrintFlow(
        context,
        ref,
        'precheck',
        preCheckData,
        orderObj: orderObj,
        orderItems: orderItems,
        tableName: tableName,
        waiterName: waiterName,
        validatePrecheck: validatePrecheck,
      );
      return;
    }

    // 1. Resolver destinos disponibles. Failure aquí cae al legacy.
    List<PrintDestination> destinations = const [];
    try {
      final resolver = ref.read(printDestinationResolverProvider);
      destinations = await resolver.resolveForPrecheck(businessId: businessId);
    } catch (_) {
      // Si el resolver explota (RLS, red, etc.), seguimos con el flujo legacy.
    }

    // Solo mostrar selector si hay >1 destino impresora (screen-only siempre
    // se agrega). Contamos impresoras únicas.
    final printerDestinations = destinations
        .where((d) => d.kind == PrintDestinationKind.printer)
        .toList(growable: false);

    PrintDestination? chosen;
    if (printerDestinations.length > 1) {
      // ── Slice B: si el business activó multi-copia, fan-out a TODAS
      //    paralelo (sin picker, sin fijada).
      try {
        final modes = await ref
            .read(posSettingsRepositoryProvider)
            .getPrintMultiCopyModes(businessId);
        if (modes.precheck && !forcePicker) {
          await _printPrecheckOnAll(
            context,
            ref,
            preCheckData: preCheckData,
            orderObj: orderObj,
            orderItems: orderItems,
            tableName: tableName,
            waiterName: waiterName,
            destinations: printerDestinations,
            validatePrecheck: validatePrecheck,
          );
          return;
        }
      } catch (_) {
        // Si el setting no se puede leer, seguimos con el flujo normal.
      }

      final deviceId = await DeviceIdentity.getOrCreateId(businessId);
      final pinnedKey = await PrechecPrinterPreference.read(deviceId);

      // ── Atajo: si hay una impresora "fijada" para este device y todavía
      // existe entre los destinos disponibles, imprime directo. UX rápida
      // para cajeros que siempre usan la misma impresora.
      // ── Excepción: forcePicker=true (long press) ignora la fijada y
      // muestra el picker para permitir cambiar la fijación.
      if (!forcePicker && pinnedKey != null) {
        final pinned = destinations.firstWhere(
          (d) =>
              d.persistKey == pinnedKey &&
              d.kind == PrintDestinationKind.printer,
          orElse: () => PrintDestination.screenOnly(),
        );
        if (pinned.kind == PrintDestinationKind.printer) {
          chosen = pinned;
        }
      }

      // Si no hubo atajo (no había fijada, ya no existe, o forcePicker)
      // → mostrar el selector.
      if (chosen == null) {
        if (!context.mounted) return;
        chosen = await showPrintDestinationPicker(
          context,
          destinations: destinations,
          recentlyUsedKey: pinnedKey,
        );
        if (chosen == null) return; // usuario canceló

        // Auto-fijar la elección — primer tap = fija. Si el usuario quiere
        // cambiarla después, long press en Pre-Cuenta.
        unawaited(PrechecPrinterPreference.save(deviceId, chosen.persistKey));
      }
    } else if (printerDestinations.length == 1) {
      // Una sola impresora → comportamiento actual (sin picker), usa esa.
      chosen = printerDestinations.first;
    }

    // 2. Procesar la elección.
    if (chosen != null && chosen.kind == PrintDestinationKind.screenOnly) {
      // Solo pantalla: mostrar el dialog en vez de imprimir.
      final mode = await ref
          .read(posSettingsRepositoryProvider)
          .getReceiptItemDisplayMode(businessId);
      if (!context.mounted) return;
      validatePrecheck?.call();
      // ignore: use_build_context_synchronously
      unawaited(
        showDialog<void>(
          context: context,
          builder: (dialogCtx) => PreCheckDialog(
            data: preCheckData,
            receiptItemDisplayMode: mode,
            onCancel: () => Navigator.of(dialogCtx).pop(),
            onPrint: () => Navigator.of(dialogCtx).pop(),
          ),
        ),
      );
      return;
    }

    // 3. Imprimir con la impresora forzada (o auto-resolución si chosen==null,
    //    caso "0 destinos resueltos" — _handlePrintFlow lanzará error claro).
    if (!context.mounted) return;
    await _handlePrintFlow(
      context,
      ref,
      'precheck',
      preCheckData,
      orderObj: orderObj,
      orderItems: orderItems,
      tableName: tableName,
      waiterName: waiterName,
      forcedPrinter: chosen?.printer,
      validatePrecheck: validatePrecheck,
    );
  }

  /// Printing v2 (Slice 3 + B): resuelve la impresora para el recibo
  /// final cuando la caja no tiene una `cash_register.receipt_printer_id`
  /// asignada (el paso 1 del fallback no resolvió).
  ///
  /// Lógica:
  ///   - 0 destinos receipt-capable: retorna null → cae al fallback legacy
  ///     (area-based) que ya estaba antes.
  ///   - 1 destino: lo usa directo, sin picker.
  ///   - 2+ destinos + business.print_receipt_multi_copy=true (Slice B):
  ///     - Asigna `extraReceiptPrintersToFanOut` con las demás impresoras
  ///       para que `_handlePrintFlow` haga fan-out paralelo, y retorna
  ///       la primera como "principal" del flujo legacy.
  ///   - 2+ destinos sin multi-copia:
  ///     - Si hay impresora "fijada" para receipts en este device → usa.
  ///     - Sino → muestra picker rápido. Al elegir, queda fijada.
  Future<({PrinterConfig? primary, List<PrinterConfig> extras})>
  _resolveReceiptDestination(
    BuildContext context,
    WidgetRef ref, {
    required String businessId,
  }) async {
    List<PrintDestination> destinations = const [];
    try {
      final resolver = ref.read(printDestinationResolverProvider);
      destinations = await resolver.resolveForReceipt(businessId: businessId);
    } catch (_) {
      // Resolver falló (RLS, red); que el fallback legacy se encargue.
      return (primary: null, extras: const <PrinterConfig>[]);
    }

    final printerDestinations = destinations
        .where(
          (d) => d.kind == PrintDestinationKind.printer && d.printer != null,
        )
        .toList(growable: false);

    if (printerDestinations.isEmpty) {
      return (primary: null, extras: const <PrinterConfig>[]);
    }
    if (printerDestinations.length == 1) {
      return (
        primary: printerDestinations.first.printer,
        extras: const <PrinterConfig>[],
      );
    }

    // Slice B: si el business activó multi-copia para recibo, fan-out
    // paralelo a TODAS las impresoras receipt-capable.
    try {
      final modes = await ref
          .read(posSettingsRepositoryProvider)
          .getPrintMultiCopyModes(businessId);
      if (modes.receipt) {
        return (
          primary: printerDestinations.first.printer,
          extras: printerDestinations
              .skip(1)
              .map((d) => d.printer!)
              .toList(growable: false),
        );
      }
    } catch (_) {
      // Si falla, seguir con el flujo normal (picker o fijada).
    }

    // >1 destinos receipt-capable sin multi-copia: usar fijada o pedir.
    final deviceId = await DeviceIdentity.getOrCreateId(businessId);
    final pinnedKey = await ReceiptPrinterPreference.read(deviceId);

    if (pinnedKey != null) {
      final pinned = destinations.firstWhere(
        (d) =>
            d.persistKey == pinnedKey && d.kind == PrintDestinationKind.printer,
        orElse: () => PrintDestination.screenOnly(),
      );
      if (pinned.kind == PrintDestinationKind.printer) {
        return (primary: pinned.printer, extras: const <PrinterConfig>[]);
      }
    }

    if (!context.mounted) {
      return (primary: null, extras: const <PrinterConfig>[]);
    }
    final chosen = await showPrintDestinationPicker(
      context,
      destinations: printerDestinations, // sin screen-only para receipt
      title: '¿Dónde imprimir el recibo?',
      recentlyUsedKey: pinnedKey,
    );
    if (chosen == null) {
      return (primary: null, extras: const <PrinterConfig>[]);
    }

    // Auto-fijar la elección para próximas facturas.
    unawaited(ReceiptPrinterPreference.save(deviceId, chosen.persistKey));
    return (primary: chosen.printer, extras: const <PrinterConfig>[]);
  }

  Future<void> _handlePrintFlow(
    BuildContext context,
    WidgetRef ref,
    String type,
    Map<String, dynamic> data, {
    Order? orderObj,
    List<OrderItem>? orderItems,
    List<Payment>? payments,
    String? tableName,
    String? waiterName,
    bool showSnackBar = true,
    PrinterConfig? forcedPrinter,
    // PERF: fiscal document ya cargado por el caller (handleConfirmed lo
    // trae para armar invoiceData). Si viene, el bloque e-CF se ahorra
    // re-consultarlo al server. Null → fetch propio (callers legacy).
    FiscalDocument? preloadedFiscalDoc,
    VoidCallback? validatePrecheck,
  }) async {
    try {
      final printRepo = ref.read(printingPrintersRepositoryProvider);
      final session = ref.read(sessionProvider);
      final businessId = session.activeBusinessId;
      if (businessId == null || businessId.isEmpty) {
        throw Exception('Negocio no resuelto.');
      }
      // Capturamos repos que necesitamos despues del await — si el cajero
      // navega fuera durante la impresion (~2-15s), el widget se dispone
      // y `ref.read` lanza StateError. Esto pasa con la marca de
      // precuenta-impresa que ocurre tras outcome exitoso.
      final zonesRepo = ref.read(zonesRepoProvider);

      // Modo sin impresora: no se resuelve ninguna impresora ni se pide
      // elegir destino. El ticket se genera igual (mismo layout, mismos
      // totales, mismo NCF/QR) y al final se muestra en pantalla con
      // opción de compartir PDF. Ver core/printing/printerless_mode.dart.
      final printerless = await PrinterlessMode.isEnabled(businessId);

      // Si el usuario ya eligió impresora en el selector v2 (Printing v2),
      // usar esa y saltar la auto-resolución legacy.
      PrinterConfig? assignedPrinter = forcedPrinter;
      // Slice B: extras para fan-out de recibo (multi-copia). Solo se
      // popula si el business activó print_receipt_multi_copy y hay >1
      // impresora receipt-capable. Se imprime al final, después del primary.
      List<PrinterConfig> extraReceiptPrinters = const [];

      if (assignedPrinter == null && !printerless) {
        // 1. Try register-specific printer first (each cash register can have its own)
        final registerId = ref.read(cashierViewModelProvider).currentRegisterId;
        // Sin red se salta (igual que antes, cuando fallaba al instante) y
        // con timeout corto: en el rato en que aún no se detecta la caída,
        // cada precuenta/factura esperaba hasta 30 s antes de imprimir.
        if (registerId != null && ConnectivityService().isConnected) {
          try {
            final regPrinterId = await ref
                .read(cashierRepositoryProvider)
                .getRegisterPrinterId(registerId)
                .timeout(const Duration(seconds: 3));
            if (regPrinterId != null) {
              assignedPrinter = await printRepo
                  .getPrinter(regPrinterId)
                  .timeout(const Duration(seconds: 3));
            }
          } catch (_) {}
        }

        // 2. Printing v2 (Slice 3 + B): selector de receipt al primer
        //    cobro o fan-out multi-copia si está activado.
        if (assignedPrinter == null && type == 'invoice' && context.mounted) {
          final resolved = await _resolveReceiptDestination(
            context,
            ref,
            businessId: businessId,
          );
          assignedPrinter = resolved.primary;
          extraReceiptPrinters = resolved.extras;
        }

        // 3. Fallback to global area-based printer (legacy auto-resolve)
        assignedPrinter ??= await printRepo.getAssignedPrinterForType(
          businessId: businessId,
          preferredAreaCodes: type == 'invoice'
              ? const ['fiscal', 'cashier']
              : const ['cashier', 'fiscal'],
          printsPrebills: type == 'precheck',
          printsReceipts: type == 'invoice',
        );
      }

      final receiptItemDisplayModeFuture = ref
          .read(posSettingsRepositoryProvider)
          .getReceiptItemDisplayMode(businessId);
      final discountDisplayModeFuture = ref
          .read(posSettingsRepositoryProvider)
          .getDiscountDisplayMode(businessId);
      final openDrawerOnCashFuture = ref
          .read(posSettingsRepositoryProvider)
          .getOpenDrawerOnCash(businessId);

      if (assignedPrinter == null && !printerless) {
        throw Exception('Impresora no configurada para esta caja.');
      }

      final receiptItemDisplayMode = await receiptItemDisplayModeFuture;
      final discountDisplayMode = await discountDisplayModeFuture;
      final openDrawerOnCashEnabled = await openDrawerOnCashFuture;

      // Detectar si el pago incluyó efectivo. La gaveta se abre solo si:
      //   - el setting del business está ON,
      //   - es una factura (no precheck — precuentas no son cobro),
      //   - al menos un payment fue por método 'cash' (codes contienen
      //     "cash" o "efectivo").
      bool isCashPayment(Payment p) {
        final code =
            p.paymentMethodCode?.toLowerCase().trim() ??
            p.paymentMethodId.toLowerCase().trim();
        final name = p.paymentMethodName?.toLowerCase().trim() ?? '';
        return code.contains('cash') ||
            code.contains('efectivo') ||
            name.contains('efectivo');
      }

      final shouldOpenDrawer =
          openDrawerOnCashEnabled &&
          type == 'invoice' &&
          (payments?.any(isCashPayment) ?? false);

      // Preparación de datos (fuera del timeout para no penalizar generación)
      dynamic ticket;
      if ((type == 'precheck' || type == 'invoice') &&
          orderObj != null &&
          orderItems != null) {
        final title =
            data['title'] as String? ??
            (type == 'invoice' ? 'FACTURA' : 'PRECUENTA');

        // Compute per-tax breakdown for the printed receipt.
        // Usamos buildOrderTaxBreakdown (mismo camino que el cashier UI) para que
        // la absorcion del centavo quede identica: ITBIS/Propina vienen del
        // summary ya absorbido en vez de recalcular `subtotal * rate` redondeado
        // (que produce drift de 0.01 contra lo que ve el usuario en pantalla).
        final configuredBreakdown = ref
            .read(currentOrderProvider.notifier)
            .getTaxBreakdown(
              summarizeOrderPricing(orderObj, orderItems).subtotal,
            );
        final printTaxBreakdown = buildOrderTaxBreakdown(
          orderObj,
          orderItems,
          forcedOrigin: orderObj.origin,
          configuredBreakdown: configuredBreakdown,
        );

        // PERF: perfil/logo, settings USD, plantilla y cuentas bancarias
        // no dependen entre sí ni del bloque e-CF de abajo — sus futures
        // arrancan TODOS aquí y se cobran después del e-CF, así el tiempo
        // total es el del viaje más lento y no la suma de 5+ viajes en
        // serie (con internet de local lento eso eran varios segundos de
        // "factura trabada"). Cada closure captura sus errores adentro y
        // devuelve fallback: los awaits posteriores nunca encuentran un
        // future fallido sin listener.
        final businessProfileRepo = BusinessProfileRepository(
          Supabase.instance.client,
        );
        // BusinessProfile + logo pre-rasterizado para el header. Si
        // printLogoOnInvoice=false o no hay logo, logoEscPosBytes=null y
        // el ticket sale sin logo. Fail-soft: si la carga FALLA, el ticket
        // sale sin branding (nombre/RNC/dirección vienen de invoiceData
        // igual) en vez de tumbar el cobro por el logo.
        final Future<({BusinessProfile? profile, List<int>? logoEscPosBytes})>
        profileForPrintFuture = () async {
          try {
            return await businessProfileRepo.prepareForInvoicePrinting(
              businessId,
            );
          } catch (e) {
            debugPrint('print: perfil/logo no cargó, ticket sin branding: $e');
            return (profile: null, logoEscPosBytes: null);
          }
        }();
        // PRD 6: settings de USD para el bloque "≈ US$X" debajo del TOTAL.
        // Si toggle off / tasa null, el helper salta sin imprimir nada.
        // try/catch + timeout para que un fallo NUNCA bloquee la impresión
        // — el ticket en el peor caso sale sin el bloque USD.
        final Future<UsdDisplaySettings?> usdSettingsFuture = () async {
          try {
            return await ref
                .read(posSettingsRepositoryProvider)
                .getUsdDisplaySettings(businessId)
                .timeout(const Duration(seconds: 2));
          } catch (e) {
            debugPrint('PRD 6: no se cargaron settings USD para print: $e');
            return null;
          }
        }();
        // Modelo de factura (estándar vs compacto) elegido en ajustes.
        final Future<String> invoiceTplFuture = () async {
          try {
            return await ref
                .read(posSettingsRepositoryProvider)
                .getInvoiceTemplate(businessId);
          } catch (_) {
            return PosSettingsRepository.invoiceTemplateStandard;
          }
        }();
        // PRD F2: si algún payment fue por transferencia con cuenta
        // bancaria asignada, cargar el mapa para que el ticket muestre
        // banco/titular debajo de la línea de pago. Sin transferencias
        // devuelve mapa vacío sin pegar la red. Fail-soft: si falla, el
        // ticket sale sin bloque banco en vez de abortar el cobro.
        final bankAccountsRepo = BankAccountsRepository();
        final Future<Map<String, BankAccount>> bankAccountsFuture = () async {
          try {
            return await bankAccountsRepo.fetchByPaymentIds(
              payments ?? const [],
            );
          } catch (e) {
            debugPrint('print: cuentas bancarias no cargaron: $e');
            return const <String, BankAccount>{};
          }
        }();

        // Abono de la mesa: si esta venta se pagó (total o parcialmente) con
        // el saldo prepagado, el ticket tiene que decir con cuánto quedó la
        // mesa. Se lee por orden porque en cobro mixto son varios payments.
        // Fail-soft: sin módulo, sin red o sin saldo, devuelve null y el
        // ticket sale exactamente como siempre.
        final Future<double?> tableDepositBalanceFuture = () async {
          if (type != 'invoice') return null;
          try {
            final application = await ref
                .read(tableDepositRepositoryProvider)
                .getApplicationForOrder(orderObj.id);
            return application?.balanceAfter;
          } catch (e) {
            debugPrint('print: saldo de mesa no cargó: $e');
            return null;
          }
        }();

        // e-CF: pre-fetch del fiscal_document para resolver QR/estado.
        // Solo aplica al tipo 'invoice' (precheck no lleva NCF). El
        // fiscalDoc se resuelve por order_id; el trigger SQL lo crea
        // automáticamente al cobrar. Si la consulta o el render del QR
        // fallan, dejamos qrBytes/ecfStatusMessage en null y el ticket
        // sale igual que antes (sin QR) — fail-soft, no rompe el cobro.
        List<int>? ecfQrBytes;
        String? ecfStatusMsg;
        bool isElectronicCf = false;
        String? ecfSecurityCode;
        DateTime? ecfSignedAt;
        if (type == 'invoice') {
          try {
            // Cargar el fd del payment más reciente si está disponible
            // (split bill / multi-method tiene N fds por orden y
            // getOrderFiscalDocument no puede elegir el correcto solo
            // por order_id). Fallback al de la orden si no hay payments.
            final fdIdFromPayments = (payments != null && payments.isNotEmpty)
                ? payments.last.fiscalDocumentId
                : null;
            // PERF: si el caller ya trae el fd cargado (handleConfirmed lo
            // buscó para invoiceData), no lo re-consultamos al server.
            final fiscalDoc =
                preloadedFiscalDoc ??
                (fdIdFromPayments != null
                    ? await ref
                          .read(salesRepositoryProvider)
                          .getFiscalDocumentById(fdIdFromPayments)
                    : await ref
                          .read(salesRepositoryProvider)
                          .getOrderFiscalDocument(orderObj.id));
            if (fiscalDoc != null && fiscalDoc.isElectronic) {
              isElectronicCf = true;
              ecfSecurityCode = fiscalDoc.ecfSecurityCode;
              ecfSignedAt = fiscalDoc.ecfSignedAt;
              if (fiscalDoc.hasQrData) {
                // Preferimos publicUrl si Alanube ya nos lo dio (post-webhook
                // DGII). En estado `sent` típicamente publicUrl aún es null,
                // así que construimos la URL DGII localmente con los campos
                // del documento (security_code + RNC + NCF + fecha + total).
                // El QR sigue siendo válido — DGII permite consultas para
                // docs en proceso.
                //
                // RNC del emisor: source of truth es fiscal_settings.rnc.
                // businesses puede tener tax_id en lugar de rnc, o estar
                // vacio en setups legacy. Cascade: data.rnc → data.tax_id →
                // fiscal_settings.rnc del business activo.
                String emitterRnc = (data['rnc'] as String?)?.trim() ?? '';
                if (emitterRnc.isEmpty) {
                  emitterRnc = (data['tax_id'] as String?)?.trim() ?? '';
                }
                if (emitterRnc.isEmpty) {
                  try {
                    final fs = await Supabase.instance.client
                        .from('fiscal_settings')
                        .select('rnc')
                        .eq('business_id', businessId)
                        .maybeSingle();
                    emitterRnc = ((fs?['rnc'] as String?)?.trim()) ?? '';
                  } catch (_) {}
                }

                final qrUrl = fiscalDoc.publicUrl?.isNotEmpty == true
                    ? fiscalDoc.publicUrl!
                    : (fiscalDoc.buildDgiiVerifyUrl(
                            emitterRnc: emitterRnc,
                            // Ambiente real del negocio: con `true` fijo el QR
                            // de respaldo apuntaba a las pruebas de la DGII.
                            sandbox: await ref
                                .read(ecfDocumentsRepositoryProvider)
                                .isSandbox(businessId),
                          ) ??
                          '');
                if (qrUrl.isNotEmpty) {
                  ecfQrBytes = await QrEscPosBuilder.build(data: qrUrl);
                } else {
                  ecfStatusMsg = fiscalDoc.ecfStatusMessage;
                }
              } else {
                ecfStatusMsg = fiscalDoc.ecfStatusMessage;
              }
            }
          } catch (_) {
            // No tumbar el cobro por un fallo de QR/estado e-CF.
          }
        }

        // Cobro de los futures que arrancaron ANTES del bloque e-CF: a
        // esta altura normalmente ya resolvieron (corrieron en paralelo
        // con las consultas del e-CF). Ninguno lanza — todos fail-soft.
        final profileForPrint = await profileForPrintFuture;
        final usdSettings = await usdSettingsFuture;
        final invoiceTpl = await invoiceTplFuture;
        final bankAccountsByPaymentId = await bankAccountsFuture;
        final tableDepositBalanceAfter = await tableDepositBalanceFuture;

        ticket = type == 'invoice'
            ? PrintTicketService.generateInvoice(
                order: orderObj,
                items: orderItems,
                payments: payments ?? [],
                tableName: tableName ?? 'Mesa',
                waiterName: waiterName,
                businessName: data['restaurantName'] as String?,
                legalName: data['legalName'] as String?,
                businessAddress: data['address'] as String?,
                businessPhone: data['phone'] as String?,
                businessRnc: data['rnc'] as String?,
                fiscalNcf: data['ncf'] as String?,
                fiscalType: data['fiscalType'] as String?,
                salesNoteNumber: data['salesNote'] as String?,
                customerName: data['customerName'] as String?,
                customerLegalName: data['customerLegalName'] as String?,
                customerTaxId: data['customerTaxId'] as String?,
                deliveryAddress: data['deliveryAddress'] as String?,
                issuedAt: data['issuedAt'] == null
                    ? null
                    : DateTime.tryParse(data['issuedAt'].toString()),
                usdSettings: usdSettings, // PRD 6
                currency: currentBusinessCurrencyOrFallback(ref),
                title: title,
                receiptItemDisplayMode: receiptItemDisplayMode,
                taxBreakdown: printTaxBreakdown,
                qrBytes: ecfQrBytes,
                ecfStatusMessage: ecfStatusMsg,
                isElectronicCf: isElectronicCf,
                ecfSecurityCode: ecfSecurityCode,
                ecfSignedAt: ecfSignedAt,
                // Branding desde BusinessProfile.
                logoBytes: profileForPrint.logoEscPosBytes,
                slogan: profileForPrint.profile?.slogan,
                branchName: profileForPrint.profile?.branchName,
                businessEmail: profileForPrint.profile?.email,
                footerMessage: profileForPrint.profile?.ticketFooterMessage,
                headerBlocks: profileForPrint.profile?.effectiveHeaderBlocks,
                footerBlocks: profileForPrint.profile?.effectiveFooterBlocks,
                bankAccountsByPaymentId: bankAccountsByPaymentId,
                tableDepositBalanceAfter: tableDepositBalanceAfter,
                discountDisplayMode: discountDisplayMode,
                template: invoiceTpl,
                openCashDrawer: shouldOpenDrawer,
                // Layout segun el papel de ESTA impresora (58 u 80mm). En
                // modo sin impresora no hay destino: se arma a 80mm, que es
                // el ancho del ticket en pantalla/PDF.
                paperWidth: assignedPrinter?.paperWidth ?? 80,
              )
            : PrintTicketService.generatePrecheck(
                order: orderObj,
                items: orderItems,
                tableName: tableName ?? 'Mesa',
                waiterName: waiterName,
                customerName: data['customerName'] as String?,
                businessName:
                    (data['businessName'] as String?) ??
                    (data['restaurantName'] as String?),
                legalName: data['legalName'] as String?,
                businessAddress: data['address'] as String?,
                businessPhone: data['phone'] as String?,
                businessRnc: data['rnc'] as String?,
                usdSettings: usdSettings, // PRD 6
                currency: currentBusinessCurrencyOrFallback(ref),
                title: title,
                receiptItemDisplayMode: receiptItemDisplayMode,
                taxBreakdown: printTaxBreakdown,
                discountDisplayMode: discountDisplayMode,
                template: invoiceTpl,
                paperWidth: assignedPrinter?.paperWidth ?? 80,
                tableDepositAvailable: (data['tableDepositBalance'] as num?)
                    ?.toDouble(),
              );
      }

      // ── Modo sin impresora ───────────────────────────────────────────
      // El documento se muestra en pantalla (con compartir PDF) en vez de
      // salir por papel. La precuenta sigue marcando la mesa como
      // "precuenta pedida" igual que cuando imprime, porque para el salón
      // el hecho relevante es que el cliente ya pidió la cuenta.
      if (printerless) {
        if (context.mounted && ticket is PrintTicket) {
          validatePrecheck?.call();
          await showPrintTicketOnScreen(
            context,
            ticket: ticket,
            title: type == 'invoice' ? 'Factura' : 'Pre-cuenta',
            fileNamePrefix: type == 'invoice' ? 'factura' : 'precuenta',
          );
        }
        if (type == 'precheck') {
          final sessionId = orderObj?.sessionId ?? '';
          if (sessionId.isNotEmpty) {
            unawaited(zonesRepo.markPrecheckPrinted(sessionId));
          }
        }
        return;
      }

      final printer = assignedPrinter!;

      // USB tipicamente confirma en <2s, pero algunos drivers (Star /
      // Bixolon viejas via USB-serial) tardan mas — damos 15s. Network
      // pasa por TCP directo en LAN: 2s alcanza para un ACK local. Si
      // no responde en 2s casi seguro está caída — printEscPos escala
      // al worker en background y le devolvemos el control rápido al
      // cajero.
      final isUsbPrinter = printer.printerType == PrinterType.usb;
      final tcpTimeout = isUsbPrinter
          ? const Duration(seconds: 15)
          : const Duration(seconds: 2);
      // Outer guard: debe CUBRIR el pipeline interno del path directo de
      // red (sonda preflight ~1.2s + hasta 3 intentos TCP de 2s con
      // backoff 1s/2s ≈ 10s peor caso). Con el 5s anterior, un primer
      // connect lento (impresora en power-save / ARP frío) hacía vencer
      // el outer ANTES de que el retry interno imprimiera: el cajero veía
      // "no respondió en 5s" + diálogo de reimpresión mientras el ticket
      // salía solo en background → "la factura se traba pero la
      // reimpresión sí sale" y facturas dobles (caso real 2026-07-26).
      // 12s deja terminar los retries; si aun así no salió, la escalada
      // al cloud queue ya corrió y el diálogo aparece con la verdad.
      final outerTimeout = isUsbPrinter
          ? const Duration(seconds: 18)
          : const Duration(seconds: 12);

      // Sprint 1.3.b: armar idempotencyKey para que `printEscPos` pueda
      // escalar al cloud queue si todos los intentos directos fallan.
      // Sin esto, el comportamiento es legacy (error inmediato al
      // cajero). Con esto, el agent retoma el job en background.
      // Subcuenta: llave propia. La "orden" de una subcuenta lleva el id de
      // la orden real (ver `OrderCheck.toOrder`), así que sin esto dos
      // subcuentas de la misma mesa compartirían llave y, si las dos caen a
      // la cola del servidor, la segunda se descartaría como "ya encolada".
      // La precuenta además es una por toque (ver cashierPrintIdempotencyKey).
      final idempotencyKey = cashierPrintIdempotencyKey(
        type: type,
        orderId: orderObj?.id,
        checkId: _singleCheckIdOf(orderItems),
        printerId: printer.id,
        tapId: DateTime.now().microsecondsSinceEpoch,
      );

      // UX: snackbar INSTANTÁNEO al click, antes del await. El cajero
      // ve "Imprimiendo..." con spinner — sensación de respuesta
      // inmediata. Después actualizamos según el outcome real.
      if (showSnackBar && context.mounted) {
        ScaffoldMessenger.of(context).showAppSnackBar(
          SnackBar(
            duration: const Duration(seconds: 2),
            content: Row(
              children: [
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation(Colors.white),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(child: Text('Imprimiendo en ${printer.name}...')),
              ],
            ),
            backgroundColor: const Color(0xFF22C55E),
          ),
        );
      }

      final printFuture = Future<PrintOutcome>(() async {
        validatePrecheck?.call();
        if (ticket != null) {
          return await printRepo.printEscPos(
            printer: printer,
            data: ticket.escPosCommands,
            timeout: tcpTimeout,
            idempotencyKey: idempotencyKey,
            kind: type,
            areaCode: 'cashier',
            preferRaster: ticket.preferRaster,
          );
        } else {
          if (!printer.isNetwork) {
            throw Exception(
              'La impresión ${printer.type} requiere generar el ticket ESC/POS antes de enviarlo.',
            );
          }
          final ip = printer.ipAddress?.trim();
          if (ip == null || ip.isEmpty) {
            throw Exception('La impresora de red no tiene IP configurada.');
          }
          await printRepo.printJobViaAgent({
            'id':
                '${type.toUpperCase()}-${DateTime.now().millisecondsSinceEpoch}',
            'printer': {
              'type': 'network',
              'ip': ip,
              'port': printer.port ?? 9100,
            },
            'content': {'type': type, 'data': data},
          });
          return PrintOutcome.directSuccess;
        }
      });

      // Tiramos timeout SIEMPRE — antes USB se "tragaba" el timeout y
      // el flujo continuaba como si hubiera impreso, mostrando el
      // dialog de exito sin que saliera el ticket. Resultado: el
      // cajero cerraba la mesa sin imprimir. Ahora si vence, el caller
      // muestra el dialog de "Reintentar / Continuar sin imprimir".
      final outcome = await printFuture.timeout(
        outerTimeout,
        onTimeout: () => throw TimeoutException(
          isUsbPrinter
              ? 'La impresora USB no respondio en ${outerTimeout.inSeconds}s'
              : 'La impresora de red no respondio en ${outerTimeout.inSeconds}s',
        ),
      );

      // Follow-up amigable si tuvo que escalar al worker. El cajero ya
      // vio "Imprimiendo..."; ahora le explicamos sin alarmas que la
      // impresora directa no respondió pero el sistema se encarga.
      if (outcome == PrintOutcome.escalatedToCloud &&
          showSnackBar &&
          context.mounted) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showAppSnackBar(
          SnackBar(
            duration: const Duration(seconds: 4),
            content: Text(
              'La impresora "${printer.name}" no respondió. El sistema '
              'lo está intentando de otra forma — el ticket saldrá en '
              'unos segundos.',
            ),
            backgroundColor: const Color(0xFFF59E0B),
          ),
        );
      }

      // Marca la mesa como "precuenta impresa" → la vista de zonas la
      // pinta azul (TableStatus.pagando). Fire-and-forget: no rompe el
      // flujo si la DB no responde. Cubre tanto directSuccess como
      // escalatedToCloud — en ambos casos el cajero ya pidió la cuenta.
      // Realtime sobre table_sessions repinta sin invalidaciones extra.
      // Usamos `zonesRepo` capturado al inicio para evitar StateError
      // si el widget se disposo durante la impresion.
      if (type == 'precheck') {
        final sessionId = orderObj?.sessionId ?? '';
        if (sessionId.isNotEmpty) {
          unawaited(zonesRepo.markPrecheckPrinted(sessionId));
        }
      }

      // Slice B — fan-out de multi-copia para recibo (paralelo). Solo
      // se popula cuando type='invoice' y el business activó la setting.
      // Errores individuales no abortan: el primario ya salió OK.
      if (extraReceiptPrinters.isNotEmpty) {
        unawaited(
          _fanOutExtraReceiptPrinters(
            context,
            ref,
            type: type,
            data: data,
            orderObj: orderObj,
            orderItems: orderItems,
            payments: payments,
            tableName: tableName,
            waiterName: waiterName,
            extras: extraReceiptPrinters,
            preloadedFiscalDoc: preloadedFiscalDoc,
          ),
        );
      }
    } catch (e) {
      rethrow;
    }
  }

  /// Slice B helper: dispara prints paralelos a las impresoras `extras`
  /// (siempre desde `_handlePrintFlow` con `forcedPrinter` para evitar
  /// re-auto-resolución). Fire-and-forget: el primario ya tuvo éxito,
  /// las copias son best-effort.
  Future<void> _fanOutExtraReceiptPrinters(
    BuildContext context,
    WidgetRef ref, {
    required String type,
    required Map<String, dynamic> data,
    Order? orderObj,
    List<OrderItem>? orderItems,
    List<Payment>? payments,
    String? tableName,
    String? waiterName,
    required List<PrinterConfig> extras,
    FiscalDocument? preloadedFiscalDoc,
  }) async {
    final futures = extras.map((p) async {
      try {
        await _handlePrintFlow(
          context,
          ref,
          type,
          data,
          orderObj: orderObj,
          orderItems: orderItems,
          payments: payments,
          tableName: tableName,
          waiterName: waiterName,
          showSnackBar: false,
          forcedPrinter: p,
          preloadedFiscalDoc: preloadedFiscalDoc,
        );
        return null;
      } catch (e) {
        return '${p.name}: $e';
      }
    });
    final errors = (await Future.wait(
      futures,
    )).whereType<String>().toList(growable: false);
    if (errors.isNotEmpty && context.mounted) {
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          duration: const Duration(seconds: 4),
          backgroundColor: const Color(0xFFF59E0B),
          content: Text('Algunas copias no salieron:\n${errors.join('\n')}'),
        ),
      );
    }
  }

  /// Lo que se ofrece en el selector de comprobante: secuencias activas de
  /// VENTA, sin el papel cuando está su e-CF equivalente (en un negocio
  /// electrónico «Crédito Fiscal (01)» emitía B01). Espejo del trigger
  /// 20261118_0002, que además lo corrige en el servidor.
  List<FiscalNcfSequence> _offeredSequences(List<FiscalNcfSequence> all) {
    final active = all.where((s) => s.activo).toList(growable: false);
    final codes = [for (final s in active) s.ncfType];
    return active
        .where((s) => offeredSaleNcfType(s.ncfType, codes))
        .toList(growable: false);
  }

  String _getNcfLabel(String tipo) {
    switch (tipo) {
      case 'B01':
      case '01':
        return 'Crédito Fiscal';
      case 'B02':
      case '02':
        return 'Consumo';
      case 'B14':
      case '14':
        return 'Reg. Espec.';
      case 'B15':
      case '15':
        return 'Gubernamental';
      case 'E31':
      case '31':
        return 'Elect. Crédito Fiscal';
      case 'E32':
      case '32':
        return 'Elect. Consumidor';
      default:
        return tipo;
    }
  }

  String _normalizeFiscalType(String? raw) {
    final value = raw?.trim().toUpperCase() ?? '';
    if (value.isEmpty) return '';
    if (value.length >= 3 && (value.startsWith('B') || value.startsWith('E'))) {
      return value.substring(1);
    }
    return value;
  }

  bool _matchesFiscalSequenceType(FiscalNcfSequence sequence, String type) {
    final normalized = _normalizeFiscalType(type);
    if (normalized.isEmpty) return false;
    return sequence.activo &&
        (sequence.tipo.toUpperCase() == normalized ||
            sequence.ncfType.toUpperCase() == type.trim().toUpperCase());
  }

  String? _buildFiscalConfigError(CurrentOrderState orderState) {
    final activeSequences = orderState.fiscalSequences
        .where((sequence) => sequence.activo)
        .toList(growable: false);

    if (activeSequences.isEmpty) {
      final loadError = orderState.fiscalSequencesLoadError;
      if (loadError != null && loadError.isNotEmpty) {
        return 'No se pudieron cargar las secuencias fiscales: $loadError. Reintenta o revisa la conexión y permisos.';
      }
      return 'Este negocio no tiene secuencias fiscales activas configuradas. Revisa Ajustes > Fiscal antes de cobrar.';
    }

    final configuredType = _normalizeFiscalType(orderState.fiscalDefaultType);
    if (configuredType.isNotEmpty &&
        !activeSequences.any(
          (sequence) => _matchesFiscalSequenceType(sequence, configuredType),
        )) {
      return 'Este negocio esta configurado para ${_getNcfLabel(configuredType)} ($configuredType), pero no tiene una secuencia activa para ese tipo.';
    }

    final selectedType = _normalizeFiscalType(orderState.fiscalType);
    if (selectedType.isEmpty) {
      return 'No se pudo determinar el tipo de comprobante para este negocio.';
    }

    if (!activeSequences.any(
      (sequence) => _matchesFiscalSequenceType(sequence, selectedType),
    )) {
      return 'El tipo de comprobante seleccionado ${_getNcfLabel(selectedType)} ($selectedType) no tiene una secuencia activa configurada.';
    }

    return null;
  }

  /// Devuelve un Future que resuelve cuando el cajero decide
  /// definitivamente: imprimio con exito (Reintentar OK), o eligio
  /// "Continuar sin imprimir" para cerrar el flujo aceptando la
  /// perdida del ticket. Mientras el cajero siga reintentando, este
  /// Future NO resuelve — esto mantiene abierto el modal padre que lo
  /// awaitea (PaymentSplitDialog) y evita que la mesa se libere
  /// silenciosamente sin haber visto el ticket.
  Future<void> _showReimpresionDialog({
    required BuildContext context,
    required WidgetRef ref,
    required String type,
    required Map<String, dynamic> data,
    Order? orderObj,
    List<OrderItem>? orderItems,
    List<Payment>? payments,
    String? tableName,
    String? waiterName,
    required String errorMsg,
    VoidCallback? onFinish,
    VoidCallback? validatePrecheck,
  }) {
    final retryPrintLockKey = _printActionKey(
      type,
      orderId: orderObj?.id,
      checkId: data['checkId']?.toString(),
    );
    final completer = Completer<void>();

    void resolve() {
      if (!completer.isCompleted) completer.complete();
    }

    void open() {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => PopScope(
          // Bloqueamos Esc / back-button del SO. Si Flutter dejara
          // popear este dialog, el `completer` quedaria sin resolver
          // y el modal de pago padre — que esta awaiteando — se
          // quedaria con `isPrinting=true` para siempre. Las dos
          // unicas vias de salida deben ser los botones del dialog.
          canPop: false,
          child: Dialog(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            child: Container(
              width: 440,
              padding: const EdgeInsets.all(32.0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: const Color(0xFFFEE2E2),
                        width: 2,
                      ),
                    ),
                    child: const Icon(
                      Icons.print_disabled_rounded,
                      color: Color(0xFFEF4444),
                      size: 48,
                    ),
                  ),
                  const SizedBox(height: 24),
                  const Text(
                    'Fallo de Impresión',
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: _salesTextPrimary,
                      letterSpacing: -0.5,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'El pago se proceso pero no pudimos imprimir el ticket. Reintenta — si sigue fallando, puedes continuar sin imprimir, pero la mesa se liberara igual.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 15,
                      color: _salesTextSecondary,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 32),
                  Row(
                    children: [
                      Expanded(
                        child: TextButton(
                          onPressed: () {
                            Navigator.pop(ctx);
                            onFinish?.call();
                            resolve();
                          },
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: const Text(
                            'Continuar sin imprimir',
                            style: TextStyle(
                              color: _salesTextSecondary,
                              fontWeight: FontWeight.w600,
                              fontSize: 15,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: FilledButton(
                          onPressed: () async {
                            final now = DateTime.now().millisecondsSinceEpoch;
                            final ts = ref.read(
                              _salesActionLocksProvider,
                            )[retryPrintLockKey];
                            if (ts != null &&
                                now - ts < _kLockMaxAge.inMilliseconds) {
                              return;
                            }
                            Navigator.pop(ctx);
                            await _runLockedAction(
                              ref,
                              retryPrintLockKey,
                              () async {
                                try {
                                  await _handlePrintFlow(
                                    context,
                                    ref,
                                    type,
                                    data,
                                    orderObj: orderObj,
                                    orderItems: orderItems,
                                    payments: payments,
                                    tableName: tableName,
                                    waiterName: waiterName,
                                    showSnackBar: true,
                                    validatePrecheck: validatePrecheck,
                                  );
                                  onFinish?.call();
                                  resolve();
                                } catch (e) {
                                  if (!context.mounted) {
                                    resolve();
                                    return;
                                  }
                                  if (e is PrecheckChangedException) {
                                    ScaffoldMessenger.of(context).showAppSnackBar(
                                      SnackBar(content: Text(e.toString())),
                                    );
                                    resolve();
                                    return;
                                  }
                                  // Reabrir mismo dialog para otra
                                  // ronda. El completer NO resuelve
                                  // hasta que el cajero decida.
                                  open();
                                }
                              },
                            );
                          },
                          style: FilledButton.styleFrom(
                            backgroundColor: _salesTotalColor,
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            elevation: 0,
                          ),
                          child: const Text(
                            'Reintentar',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 16,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    open();
    return completer.future;
  }
}

class _BigCheckSelector extends StatelessWidget {
  final String label;
  final bool isSelected;
  final VoidCallback onTap;
  final double itemCount;
  final bool isGlobal;

  const _BigCheckSelector({
    required this.label,
    required this.isSelected,
    required this.onTap,
    this.itemCount = 0,
    this.isGlobal = false,
  });

  String _formatQty(double qty) {
    final normalized = double.parse(qty.toStringAsFixed(2));
    if ((normalized - normalized.roundToDouble()).abs() < 0.001) {
      return normalized.toStringAsFixed(0);
    }
    return normalized.toStringAsFixed(2);
  }

  @override
  Widget build(BuildContext context) {
    const primaryColor = Color(0xFFF97316);

    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 92,
        height: 82,
        padding: const EdgeInsets.all(7),
        decoration: BoxDecoration(
          color: isSelected ? primaryColor : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: isSelected
              ? null
              : Border.all(color: const Color(0xFFE5E7EB), width: 1.5),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: primaryColor.withValues(alpha: 0.4),
                    blurRadius: 8,
                    offset: const Offset(0, 4),
                  ),
                ]
              : null,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // Icons Row
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: isGlobal
                  ? [
                      _buildIconBox(isSelected),
                      const SizedBox(width: 4),
                      _buildIconBox(isSelected),
                      const SizedBox(width: 4),
                      _buildIconBox(isSelected),
                    ]
                  : [_buildIconBox(isSelected)],
            ),
            const SizedBox(height: 8),
            // Label
            Text(
              label,
              style: TextStyle(
                color: isSelected ? Colors.white : const Color(0xFF374151),
                fontWeight: FontWeight.bold,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 3),
            // Items Count
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  _formatQty(itemCount),
                  style: TextStyle(
                    color: isSelected
                        ? Colors.white.withValues(alpha: 0.9)
                        : const Color(0xFF6B7280),
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.shopping_cart_outlined,
                  size: 13,
                  color: isSelected
                      ? Colors.white.withValues(alpha: 0.9)
                      : const Color(0xFF6B7280),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildIconBox(bool isSelected) {
    return Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(
        color: isSelected
            ? Colors.white.withValues(alpha: 0.2)
            : const Color(0xFFFFF7ED), // Orange 50
        borderRadius: BorderRadius.circular(4),
        border: isSelected
            ? Border.all(color: Colors.white.withValues(alpha: 0.4), width: 1)
            : Border.all(color: const Color(0xFFFFEDD5), width: 1),
      ),
      child: Center(
        child: Text(
          '\$',
          style: TextStyle(
            color: isSelected ? Colors.white : const Color(0xFFF97316),
            fontSize: 9,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}

/// Pestañas de carritos de venta rápida simultáneos — SOLO retail.
/// Se monta sobre el ticket: una pestaña por venta abierta + botón "+" para
/// crear otra. Permite al cajero atender varios clientes a la vez.
class _RetailCartTabs extends ConsumerWidget {
  const _RetailCartTabs();

  static const Color _accent = Color(0xFFF97316); // primaryOrange

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cartsState = ref.watch(retailCartsProvider);
    final carts = cartsState.carts;
    if (carts.isEmpty) {
      return const SizedBox.shrink();
    }
    final notifier = ref.read(currentOrderProvider.notifier);

    return Container(
      decoration: const BoxDecoration(
        color: _salesSurface,
        border: Border(bottom: BorderSide(color: _salesDivider)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: MouseDragScroll(
              builder: (_, controller) => SingleChildScrollView(
              controller: controller,
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final cart in carts)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: _RetailCartChip(
                        label: cart.label,
                        selected: cart.slotId == cartsState.activeSlotId,
                        onTap: () => notifier.switchRetailCart(cart.slotId),
                        onClose: () => _confirmClose(context, ref, cart),
                      ),
                    ),
                ],
              ),
            ),
            ),
          ),
          const SizedBox(width: 4),
          Material(
            color: _accent.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(8),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => notifier.newRetailCart(),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.add_rounded, size: 18, color: _accent),
                    SizedBox(width: 4),
                    Text(
                      'Nueva',
                      style: TextStyle(
                        color: _accent,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmClose(
    BuildContext context,
    WidgetRef ref,
    RetailCart cart,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Cerrar venta'),
        content: Text(
          '¿Cerrar "${cart.label}"? Si tiene productos, se anularán.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red[700]),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Cerrar'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref
          .read(currentOrderProvider.notifier)
          .closeRetailCart(cart.slotId);
    }
  }
}

class _RetailCartChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onClose;

  const _RetailCartChip({
    required this.label,
    required this.selected,
    required this.onTap,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    const accent = _RetailCartTabs._accent;
    return Material(
      color: selected ? accent : const Color(0xFFF3F4F6),
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 120),
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selected ? Colors.white : const Color(0xFF32363F),
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: onClose,
                child: Icon(
                  Icons.close_rounded,
                  size: 15,
                  color: selected
                      ? Colors.white.withValues(alpha: 0.9)
                      : const Color(0xFF9E9E9E),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SalesToolsRail extends StatelessWidget {
  final VoidCallback onBack;

  /// Muestra el bloque OPCIONES. True para cuentas de mesa Y delivery;
  /// las acciones específicas de mesa (transferir/liberar) se controlan
  /// aparte con sus callbacks nullables.
  final bool showTableActions;

  /// Solo cuentas de mesa. Null = botón oculto (delivery no tiene mesa).
  final VoidCallback? onReleaseTable;
  final VoidCallback onVoidOrder;
  final VoidCallback onApplyDiscount;
  final VoidCallback onApplyCourtesy;

  /// Solo cuentas de mesa. Null = botón oculto (el RPC de transferencia
  /// requiere mesa origen).
  final VoidCallback? onTransferSession;

  /// Asignarle la mesa a otro mesero. Null cuando no aplica (no es mesa)
  /// o el operador no tiene `ventas.mesas.reasignar_mesero`.
  final VoidCallback? onReassignWaiter;
  final VoidCallback onMarkAllTakeout;

  /// Abono (saldo prepagado) de la mesa. Null = no es mesa o el usuario no
  /// tiene permiso.
  final VoidCallback? onTableDeposit;

  /// Cobrar la cuenta completa a crédito. Null = usuario sin permiso
  /// `creditos.vender` (mínimo supervisor) → el botón no se muestra.
  final VoidCallback? onChargeCredit;

  /// Ancho resuelto por [SalesSurfaceMetrics]: 64 dp por debajo de 1200 dp de
  /// pantalla, 88 por encima. A 64 los botones van sin etiqueta.
  final double width;

  const _SalesToolsRail({
    required this.onBack,
    required this.showTableActions,
    this.onReleaseTable,
    required this.onVoidOrder,
    required this.onApplyDiscount,
    required this.onApplyCourtesy,
    this.onTransferSession,
    this.onReassignWaiter,
    required this.onMarkAllTakeout,
    this.onChargeCredit,
    this.onTableDeposit,
    required this.width,
  });

  @override
  Widget build(BuildContext context) {
    final compact = width < AppBreakpoints.railFull;
    return Container(
      width: width,
      decoration: const BoxDecoration(
        color: _salesSurface,
        border: Border(right: BorderSide(color: _salesDivider)),
      ),
      child: CustomScrollView(
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Column(
              children: [
                const SizedBox(height: 16),
                _RailButton(
                  compact: compact,
                  icon: Icons.arrow_back_ios_new_rounded,
                  label: 'Regresar',
                  isPrimary: true,
                  onTap: onBack,
                ),
                const SizedBox(height: 16),
                const Divider(height: 1, color: _salesDivider),
                const SizedBox(height: 12),
                if (showTableActions) ...[
                  const Text(
                    'OPCIONES',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: _salesTextSecondary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (onTransferSession != null)
                    _RailButton(
                      compact: compact,
                      icon: Icons.swap_horiz_rounded,
                      label: 'Transferir\ncuenta',
                      onTap: onTransferSession!,
                    ),
                  if (onReassignWaiter != null)
                    _RailButton(
                      compact: compact,
                      icon: Icons.person_search_outlined,
                      label: 'Asignar a\notro mesero',
                      onTap: onReassignWaiter!,
                    ),
                  if (onReleaseTable != null)
                    _RailButton(
                      compact: compact,
                      icon: Icons.logout_rounded,
                      label: 'Liberar\nmesa',
                      onTap: onReleaseTable!,
                    ),
                  _RailButton(
                    compact: compact,
                    icon: Icons.block_rounded,
                    label: 'Anular\norden',
                    onTap: onVoidOrder,
                  ),
                  _RailButton(
                    compact: compact,
                    icon: Icons.percent_rounded,
                    label: 'Aplicar\ndescuento',
                    onTap: onApplyDiscount,
                  ),
                  _RailButton(
                    compact: compact,
                    icon: Icons.card_giftcard_rounded,
                    label: 'Cortesía\nproducto',
                    onTap: onApplyCourtesy,
                  ),
                  _RailButton(
                    compact: compact,
                    icon: Icons.takeout_dining_rounded,
                    label: 'Todo\npara llevar',
                    onTap: onMarkAllTakeout,
                  ),
                  if (onChargeCredit != null)
                    _RailButton(
                      compact: compact,
                      icon: Icons.request_quote_outlined,
                      label: 'Cobrar a\ncrédito',
                      onTap: onChargeCredit!,
                    ),
                  if (onTableDeposit != null)
                    _RailButton(
                      compact: compact,
                      icon: Icons.account_balance_wallet_outlined,
                      label: 'Abono\nmesa',
                      onTap: onTableDeposit!,
                    ),
                ],
                const Spacer(),
                const SizedBox(height: 16),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RailButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool isPrimary;

  /// Riel angosto (64 dp): solo icono, la etiqueta pasa al tooltip.
  final bool compact;

  const _RailButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.isPrimary = false,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = isPrimary ? _salesTotalColor : _salesTextPrimary;
    final bg = isPrimary
        ? _salesTotalColor.withValues(alpha: 0.12)
        : _salesSurface;

    final button = InkWell(
      onTap: _singleTap(onTap),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: compact ? 52 : 72,
        margin: const EdgeInsets.symmetric(vertical: 6),
        // 12 en compacto para que el lado menor del objetivo táctil llegue a
        // 44 dp sin la etiqueta (criterio de aceptación 7).
        padding: EdgeInsets.symmetric(vertical: compact ? 12 : 10),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 20),
            if (!compact) ...[
              const SizedBox(height: 6),
              Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11,
                  color: color,
                  fontWeight: isPrimary ? FontWeight.w700 : FontWeight.w500,
                  height: 1.1,
                ),
              ),
            ],
          ],
        ),
      ),
    );

    // Sin etiqueta visible, el nombre tiene que seguir siendo alcanzable:
    // tooltip en escritorio y pulsación larga en la tablet.
    return compact
        ? Tooltip(message: label.replaceAll('\n', ' '), child: button)
        : button;
  }
}

/// Gate de fee de delivery propio: presets + monto libre (≥ mínimo) +
/// opción de delivery gratis (devuelve 0, exenta del mínimo/obligatorio).
/// Devuelve el monto elegido o `null` si el cajero cancela.
Future<double?> _promptDeliveryFee(
  BuildContext context, {
  required List<double> presets,
  required double min,
  required bool required,
  required double currentFee,
  required String Function(num) formatAmount,
}) {
  return showDialog<double>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _DeliveryFeeDialog(
      presets: presets,
      min: min,
      isRequired: required,
      currentFee: currentFee,
      formatAmount: formatAmount,
    ),
  );
}

class _DeliveryFeeDialog extends StatefulWidget {
  final List<double> presets;
  final double min;
  final bool isRequired;
  final double currentFee;
  final String Function(num) formatAmount;

  const _DeliveryFeeDialog({
    required this.presets,
    required this.min,
    required this.isRequired,
    required this.currentFee,
    required this.formatAmount,
  });

  @override
  State<_DeliveryFeeDialog> createState() => _DeliveryFeeDialogState();
}

class _DeliveryFeeDialogState extends State<_DeliveryFeeDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: widget.currentFee > 0 ? widget.currentFee.toStringAsFixed(2) : '',
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  double? get _amount {
    final raw = _controller.text.trim().replaceAll(',', '.');
    if (raw.isEmpty) return null;
    return double.tryParse(raw);
  }

  bool get _isValid {
    final a = _amount;
    if (a == null) return false;
    // 0 escrito a mano = delivery gratis: válido siempre, igual que el
    // botón "Gratis" (el mínimo/obligatorio solo aplican a montos > 0).
    if (a == 0) return true;
    if (a < 0) return false;
    return a >= widget.min;
  }

  @override
  Widget build(BuildContext context) {
    final amount = _amount;
    // 0 = gratis, no cuenta como "debajo del mínimo".
    final belowMin = amount != null && amount > 0 && amount < widget.min;
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const Row(
        children: [
          Icon(Icons.delivery_dining, color: Color(0xFFF97316)),
          SizedBox(width: 10),
          Expanded(child: Text('Monto del delivery')),
        ],
      ),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Cargo de envío (exento de impuestos). Elige un monto, '
              'escríbelo o márcalo gratis.',
              style: TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                // Delivery gratis: confirma 0 directo, sin pasar por el
                // mínimo ni por el flag de obligatorio (el gate solo exige
                // una decisión explícita, no un monto > 0).
                OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).pop(0.0),
                  icon: const Icon(Icons.money_off, size: 18),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF16A34A),
                  ),
                  label: const Text('Gratis'),
                ),
                for (final preset in widget.presets)
                  OutlinedButton(
                    onPressed: () => setState(() {
                      _controller.text = preset == preset.roundToDouble()
                          ? preset.toStringAsFixed(0)
                          : preset.toStringAsFixed(2);
                    }),
                    child: Text(widget.formatAmount(preset)),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _controller,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Monto del delivery',
                prefixIcon: const Icon(Icons.attach_money),
                border: const OutlineInputBorder(),
                errorText: belowMin
                    ? 'Mínimo ${widget.formatAmount(widget.min)}'
                    : null,
              ),
            ),
            if (widget.min > 0 && !belowMin) ...[
              const SizedBox(height: 8),
              Text(
                'Mínimo: ${widget.formatAmount(widget.min)}',
                style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _isValid ? () => Navigator.of(context).pop(_amount) : null,
          child: const Text('Confirmar'),
        ),
      ],
    );
  }
}

/// Abre el modal de impuestos de la orden y aplica el resultado.
///
/// El modal se abre en solo-lectura cuando la orden ya no admite cambios
/// (cobrada, o con comprobante fiscal emitido). Se prefiere eso a esconder el
/// botón: el cajero igual quiere VER qué impuestos se cobraron.
Future<void> _editOrderTaxes(
  BuildContext context,
  WidgetRef ref,
  double subtotal,
) async {
  final vm = ref.read(currentOrderProvider.notifier);
  final messenger = ScaffoldMessenger.of(context);

  // Estado real de la BD: se lee acá y no en cada carga de orden para no
  // gastarle un round-trip a la apertura de mesa, que es el camino caliente.
  await vm.loadExcludedTaxes();
  if (!context.mounted) return;

  final orderState = ref.read(currentOrderProvider);
  final order = orderState.order;
  final isPaid =
      order == null ||
      const {'paid', 'void', 'cancelled'}.contains(order.status);
  final isOffline = orderState.isOfflineMode;

  final result = await showOrderTaxesDialog(
    context: context,
    taxes: vm.availableTaxesForOrigin(),
    excludedTaxIds: orderState.excludedTaxIds,
    subtotal: subtotal,
    currency: currentBusinessCurrencyOrFallback(ref).formatter,
    readOnly: isPaid || isOffline,
    readOnlyReason: isOffline
        ? 'Los impuestos se recalculan en el servidor: hace falta conexión '
              'para cambiarlos.'
        : 'La orden ya está cerrada; sus impuestos no se pueden cambiar.',
  );
  if (result == null) return;
  if (setEquals(result, orderState.excludedTaxIds)) return;

  final error = await vm.setExcludedTaxes(result);
  messenger.showAppSnackBar(
    SnackBar(
      content: Text(error ?? 'Impuestos actualizados.'),
      backgroundColor: error == null ? null : Colors.red.shade700,
    ),
  );
}

/// Bloque de impuestos del resumen del carrito, clicable para abrir el modal
/// que decide cuáles se cobran en esta orden.
///
/// Cuando [entries] está vacío puede ser por dos motivos distintos: el negocio
/// no tiene impuestos, o el cajero los quitó todos. En ambos casos hay que
/// renderizar la fila igual — si desaparece, el cajero pierde el único punto
/// de entrada para volver a activarlos.
class _TaxSummaryBlock extends StatelessWidget {
  const _TaxSummaryBlock({
    required this.entries,
    required this.currency,
    required this.subtotal,
    required this.onTap,
  });

  final List<({String label, double amount})> entries;
  final NumberFormat currency;
  final double subtotal;

  /// Null = la orden no admite quitar impuestos (todos sus productos son de
  /// impuesto inclusivo). El bloque sigue mostrando el desglose, pero sin
  /// InkWell: nada de un tap que abre un modal donde no hay nada que hacer.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          children: [
            if (entries.isEmpty)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Text(
                        'Impuestos',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: _salesTextPrimary,
                        ),
                      ),
                      // El icono solo aparece si de verdad se puede editar.
                      if (onTap != null) ...[
                        const SizedBox(width: 6),
                        const Icon(
                          Icons.tune,
                          size: 14,
                          color: _salesTextSecondary,
                        ),
                      ],
                    ],
                  ),
                  const Text(
                    'Ninguno',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: _salesTextSecondary,
                    ),
                  ),
                ],
              )
            else
              for (var i = 0; i < entries.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              entries[i].label,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: _salesTextPrimary,
                              ),
                            ),
                          ),
                          // El lápiz va solo en la primera línea: marca el
                          // grupo como editable sin repetir el icono N veces.
                          // Y solo si la orden admite quitar impuestos.
                          if (i == 0 && onTap != null) ...[
                            const SizedBox(width: 6),
                            const Icon(
                              Icons.tune,
                              size: 14,
                              color: _salesTextSecondary,
                            ),
                          ],
                        ],
                      ),
                    ),
                    Text(
                      currency.format(entries[i].amount),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: _salesTextPrimary,
                      ),
                    ),
                  ],
                ),
              ],
          ],
        ),
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  final String label;
  final String value;
  final Color? valueColor;
  final FontWeight? valueWeight;

  const _SummaryRow({
    required this.label,
    required this.value,
    this.valueColor,
    this.valueWeight,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: _salesTextPrimary,
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: 16,
            fontWeight: valueWeight ?? FontWeight.w600,
            color: valueColor ?? _salesTextPrimary,
          ),
        ),
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String label;
  final Color color;

  const _SectionLabel({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        color: color,
        letterSpacing: 0.3,
      ),
    );
  }
}

class _CartLineItem extends ConsumerWidget {
  final OrderItem item;
  final bool isDraft;
  final VoidCallback? onDelete;
  final VoidCallback? onTap;

  const _CartLineItem({
    required this.item,
    required this.isDraft,
    required this.onDelete,
    this.onTap,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = item.productName;
    final qty = item.quantity.toStringAsFixed(1);
    final currentOrder = ref.watch(currentOrderProvider.select((s) => s.order));
    final totalItem = _uiItemDisplayAmount(currentOrder, item);

    return Tooltip(
      // Tooltip de auditoría: solo hover de mouse (~1s). triggerMode manual
      // desactiva long-press default; el hover lo maneja MouseRegion aparte.
      waitDuration: const Duration(seconds: 1),
      triggerMode: TooltipTriggerMode.manual,
      richMessage: _buildAuditTooltipSpan(currentOrder?.origin),
      preferBelow: false,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF2C2C2C).withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(8),
      ),
      textStyle: const TextStyle(
        color: Colors.white,
        fontSize: 12,
        height: 1.45,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          hoverColor: Colors.black.withValues(alpha: 0.04),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isDraft && onDelete != null)
                  SizedBox(
                    width: 36,
                    child: IconButton(
                      onPressed: onDelete,
                      icon: const Icon(
                        Icons.close,
                        color: Color(0xFFEF4444),
                        size: 18,
                      ),
                      splashRadius: 16,
                    ),
                  )
                else
                  const SizedBox(width: 36),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    qty,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      color: _salesTextPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                if (!isDraft)
                  const Padding(
                    padding: EdgeInsets.only(right: 6, top: 2),
                    child: Icon(
                      Icons.check_circle,
                      size: 16,
                      color: Color(0xFF22C55E),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Container(
                    width: 22,
                    height: 22,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xFFE6F0FF),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Text(
                      'P',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF3B82F6),
                      ),
                    ),
                  ),
                ),
                if (item.isTakeout) ...[
                  const SizedBox(width: 6),
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Container(
                      width: 22,
                      height: 22,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF3E8),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Icon(
                        Icons.shopping_bag_outlined,
                        size: 13,
                        color: Color(0xFFF97316),
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          color: _salesTextPrimary,
                        ),
                      ),
                      // Extras/modificadores en una línea compacta y sutil bajo
                      // el nombre: así se distingue de un vistazo un producto con
                      // extra de uno sin extra, sin saturar la lista con chips.
                      // El dato ya viene en item.modifiers (bundle). El detalle
                      // completo (precios/editar) sigue al hacer clic.
                      if (item.modifiers.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            item.modifiers
                                .map(_formatModifierLabel)
                                .join(' · '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              height: 1.25,
                              color: _salesTextSecondary,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    currentBusinessCurrencyOrFallback(
                      ref,
                    ).formatAmount(totalItem),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: _salesTotalColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Etiqueta compacta de un modificador para la línea del carrito. Prefija la
  /// cantidad solo cuando es >1 (los extras normales son x1), p. ej. "Queso" o
  /// "2× Tocineta".
  String _formatModifierLabel(OrderItemModifier m) {
    final name = m.name.trim();
    if (m.qty > 1) {
      final qtyStr = m.qty == m.qty.roundToDouble()
          ? m.qty.toStringAsFixed(0)
          : m.qty.toStringAsFixed(1);
      return '$qtyStr× $name';
    }
    return name;
  }

  /// Tooltip de auditoría que aparece al pasar el mouse sobre el item:
  /// nombre del producto, fecha/hora exacta de cuando se agregó, mozo
  /// que lo metió, notas si hay, y origen de la orden + estado de
  /// impresión ("IMPR. SI" si pasó de draft a sent, "IMPR. NO" si sigue
  /// en draft).
  InlineSpan _buildAuditTooltipSpan(String? orderOrigin) {
    final dateFmt = DateFormat('dd-MM-yyyy HH:mm');
    final fechaHora = dateFmt.format(item.createdAt.toLocal());
    final mozo = item.createdByEmployeeName ?? 'Sin asignar';
    final notes = cleanOrderItemNote(item.notes);
    final origen = (orderOrigin == null || orderOrigin.isEmpty)
        ? '—'
        : orderOrigin;
    final impreso = item.status == 'draft' ? 'NO' : 'SI';

    const labelStyle = TextStyle(color: Color(0xFFCBD5E1), fontSize: 12);
    const valueStyle = TextStyle(color: Colors.white, fontSize: 12);

    return TextSpan(
      style: const TextStyle(color: Colors.white, fontSize: 12, height: 1.5),
      children: [
        TextSpan(
          text: '${item.productName}\n',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
        const TextSpan(text: 'Agregado: ', style: labelStyle),
        TextSpan(text: '$fechaHora\n', style: valueStyle),
        const TextSpan(text: 'Mozo: ', style: labelStyle),
        TextSpan(text: '$mozo\n', style: valueStyle),
        if (notes.isNotEmpty) ...[
          const TextSpan(text: 'Notas: ', style: labelStyle),
          TextSpan(text: '$notes\n', style: valueStyle),
        ],
        const TextSpan(text: 'Origen: ', style: labelStyle),
        TextSpan(text: '$origen · IMPR. $impreso', style: valueStyle),
      ],
    );
  }
}

class _ActionButton extends StatelessWidget {
  final String label;
  final Color background;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final IconData icon;

  const _ActionButton({
    required this.label,
    required this.background,
    required this.onPressed,
    required this.icon,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      // PRD 6 § 4.5 — primary touch target.
      constraints: const BoxConstraints(minHeight: TouchTargets.primary),
      child: ElevatedButton(
        onPressed: _singleTap(onPressed),
        onLongPress: onLongPress,
        style:
            ElevatedButton.styleFrom(
              backgroundColor: background,
              disabledBackgroundColor: background.withValues(alpha: 0.35),
              elevation: 0,
              padding: const EdgeInsets.symmetric(
                horizontal: Insets.md,
                vertical: Insets.sm,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(_salesRadiusButton),
              ),
            ).copyWith(
              overlayColor: WidgetStateProperty.all(
                Colors.white.withValues(alpha: 0.08),
              ),
            ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 20, color: Colors.white),
            const SizedBox(width: Insets.sm),
            Flexible(
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: FontSizes.body,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                  height: 1.1,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SecondaryActionButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final IconData icon;

  const _SecondaryActionButton({
    required this.label,
    required this.onPressed,
    required this.icon,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      // PRD 6 § 4.5 — primary touch target (mismo que _ActionButton para
      // mantener altura visual consistente al alinearse en una Row).
      constraints: const BoxConstraints(minHeight: TouchTargets.primary),
      child: OutlinedButton(
        onPressed: _singleTap(onPressed),
        onLongPress: onLongPress,
        style: OutlinedButton.styleFrom(
          backgroundColor: onPressed == null
              ? _salesTabActiveBg.withValues(alpha: 0.45)
              : _salesTabActiveBg,
          side: BorderSide(
            color: onPressed == null
                ? _salesDivider.withValues(alpha: 0.55)
                : _salesDivider,
          ),
          disabledForegroundColor: _salesTextPrimary.withValues(alpha: 0.45),
          padding: const EdgeInsets.symmetric(
            horizontal: Insets.md,
            vertical: Insets.sm,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(_salesRadiusButton),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 18,
              color: onPressed == null
                  ? _salesTextPrimary.withValues(alpha: 0.45)
                  : _salesTextPrimary,
            ),
            const SizedBox(width: Insets.sm),
            Flexible(
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: FontSizes.body,
                  fontWeight: FontWeight.w700,
                  color: onPressed == null
                      ? _salesTextPrimary.withValues(alpha: 0.45)
                      : _salesTextPrimary,
                  height: 1.1,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Pre-Cuenta Dialog
// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// Selector de impresora
// ---------------------------------------------------------------------------

class _SentLineItem extends ConsumerWidget {
  final String name;
  final double qty;
  final double total;
  final bool isTakeout;
  final VoidCallback? onTap;

  /// Item de referencia para el tooltip de auditoría. Como un grupo
  /// puede tener varios items con distintos meseros/timestamps, usamos
  /// el primero del grupo y la etiqueta del tooltip aclara "Primero
  /// agregado" si hay más de uno.
  final OrderItem? auditItem;
  final String? orderOrigin;
  final int groupSize;

  const _SentLineItem({
    required this.name,
    required this.qty,
    required this.total,
    required this.isTakeout,
    this.onTap,
    this.auditItem,
    this.orderOrigin,
    this.groupSize = 1,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currency = currentBusinessCurrencyOrFallback(ref);
    final inkWell = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Row(
          children: [
            // Cantidad
            // Cantidad: Centrada en 52px y más compacta
            SizedBox(
              width: 52,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: _salesDivider),
                  ),
                  child: Text(
                    qty.toStringAsFixed(qty % 1 == 0 ? 0 : 1),
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                      color: _salesTextPrimary,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            // Iconos de estado
            const Icon(Icons.check_circle, size: 18, color: Color(0xFF22C55E)),
            const SizedBox(width: 6),
            Container(
              width: 24,
              height: 24,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: const Color(0xFFE6F0FF),
                borderRadius: BorderRadius.circular(7),
              ),
              child: const Text(
                'P',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF3B82F6),
                ),
              ),
            ),
            if (isTakeout) ...[
              const SizedBox(width: 6),
              Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF3E8),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: const Icon(
                  Icons.shopping_bag_outlined,
                  size: 14,
                  color: Color(0xFFF97316),
                ),
              ),
            ],
            // Premio de la tarjeta de sellos (esta fila nunca se agrupa).
            if (hasLoyaltyReward(auditItem?.notes)) ...[
              const SizedBox(width: 6),
              Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFFE8F8EE),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: const Icon(
                  Icons.card_giftcard_rounded,
                  size: 14,
                  color: Color(0xFF16A34A),
                ),
              ),
            ],
            const SizedBox(width: 10),
            // Nombre
            Expanded(
              child: Text(
                name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: _salesTextPrimary,
                ),
              ),
            ),
            const SizedBox(width: 10),
            // Precio
            Text(
              currency.formatAmount(total),
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: _salesTotalColor,
              ),
            ),
          ],
        ),
      ),
    );

    final audit = auditItem;
    if (audit == null) return inkWell;

    return Tooltip(
      // Mismo patrón que `_CartLineItem`: solo hover (~1s), sin long-press.
      waitDuration: const Duration(seconds: 1),
      triggerMode: TooltipTriggerMode.manual,
      richMessage: _buildAuditTooltipSpan(audit, orderOrigin, groupSize),
      preferBelow: false,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF2C2C2C).withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(8),
      ),
      textStyle: const TextStyle(
        color: Colors.white,
        fontSize: 12,
        height: 1.45,
      ),
      child: inkWell,
    );
  }

  /// Tooltip de auditoría para items YA enviados a cocina.
  /// Diferencia con `_CartLineItem`:
  ///   - Si el grupo agrupa varios `order_items` con el mismo producto
  ///     (`groupSize > 1`), aclara "Primero agregado" en vez de
  ///     "Agregado" — porque los timestamps/mozos del resto del grupo
  ///     no se muestran.
  ///   - "IMPR." siempre es "SI" — por definición los items en este
  ///     widget ya salieron de draft.
  InlineSpan _buildAuditTooltipSpan(
    OrderItem item,
    String? orderOrigin,
    int groupSize,
  ) {
    final dateFmt = DateFormat('dd-MM-yyyy HH:mm');
    final fechaHora = dateFmt.format(item.createdAt.toLocal());
    final mozo = item.createdByEmployeeName ?? 'Sin asignar';
    final notes = cleanOrderItemNote(item.notes);
    final origen = (orderOrigin == null || orderOrigin.isEmpty)
        ? '—'
        : orderOrigin;
    final fechaLabel = groupSize > 1 ? 'Primero agregado: ' : 'Agregado: ';

    const labelStyle = TextStyle(color: Color(0xFFCBD5E1), fontSize: 12);
    const valueStyle = TextStyle(color: Colors.white, fontSize: 12);

    return TextSpan(
      style: const TextStyle(color: Colors.white, fontSize: 12, height: 1.5),
      children: [
        TextSpan(
          text: '${item.productName}\n',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
        TextSpan(text: fechaLabel, style: labelStyle),
        TextSpan(text: '$fechaHora\n', style: valueStyle),
        const TextSpan(text: 'Mozo: ', style: labelStyle),
        TextSpan(text: '$mozo\n', style: valueStyle),
        if (notes.isNotEmpty) ...[
          const TextSpan(text: 'Notas: ', style: labelStyle),
          TextSpan(text: '$notes\n', style: valueStyle),
        ],
        const TextSpan(text: 'Origen: ', style: labelStyle),
        TextSpan(text: '$origen · IMPR. SI', style: valueStyle),
      ],
    );
  }
}

class _OrderSyncStatusChip extends ConsumerWidget {
  final CurrentOrderState orderState;

  const _OrderSyncStatusChip({required this.orderState});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final Color color = orderState.isOfflineMode
        ? const Color(0xFFF59E0B)
        : orderState.syncInFlight
        ? const Color(0xFF2563EB)
        : const Color(0xFF10B981);
    final IconData icon = orderState.isOfflineMode
        ? Icons.cloud_off_rounded
        : orderState.syncInFlight
        ? Icons.sync
        : Icons.cloud_done_rounded;
    final String text = orderState.isOfflineMode
        ? 'Offline'
        : orderState.syncInFlight
        ? 'Sincronizando'
        : orderState.pendingOfflineActions > 0
        ? 'Pendiente sync'
        : 'Al día';

    final lastSyncLabel = orderState.lastSyncAt == null
        ? null
        : '${orderState.lastSyncAt!.hour.toString().padLeft(2, '0')}:${orderState.lastSyncAt!.minute.toString().padLeft(2, '0')}';

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: color.withValues(alpha: 0.30)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: color),
              const SizedBox(width: 6),
              Text(
                orderState.pendingOfflineActions > 0
                    ? '$text • ${orderState.pendingOfflineActions}'
                    : text,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
              if (lastSyncLabel != null) ...[
                const SizedBox(width: 6),
                Text(
                  '• $lastSyncLabel',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: color.withValues(alpha: 0.9),
                  ),
                ),
              ],
            ],
          ),
        ),
        OutlinedButton.icon(
          onPressed: orderState.syncInFlight
              ? null
              : () async {
                  await ref
                      .read(currentOrderProvider.notifier)
                      .syncPendingOfflineActions(force: true);
                },
          icon: const Icon(Icons.sync_rounded, size: 15),
          label: const Text('Sync'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          ),
        ),
      ],
    );
  }
}

class _GroupedSentItem {
  final String name;
  final double qty;
  final double total;
  final bool isTakeout;
  final List<OrderItem> items;

  const _GroupedSentItem({
    required this.name,
    required this.qty,
    required this.total,
    required this.isTakeout,
    required this.items,
  });

  _GroupedSentItem copyWith({
    String? name,
    double? qty,
    double? total,
    bool? isTakeout,
    List<OrderItem>? items,
  }) {
    return _GroupedSentItem(
      name: name ?? this.name,
      qty: qty ?? this.qty,
      total: total ?? this.total,
      isTakeout: isTakeout ?? this.isTakeout,
      items: items ?? this.items,
    );
  }
}

// -----------------------------------------------------------------------------
// 3. CATALOG AREA
// -----------------------------------------------------------------------------
class _CatalogArea extends ConsumerStatefulWidget {
  final OrderOrigin origin;
  final String tableCode;
  final Function(dynamic) onProductTap;

  /// Geometría resuelta del módulo. De aquí sale el padding lateral que hace
  /// que el mosaico mida lo mismo en las dos orientaciones.
  final SalesSurfaceMetrics surface;

  const _CatalogArea({
    required this.origin,
    required this.tableCode,
    required this.onProductTap,
    required this.surface,
  });

  @override
  ConsumerState<_CatalogArea> createState() => _CatalogAreaState();
}

class _CatalogAreaState extends ConsumerState<_CatalogArea>
    with TickerProviderStateMixin {
  late TabController _mainTabController;
  final TextEditingController _searchController = TextEditingController();
  String? _activeCategoryId;

  @override
  void initState() {
    super.initState();
    // Tabs: Categorias, Menu, Ofertas, Favoritos
    _mainTabController = TabController(length: 4, vsync: this);
    _mainTabController.addListener(_handleTabChange);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(menuBrowserVmProvider.notifier).loadAll();
    });
  }

  void _handleTabChange() {
    if (_mainTabController.indexIsChanging) return;

    final menuState = ref.read(menuBrowserVmProvider);
    final notifier = ref.read(menuBrowserVmProvider.notifier);
    final selectedCategoryId = menuState.selectedCategoryId;
    final searchText = _searchController.text.trim();
    switch (_mainTabController.index) {
      case 0:
        if (menuState.categories.isEmpty) {
          notifier.loadAll();
        }
        break;
      case 1:
        if (searchText.isNotEmpty) {
          if (menuState.productsMode != MenuProductsMode.search ||
              menuState.search != searchText ||
              menuState.products.isEmpty) {
            notifier.searchProducts(searchText);
          }
        } else {
          if (selectedCategoryId != null && selectedCategoryId.isNotEmpty) {
            if (menuState.productsMode != MenuProductsMode.category ||
                menuState.loadedCategoryId != selectedCategoryId ||
                menuState.products.isEmpty) {
              notifier.loadProductsByCategory(selectedCategoryId);
            }
          } else {
            if (menuState.productsMode != MenuProductsMode.all ||
                menuState.products.isEmpty) {
              notifier.loadAllProducts();
            }
          }
        }
        break;
      case 2:
        if (menuState.productsMode != MenuProductsMode.offers ||
            menuState.products.isEmpty) {
          notifier.loadOffers();
        }
        break;
      case 3:
        if (menuState.productsMode != MenuProductsMode.favorites ||
            menuState.products.isEmpty) {
          notifier.loadFavoriteProducts();
        }
        break;
    }
  }

  @override
  void dispose() {
    _mainTabController.removeListener(_handleTabChange);
    _mainTabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isCompact = ResponsiveHelper.isMobile(context);
    final hPad = isCompact ? 12.0 : 24.0;
    // El scope baja por el árbol hasta los grids, que son widgets aparte:
    // así el padding lateral y el mosaico salen del mismo cálculo que los
    // tests de aceptación, sin pasar el dato por tres constructores.
    return SalesSurfaceScope(
      metrics: widget.surface,
      child: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(hPad, isCompact ? 12 : 24, hPad, 0),
            child: Row(
              children: [
                Expanded(
                  child: _SearchField(
                    controller: _searchController,
                    onChanged: (value) {
                      final menuState = ref.read(menuBrowserVmProvider);
                      final notifier = ref.read(menuBrowserVmProvider.notifier);
                      if (value.trim().isEmpty) {
                        if (_mainTabController.index == 3) {
                          if (menuState.productsMode !=
                                  MenuProductsMode.favorites ||
                              menuState.products.isEmpty) {
                            notifier.loadFavoriteProducts();
                          }
                        } else if (_mainTabController.index == 2) {
                          if (menuState.productsMode !=
                                  MenuProductsMode.offers ||
                              menuState.products.isEmpty) {
                            notifier.loadOffers();
                          }
                        } else if (_mainTabController.index == 0) {
                          if (menuState.categories.isEmpty) {
                            notifier.loadAll();
                          }
                        } else {
                          final selectedCategoryId =
                              menuState.selectedCategoryId;
                          if (selectedCategoryId != null &&
                              selectedCategoryId.isNotEmpty) {
                            if (menuState.productsMode !=
                                    MenuProductsMode.category ||
                                menuState.loadedCategoryId !=
                                    selectedCategoryId ||
                                menuState.products.isEmpty) {
                              notifier.loadProductsByCategory(
                                selectedCategoryId,
                              );
                            }
                          } else {
                            if (menuState.productsMode !=
                                    MenuProductsMode.all ||
                                menuState.products.isEmpty) {
                              notifier.loadAllProducts();
                            }
                          }
                        }
                        return;
                      }

                      final q = value.trim();
                      if (menuState.productsMode != MenuProductsMode.search ||
                          menuState.search != q) {
                        notifier.searchProducts(q);
                      }
                      if (_mainTabController.index != 1) {
                        _mainTabController.animateTo(1);
                      }
                    },
                  ),
                ),
                // Controles de captura rápida. Van pegados a la búsqueda porque
                // el multiplicador se toca JUSTO antes del producto y el pulgar
                // ya está arriba; mandarlos al menú de opciones los mataría.
                SizedBox(width: isCompact ? 4 : 8),
                CatalogViewToggle(compact: isCompact),
                QuantityMultiplierButton(compact: isCompact),
                if (!isCompact) ...[
                  const SizedBox(width: 12),
                  const SalesZoomControl(),
                ],
              ],
            ),
          ),
          SizedBox(height: isCompact ? 8 : 12),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: hPad),
            child: _SegmentedTabs(
              controller: _mainTabController,
              labels: const ['Categorias', 'Menu', 'Ofertas', 'Favoritos'],
            ),
          ),
          SizedBox(height: isCompact ? 10 : 16),
          Expanded(
            child: Container(
              color: _salesSurface,
              child: TabBarView(
                controller: _mainTabController,
                children: [
                  // 1. Grid Categorias
                  _CategoriesPane(
                    activeCategoryId: _activeCategoryId,
                    onCategoryTap: (catId) {
                      setState(() => _activeCategoryId = catId);
                      ref
                          .read(menuBrowserVmProvider.notifier)
                          .loadProductsByCategory(catId);
                    },
                    onBackToCategories: () {
                      setState(() => _activeCategoryId = null);
                    },
                    onProductTap: widget.onProductTap,
                  ),
                  // 2. Grid Productos
                  _ProductsGrid(onProductTap: widget.onProductTap),
                  // 3. Ofertas vendibles
                  _ProductsGrid(
                    onProductTap: widget.onProductTap,
                    emptyText:
                        'No tienes ofertas activas para vender.\n'
                        'Crea una en Ajustes → Ofertas y Combos (auto-aplicar).',
                  ),
                  // 4. Favoritos
                  _ProductsGrid(
                    onProductTap: widget.onProductTap,
                    emptyText: 'Todavía no hay productos frecuentes',
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AssignCustomerDialog extends ConsumerStatefulWidget {
  const _AssignCustomerDialog();

  @override
  ConsumerState<_AssignCustomerDialog> createState() =>
      _AssignCustomerDialogState();
}

class _AssignCustomerDialogState extends ConsumerState<_AssignCustomerDialog> {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _customersScrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(customersViewModelProvider).init();
    });
  }

  @override
  void dispose() {
    _customersScrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _openCreateCustomerFlow() async {
    final created = await showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _CreateCustomerDialog(),
    );

    if (!mounted || created == null) return;
    Navigator.of(context).pop(created);
  }

  @override
  Widget build(BuildContext context) {
    final vm = ref.watch(customersViewModelProvider);
    final media = MediaQuery.of(context);
    final dialogWidth = media.size.width < 980 ? media.size.width - 32 : 920.0;
    final dialogHeight = media.size.height < 760
        ? media.size.height - 32
        : 680.0;

    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: SizedBox(
        width: dialogWidth,
        height: dialogHeight,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _salesTabActiveBg,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: const Icon(
                      Icons.person_search_rounded,
                      color: _salesTotalColor,
                    ),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Cliente de la venta',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            color: _salesTextPrimary,
                          ),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'Busca y asigna un cliente. Si no existe, créalo con el botón + sin salir del flujo.',
                          style: TextStyle(
                            fontSize: 13,
                            color: _salesTextSecondary,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: _salesSurface,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: _salesDivider),
                    boxShadow: _salesSoftShadow,
                  ),
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Clientes guardados',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                      color: _salesTextPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  const Text(
                                    'Vista limpia para ventas rápidas: buscador, lista y alta en un paso.',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: _salesTextSecondary,
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                  TextField(
                                    controller: _searchController,
                                    onChanged: (value) => ref
                                        .read(customersViewModelProvider)
                                        .search(value),
                                    decoration: InputDecoration(
                                      hintText:
                                          'Buscar por nombre, teléfono o correo',
                                      prefixIcon: const Icon(Icons.search),
                                      filled: true,
                                      fillColor: _salesSurface,
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(
                                          _salesRadiusField,
                                        ),
                                        borderSide: const BorderSide(
                                          color: _salesDivider,
                                        ),
                                      ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(
                                          _salesRadiusField,
                                        ),
                                        borderSide: const BorderSide(
                                          color: _salesDivider,
                                        ),
                                      ),
                                      focusedBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(
                                          _salesRadiusField,
                                        ),
                                        borderSide: const BorderSide(
                                          color: _salesTotalColor,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 16),
                            // Alta de ficha desde la mesa: mismo permiso que
                            // en la pantalla de Clientes. Sin él, el mesero
                            // solo puede buscar y asignar uno existente.
                            if (operatorHasPermission(
                              ref,
                              'clientes.crear_editar',
                            ))
                              Tooltip(
                                message: 'Crear cliente',
                                child: SizedBox(
                                  width: 54,
                                  height: 54,
                                  child: FilledButton(
                                    onPressed: _openCreateCustomerFlow,
                                    style: FilledButton.styleFrom(
                                      backgroundColor: _salesTotalColor,
                                      foregroundColor: Colors.white,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(18),
                                      ),
                                      padding: EdgeInsets.zero,
                                    ),
                                    child: const Icon(
                                      Icons.add_rounded,
                                      size: 28,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const Divider(height: 1, color: _salesDivider),
                      Expanded(
                        child: vm.isLoading
                            ? const Center(
                                child: CircularProgressIndicator(
                                  color: _salesTotalColor,
                                ),
                              )
                            : vm.customers.isEmpty
                            ? Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Container(
                                        width: 72,
                                        height: 72,
                                        decoration: BoxDecoration(
                                          color: _salesTabActiveBg,
                                          borderRadius: BorderRadius.circular(
                                            22,
                                          ),
                                        ),
                                        child: const Icon(
                                          Icons.people_alt_outlined,
                                          color: _salesTotalColor,
                                          size: 34,
                                        ),
                                      ),
                                      const SizedBox(height: 14),
                                      const Text(
                                        'No se encontraron clientes',
                                        style: TextStyle(
                                          color: _salesTextPrimary,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 16,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      const Text(
                                        'Prueba con otra búsqueda o crea uno nuevo con el botón +.',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: _salesTextSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            : Scrollbar(
                                controller: _customersScrollController,
                                child: ListView.separated(
                                  controller: _customersScrollController,
                                  padding: const EdgeInsets.all(14),
                                  itemCount: vm.customers.length,
                                  separatorBuilder: (context, index) =>
                                      const SizedBox(height: 10),
                                  itemBuilder: (context, index) {
                                    final customer = vm.customers[index];
                                    final name =
                                        customer['name']?.toString() ??
                                        'Cliente';
                                    final phone = customer['phone']?.toString();
                                    final email = customer['email']?.toString();
                                    final address = customer['address']
                                        ?.toString();
                                    final subtitleParts =
                                        [phone, email, address]
                                            .where(
                                              (value) =>
                                                  value != null &&
                                                  value.trim().isNotEmpty,
                                            )
                                            .cast<String>()
                                            .toList();

                                    return InkWell(
                                      borderRadius: BorderRadius.circular(16),
                                      onTap: () =>
                                          Navigator.of(context).pop(customer),
                                      child: Container(
                                        padding: const EdgeInsets.all(14),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFFFFBF6),
                                          borderRadius: BorderRadius.circular(
                                            16,
                                          ),
                                          border: Border.all(
                                            color: _salesDivider,
                                          ),
                                        ),
                                        child: Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            CircleAvatar(
                                              radius: 22,
                                              backgroundColor:
                                                  _salesTabActiveBg,
                                              child: Text(
                                                name.isNotEmpty
                                                    ? name[0].toUpperCase()
                                                    : 'C',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                  color: _salesTextPrimary,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    name,
                                                    style: const TextStyle(
                                                      fontSize: 14,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: _salesTextPrimary,
                                                    ),
                                                  ),
                                                  if (subtitleParts
                                                      .isNotEmpty) ...[
                                                    const SizedBox(height: 4),
                                                    Text(
                                                      subtitleParts.join(' • '),
                                                      maxLines: 2,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        fontSize: 12,
                                                        color:
                                                            _salesTextSecondary,
                                                      ),
                                                    ),
                                                  ],
                                                ],
                                              ),
                                            ),
                                            const SizedBox(width: 12),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 10,
                                                    vertical: 6,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: _salesTabActiveBg,
                                                borderRadius:
                                                    BorderRadius.circular(999),
                                              ),
                                              child: const Text(
                                                'Seleccionar',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: _salesTextPrimary,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CreateCustomerDialog extends ConsumerStatefulWidget {
  const _CreateCustomerDialog();

  @override
  ConsumerState<_CreateCustomerDialog> createState() =>
      _CreateCustomerDialogState();
}

class _CreateCustomerDialogState extends ConsumerState<_CreateCustomerDialog> {
  final TextEditingController _firstNameController = TextEditingController();
  final TextEditingController _lastNameController = TextEditingController();
  final TextEditingController _legalNameController = TextEditingController();
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _addressController = TextEditingController();
  final TextEditingController _creditLimitController = TextEditingController();
  final TextEditingController _maxCreditController = TextEditingController();
  final TextEditingController _taxIdController = TextEditingController();
  final ScrollController _formScrollController = ScrollController();

  bool _isSaving = false;
  bool _isAdvancedMode = false;
  String _customerType = 'General';
  String _documentType = 'Cédula';
  DateTime? _birthDate;

  // DGII lookup state — espejo del flujo del editor de clientes en
  // ajustes. El cajero escribe el RNC, click "Buscar en DGII" → si
  // existe en el padrón, autocompleta nombre/apellido/razón social y
  // muestra estado, actividad económica y si es facturador electrónico.
  // Los indicadores se muestran (no se guardan): re-query si necesitas
  // data fresca.
  bool _isLookingUpDgii = false;
  String? _dgiiNote;
  String? _dgiiEstado;
  String? _dgiiActividad;
  bool? _dgiiFacturador;

  @override
  void dispose() {
    _formScrollController.dispose();
    _firstNameController.dispose();
    _lastNameController.dispose();
    _legalNameController.dispose();
    _phoneController.dispose();
    _emailController.dispose();
    _addressController.dispose();
    _creditLimitController.dispose();
    _maxCreditController.dispose();
    _taxIdController.dispose();
    super.dispose();
  }

  /// Consulta el RNC contra el padrón DGII (rnc.megaplus.com.do). Si
  /// existe, intenta llenar nombre/apellido (parsea la primera palabra
  /// como nombre y el resto como apellido — heurística simple, cajero
  /// puede ajustar manual). Para razones sociales (empresas), si el
  /// nombre vino en una sola pieza, lo deja todo en _firstNameController
  /// y _lastNameController vacío.
  Future<void> _lookupDgii() async {
    final raw = _taxIdController.text.trim();
    if (raw.isEmpty) {
      setState(() => _dgiiNote = 'Escribe el RNC primero.');
      return;
    }
    setState(() {
      _isLookingUpDgii = true;
      _dgiiNote = null;
      _dgiiEstado = null;
      _dgiiActividad = null;
      _dgiiFacturador = null;
    });
    try {
      final info = await DgiiLookupService().lookupByRnc(raw);
      if (!mounted) return;
      if (info == null) {
        setState(() => _dgiiNote = 'RNC no encontrado en el registro de DGII.');
        return;
      }
      // Nombre comercial (firstName/lastName): solo llenamos si está
      // vacío — no pisamos input manual del cajero.
      final fillName = info.displayName;
      if (fillName != null && fillName.isNotEmpty) {
        if (_firstNameController.text.trim().isEmpty &&
            _lastNameController.text.trim().isEmpty) {
          final parts = fillName.split(RegExp(r'\s+'));
          if (parts.length == 1) {
            _firstNameController.text = parts.first;
          } else {
            _firstNameController.text = parts.first;
            _lastNameController.text = parts.sublist(1).join(' ');
          }
        }
      }
      // Razón social: la sobreescribimos siempre que venga del padrón
      // DGII. Es data oficial que cambia poco; el cajero típicamente no
      // la modifica manual.
      final legal = info.nombreRazonSocial;
      if (legal != null && legal.isNotEmpty) {
        _legalNameController.text = legal;
      }
      setState(() {
        _dgiiNote = null;
        _dgiiEstado = info.estado;
        _dgiiActividad = info.actividadEconomica;
        _dgiiFacturador = info.esFacturadorElectronico;
      });
    } on InvalidRncException catch (e) {
      if (!mounted) return;
      setState(() => _dgiiNote = e.toString());
    } catch (e) {
      if (!mounted) return;
      setState(() => _dgiiNote = 'Error consultando DGII: $e');
    } finally {
      if (mounted) {
        setState(() => _isLookingUpDgii = false);
      }
    }
  }

  /// Badges no-persistidos del padrón DGII tras un lookup exitoso. Solo
  /// se muestran como info — DGII puede cambiar el estado del
  /// contribuyente, así que mantener una copia stale en DB confunde más
  /// que ayuda. Re-query si el cajero quiere data fresca.
  Widget _buildDgiiBadges() {
    final estado = _dgiiEstado;
    final actividad = _dgiiActividad;
    final facturador = _dgiiFacturador;
    if (estado == null && actividad == null && facturador == null) {
      return const SizedBox.shrink();
    }
    final children = <Widget>[];
    if (estado != null) {
      final isActivo = estado.trim().toUpperCase() == 'ACTIVO';
      children.add(
        _dgiiBadge(
          label: estado,
          color: isActivo ? const Color(0xFF22C55E) : Colors.red,
        ),
      );
    }
    if (facturador == true) {
      children.add(
        _dgiiBadge(
          label: 'Facturador Electrónico',
          color: const Color(0xFF3B82F6),
        ),
      );
    }
    if (actividad != null) {
      children.add(_dgiiBadge(label: actividad, color: _salesTextSecondary));
    }
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(spacing: 6, runSpacing: 6, children: children),
    );
  }

  Widget _dgiiBadge({required String label, required Color color}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }

  Future<void> _pickBirthDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _birthDate ?? DateTime(1995),
      firstDate: DateTime(1900),
      lastDate: DateTime.now(),
    );

    if (picked != null) {
      setState(() => _birthDate = picked);
    }
  }

  Widget _buildCreateField({
    required String label,
    required String hint,
    required TextEditingController controller,
    TextInputType? keyboardType,
    int maxLines = 1,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: _salesTextPrimary,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: controller,
          keyboardType: keyboardType,
          maxLines: maxLines,
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(color: _salesTextHint, fontSize: 13),
            filled: true,
            fillColor: _salesSurface,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 14,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(_salesRadiusField),
              borderSide: const BorderSide(color: _salesDivider),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(_salesRadiusField),
              borderSide: const BorderSide(color: _salesTotalColor),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDropdownField({
    required String label,
    required String value,
    required List<String> items,
    required ValueChanged<String?> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: _salesTextPrimary,
          ),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: value,
          items: items
              .map(
                (item) =>
                    DropdownMenuItem<String>(value: item, child: Text(item)),
              )
              .toList(),
          onChanged: onChanged,
          decoration: InputDecoration(
            filled: true,
            fillColor: _salesSurface,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 14,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(_salesRadiusField),
              borderSide: const BorderSide(color: _salesDivider),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(_salesRadiusField),
              borderSide: const BorderSide(color: _salesTotalColor),
            ),
          ),
        ),
      ],
    );
  }

  Map<String, dynamic> _buildPayload() {
    final firstName = _firstNameController.text.trim();
    final lastName = _lastNameController.text.trim();
    final fullName = [
      firstName,
      lastName,
    ].where((value) => value.isNotEmpty).join(' ').trim();

    final advancedNotes = <String, dynamic>{
      'first_name': firstName,
      'last_name': lastName,
      'customer_type': _customerType,
      'document_type': _documentType,
      // business_name removido — la razón social legal ahora se guarda
      // en `legal_name` (columna top-level), no como nota.
      'birth_date': _birthDate == null
          ? null
          : DateFormat('yyyy-MM-dd').format(_birthDate!),
      'credit_limit': _creditLimitController.text.trim(),
      'max_credit': _maxCreditController.text.trim(),
      'mode': _isAdvancedMode ? 'advanced' : 'normal',
    };

    advancedNotes.removeWhere(
      (key, value) => value == null || value.toString().trim().isEmpty,
    );

    return {
      'name': fullName,
      'legal_name': _legalNameController.text.trim(),
      'phone': _phoneController.text.trim(),
      'email': _emailController.text.trim(),
      'address': _addressController.text.trim(),
      'tax_id': _taxIdController.text.trim(),
      'notes': advancedNotes.entries
          .map((entry) => '${entry.key}: ${entry.value}')
          .join(' | '),
    };
  }

  Future<void> _createCustomer() async {
    final payload = _buildPayload();
    if ((payload['name'] as String).isEmpty) {
      ScaffoldMessenger.of(context).showAppSnackBar(
        const SnackBar(
          content: Text('El nombre y apellido del cliente son obligatorios.'),
        ),
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      final created = await ref
          .read(customersViewModelProvider)
          .addCustomer(payload);
      if (!mounted || created == null) return;
      Navigator.of(context).pop(created);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(content: Text('No se pudo crear el cliente: $e')),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final dialogWidth = media.size.width < 900 ? media.size.width - 32 : 820.0;
    final dialogHeight = media.size.height < 860
        ? media.size.height - 32
        : 760.0;

    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: SizedBox(
        width: dialogWidth,
        height: dialogHeight,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFEDD5),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: const Icon(
                      Icons.person_add_alt_1_rounded,
                      color: _salesTotalColor,
                    ),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Nuevo cliente',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            color: _salesTextPrimary,
                          ),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'Crea el cliente sin salir de ventas. Puedes usar modo normal o avanzado.',
                          style: TextStyle(
                            fontSize: 13,
                            color: _salesTextSecondary,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: _isSaving
                        ? null
                        : () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: _salesTabActiveBg,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: _salesDivider),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        onTap: _isSaving
                            ? null
                            : () => setState(() => _isAdvancedMode = false),
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          decoration: BoxDecoration(
                            color: !_isAdvancedMode
                                ? _salesSurface
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            'Normal',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: !_isAdvancedMode
                                  ? _salesTextPrimary
                                  : _salesTextSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: InkWell(
                        onTap: _isSaving
                            ? null
                            : () => setState(() => _isAdvancedMode = true),
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          decoration: BoxDecoration(
                            color: _isAdvancedMode
                                ? _salesSurface
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            'Avanzado',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: _isAdvancedMode
                                  ? _salesTextPrimary
                                  : _salesTextSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFBF6),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: _salesDivider),
                  ),
                  child: Scrollbar(
                    controller: _formScrollController,
                    child: SingleChildScrollView(
                      controller: _formScrollController,
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: _buildCreateField(
                                  label: 'Nombre',
                                  hint: 'Ej. María',
                                  controller: _firstNameController,
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: _buildCreateField(
                                  label: 'Apellido',
                                  hint: 'Ej. Pérez',
                                  controller: _lastNameController,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          _buildCreateField(
                            label: 'Teléfono',
                            hint: '809...',
                            controller: _phoneController,
                            keyboardType: TextInputType.phone,
                          ),
                          const SizedBox(height: 14),
                          // RNC + botón "Buscar en DGII". Mismo flujo que
                          // el editor de clientes en ajustes: el cajero
                          // escribe el RNC, click → autocompleta nombre
                          // y muestra estado del contribuyente.
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Expanded(
                                child: _buildCreateField(
                                  label: 'RNC / Cédula',
                                  hint: 'Ej. 131234567',
                                  controller: _taxIdController,
                                  keyboardType: TextInputType.number,
                                ),
                              ),
                              const SizedBox(width: 12),
                              SizedBox(
                                height: 48,
                                child: ElevatedButton.icon(
                                  onPressed: _isLookingUpDgii
                                      ? null
                                      : _lookupDgii,
                                  icon: _isLookingUpDgii
                                      ? const SizedBox(
                                          width: 14,
                                          height: 14,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Colors.white,
                                          ),
                                        )
                                      : const Icon(Icons.search, size: 16),
                                  label: const Text('Buscar en DGII'),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: _salesTotalColor,
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (_dgiiNote != null) ...[
                            const SizedBox(height: 6),
                            Text(
                              _dgiiNote!,
                              style: const TextStyle(
                                fontSize: 12,
                                color: _salesTextSecondary,
                              ),
                            ),
                          ],
                          _buildDgiiBadges(),
                          const SizedBox(height: 14),
                          // Razón social — usada en e-CF / facturas
                          // con NCF. Se autocompleta tras lookup DGII
                          // pero el cajero puede ajustarla manual.
                          _buildCreateField(
                            label: 'Razón Social',
                            hint: 'Ej. Banco Popular Dominicano S.A.',
                            controller: _legalNameController,
                          ),
                          if (_isAdvancedMode) ...[
                            const SizedBox(height: 14),
                            Row(
                              children: [
                                Expanded(
                                  child: _buildDropdownField(
                                    label: 'Tipo de cliente',
                                    value: _customerType,
                                    items: const [
                                      'General',
                                      'Frecuente',
                                      'Empresa',
                                      'Crédito',
                                    ],
                                    onChanged: (value) {
                                      if (value != null) {
                                        setState(() => _customerType = value);
                                      }
                                    },
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: _buildDropdownField(
                                    label: 'Tipo de documento',
                                    value: _documentType,
                                    items: const [
                                      'Cédula',
                                      'RNC',
                                      'Pasaporte',
                                      'Otro',
                                    ],
                                    onChanged: (value) {
                                      if (value != null) {
                                        setState(() => _documentType = value);
                                      }
                                    },
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        'Fecha de nacimiento',
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: _salesTextPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      OutlinedButton.icon(
                                        onPressed: _pickBirthDate,
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: _salesTextPrimary,
                                          backgroundColor: _salesSurface,
                                          side: const BorderSide(
                                            color: _salesDivider,
                                          ),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 14,
                                            vertical: 16,
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              _salesRadiusField,
                                            ),
                                          ),
                                        ),
                                        icon: const Icon(Icons.cake_outlined),
                                        label: Text(
                                          _birthDate == null
                                              ? 'Seleccionar fecha (opcional)'
                                              : DateFormat(
                                                  'dd/MM/yyyy',
                                                ).format(_birthDate!),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: _buildCreateField(
                                    label: 'Correo',
                                    hint: 'cliente@correo.com',
                                    controller: _emailController,
                                    keyboardType: TextInputType.emailAddress,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            _buildCreateField(
                              label: 'Dirección',
                              hint: 'Dirección del cliente',
                              controller: _addressController,
                              maxLines: 2,
                            ),
                            const SizedBox(height: 14),
                            Row(
                              children: [
                                Expanded(
                                  child: _buildCreateField(
                                    label: 'Límite de crédito',
                                    hint: '0.00',
                                    controller: _creditLimitController,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: _buildCreateField(
                                    label: 'Máximo de crédito',
                                    hint: '0.00',
                                    controller: _maxCreditController,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                  ),
                                ),
                              ],
                            ),
                          ] else ...[
                            const SizedBox(height: 14),
                            const Text(
                              'Modo normal: alta rápida con los datos mínimos para seguir la venta sin fricción.',
                              style: TextStyle(
                                fontSize: 12,
                                color: _salesTextSecondary,
                                height: 1.4,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _isSaving
                          ? null
                          : () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _salesTextPrimary,
                        side: const BorderSide(color: _salesDivider),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            _salesRadiusButton,
                          ),
                        ),
                      ),
                      child: const Text('Cancelar'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _isSaving ? null : _createCustomer,
                      style: FilledButton.styleFrom(
                        backgroundColor: _salesTotalColor,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            _salesRadiusButton,
                          ),
                        ),
                      ),
                      icon: _isSaving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.check_circle_outline_rounded),
                      label: Text(
                        _isSaving ? 'Guardando...' : 'Crear y asignar cliente',
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  const _SearchField({required this.controller, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 46,
      child: TextField(
        controller: controller,
        onChanged: onChanged,
        decoration: InputDecoration(
          hintText: 'Buscar productos',
          hintStyle: const TextStyle(color: _salesTextHint, fontSize: 13),
          prefixIcon: const Icon(Icons.search, size: 18),
          filled: true,
          fillColor: _salesSurface,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(_salesRadiusField),
            borderSide: const BorderSide(color: _salesDivider),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(_salesRadiusField),
            borderSide: const BorderSide(color: _salesDivider),
          ),
        ),
      ),
    );
  }
}

class _SegmentedTabs extends StatefulWidget {
  final TabController controller;
  final List<String> labels;

  const _SegmentedTabs({required this.controller, required this.labels});

  @override
  State<_SegmentedTabs> createState() => _SegmentedTabsState();
}

// PRD 8 Fase 2 fix #4 — antes era StatelessWidget con AnimatedBuilder
// sobre `controller`. Eso reconstruía el Row entero en cada frame de
// la animación entre tabs (~16 ms × 300 ms = ~18 rebuilds del Row),
// pero el visual solo cambia cuando `controller.index` cambia (1 vez
// por tap). Ahora escuchamos puntualmente el cambio de `index` con un
// listener y `setState` solo cuando cambia — el Row se rebuild una
// sola vez por tab switch, no 18.
class _SegmentedTabsState extends State<_SegmentedTabs> {
  late int _currentIndex;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.controller.index;
    widget.controller.addListener(_onTabChange);
  }

  void _onTabChange() {
    if (!mounted) return;
    if (widget.controller.index != _currentIndex) {
      setState(() => _currentIndex = widget.controller.index);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onTabChange);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 40,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: _salesTabActiveBg,
        borderRadius: BorderRadius.circular(_salesRadiusTab),
        border: Border.all(color: _salesDivider),
      ),
      child: Row(
        children: [
          for (int i = 0; i < widget.labels.length; i++) ...[
            Expanded(
              child: InkWell(
                onTap: () => widget.controller.animateTo(i),
                borderRadius: BorderRadius.circular(_salesRadiusTab - 2),
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _currentIndex == i
                        ? _salesSurface
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(_salesRadiusTab - 2),
                  ),
                  child: Text(
                    widget.labels[i],
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: _currentIndex == i
                          ? _salesTextPrimary
                          : _salesTextSecondary,
                    ),
                  ),
                ),
              ),
            ),
            if (i < widget.labels.length - 1) const SizedBox(width: 6),
          ],
        ],
      ),
    );
  }
}

class _CategoriesPane extends ConsumerWidget {
  final String? activeCategoryId;
  final Function(String) onCategoryTap;
  final VoidCallback onBackToCategories;
  final Function(dynamic) onProductTap;

  const _CategoriesPane({
    required this.activeCategoryId,
    required this.onCategoryTap,
    required this.onBackToCategories,
    required this.onProductTap,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(menuBrowserVmProvider);
    final activeCategory = activeCategoryId == null
        ? null
        : state.categories.where((c) => c.id == activeCategoryId).firstOrNull;

    if (activeCategory == null) {
      return _CategoriesGrid(onCategoryTap: onCategoryTap);
    }

    return Column(
      children: [
        _SelectedCatalogCategoryHeader(
          categoryName: activeCategory.name,
          onBack: onBackToCategories,
        ),
        const Divider(height: 1),
        Expanded(
          child: _ProductsGrid(
            onProductTap: onProductTap,
            emptyText: 'No hay productos en esta categoría',
          ),
        ),
      ],
    );
  }
}

/// Grid shimmer para el catálogo (categorías/productos) mientras carga, en
/// vez de un spinner — da sensación de velocidad y mantiene el layout estable.
class _CatalogGridSkeleton extends StatelessWidget {
  const _CatalogGridSkeleton();

  @override
  Widget build(BuildContext context) {
    final isCompact = ResponsiveHelper.isMobile(context);
    return GridView.builder(
      padding: EdgeInsets.all(isCompact ? 12 : 16),
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: isCompact
          ? const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisExtent: 116,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
            )
          : const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 220,
              mainAxisExtent: 150,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
            ),
      itemCount: 12,
      itemBuilder: (_, _) =>
          const SkeletonBox(height: double.infinity, borderRadius: 14),
    );
  }
}

class _CategoriesGrid extends ConsumerWidget {
  final Function(String) onCategoryTap;
  const _CategoriesGrid({required this.onCategoryTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(menuBrowserVmProvider);
    final categories = state.categories;

    if (categories.isEmpty && state.loading) {
      return const _CatalogGridSkeleton();
    }
    if (categories.isEmpty) {
      return const Center(
        child: Text(
          'No hay categorías activas',
          style: TextStyle(color: _salesTextSecondary),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final textScale = MediaQuery.textScalerOf(context).scale(1);
        final zoom = ref.watch(salesZoomProvider);
        final isCompact = ResponsiveHelper.isMobile(context);
        final categoryCardExtent = (190 + ((textScale - 1) * 24)).clamp(
          190,
          214,
        );
        // En móvil, forzamos 3 columnas con ancho calculado a partir del
        // viewport disponible. En desktop conservamos el comportamiento de
        // maxCrossAxisExtent.
        final mobileColumns = 3;
        final mobileSpacing = 8.0;
        final mobilePadding = 12.0;
        final mobileCardWidth =
            (constraints.maxWidth -
                (mobilePadding * 2) -
                (mobileSpacing * (mobileColumns - 1))) /
            mobileColumns;
        return Stack(
          children: [
            GridView.builder(
              padding: EdgeInsets.all(
                isCompact
                    ? mobilePadding
                    // padTwo (16) / padThree (14): los dos valores
                    // dejan el ancho útil en 568 dp en las dos
                    // orientaciones del equipo de referencia, que es
                    // de donde sale el mosaico de 182 dp del criterio 1.
                    : (SalesSurfaceScope.maybeOf(context)?.catalogPadding ??
                          AppBreakpoints.padTwo),
              ),
              gridDelegate: isCompact
                  ? SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: mobileColumns,
                      mainAxisExtent: (mobileCardWidth * 0.95).clamp(96, 130),
                      crossAxisSpacing: mobileSpacing,
                      mainAxisSpacing: mobileSpacing,
                    )
                  // Mínimo, no máximo: el delegate de Flutter garantiza un
                  // ancho MÁXIMO, y por eso con 192 dp de catálogo dibujaba
                  // UNA categoría por fila. El zoom del cajero escala el
                  // mínimo, así que sigue mandando sobre la densidad.
                  : SliverGridDelegateWithMinCrossAxisExtent(
                      minCrossAxisExtent: AppBreakpoints.minTile * zoom,
                      mainAxisExtent: categoryCardExtent.toDouble() * zoom,
                      crossAxisSpacing: AppBreakpoints.gridGap,
                      mainAxisSpacing: AppBreakpoints.gridGap,
                    ),
              itemCount: categories.length,
              itemBuilder: (context, index) {
                final cat = categories[index];
                return InkWell(
                  onTap: () => onCategoryTap(cat.id),
                  borderRadius: BorderRadius.circular(_salesRadiusCard),
                  child: Container(
                    width: isCompact ? double.infinity : null,
                    height: isCompact ? double.infinity : null,
                    constraints: isCompact
                        ? const BoxConstraints()
                        : const BoxConstraints(minHeight: 140, minWidth: 160),
                    decoration: BoxDecoration(
                      color: _salesSurface,
                      borderRadius: BorderRadius.circular(_salesRadiusCard),
                      border: Border.all(
                        color: _parseHexColor(cat.color),
                        width: cat.color != null ? 2.5 : 1,
                      ),
                      boxShadow: _salesSoftShadow,
                    ),
                    padding: EdgeInsets.symmetric(
                      horizontal: isCompact ? 6 : 16,
                      vertical: isCompact ? 8 : 14,
                    ),
                    child: Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Text(
                            cat.name,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: isCompact ? 12 : 16,
                              color: _salesTextPrimary,
                              height: 1.15,
                            ),
                          ),
                          if (!isCompact) ...[
                            const SizedBox(height: 6),
                            const Text(
                              'Ver items',
                              style: TextStyle(
                                fontSize: 13,
                                color: _salesTextSecondary,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
            if (state.loading)
              const Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: LinearProgressIndicator(
                  minHeight: 2,
                  color: _salesTotalColor,
                ),
              ),
          ],
        );
      },
    );
  }
}

class _SelectedCatalogCategoryHeader extends StatelessWidget {
  final String categoryName;
  final VoidCallback onBack;

  const _SelectedCatalogCategoryHeader({
    required this.categoryName,
    required this.onBack,
  });

  @override
  Widget build(BuildContext context) {
    final isCompact = ResponsiveHelper.isMobile(context);
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(
        isCompact ? 12 : 16,
        isCompact ? 10 : 14,
        isCompact ? 12 : 16,
        isCompact ? 10 : 14,
      ),
      decoration: BoxDecoration(
        color: _salesSurface,
        border: Border(
          top: BorderSide(
            color: _salesTotalColor.withValues(alpha: 0.18),
            width: 1.5,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              InkWell(
                onTap: onBack,
                borderRadius: BorderRadius.circular(999),
                child: Container(
                  width: isCompact ? 34 : 42,
                  height: isCompact ? 34 : 42,
                  decoration: BoxDecoration(
                    color: _salesTotalColor.withValues(alpha: 0.10),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.arrow_back_ios_new_rounded,
                    color: _salesTotalColor,
                    size: isCompact ? 16 : 20,
                  ),
                ),
              ),
              SizedBox(width: isCompact ? 10 : 14),
              Expanded(
                child: Text(
                  categoryName.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: isCompact ? 17 : 28,
                    fontWeight: FontWeight.w800,
                    color: _salesTotalColor,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: isCompact ? 6 : 10),
          InkWell(
            onTap: onBack,
            borderRadius: BorderRadius.circular(10),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 2, vertical: 4),
              child: Row(
                children: [
                  Icon(
                    Icons.home_rounded,
                    size: 18,
                    color: _salesTextSecondary,
                  ),
                  SizedBox(width: 8),
                  Text(
                    'Todas las categorías',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: _salesTextSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProductsGrid extends ConsumerWidget {
  final Function(dynamic) onProductTap;
  final String emptyText;
  const _ProductsGrid({
    required this.onProductTap,
    this.emptyText = 'Selecciona una categoria o busca productos',
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(menuBrowserVmProvider);
    final products = state.products;

    if (products.isEmpty && state.loading) {
      return const _CatalogGridSkeleton();
    }
    if (products.isEmpty) {
      return Center(child: Text(emptyText));
    }

    // Modo lista: mismo set de productos y misma regla de bloqueo por stock,
    // otra densidad. Se decide acá y no en el padre para que las cuatro
    // pantallas que montan el catálogo lo hereden sin tocarlas.
    if (ref.watch(catalogViewModeProvider) == CatalogViewMode.list) {
      return Stack(
        children: [
          CatalogProductList(
            products: products,
            stockByProductId: state.stockByProductId,
            onProductTap: onProductTap,
          ),
          if (state.loading)
            const Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: LinearProgressIndicator(
                minHeight: 2,
                color: _salesTotalColor,
              ),
            ),
        ],
      );
    }

    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final zoom = ref.watch(salesZoomProvider);
    final productCardExtent = (206 + ((textScale - 1) * 32)).clamp(206, 238);
    final isCompact = ResponsiveHelper.isMobile(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        // En móvil: 3 columnas, ancho calculado a partir del viewport.
        const mobileColumns = 3;
        const mobileSpacing = 8.0;
        const mobilePadding = 12.0;
        final mobileCardWidth =
            (constraints.maxWidth -
                (mobilePadding * 2) -
                (mobileSpacing * (mobileColumns - 1))) /
            mobileColumns;
        final mobileCardHeight = mobileCardWidth + 50;

        return Stack(
          children: [
            GridView.builder(
              padding: EdgeInsets.all(
                isCompact
                    ? mobilePadding
                    // padTwo (16) / padThree (14): los dos valores
                    // dejan el ancho útil en 568 dp en las dos
                    // orientaciones del equipo de referencia, que es
                    // de donde sale el mosaico de 182 dp del criterio 1.
                    : (SalesSurfaceScope.maybeOf(context)?.catalogPadding ??
                          AppBreakpoints.padTwo),
              ),
              gridDelegate: isCompact
                  ? SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: mobileColumns,
                      crossAxisSpacing: mobileSpacing,
                      mainAxisSpacing: mobileSpacing,
                      mainAxisExtent: mobileCardHeight,
                    )
                  : SliverGridDelegateWithMinCrossAxisExtent(
                      minCrossAxisExtent: AppBreakpoints.minTile * zoom,
                      mainAxisExtent: productCardExtent.toDouble() * zoom,
                      crossAxisSpacing: AppBreakpoints.gridGap,
                      mainAxisSpacing: AppBreakpoints.gridGap,
                    ),
              itemCount: products.length,
              itemBuilder: (context, index) {
                final product = products[index];
                final stockUnits = state.stockByProductId[product.id];
                // Bloqueo cliente: si el producto tracked está agotado y
                // NO permite venta en negativo, mostramos snackbar y no
                // dejamos agregar. Es la capa de seguridad cuando el
                // catálogo no se ha refrescado vía realtime.
                final blockedByStock =
                    product.isInventoryTracked &&
                    !product.allowNegativeSale &&
                    stockUnits != null &&
                    stockUnits <= 0;
                return GestureDetector(
                  onTap: blockedByStock
                      ? () {
                          ScaffoldMessenger.of(context).showAppSnackBar(
                            SnackBar(
                              content: Text(
                                '${product.name} está agotado. '
                                'Recibe stock o activa "Vender aunque '
                                'esté agotado" en el producto.',
                              ),
                              backgroundColor: const Color(0xFFB91C1C),
                              duration: const Duration(seconds: 3),
                            ),
                          );
                        }
                      : () => onProductTap(product),
                  child: Container(
                    width: isCompact ? double.infinity : null,
                    height: isCompact ? double.infinity : null,
                    constraints: isCompact
                        ? const BoxConstraints()
                        : BoxConstraints(
                            minHeight: 140 * zoom,
                            minWidth: 160 * zoom,
                            maxWidth: 220 * zoom,
                          ),
                    decoration: BoxDecoration(
                      color: _salesSurface,
                      borderRadius: BorderRadius.circular(_salesRadiusCard),
                      border: Border.all(color: _salesDivider),
                      boxShadow: _salesSoftShadow,
                    ),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: isCompact ? 6 : 16,
                              vertical: isCompact ? 8 : 14,
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                _ProductAvatar(
                                  imageUrl: product.imageUrl,
                                  zoom: isCompact ? 0.7 : zoom,
                                ),
                                SizedBox(height: isCompact ? 6 : 10),
                                Text(
                                  product.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: isCompact ? 11 : 14,
                                    color: _salesTextPrimary,
                                    height: 1.15,
                                  ),
                                ),
                                SizedBox(height: isCompact ? 2 : 6),
                                Text(
                                  currentBusinessCurrencyOrFallback(
                                    ref,
                                  ).formatAmount(product.price),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: _salesTotalColor,
                                    fontWeight: FontWeight.w700,
                                    fontSize: isCompact ? 11 : 14,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (stockUnits != null)
                          Positioned(
                            top: 6,
                            right: 6,
                            child: _StockBadge(units: stockUnits),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
            if (state.loading)
              const Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: LinearProgressIndicator(
                  minHeight: 2,
                  color: _salesTotalColor,
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Pill compacta arriba a la derecha de la card de producto. Muestra "N"
/// con color según el nivel de stock. Solo aparece cuando el producto es
/// tracked y tiene receta resoluble (la vista `v_menu_items_stock`
/// devuelve un valor). Productos auto-86'd no aparecen en el catálogo
/// porque ya están filtrados por `is_active = true`.
class _StockBadge extends StatelessWidget {
  final num units;
  const _StockBadge({required this.units});

  @override
  Widget build(BuildContext context) {
    final n = units.toDouble();
    // Permitimos ventas con stock <= 0 (deuda de inventario). El badge
    // rojo "Agotado" señala al cajero que el conteo está en cero o
    // negativo; la próxima recepción de compra saldará la deuda.
    final Color bg;
    final Color fg;
    if (n <= 0) {
      bg = const Color(0xFFFEE2E2);
      fg = const Color(0xFFB91C1C);
    } else if (n <= 5) {
      bg = const Color(0xFFFFEDD5);
      fg = const Color(0xFFC2410C);
    } else if (n <= 20) {
      bg = const Color(0xFFFEF3C7);
      fg = const Color(0xFF92400E);
    } else {
      bg = const Color(0xFFDCFCE7);
      fg = const Color(0xFF15803D);
    }
    final String label;
    if (n <= 0) {
      label = 'Agotado';
    } else if (n == n.truncateToDouble()) {
      label = n.toInt().toString();
    } else {
      label = n.toStringAsFixed(1);
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: fg.withValues(alpha: 0.18)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.inventory_2_outlined, size: 12, color: fg),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

class _ProductAvatar extends StatelessWidget {
  final String? imageUrl;

  /// Factor de zoom que se aplica al avatar (default 1.0 = 96px).
  /// Se propaga desde el grid del catalogo via `salesZoomProvider`.
  final double zoom;

  const _ProductAvatar({this.imageUrl, this.zoom = 1.0});

  @override
  Widget build(BuildContext context) {
    final size = 96 * zoom;
    final hasUrl = imageUrl != null && imageUrl!.trim().isNotEmpty;
    final resolvedUrl = hasUrl
        ? imageUrl!.replaceAll(
            'sqdwjjewdqzxglvqerqt.supabase.co',
            'supabase.mangopos.do',
          )
        : null;

    // Fallback siempre listo: ícono centrado en círculo gris. Se usa cuando
    // no hay URL, cuando la imagen está cargando, o cuando falla la carga.
    final fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        color: _salesTabActiveBg,
        shape: BoxShape.circle,
      ),
      child: Icon(
        Icons.restaurant_rounded,
        color: _salesTextHint,
        size: 32 * zoom,
      ),
    );

    if (!hasUrl) return fallback;

    // Imagen real recortada en círculo. ClipOval + CachedNetworkImage da
    // placeholder y errorWidget garantizados — nunca queda círculo vacío.
    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: CachedNetworkImage(
          imageUrl: resolvedUrl!,
          fit: BoxFit.cover,
          alignment: Alignment.center,
          placeholder: (_, _) => fallback,
          errorWidget: (_, _, _) => fallback,
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 4. DIALOGO DE SELECCIÓN DE MESAS (MANUAL SALE)
// -----------------------------------------------------------------------------
class _SelectTableDialog extends ConsumerStatefulWidget {
  const _SelectTableDialog();

  @override
  ConsumerState<_SelectTableDialog> createState() => _SelectTableDialogState();
}

class _SelectTableDialogState extends ConsumerState<_SelectTableDialog> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final session = ref.read(sessionProvider);
      ref.read(byZoneVmProvider.notifier).load(session.activeBusinessId ?? '');
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(byZoneVmProvider);

    if (state.loading && state.zones.isEmpty) {
      return const Dialog(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text('Cargando mesas...'),
            ],
          ),
        ),
      );
    }

    // Aplanar mesas disponibles
    final availableTables = <TableStatus>[];
    for (final zone in state.zones) {
      final tablesInZone = state.statusByZone[zone.id] ?? [];
      for (final t in tablesInZone) {
        if (t.sessionId == null) {
          availableTables.add(t);
        }
      }
    }

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Container(
        width: 600,
        height: 500,
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Asignar a Mesa',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Expanded(
              child: availableTables.isEmpty
                  ? const Center(child: Text('No hay mesas disponibles'))
                  : GridView.builder(
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 180,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 12,
                            childAspectRatio: 1.1,
                          ),
                      itemCount: availableTables.length,
                      itemBuilder: (context, index) {
                        final t = availableTables[index];
                        return InkWell(
                          onTap: () {
                            Navigator.pop(context, t);
                          },
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            decoration: BoxDecoration(
                              border: Border.all(color: _salesDivider),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  Icons.table_bar,
                                  color: _salesTextSecondary,
                                  size: 36,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  t.code,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 18,
                                    color: _salesTextPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ComboSelectionDialog extends ConsumerStatefulWidget {
  final MenuProduct product;
  final List<Map<String, dynamic>> groups;

  const _ComboSelectionDialog({required this.product, required this.groups});

  @override
  ConsumerState<_ComboSelectionDialog> createState() =>
      _ComboSelectionDialogState();
}

class _ComboSelectionDialogState extends ConsumerState<_ComboSelectionDialog> {
  final Map<String, String> _selectedByGroup = <String, String>{};

  @override
  void initState() {
    super.initState();
    for (final group in widget.groups) {
      final items = ((group['combo_group_items'] as List?) ?? const [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList(growable: false);
      final defaultItem = items.cast<Map<String, dynamic>?>().firstWhere(
        (item) => item?['is_default'] == true,
        orElse: () => items.isEmpty ? null : items.first,
      );
      if (defaultItem != null) {
        final menuItemId = defaultItem['menu_item_id']?.toString();
        if (menuItemId != null && menuItemId.isNotEmpty) {
          _selectedByGroup[group['id']?.toString() ?? ''] = menuItemId;
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Armar combo · ${widget.product.name}'),
      content: SizedBox(
        width: 700,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: widget.groups
                .map((group) {
                  final groupId = group['id']?.toString() ?? '';
                  final items =
                      ((group['combo_group_items'] as List?) ?? const [])
                          .map((e) => Map<String, dynamic>.from(e as Map))
                          .toList(growable: false)
                        ..sort(
                          (a, b) => ((a['sort_order'] as num?)?.toInt() ?? 0)
                              .compareTo(
                                (b['sort_order'] as num?)?.toInt() ?? 0,
                              ),
                        );
                  return Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          group['name']?.toString() ?? 'Grupo',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 10),
                        ...items.map((item) {
                          final product = Map<String, dynamic>.from(
                            (item['menu_items'] as Map?) ?? const {},
                          );
                          final menuItemId =
                              item['menu_item_id']?.toString() ?? '';
                          final priceDelta =
                              (item['price_delta'] as num?)?.toDouble() ?? 0.0;
                          return RadioListTile<String>(
                            value: menuItemId,
                            groupValue: _selectedByGroup[groupId],
                            title: Text(
                              product['name']?.toString() ?? 'Opción',
                            ),
                            subtitle: priceDelta > 0
                                ? Text(
                                    'Extra ${currentBusinessCurrencyOrFallback(ref).formatAmount(priceDelta)}',
                                  )
                                : null,
                            onChanged: (value) {
                              if (value == null) return;
                              setState(() => _selectedByGroup[groupId] = value);
                            },
                          );
                        }),
                      ],
                    ),
                  );
                })
                .toList(growable: false),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () {
            final result = <SelectedModifierInput>[];
            for (final group in widget.groups) {
              final groupId = group['id']?.toString() ?? '';
              final selectedId = _selectedByGroup[groupId];
              if (selectedId == null || selectedId.isEmpty) continue;
              final items = ((group['combo_group_items'] as List?) ?? const [])
                  .map((e) => Map<String, dynamic>.from(e as Map));
              Map<String, dynamic>? selected;
              for (final item in items) {
                if (item['menu_item_id']?.toString() == selectedId) {
                  selected = item;
                  break;
                }
              }
              if (selected == null) continue;
              final product = Map<String, dynamic>.from(
                (selected['menu_items'] as Map?) ?? const {},
              );
              final groupName = group['name']?.toString() ?? 'Grupo';
              result.add(
                SelectedModifierInput(
                  name: '$groupName: ${product['name'] ?? 'Opción'}',
                  qty: 1,
                  price: (selected['price_delta'] as num?)?.toDouble() ?? 0.0,
                  // Identidad del componente para el descuento de inventario.
                  menuItemId: selectedId,
                ),
              );
            }
            Navigator.of(context).pop(result);
          },
          child: const Text('Agregar combo'),
        ),
      ],
    );
  }
}

class _ModifiersSelectionDialog extends ConsumerStatefulWidget {
  final MenuProduct product;
  final List<Map<String, dynamic>> groups;

  const _ModifiersSelectionDialog({
    required this.product,
    required this.groups,
  });

  @override
  ConsumerState<_ModifiersSelectionDialog> createState() =>
      _ModifiersSelectionDialogState();
}

class _ModifiersSelectionDialogState
    extends ConsumerState<_ModifiersSelectionDialog> {
  final Map<String, Set<String>> _selectedByGroup = <String, Set<String>>{};

  @override
  void initState() {
    super.initState();
    for (final row in widget.groups) {
      final group = Map<String, dynamic>.from(row['modifier_groups'] as Map);
      final groupId = group['id']?.toString() ?? '';
      final modifiers = ((group['modifiers'] as List?) ?? const [])
          .map((item) => Map<String, dynamic>.from(item as Map))
          .where((item) => item['is_active'] != false)
          .toList(growable: false);
      final defaults = modifiers
          // Una opción agotada (auto-86) no entra preseleccionada aunque sea
          // la de por defecto: no hay con qué prepararla.
          .where(
            (item) =>
                item['default_selected'] == true && item['is_sold_out'] != true,
          )
          .map((item) => item['id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toSet();
      _selectedByGroup[groupId] = defaults;
    }
  }

  @override
  Widget build(BuildContext context) {
    final currency = currentBusinessCurrencyOrFallback(ref).formatter;

    return Dialog(
      backgroundColor: _salesSurface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 760),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _SalesModifierDialogHeader(
                title: widget.product.name,
                subtitle:
                    'Personaliza el producto antes de agregarlo a la orden.',
              ),
              const SizedBox(height: 18),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ...widget.groups.map((row) {
                        final group = Map<String, dynamic>.from(
                          row['modifier_groups'] as Map,
                        );
                        final groupId = group['id']?.toString() ?? '';
                        final groupName = group['name']?.toString() ?? 'Grupo';
                        final displayType =
                            group['display_type']?.toString() ?? 'multiple';
                        final minSelect =
                            (group['min_select'] as num?)?.toInt() ?? 0;
                        final maxSelect =
                            (group['max_select'] as num?)?.toInt() ?? 0;
                        final selected =
                            _selectedByGroup[groupId] ?? <String>{};
                        final modifiers =
                            ((group['modifiers'] as List?) ?? const [])
                                .map(
                                  (item) =>
                                      Map<String, dynamic>.from(item as Map),
                                )
                                .where((item) => item['is_active'] != false)
                                .toList(growable: false)
                              ..sort(
                                (a, b) =>
                                    ((a['sort_order'] as num?)?.toInt() ?? 0)
                                        .compareTo(
                                          (b['sort_order'] as num?)?.toInt() ??
                                              0,
                                        ),
                              );

                        return Container(
                          margin: const EdgeInsets.only(bottom: 14),
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: _salesSurface,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: _salesDivider),
                            boxShadow: _salesSoftShadow,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      groupName,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 15,
                                        color: _salesTextPrimary,
                                      ),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF3F0ED),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      displayType == 'single'
                                          ? '1 opción'
                                          : 'Múltiple',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: _salesTextSecondary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                _groupHint(
                                  displayType: displayType,
                                  minSelect: minSelect,
                                  maxSelect: maxSelect,
                                ),
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: _salesTextSecondary,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: modifiers
                                    .map((modifier) {
                                      final modifierId =
                                          modifier['id']?.toString() ?? '';
                                      final price =
                                          (modifier['price_delta'] as num?)
                                              ?.toDouble() ??
                                          0.0;
                                      final isSelected = selected.contains(
                                        modifierId,
                                      );
                                      // Auto-86: se acabó el insumo de esta
                                      // opción. Se muestra bloqueada en vez de
                                      // esconderla, para que el mesero sepa
                                      // por qué no puede escogerla.
                                      final isSoldOut =
                                          modifier['is_sold_out'] == true &&
                                          !isSelected;
                                      return FilterChip(
                                        selected: isSelected,
                                        showCheckmark: false,
                                        selectedColor: const Color(0xFFFFEDD5),
                                        backgroundColor: const Color(
                                          0xFFF8FAFC,
                                        ),
                                        side: BorderSide(
                                          color: isSelected
                                              ? _salesTotalColor
                                              : _salesDivider,
                                          width: isSelected ? 1.5 : 1,
                                        ),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            14,
                                          ),
                                        ),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 10,
                                        ),
                                        labelStyle: TextStyle(
                                          color: isSoldOut
                                              ? _salesTextHint
                                              : isSelected
                                              ? const Color(0xFF9A3412)
                                              : _salesTextPrimary,
                                          fontWeight: FontWeight.w600,
                                          decoration: isSoldOut
                                              ? TextDecoration.lineThrough
                                              : null,
                                        ),
                                        avatar: Icon(
                                          isSoldOut
                                              ? Icons.block_rounded
                                              : isSelected
                                              ? Icons.check_circle_rounded
                                              : Icons
                                                    .add_circle_outline_rounded,
                                          size: 18,
                                          color: isSelected
                                              ? _salesTotalColor
                                              : _salesTextHint,
                                        ),
                                        label: Text(
                                          isSoldOut
                                              ? '${modifier['name']} · Agotado'
                                              : price > 0
                                              ? '${modifier['name']} (+${currency.format(price)})'
                                              : '${modifier['name']}',
                                        ),
                                        // `null` deja el chip inhabilitado:
                                        // agotado no se puede escoger.
                                        onSelected: isSoldOut
                                            ? null
                                            : (_) => _toggleModifier(
                                                groupId: groupId,
                                                modifierId: modifierId,
                                                displayType: displayType,
                                                maxSelect: maxSelect,
                                              ),
                                      );
                                    })
                                    .toList(growable: false),
                              ),
                            ],
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancelar'),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    onPressed: _submit,
                    icon: const Icon(
                      Icons.add_shopping_cart_outlined,
                      size: 18,
                    ),
                    label: const Text('Agregar'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _groupHint({
    required String displayType,
    required int minSelect,
    required int maxSelect,
  }) {
    if (displayType == 'single') {
      return minSelect > 0 ? 'Selecciona 1 opción' : 'Selecciona una opción';
    }
    if (maxSelect > 0) {
      return minSelect > 0
          ? 'Selecciona entre $minSelect y $maxSelect opciones'
          : 'Máximo $maxSelect opciones';
    }
    return minSelect > 0
        ? 'Selecciona al menos $minSelect opciones'
        : 'Opcional';
  }

  void _toggleModifier({
    required String groupId,
    required String modifierId,
    required String displayType,
    required int maxSelect,
  }) {
    setState(() {
      final selected = _selectedByGroup.putIfAbsent(groupId, () => <String>{});
      if (displayType == 'single') {
        if (selected.contains(modifierId)) {
          selected.clear();
        } else {
          selected
            ..clear()
            ..add(modifierId);
        }
        return;
      }

      if (selected.contains(modifierId)) {
        selected.remove(modifierId);
        return;
      }

      if (maxSelect > 0 && selected.length >= maxSelect) {
        return;
      }
      selected.add(modifierId);
    });
  }

  void _submit() {
    final result = <SelectedModifierInput>[];

    for (final row in widget.groups) {
      final group = Map<String, dynamic>.from(row['modifier_groups'] as Map);
      final groupId = group['id']?.toString() ?? '';
      final minSelect = (group['min_select'] as num?)?.toInt() ?? 0;
      final selected = _selectedByGroup[groupId] ?? <String>{};
      if (selected.length < minSelect) {
        ScaffoldMessenger.of(context).showAppSnackBar(
          SnackBar(content: Text('Debes completar: ${group['name']}')),
        );
        return;
      }
      final modifiers = ((group['modifiers'] as List?) ?? const [])
          .map((item) => Map<String, dynamic>.from(item as Map))
          .where((item) => selected.contains(item['id']?.toString() ?? ''));
      for (final modifier in modifiers) {
        final modifierId = modifier['id']?.toString();
        result.add(
          SelectedModifierInput(
            name: modifier['name']?.toString() ?? 'Modificador',
            qty: 1,
            price: (modifier['price_delta'] as num?)?.toDouble() ?? 0.0,
            // Identidad de la opción: es lo que deja al inventario descontar
            // los insumos configurados en ella.
            modifierId: (modifierId == null || modifierId.isEmpty)
                ? null
                : modifierId,
          ),
        );
      }
    }

    Navigator.of(context).pop(result);
  }
}

enum _DiscountScope { table, products }

enum _DiscountMode { percent, amount }

class _SalesModifierDialogHeader extends StatelessWidget {
  final String title;
  final String subtitle;

  const _SalesModifierDialogHeader({
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: _salesTotalColor.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(16),
          ),
          child: const Icon(Icons.tune_rounded, color: _salesTotalColor),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                  color: _salesTextPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 13,
                  color: _salesTextSecondary,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DiscountDialogResult {
  final _DiscountScope scope;
  final _DiscountMode mode;

  /// Porcentaje (0-100) si [mode] es percent; monto en dinero si es amount.
  final double value;
  final List<String> selectedItemIds;

  const _DiscountDialogResult({
    required this.scope,
    required this.mode,
    required this.value,
    required this.selectedItemIds,
  });
}

class _DiscountDialog extends ConsumerStatefulWidget {
  final List<OrderItem> items;
  final Order? order;

  const _DiscountDialog({required this.items, this.order});

  @override
  ConsumerState<_DiscountDialog> createState() => _DiscountDialogState();
}

class _DiscountDialogState extends ConsumerState<_DiscountDialog> {
  _DiscountScope _scope = _DiscountScope.table;
  _DiscountMode _mode = _DiscountMode.percent;
  final TextEditingController _valueController = TextEditingController(
    text: '10',
  );
  final Set<String> _selectedItemIds = <String>{};
  String? _error;

  @override
  void dispose() {
    _valueController.dispose();
    super.dispose();
  }

  /// Base máxima descontable de los ítems objetivo según el alcance actual
  /// (misma base que usa el viewmodel: subtotal + impuesto por ítem).
  double _targetMaxAmount() {
    final targets = _scope == _DiscountScope.table
        ? widget.items
        : widget.items
              .where((i) => _selectedItemIds.contains(i.id))
              .toList(growable: false);
    // Lo que cubre un premio de la tarjeta de sellos no es descontable: el
    // viewmodel reparte el monto solo sobre lo que el cliente sí paga.
    return targets.fold<double>(
      0,
      (s, i) =>
          s +
          loyaltyDiscountableBase(
            subtotal: i.subtotal,
            tax: i.tax,
            quantity: i.quantity,
            notes: i.notes,
          ),
    );
  }

  String _formatQty(double qty) {
    if ((qty - qty.roundToDouble()).abs() < 0.001) {
      return qty.toStringAsFixed(0);
    }
    return qty.toStringAsFixed(2);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: _salesSurface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: SizedBox(
        width: 560,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Aplicar descuento',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 14),
              SegmentedButton<_DiscountScope>(
                segments: const [
                  ButtonSegment<_DiscountScope>(
                    value: _DiscountScope.table,
                    label: Text('Toda la mesa'),
                  ),
                  ButtonSegment<_DiscountScope>(
                    value: _DiscountScope.products,
                    label: Text('Productos'),
                  ),
                ],
                selected: <_DiscountScope>{_scope},
                onSelectionChanged: (selection) {
                  if (selection.isEmpty) return;
                  setState(() {
                    _scope = selection.first;
                    _error = null;
                  });
                },
              ),
              const SizedBox(height: 10),
              SegmentedButton<_DiscountMode>(
                segments: [
                  const ButtonSegment<_DiscountMode>(
                    value: _DiscountMode.percent,
                    label: Text('Porcentaje (%)'),
                  ),
                  ButtonSegment<_DiscountMode>(
                    value: _DiscountMode.amount,
                    label: Text(
                      'Monto (${currentBusinessCurrencyOrFallback(ref).symbol})',
                    ),
                  ),
                ],
                selected: <_DiscountMode>{_mode},
                onSelectionChanged: (selection) {
                  if (selection.isEmpty) return;
                  setState(() {
                    _mode = selection.first;
                    _valueController.text = _mode == _DiscountMode.percent
                        ? '10'
                        : '';
                    _error = null;
                  });
                },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _valueController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: _mode == _DiscountMode.percent
                      ? 'Porcentaje (%)'
                      : 'Monto a descontar',
                  hintText: _mode == _DiscountMode.percent
                      ? 'Ejemplo: 10'
                      : 'Ejemplo: 500',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              if (_scope == _DiscountScope.products) ...[
                const SizedBox(height: 12),
                Container(
                  constraints: const BoxConstraints(maxHeight: 220),
                  decoration: BoxDecoration(
                    border: Border.all(color: _salesDivider),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: widget.items.length,
                    separatorBuilder: (context, index) =>
                        const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final item = widget.items[index];
                      final checked = _selectedItemIds.contains(item.id);
                      return CheckboxListTile(
                        value: checked,
                        title: Text(item.productName),
                        subtitle: Text(
                          'Cant: ${_formatQty(item.quantity)} • ${currentBusinessCurrencyOrFallback(ref).formatAmount(_effectiveItemTotal(widget.order, item))}',
                        ),
                        onChanged: (_) {
                          setState(() {
                            if (checked) {
                              _selectedItemIds.remove(item.id);
                            } else {
                              _selectedItemIds.add(item.id);
                            }
                            _error = null;
                          });
                        },
                      );
                    },
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: const TextStyle(
                    color: Colors.red,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancelar'),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: _salesTotalColor,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () {
                      final value = double.tryParse(
                        _valueController.text.trim().replaceAll(',', '.'),
                      );
                      if (_mode == _DiscountMode.percent) {
                        if (value == null || value <= 0 || value > 100) {
                          setState(() {
                            _error =
                                'Ingresa un porcentaje válido (0.01 - 100).';
                          });
                          return;
                        }
                      } else {
                        if (value == null || value <= 0) {
                          setState(() {
                            _error = 'Ingresa un monto válido mayor a 0.';
                          });
                          return;
                        }
                      }

                      if (_scope == _DiscountScope.products &&
                          _selectedItemIds.isEmpty) {
                        setState(() {
                          _error = 'Selecciona al menos un producto.';
                        });
                        return;
                      }

                      if (_mode == _DiscountMode.amount) {
                        final maxAmount = _targetMaxAmount();
                        if (value > maxAmount + 0.009) {
                          setState(() {
                            _error =
                                'El monto supera el total descontable (${currentBusinessCurrencyOrFallback(ref).formatAmount(maxAmount)}).';
                          });
                          return;
                        }
                      }

                      Navigator.pop(
                        context,
                        _DiscountDialogResult(
                          scope: _scope,
                          mode: _mode,
                          value: value,
                          selectedItemIds: _selectedItemIds.toList(
                            growable: false,
                          ),
                        ),
                      );
                    },
                    child: const Text('Aplicar'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CourtesyDialogResult {
  final List<String> selectedItemIds;
  final String reason;

  const _CourtesyDialogResult({
    required this.selectedItemIds,
    required this.reason,
  });
}

class _CourtesyDialog extends ConsumerStatefulWidget {
  final List<OrderItem> items;
  final Order? order;

  const _CourtesyDialog({required this.items, this.order});

  @override
  ConsumerState<_CourtesyDialog> createState() => _CourtesyDialogState();
}

class _CourtesyDialogState extends ConsumerState<_CourtesyDialog> {
  final Set<String> _selectedItemIds = <String>{};
  final TextEditingController _reasonController = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  String _formatQty(double qty) {
    if ((qty - qty.roundToDouble()).abs() < 0.001) {
      return qty.toStringAsFixed(0);
    }
    return qty.toStringAsFixed(2);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: _salesSurface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: SizedBox(
        width: 620,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Cortesía por producto',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: _salesTextPrimary,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Selecciona productos y opcionalmente agrega el motivo.',
                style: TextStyle(fontSize: 13, color: _salesTextSecondary),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _reasonController,
                maxLength: 120,
                decoration: InputDecoration(
                  labelText: 'Motivo de cortesía (opcional)',
                  hintText: 'Ejemplo: atención de la casa',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Container(
                constraints: const BoxConstraints(maxHeight: 300),
                decoration: BoxDecoration(
                  border: Border.all(color: _salesDivider),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: widget.items.length,
                  separatorBuilder: (context, index) =>
                      const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final item = widget.items[index];
                    final checked = _selectedItemIds.contains(item.id);
                    return CheckboxListTile(
                      value: checked,
                      title: Text(item.productName),
                      subtitle: Text(
                        'Cant: ${_formatQty(item.quantity)} • ${currentBusinessCurrencyOrFallback(ref).formatAmount(_effectiveItemTotal(widget.order, item))}',
                      ),
                      onChanged: (_) {
                        setState(() {
                          if (checked) {
                            _selectedItemIds.remove(item.id);
                          } else {
                            _selectedItemIds.add(item.id);
                          }
                          _error = null;
                        });
                      },
                    );
                  },
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: const TextStyle(
                    color: Colors.red,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancelar'),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: _salesTotalColor,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () {
                      if (_selectedItemIds.isEmpty) {
                        setState(() {
                          _error = 'Selecciona al menos un producto.';
                        });
                        return;
                      }
                      Navigator.pop(
                        context,
                        _CourtesyDialogResult(
                          selectedItemIds: _selectedItemIds.toList(
                            growable: false,
                          ),
                          reason: _reasonController.text.trim(),
                        ),
                      );
                    },
                    child: const Text('Aplicar'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
