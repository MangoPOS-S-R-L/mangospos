import 'package:flutter/foundation.dart'
    show debugPrint, kIsWeb, visibleForTesting;
import 'package:intl/intl.dart' show NumberFormat;
import 'package:mangopos/data/models/printing.dart' show PrinterConfig;
import 'package:mangopos/core/printing/printerless_mode.dart';
import 'package:mangopos/data/repositories/cashier_repository.dart';
import 'package:mangopos/data/repositories/pos_settings_repository.dart';
import 'package:mangopos/data/repositories/printing_repository.dart';
import 'package:mangopos/data/utils/business_id_resolver.dart';
import 'package:mangopos/presentation/cashier/state/blind_cash_close_models.dart';
import 'package:mangopos/presentation/cashier/state/cash_close_formatters.dart';
import 'package:mangopos/services/printing/esc_pos_generator.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Cómo mostrar el cierre en pantalla cuando el modo sin impresora está
/// activo. Lo provee la vista que dispara el cierre (necesita BuildContext);
/// si no se pasa, el cierre simplemente no saca papel ni modal.
typedef CashCloseScreenPresenter = Future<void> Function(String plainText);

class CashClosePrintService {
  final SupabaseClient _client;
  final PrintingRepository _printingRepository;

  CashClosePrintService(SupabaseClient client)
    : _client = client,
      _printingRepository = PrintingRepository(client);

  Future<void> printCloseTicket({
    required CashCloseInput input,
    required CashCloseResult result,
    required List<DenominationCount> denominations,
    required DateTime printedAt,
    UsdCashCount? usdCount,
    String? cashRegisterId,
    int recountCount = 0,
    String? sessionId,
    bool reprint = false,
    CashCloseScreenPresenter? presentOnScreen,
  }) async {
    final extras = await _loadTicketExtras(sessionId);

    // El ticket se arma DESPUÉS de resolver la impresora: el layout depende
    // de si el papel es de 58mm o de 80mm (`printers.paper_width`).
    await _printThermalOrThrow(
      (paperWidth) => buildEscPos(
        input: input,
        result: result,
        denominations: denominations,
        usdCount: usdCount,
        printedAt: printedAt,
        recountCount: recountCount,
        salesByArea: extras.salesByArea,
        productsByArea: extras.productsByArea,
        creditPayments: extras.creditPayments,
        openedAt: extras.openedAt,
        closedAt: extras.closedAt,
        reprint: reprint,
        paperWidth: paperWidth,
      ),
      cashRegisterId: cashRegisterId,
      presentOnScreen: presentOnScreen,
    );
  }

  /// Texto del cierre para guardarlo o compartirlo en PDF. Es el MISMO ticket
  /// de [printCloseTicket] (secciones opcionales incluidas), pero NO pasa por
  /// la térmica ni mira el modo sin impresora: el botón "PDF" tiene que servir
  /// aunque el negocio tenga impresora. Usa el layout de 80mm, igual que la
  /// vista en pantalla.
  Future<String> buildCloseTicketText({
    required CashCloseInput input,
    required CashCloseResult result,
    required List<DenominationCount> denominations,
    required DateTime printedAt,
    UsdCashCount? usdCount,
    int recountCount = 0,
    String? sessionId,
    bool reprint = false,
  }) async {
    final extras = await _loadTicketExtras(sessionId);
    return buildEscPos(
      input: input,
      result: result,
      denominations: denominations,
      usdCount: usdCount,
      printedAt: printedAt,
      recountCount: recountCount,
      salesByArea: extras.salesByArea,
      productsByArea: extras.productsByArea,
      creditPayments: extras.creditPayments,
      openedAt: extras.openedAt,
      closedAt: extras.closedAt,
      reprint: reprint,
    ).plainText;
  }

  /// Secciones opcionales del cierre que dependen de la sesión. Sin sesión
  /// no hay periodo que acotar y el ticket va sin ellas.
  Future<
    ({
      List<Map<String, dynamic>> salesByArea,
      List<Map<String, dynamic>> productsByArea,
      Map<String, dynamic>? creditPayments,
      DateTime? openedAt,
      DateTime? closedAt,
    })
  >
  _loadTicketExtras(String? sessionId) async {
    if (sessionId == null || sessionId.isEmpty) {
      return (
        salesByArea: const <Map<String, dynamic>>[],
        productsByArea: const <Map<String, dynamic>>[],
        creditPayments: null,
        openedAt: null,
        closedAt: null,
      );
    }
    final period = await _loadSessionPeriod(sessionId);
    return (
      openedAt: period.openedAt,
      closedAt: period.closedAt,
      // Desglose por área de producción: solo si el negocio activó el toggle.
      // Best-effort — si falla, el cierre sale igual sin esta sección.
      salesByArea: await _loadSalesByAreaIfEnabled(sessionId),
      // Desglose por producto dentro de cada área (toggle aparte). Mismo
      // best-effort: si falla o está off, no aparece la sección.
      productsByArea: await _loadProductsByAreaIfEnabled(sessionId),
      // Abonos a crédito cobrados en el turno. Si la RPC no existe (mig
      // 20260902_0002 sin aplicar) o falla, el cierre sale sin esta sección.
      creditPayments: await _loadCreditPayments(sessionId),
    );
  }

  /// Apertura y cierre de la sesión para el encabezado del ticket. Una caja
  /// puede quedar abierta varios días; sin la apertura, la hoja de cierre no
  /// decía qué periodo cubría. Best-effort: sin red, o con una caja abierta
  /// sin conexión (`local-cash-session-…`), el ticket sale como antes, con la
  /// fecha y hora de impresión.
  Future<({DateTime? openedAt, DateTime? closedAt})> _loadSessionPeriod(
    String sessionId,
  ) async {
    if (sessionId.startsWith('local-cash-session-')) {
      return (openedAt: null, closedAt: null);
    }
    try {
      final row = await _client
          .from('cash_register_sessions')
          .select('opened_at, closed_at')
          .eq('id', sessionId)
          .maybeSingle();
      DateTime? parse(Object? raw) =>
          raw == null ? null : DateTime.tryParse(raw.toString());
      return (
        openedAt: parse(row?['opened_at']),
        closedAt: parse(row?['closed_at']),
      );
    } catch (e) {
      debugPrint('[CashClosePrint] apertura de la sesión no disponible: $e');
      return (openedAt: null, closedAt: null);
    }
  }

  /// Reimprime el ticket de cierre de una sesión YA cerrada (ver
  /// [_loadClosedSession]). Usa el MISMO layout que `printCloseTicket` — solo
  /// agrega la marca "REIMPRESION" bajo el encabezado. La fecha/hora del
  /// ticket son las del cierre original (no las de la reimpresión).
  ///
  /// [businessName]/[cashierName] son opcionales: si el caller ya los tiene
  /// (las vistas de cierres/reportes los muestran) se pasan para evitar
  /// lookups; si no, se resuelven aquí best-effort.
  Future<void> reprintForSession({
    required String sessionId,
    String? businessName,
    String? cashierName,
    CashCloseScreenPresenter? presentOnScreen,
  }) async {
    final close = await _loadClosedSession(
      sessionId: sessionId,
      businessName: businessName,
      cashierName: cashierName,
    );
    await printCloseTicket(
      input: close.input,
      result: close.result,
      denominations: close.denominations,
      usdCount: close.usdCount,
      printedAt: close.closedAt,
      cashRegisterId: close.cashRegisterId,
      recountCount: close.recountCount,
      sessionId: sessionId,
      reprint: true,
      presentOnScreen: presentOnScreen,
    );
  }

  /// Texto del cierre de una sesión YA cerrada, para el PDF de Gestión de
  /// Cierres y del reporte de Cierres de caja. Mismo contenido que
  /// [reprintForSession] (marcado REIMPRESION: no es el ticket firmado).
  Future<String> closeTicketTextForSession({
    required String sessionId,
    String? businessName,
    String? cashierName,
  }) async {
    final close = await _loadClosedSession(
      sessionId: sessionId,
      businessName: businessName,
      cashierName: cashierName,
    );
    return buildCloseTicketText(
      input: close.input,
      result: close.result,
      denominations: close.denominations,
      usdCount: close.usdCount,
      printedAt: close.closedAt,
      recountCount: close.recountCount,
      sessionId: sessionId,
      reprint: true,
    );
  }

  /// Reconstruye los datos de una sesión YA cerrada tal como se imprimieron
  /// al cerrarla:
  ///  - esperados + estadísticas del turno vía la RPC `fn_get_cash_session_summary`
  ///    (misma fuente de verdad que el cierre real),
  ///  - reportado por método + denominaciones desde el conteo firmado
  ///    (`cash_count_blind`, cierre detallado); si no existe (cierre compacto),
  ///    el reportado se parsea de las notas de la sesión y el ticket va sin el
  ///    desglose de denominaciones (que ese modo nunca persiste),
  ///  - movimientos manuales del turno (depósitos/retiros/gastos) con su razón.
  Future<
    ({
      CashCloseInput input,
      CashCloseResult result,
      List<DenominationCount> denominations,
      UsdCashCount? usdCount,
      DateTime closedAt,
      String? cashRegisterId,
      int recountCount,
    })
  >
  _loadClosedSession({
    required String sessionId,
    String? businessName,
    String? cashierName,
  }) async {
    // 1. Fila de la sesión. Debe estar cerrada para tener un cierre que reimprimir.
    final session = await _client
        .from('cash_register_sessions')
        .select(
          'opened_at, closed_at, start_amount, notes, user_id, cash_register_id, status',
        )
        .eq('id', sessionId)
        .maybeSingle();
    if (session == null) {
      throw Exception('No se encontró la sesión de caja para reimprimir.');
    }
    final closedAtRaw = session['closed_at']?.toString();
    if (closedAtRaw == null || closedAtRaw.isEmpty) {
      throw Exception('Esta sesión de caja aún no está cerrada.');
    }
    final closedAt = DateTime.tryParse(closedAtRaw) ?? DateTime.now();
    final startAmount = (session['start_amount'] as num?)?.round() ?? 0;
    final notes = session['notes']?.toString() ?? '';
    final cashRegisterId = session['cash_register_id']?.toString();
    final userId = session['user_id']?.toString() ?? '';

    // 2. Esperados + estadísticas del turno (misma RPC que el cierre real).
    final summaryResp = Map<String, dynamic>.from(
      await _client.rpc(
        'fn_get_cash_session_summary',
        params: {'p_session_id': sessionId},
      ),
    );
    final summary = (summaryResp['success'] as bool? ?? true)
        ? summaryResp
        : const <String, dynamic>{};

    int toInt(dynamic v) {
      if (v == null) return 0;
      if (v is int) return v;
      if (v is num) return v.round();
      return int.tryParse(v.toString()) ?? 0;
    }

    double toDouble(dynamic v) => (v as num?)?.toDouble() ?? 0;

    final expectedCash = toInt(summary['expected_cash']);
    final expectedCard = toInt(summary['expected_card']);
    final expectedTransfer = toInt(summary['expected_transfer']);

    final repo = CashierRepository(_client);
    final businessId = await resolveBusinessIdOrNull(_client, 'auto');

    // 3. Movimientos manuales del turno (depósitos/retiros/gastos) con razón
    //    resuelta desde el catálogo. No crítico: si falla, va sin movimientos.
    List<CashMovementEntry> movements = const <CashMovementEntry>[];
    try {
      final allTx = await repo.getSessionTransactions(sessionId);
      final reasons = (businessId == null || businessId.isEmpty)
          ? const <Map<String, dynamic>>[]
          : await repo.getCashTransactionReasons(businessId: businessId);
      final reasonByCode = <String, String>{
        for (final r in reasons)
          if (r['code'] != null && r['label'] != null)
            r['code'].toString(): r['label'].toString(),
      };
      movements = allTx
          .where((tx) =>
              tx.type == 'deposit' ||
              tx.type == 'withdrawal' ||
              tx.type == 'expense')
          .map((tx) {
            final code = tx.reasonCode;
            final label = (code != null && reasonByCode[code] != null)
                ? reasonByCode[code]
                : tx.description;
            return CashMovementEntry(
              type: tx.type,
              amount: tx.amount,
              reasonLabel: label,
              description: tx.description,
              createdAt: tx.createdAt,
            );
          })
          .toList(growable: false);
    } catch (e) {
      debugPrint('[CashClosePrint] movimientos no disponibles (reimpresión): $e');
    }

    // 4. Lado reportado + denominaciones. Preferimos el conteo firmado
    //    (cash_count_blind, cierre detallado); si no existe (cierre compacto),
    //    parseamos las notas y el ticket va sin desglose de denominaciones.
    final blind = await repo.getBlindCountForSession(sessionId);
    int reportedCash;
    double reportedCard;
    double reportedTransfer;
    List<DenominationCount> denominations;
    UsdCashCount? usdCount;
    if (blind != null) {
      reportedCash = toInt(blind['cash_amount']);
      reportedCard = toDouble(blind['card_amount']);
      reportedTransfer = toDouble(blind['transfer_amount']);
      denominations = _denominationsFromJson(blind['denominations']);
      final rawDenoms = blind['denominations'];
      usdCount = rawDenoms is Map ? UsdCashCount.fromJson(rawDenoms['usd']) : null;
    } else {
      final parsed = _reportedFromNotes(notes);
      reportedCash = parsed.cash.round();
      reportedCard = parsed.card;
      reportedTransfer = parsed.transfer;
      denominations = const <DenominationCount>[];
    }
    final totalReported = reportedCash + reportedCard + reportedTransfer;

    // 5. Nombre del negocio / cajero (fallback a lookups si no vienen del caller).
    final resolvedBusinessName =
        (businessName != null && businessName.trim().isNotEmpty)
            ? businessName.trim()
            : await _resolveBusinessName(businessId);
    final resolvedCashier =
        (cashierName != null && cashierName.trim().isNotEmpty)
            ? cashierName.trim()
            : await _resolveCashierName(userId);

    final input = CashCloseInput(
      expectedCash: expectedCash,
      expectedCard: expectedCard,
      expectedTransfer: expectedTransfer,
      totalSales: toInt(summary['total_sales_all_methods']),
      transactionCount: toInt(summary['transaction_count']),
      cashierName: resolvedCashier,
      businessName: resolvedBusinessName,
      startAmount: startAmount,
      cashSalesNet: toInt(summary['cash_sales_net']),
      totalDeposits: toInt(summary['total_deposits']),
      totalWithdrawals: toInt(summary['total_withdrawals']),
      totalExpenses: toInt(summary['total_expenses']),
      movements: movements,
    );

    // Diferencias reconstruidas igual que CashCloseCalculator.calculate.
    final result = CashCloseResult(
      totalCounted: reportedCash,
      numericCard: reportedCard,
      numericTransfer: reportedTransfer,
      totalReported: totalReported.toDouble(),
      expectedTotal: input.expectedTotal,
      cashDifference: reportedCash - expectedCash,
      cardDifference: reportedCard - expectedCard,
      transferDifference: reportedTransfer - expectedTransfer,
      totalDifference: totalReported - input.expectedTotal,
    );

    int recountCount = 0;
    try {
      recountCount =
          await PosSettingsRepository(_client).getCashRecountCount(sessionId);
    } catch (_) {}

    return (
      input: input,
      result: result,
      denominations: denominations,
      usdCount: usdCount,
      closedAt: closedAt,
      cashRegisterId: cashRegisterId,
      recountCount: recountCount,
    );
  }

  /// Reconstruye la lista de denominaciones desde el JSONB de `cash_count_blind`
  /// (`{"1000": 3, "500": 2}` → valor:conteo). El label no se usa en el ticket
  /// (solo value/count), así que va vacío. Se ordena descendente por valor para
  /// imprimir de mayor a menor, igual que el conteo en vivo.
  List<DenominationCount> _denominationsFromJson(dynamic raw) {
    if (raw is! Map) return const <DenominationCount>[];
    final list = <DenominationCount>[];
    raw.forEach((k, v) {
      final value = int.tryParse(k.toString());
      final count = v is num ? v.toInt() : int.tryParse(v.toString()) ?? 0;
      if (value != null && count > 0) {
        list.add(DenominationCount(value: value, label: '', count: count));
      }
    });
    list.sort((a, b) => b.value.compareTo(a.value));
    return list;
  }

  /// Parsea el reportado por método desde las notas del cierre. Acepta singular
  /// o plural porque el modo compacto escribe "Tarjetas"/"Transferencias" y el
  /// detallado "Tarjeta"/"Transferencia". Usado solo cuando NO hay conteo
  /// firmado (cierres compactos).
  ({double cash, double card, double transfer, double total}) _reportedFromNotes(
    String notes,
  ) {
    double extract(String label) {
      final match =
          RegExp('$label:\\s*([0-9]+(?:\\.[0-9]+)?)').firstMatch(notes);
      return match == null ? 0 : (double.tryParse(match.group(1) ?? '') ?? 0);
    }

    final cash = extract('Efectivo');
    final card = extract('Tarjetas?');
    final transfer = extract('Transferencias?');
    final total = extract('Total reportado');
    return (
      cash: cash,
      card: card,
      transfer: transfer,
      total: total > 0 ? total : cash + card + transfer,
    );
  }

  Future<String> _resolveBusinessName(String? businessId) async {
    if (businessId == null || businessId.isEmpty) return 'MangoPOS Restaurant';
    try {
      final row = await _client
          .from('businesses')
          .select('business_name')
          .eq('id', businessId)
          .maybeSingle();
      final name = row?['business_name']?.toString().trim();
      return (name != null && name.isNotEmpty) ? name : 'MangoPOS Restaurant';
    } catch (_) {
      return 'MangoPOS Restaurant';
    }
  }

  Future<String> _resolveCashierName(String userId) async {
    if (userId.isEmpty) return 'Cajero';
    try {
      final row = await _client
          .from('profiles')
          .select('full_name')
          .eq('id', userId)
          .maybeSingle();
      final name = row?['full_name']?.toString().trim();
      return (name != null && name.isNotEmpty) ? name : 'Cajero';
    } catch (_) {
      return 'Cajero';
    }
  }

  /// Lee el toggle `cash_close_print_sales_by_area`; si está activo, trae el
  /// desglose de ventas por área de producción para la ventana de la sesión
  /// [sessionId] (opened_at → closed_at/ahora) vía la RPC get_sales_summary_v2
  /// (mismo campo `sales_by_production_area` del reporte de Ventas). Devuelve
  /// `[]` si el toggle está off o ante cualquier error (no rompe el cierre).
  Future<List<Map<String, dynamic>>> _loadSalesByAreaIfEnabled(
    String sessionId,
  ) async {
    try {
      final businessId = await resolveBusinessIdOrNull(_client, 'auto');
      if (businessId == null) return const [];
      final enabled = await PosSettingsRepository(_client)
          .getCashClosePrintSalesByArea(businessId);
      if (!enabled) return const [];

      // Acotado a la SESIÓN. Antes se pedía por ventana de tiempo
      // (`get_sales_summary_v2` con opened_at/closed_at), y en un local con dos
      // registradoras eso barría también las ventas de la OTRA caja: el ticket
      // cuadraba arriba y abajo imprimía de más. Ver migración 20260907_0009.
      final rows = await _rpcAreaForSession(
        rpc: 'get_sales_by_production_area_for_session',
        sessionId: sessionId,
        businessId: businessId,
        legacyKey: 'sales_by_production_area',
      );
      return rows;
    } catch (e) {
      debugPrint('[CashClosePrint] desglose por área falló: $e');
      return const [];
    }
  }

  /// Lee el toggle `cash_close_print_products_by_area`; si está activo, trae el
  /// desglose por área → productos (cantidad en unidades) de la ventana de la
  /// sesión vía la RPC `get_products_by_production_area`. Devuelve `[]` si el
  /// toggle está off o ante cualquier error (no rompe el cierre).
  Future<List<Map<String, dynamic>>> _loadProductsByAreaIfEnabled(
    String sessionId,
  ) async {
    try {
      final businessId = await resolveBusinessIdOrNull(_client, 'auto');
      if (businessId == null) return const [];
      final enabled = await PosSettingsRepository(_client)
          .getCashClosePrintProductsByArea(businessId);
      if (!enabled) return const [];

      // Acotado a la SESIÓN, igual que el desglose de ventas de arriba.
      return await _rpcAreaForSession(
        rpc: 'get_products_by_production_area_for_session',
        sessionId: sessionId,
        businessId: businessId,
        legacyRpc: 'get_products_by_production_area',
      );
    } catch (e) {
      debugPrint('[CashClosePrint] desglose productos por área falló: $e');
      return const [];
    }
  }

  /// Llama la RPC acotada por SESIÓN y, si no existe todavía, cae a la vieja
  /// por ventana de tiempo.
  ///
  /// El fallback existe para que un build nuevo contra una BD sin la migración
  /// 20260907_0009 siga imprimiendo el cierre como hasta ahora, en vez de
  /// perder la sección. OJO: ese camino viejo **solo es correcto en locales de
  /// UNA registradora** — con dos, mezcla las ventas de la otra caja, que es
  /// justo el bug que la migración arregla. Por eso se avisa fuerte en el log.
  ///
  /// [legacyKey] es para las RPC que devuelven un objeto y no una lista (el
  /// resumen de ventas trae el desglose bajo esa llave).
  Future<List<Map<String, dynamic>>> _rpcAreaForSession({
    required String rpc,
    required String sessionId,
    required String businessId,
    String? legacyRpc,
    String? legacyKey,
  }) async {
    List<Map<String, dynamic>> parse(dynamic value) {
      final rows = value is Map && legacyKey != null ? value[legacyKey] : value;
      if (rows is! List) return const [];
      return rows
          .whereType<Object?>()
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList(growable: false);
    }

    try {
      return parse(await _client.rpc(rpc, params: {'_session_id': sessionId}));
    } catch (e) {
      debugPrint(
        '[CashClosePrint] $rpc no disponible ($e). Cayendo al desglose por '
        'VENTANA DE TIEMPO: si el local tiene más de una caja, estas cifras '
        'incluirán ventas de las otras. Aplicar la migración 20260907_0009.',
      );
    }

    // Fallback: el camino de antes, por ventana de tiempo de la sesión.
    try {
      final session = await _client
          .from('cash_register_sessions')
          .select('opened_at, closed_at')
          .eq('id', sessionId)
          .maybeSingle();
      final openedAt = session?['opened_at']?.toString();
      if (openedAt == null || openedAt.isEmpty) return const [];
      final closedAt = (session?['closed_at']?.toString().isNotEmpty == true)
          ? session!['closed_at'].toString()
          : DateTime.now().toUtc().toIso8601String();

      // Los timestamps van en UTC directo (no via ReportsRepository, que asume
      // DateTimes en hora local AST).
      return parse(await _client.rpc(
        legacyRpc ?? 'get_sales_summary_v2',
        params: {
          '_business_id': businessId,
          '_from': openedAt,
          '_to': closedAt,
        },
      ));
    } catch (e) {
      debugPrint('[CashClosePrint] fallback por ventana también falló: $e');
      return const [];
    }
  }

  /// Público solo para pruebas: permite verificar el layout del cierre a
  /// 58mm y 80mm sin tocar Supabase ni impresoras.
  @visibleForTesting
  ({List<int> bytes, String plainText}) buildEscPos({
    required CashCloseInput input,
    required CashCloseResult result,
    required List<DenominationCount> denominations,
    required DateTime printedAt,
    /// Dólares en gaveta (ya sumados en `result.totalCounted`). `null` o
    /// vacío = el ticket sale igual que siempre, sin sección de dólares.
    UsdCashCount? usdCount,
    int recountCount = 0,
    List<Map<String, dynamic>> salesByArea = const [],
    List<Map<String, dynamic>> productsByArea = const [],

    /// Abonos a crédito del turno, tal como los devuelve
    /// `fn_cash_session_credit_payments`. `null` = no se pudo cargar o la
    /// migración no está aplicada: la sección no se imprime.
    Map<String, dynamic>? creditPayments,

    /// Apertura de la caja. `null` = no se pudo leer: el encabezado sale como
    /// siempre (fecha y hora de [printedAt]).
    DateTime? openedAt,

    /// Cierre real de la sesión. `null` (cierre aún sin sincronizar) = se usa
    /// [printedAt].
    DateTime? closedAt,
    bool reprint = false,
    /// Ancho del papel de la impresora del cierre (58 u 80). Default 80 =
    /// comportamiento histórico.
    int paperWidth = 80,
  }) {
    final gen = EscPosGenerator(paperWidth: paperWidth);
    // 58mm = 32 columnas. El nombre del negocio en doble ancho (16 chars) no
    // entra, y la tabla de COMPARACION en 4 columnas tampoco: ambos tienen
    // variante angosta más abajo.
    final narrow = gen.paperWidth <= 58;
    gen.initialize();
    gen.setTextSize(width: narrow ? 1 : 2, height: 2);
    gen.setBold(true);
    gen.textCentered(input.businessName);
    gen.setTextSize();
    gen.setBold(false);
    gen.textCentered('CIERRE DE CAJA');
    // Marca de auditoría: este ticket es una reimpresión de un cierre ya
    // firmado, no el cierre original. Solo aparece en reimpresiones — los
    // cierres en vivo salen byte-idénticos a como estaban.
    if (reprint) {
      gen.setBold(true);
      gen.textCentered('** REIMPRESION **');
      gen.setBold(false);
    }
    // Periodo del turno: una caja puede quedar abierta varios días y la hoja
    // tiene que decir desde cuándo. Sin la apertura, el encabezado de siempre.
    if (openedAt != null) {
      final closed = closedAt ?? printedAt;
      gen.textCentered(
        'Apertura: ${formatDateEsDo(openedAt)} ${formatTimeEsDo(openedAt)}',
      );
      gen.textCentered(
        'Cierre: ${formatDateEsDo(closed)} ${formatTimeEsDo(closed)}',
      );
    } else {
      gen.textCentered('Fecha: ${formatDateEsDo(printedAt)}');
      gen.textCentered('Hora: ${formatTimeEsDo(printedAt)}');
    }
    gen.doubleSeparator();

    gen.setBold(true);
    gen.text('CONTEO DE EFECTIVO');
    gen.setBold(false);
    for (final d in denominations.where((e) => e.count > 0)) {
      gen.textRow('${formatRD(d.value)} x ${d.count}', formatRD(d.subtotal));
    }
    if (usdCount != null && !usdCount.isEmpty) {
      gen.separator();
      gen.textRow(
        'Efectivo RD\$',
        formatRD(result.totalCounted - usdCount.totalDop),
      );
      gen.separator();
      gen.setBold(true);
      gen.text('DOLARES (tasa ${formatRDigital(usdCount.rate.toDouble())})');
      gen.setBold(false);
      for (final d in usdCount.denominations.where((e) => e.count > 0)) {
        gen.textRow(
          '${usdCount.symbol} ${d.value} x ${d.count}',
          _formatUsd(usdCount.symbol, d.subtotal),
        );
      }
      gen.textRow(
        'Total dolares',
        _formatUsd(usdCount.symbol, usdCount.totalUsd),
      );
      gen.textRow('Dolares en RD\$', formatRD(usdCount.totalDop));
    }
    gen.separator();
    gen.textRow('Total efectivo', formatRD(result.totalCounted));
    gen.doubleSeparator();

    // Comparación apagada (cash_close_show_comparison = false): el papel
    // solo dice lo que se contó. Nada del esperado, la diferencia, el
    // sobrante/faltante ni las ventas, que es con lo que se saca el cuadre.
    if (input.showComparison) {
      _renderComparisonSection(
        gen,
        input: input,
        result: result,
        narrow: narrow,
        recountCount: recountCount,
      );
    } else {
      _renderReportedOnlySection(
        gen,
        input: input,
        result: result,
        recountCount: recountCount,
      );
    }

    // Sprint Caja Pro — Listado detallado de depósitos / retiros /
    // gastos del turno. Cada uno con razón y monto para auditoría
    // (entrega de dinero a contador, banco, etc.).
    if (input.movements.isNotEmpty) {
      _renderMovementsSection(
        gen,
        title: 'DEPOSITOS DEL TURNO',
        entries: input.movements.where((m) => m.type == 'deposit').toList(),
        sign: '+',
      );
      _renderMovementsSection(
        gen,
        title: 'RETIROS DEL TURNO',
        entries:
            input.movements.where((m) => m.type == 'withdrawal').toList(),
        sign: '-',
      );
      _renderMovementsSection(
        gen,
        title: 'GASTOS DEL TURNO',
        entries: input.movements.where((m) => m.type == 'expense').toList(),
        sign: '-',
      );
    }

    // Abonos a crédito del turno. Va pegado a los movimientos porque el
    // abono en efectivo ES uno de los depósitos que acaban de listarse: acá
    // se explica cuánto de ese renglón fue cobro de fiao.
    _renderCreditPaymentsSection(gen, creditPayments);

    // Desglose de ventas por área de producción (toggle por negocio). Va
    // tras los movimientos y antes de los datos del cajero/firma. Son
    // montos de venta: con la comparación apagada no se imprimen.
    if (input.showComparison) {
      _renderSalesByAreaSection(gen, salesByArea);
    }

    // Desglose por área → cada producto con su cantidad (toggle aparte).
    _renderProductsByAreaSection(gen, productsByArea);

    gen.text('Cajero: ${input.cashierName}');
    gen.text(
      'Impreso: ${formatDateEsDo(printedAt)} ${formatTimeEsDo(printedAt)}',
    );
    gen.lineFeed(3);
    gen.textCentered('__________________________');
    gen.textCentered('Firma Cajero');
    gen.lineFeed(3);
    gen.textCentered('__________________________');
    gen.textCentered('Recibe Conforme');
    gen.lineFeed(2);
    gen.textCentered('www.mangopos.do');
    gen.lineFeed(2);
    gen.cut();
    return (bytes: gen.getCommands(), plainText: gen.getPlainText());
  }

  /// Lo que contó el cajero, sin nada del sistema. Es el cuerpo del ticket
  /// cuando el negocio apagó la comparación.
  void _renderReportedOnlySection(
    EscPosGenerator gen, {
    required CashCloseInput input,
    required CashCloseResult result,
    required int recountCount,
  }) {
    gen.setBold(true);
    gen.text('REPORTADO POR EL CAJERO');
    gen.setBold(false);
    gen.separator();
    gen.textRow('Efectivo', formatRD(result.totalCounted));
    gen.textRow('Tarjetas', formatRD(result.numericCard));
    gen.textRow('Transferencias', formatRD(result.numericTransfer));
    gen.separator();
    gen.setBold(true);
    gen.textRow('TOTAL REPORTADO', formatRD(result.totalReported));
    gen.setBold(false);
    gen.separator();
    gen.textRow('MONTO INICIAL', formatRD(input.startAmount));
    final toDeposit = result.totalCounted - input.startAmount;
    gen.setBold(true);
    gen.textRow('MONTO A DEPOSITAR', formatRD(toDeposit));
    gen.setBold(false);
    // Los reconteos son del cajero, no del sistema: siguen saliendo.
    if (recountCount > 0) {
      gen.separator();
      gen.textRow('Reconteos', recountCount.toString());
    }
    gen.doubleSeparator();
  }

  /// Esperado contra reportado, el cuadre y las estadísticas del turno: el
  /// cuerpo de siempre del ticket de cierre.
  void _renderComparisonSection(
    EscPosGenerator gen, {
    required CashCloseInput input,
    required CashCloseResult result,
    required bool narrow,
    required int recountCount,
  }) {
    gen.setBold(true);
    gen.text('COMPARACION');
    gen.setBold(false);
    // La tabla de 4 columnas mide 38 chars: cabe en las 48 de 80mm, no en
    // las 32 de 58mm. En papel angosto cada concepto se imprime como bloque
    // (título + tres filas etiqueta/monto) en vez de truncar los montos.
    if (!narrow) {
      gen.text('Concepto   Esperado   Reportado   Dif.');
    }
    gen.separator();

    void row(String concept, num expected, num reported) {
      final diff = reported - expected;
      final diffLabel =
          '${diff >= 0 ? '+' : '-'}${formatRD(diff.abs()).replaceFirst('RD\$ ', '')}';
      if (narrow) {
        gen.setBold(true);
        gen.text(concept);
        gen.setBold(false);
        gen.textRow('  Esperado', _shortMoney(expected));
        gen.textRow('  Reportado', _shortMoney(reported));
        gen.textRow('  Diferencia', diffLabel);
        return;
      }
      final line =
          '${concept.padRight(10)} ${_shortMoney(expected).padLeft(8)} ${_shortMoney(reported).padLeft(9)} ${diffLabel.padLeft(8)}';
      gen.text(line);
    }

    row('Efectivo', input.expectedCash, result.totalCounted);
    row('Tarjetas', input.expectedCard, result.numericCard);
    row('Transf.', input.expectedTransfer, result.numericTransfer);
    row('CIERRE', input.expectedClosureAmount, result.totalCounted);
    row('TOTAL', input.expectedTotal, result.totalReported);
    gen.doubleSeparator();

    gen.textRow('CIERRE ESPERADO', formatRD(input.expectedClosureAmount));
    gen.textRow('CIERRE REPORTADO', formatRD(result.totalCounted));
    gen.textRow('TOTAL ESPERADO', formatRD(input.expectedTotal));
    gen.textRow('TOTAL REPORTADO', formatRD(result.totalReported));
    gen.separator();
    gen.textRow('MONTO INICIAL', formatRD(input.startAmount));
    final toDeposit = result.totalCounted - input.startAmount;
    gen.setBold(true);
    gen.textRow('MONTO A DEPOSITAR', formatRD(toDeposit));
    gen.setBold(false);
    gen.separator();

    if (result.isBalanced) {
      gen.textCentered('CAJA CUADRADA');
    } else if (result.hasSurplus) {
      gen.textCentered('SOBRANTE: ${formatRD(result.totalDifference.abs())}');
    } else {
      gen.textCentered('FALTANTE: ${formatRD(result.totalDifference.abs())}');
    }

    gen.doubleSeparator();
    gen.setBold(true);
    gen.text('ESTADISTICAS DEL TURNO');
    gen.setBold(false);
    gen.textRow('Total Ventas', formatRD(input.totalSales));
    gen.textRow('Transacciones', input.transactionCount.toString());
    // Auditoría: cuántas veces el cajero presionó "Volver a contar"
    // antes de firmar este cierre. Solo se imprime si hubo al menos
    // uno — un cierre limpio no necesita ensuciar el ticket.
    if (recountCount > 0) {
      gen.textRow('Reconteos', recountCount.toString());
    }
    gen.doubleSeparator();
  }

  /// [buildTicket] arma el cierre para un ancho de papel dado. Es una función
  /// y no bytes fijos porque el layout depende de la impresora destino, que se
  /// resuelve aquí: 48 columnas en 80mm, 32 en 58mm.
  Future<void> _printThermalOrThrow(
    ({List<int> bytes, String plainText}) Function(int paperWidth) buildTicket, {
    String? cashRegisterId,
    CashCloseScreenPresenter? presentOnScreen,
  }) async {
    final businessId = await resolveBusinessIdOrNull(_client, 'auto');
    if (businessId == null) {
      throw Exception(
        'No se pudo resolver el negocio activo para imprimir el cierre.',
      );
    }

    // Modo sin impresora: el cierre se muestra en pantalla (con compartir
    // PDF) en vez de exigir una térmica. El cierre en sí ya quedó guardado
    // — esto es solo el comprobante.
    if (await PrinterlessMode.isEnabled(businessId)) {
      if (presentOnScreen != null) {
        // Sin impresora destino no hay ancho que respetar: el ticket en
        // pantalla/PDF usa el layout de 80mm.
        await presentOnScreen(buildTicket(80).plainText);
      }
      return;
    }

    // 1. Try register-specific printer first
    PrinterConfig? registerPrinter;
    if (cashRegisterId != null) {
      final data = await _client
          .from('cash_registers')
          .select('receipt_printer_id')
          .eq('id', cashRegisterId)
          .maybeSingle();
      final printerId = data?['receipt_printer_id'] as String?;
      if (printerId != null) {
        registerPrinter = await _printingRepository.getPrinterById(printerId);
      }
    }

    // 2. Fall back to area-based lookup
    final preferredPrinter =
        registerPrinter ??
        await _printingRepository.getAssignedPrinterForType(
          businessId: businessId,
          preferredAreaCodes: const [
            'cash_close',
            'cashier',
            'receipt',
            'receipts',
            'fiscal',
          ],
          printsReceipts: true,
        );

    final printers = await _printingRepository.getPrinters(businessId);
    final activePrinters = printers
        .where((p) => p.isActive)
        .toList(growable: false);

    // Para cierre de caja debe tener prioridad la impresora explícitamente
    // asignada al área de cierre, aunque el flag `online` no esté actualizado.
    final printer =
        preferredPrinter ??
        (activePrinters.isNotEmpty ? activePrinters.first : null);

    if (printer == null) {
      throw Exception(
        'No hay una impresora configurada para imprimir el cierre de caja.',
      );
    }

    if (kIsWeb && printer.isUSB && !await _printingRepository.isAgentUp()) {
      throw Exception(
        'El cierre está asignado a una impresora USB, pero este flujo necesita el Agente Local activo en la PC donde está conectada.',
      );
    }

    await _printingRepository.printEscPos(
      printer: printer,
      data: buildTicket(printer.paperWidth).bytes,
    );
  }

  String _formatUsd(String symbol, num amount) =>
      '$symbol ${NumberFormat('#,##0.00', 'en_US').format(amount)}';

  String _shortMoney(num amount) {
    return formatRD(amount).replaceFirst('RD\$ ', '');
  }

  /// Acota una etiqueta para que quepa a la izquierda del monto: 28 chars en
  /// 80mm (comportamiento histórico) y 16 en 58mm, donde la línea entera son
  /// 32 columnas y el monto se come una docena.
  String _capLabel(EscPosGenerator gen, String label) {
    final cap = gen.paperWidth <= 58 ? 16 : 28;
    return label.length > cap ? '${label.substring(0, cap - 3)}...' : label;
  }

  /// Sprint Caja Pro — Renderiza una sección de movimientos manuales
  /// del turno (depósitos, retiros o gastos) con razón + monto + total.
  /// Si no hay entradas la sección se omite por completo.
  void _renderMovementsSection(
    EscPosGenerator gen, {
    required String title,
    required List<CashMovementEntry> entries,
    required String sign,
  }) {
    if (entries.isEmpty) return;
    gen.setBold(true);
    gen.text(title);
    gen.setBold(false);
    var total = 0.0;
    for (final m in entries) {
      total += m.amount;
      final label =
          (m.reasonLabel?.trim().isNotEmpty == true ? m.reasonLabel!.trim() : '—');
      // Línea con razón a la izquierda + monto con signo a la derecha.
      final shortLabel = _capLabel(gen, label);
      gen.textRow(shortLabel, '$sign ${_shortMoney(m.amount)}');
    }
    gen.separator();
    gen.setBold(true);
    // "Subtotal GASTOS DEL TURNO" + monto no cabe en 32 columnas: en 58mm
    // basta "Subtotal", que ya va debajo del título de la sección.
    final subtotalLabel = gen.paperWidth <= 58 ? 'Subtotal' : 'Subtotal $title';
    gen.textRow(subtotalLabel, '$sign ${formatRD(total)}');
    gen.setBold(false);
    gen.doubleSeparator();
  }

  /// Abonos a crédito cobrados durante el turno.
  ///
  /// Devuelve `null` —y la sección no se imprime— si la RPC no existe o
  /// falla. El cierre de caja NUNCA se cae por este bloque: es informativo y
  /// no participa del cuadre.
  Future<Map<String, dynamic>?> _loadCreditPayments(String sessionId) async {
    try {
      final resp = await _client.rpc(
        'fn_cash_session_credit_payments',
        params: {'p_session_id': sessionId},
      );
      if (resp is! Map) return null;
      final data = Map<String, dynamic>.from(resp);
      final count = (data['count'] as num?)?.toInt() ?? 0;
      return count == 0 ? null : data;
    } catch (e) {
      debugPrint('[CashClosePrint] abonos a crédito fallaron: $e');
      return null;
    }
  }

  /// Sección "ABONOS A CREDITO" del cierre.
  ///
  /// Responde la pregunta que el turno no podía contestar: cuánto se cobró de
  /// lo fiado, y por qué vía. Dos cosas que el papel tiene que dejar claras:
  ///
  ///   1. El efectivo YA está contado dentro de los depósitos de arriba. Se
  ///      dice explícitamente en el ticket, porque si no el que cuadra la
  ///      caja lo suma otra vez y le sobra dinero en el papel que no existe
  ///      en la gaveta.
  ///   2. Los abonos con tarjeta o transferencia NO entran a la gaveta. Antes
  ///      no aparecían en ninguna parte: se cobraban y el cierre ni se
  ///      enteraba.
  void _renderCreditPaymentsSection(
    EscPosGenerator gen,
    Map<String, dynamic>? data,
  ) {
    if (data == null) return;
    final payments = (data['payments'] as List?) ?? const [];
    if (payments.isEmpty) return;

    final narrow = gen.paperWidth <= 58;
    gen.setBold(true);
    gen.text('ABONOS A CREDITO');
    gen.setBold(false);

    for (final raw in payments) {
      if (raw is! Map) continue;
      final row = Map<String, dynamic>.from(raw);
      final amount = (row['amount'] as num?)?.toDouble() ?? 0;
      final code = (row['code'] ?? '').toString().trim();
      final customer = (row['customer_name'] ?? '').toString().trim();

      // Renglón principal: a quién se le cobró y cuánto. El nombre del
      // cliente manda sobre el número del recibo — es por quien pregunta el
      // dueño cuando revisa el cierre.
      final label = customer.isNotEmpty
          ? customer
          : (code.isNotEmpty ? code : 'Cliente');
      gen.textRow(_capLabel(gen, label), formatRD(amount));

      // Línea secundaria: recibo y forma de pago, que es lo que permite
      // encontrar el papel si alguien reclama.
      final method = (row['method_name'] ?? 'Efectivo').toString().trim();
      final detail = [
        if (code.isNotEmpty) code,
        method,
      ].join(narrow ? ' ' : '  ·  ');
      if (detail.isNotEmpty) gen.text('  $detail');
    }

    gen.separator();

    final cash = (data['cash'] as num?)?.toDouble() ?? 0;
    final other = (data['other'] as num?)?.toDouble() ?? 0;
    final total = (data['total'] as num?)?.toDouble() ?? 0;

    gen.setBold(true);
    gen.textRow('Total abonos', formatRD(total));
    gen.setBold(false);

    if (cash > 0) {
      gen.textRow('  En efectivo', formatRD(cash));
      // La advertencia que evita que el cuadre se descuadre a mano.
      gen.text(narrow ? '  (ya en depositos)' : '  (ya incluido en depositos)');
    }
    if (other > 0) {
      gen.textRow('  Otras formas', formatRD(other));
      gen.text(narrow ? '  (no entra a caja)' : '  (no entra a la gaveta)');
    }
    gen.doubleSeparator();
  }

  /// Desglose de ventas por área de producción (cocina, bar, caja…) para el
  /// periodo de la sesión. Cada área muestra su monto y, debajo, unidades y
  /// órdenes. Se omite por completo si la lista está vacía (toggle off o sin
  /// ventas con área en el periodo).
  void _renderSalesByAreaSection(
    EscPosGenerator gen,
    List<Map<String, dynamic>> salesByArea,
  ) {
    if (salesByArea.isEmpty) return;
    gen.setBold(true);
    gen.text('VENTAS POR AREA DE PRODUCCION');
    gen.setBold(false);
    var total = 0.0;
    for (final area in salesByArea) {
      final label = (area['label']?.toString().trim().isNotEmpty == true)
          ? area['label'].toString().trim()
          : 'Sin area';
      final amount = (area['amount'] as num?)?.toDouble() ?? 0;
      final quantity = (area['quantity'] as num?)?.toDouble() ?? 0;
      final count = (area['count'] as num?)?.toInt() ?? 0;
      total += amount;

      final shortLabel = _capLabel(gen, label);
      gen.textRow(shortLabel, formatRD(amount));
      // Línea secundaria con unidades y órdenes (formato compacto).
      final qtyLabel = quantity == quantity.roundToDouble()
          ? quantity.toStringAsFixed(0)
          : quantity.toStringAsFixed(2);
      gen.text('  $qtyLabel und  ·  $count ord');
    }
    gen.separator();
    gen.setBold(true);
    gen.textRow('Total areas', formatRD(total));
    gen.setBold(false);
    gen.doubleSeparator();
  }

  /// Desglose por área de producción → cada producto con su cantidad
  /// (unidades) en el periodo de la sesión. Cada área es un subtítulo y debajo
  /// van sus productos. Se omite por completo si la lista está vacía (toggle
  /// off o sin ventas con área en el periodo).
  void _renderProductsByAreaSection(
    EscPosGenerator gen,
    List<Map<String, dynamic>> productsByArea,
  ) {
    if (productsByArea.isEmpty) return;
    gen.setBold(true);
    gen.text('DESGLOSE POR AREA DE PRODUCCION');
    gen.setBold(false);

    for (final area in productsByArea) {
      final products = area['products'];
      if (products is! List || products.isEmpty) continue;

      final label = (area['label']?.toString().trim().isNotEmpty == true)
          ? area['label'].toString().trim()
          : 'Sin area';

      gen.separator();
      gen.setBold(true);
      gen.text(label);
      gen.setBold(false);

      for (final raw in products) {
        if (raw is! Map) continue;
        final p = Map<String, dynamic>.from(raw);
        final name = (p['product']?.toString().trim().isNotEmpty == true)
            ? p['product'].toString().trim()
            : '—';
        final qty = (p['quantity'] as num?)?.toDouble() ?? 0;
        final qtyLabel = qty == qty.roundToDouble()
            ? qty.toStringAsFixed(0)
            : qty.toStringAsFixed(2);
        // Nombre acotado al ancho del papel para que no empuje la cantidad.
        final shortName = _capLabel(gen, name);
        gen.textRow(shortName, '$qtyLabel unidades');
      }
    }
    gen.doubleSeparator();
  }
}
