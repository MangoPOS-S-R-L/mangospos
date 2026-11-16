// Notas de crédito y débito (antes «Gestión de Notas de Crédito»).
//
// Las notas de crédito salen de dos lados y aquí se ven juntas:
//   - Solas, al anular en el Historial una factura de crédito fiscal (B01 o
//     E31). Si en ese momento faltaba la secuencia B04/E34 quedan PENDIENTES
//     y se terminan desde aquí.
//   - A mano, desde aquí: se busca la factura por su NCF y se anula con su
//     nota. Es el MISMO flujo que Anular en el Historial (permiso, PIN,
//     motivo, popup): una nota de crédito total es anular la venta, y la
//     venta sale de reportes y del cierre igual que allá.
//
// Solo crédito fiscal lleva nota (decisión del dueño, 04-nov). El resto de
// comprobantes se anula sin nota. La regla vive en el servidor
// (fn_issue_credit_note) y se repite en [creditNoteBlockReason] para avisar
// ANTES de anular.
//
// Notas de DÉBITO (E33/B03, 16-nov-2026): suman un cargo a cualquier factura
// de venta, sin anularla. Solo el documento: el cargo queda a crédito y se
// cobra aparte. Se emiten aquí ([DebitNoteDialog]) y se listan con las de
// crédito.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import 'package:mangopos/app/router/routes.dart';
import 'package:mangopos/app/theme/mango_colors.dart';
import 'package:mangopos/core/business/business_resolver.dart';
import 'package:mangopos/core/currency/business_currency_provider.dart';
import 'package:mangopos/core/theme/app_colors.dart';
import 'package:mangopos/core/utils/app_time.dart';
import 'package:mangopos/core/utils/app_toast.dart';
import 'package:mangopos/core/utils/friendly_error.dart';
import 'package:mangopos/data/models/fiscal_models.dart';
import 'package:mangopos/presentation/cashier/utils/credit_note_printing.dart';
import 'package:mangopos/presentation/cashier/utils/sale_annulment_flow.dart';
import 'package:mangopos/presentation/cashier/widgets/annulment_process_dialog.dart';
import 'package:mangopos/presentation/sales/viewmodel/sales_viewmodel.dart';
import 'package:mangopos/services/fiscal/fiscal_service.dart';
import 'package:mangopos/services/printing/debit_note_ticket.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'credit_note_eligibility.dart';
import 'debit_note_dialog.dart';
import 'debit_note_rules.dart';

class CreditNotesView extends ConsumerStatefulWidget {
  const CreditNotesView({super.key, this.businessId = 'auto'});

  final String businessId;

  @override
  ConsumerState<CreditNotesView> createState() => _CreditNotesViewState();
}

class _CreditNotesViewState extends ConsumerState<CreditNotesView> {
  String? _businessId;
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _notes = const [];
  List<Map<String, dynamic>> _pending = const [];

  /// Hay una secuencia B04 o E34 activa con números: sin ella la nota no sale.
  bool _hasNoteSequence = true;

  final _date = DateFormat('dd/MM/yyyy HH:mm');

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final id = await BusinessResolver.ensure(widget.businessId);
      final repo = ref.read(salesRepositoryProvider);
      final results = await Future.wait<Object>([
        repo.listCreditNotes(id),
        repo.getDocsPendingCreditNote(id, limit: 100),
        ref.read(fiscalServiceProvider).getSequences(id),
      ]);
      final sequences = results[2] as List<FiscalNcfSequence>;
      final hasNoteSequence = sequences.any(
        (s) =>
            (s.ncfType == 'B04' || s.ncfType == 'E34') &&
            s.activo &&
            s.remaining > 0,
      );
      if (!mounted) return;
      setState(() {
        _businessId = id;
        _notes = results[0] as List<Map<String, dynamic>>;
        _pending = results[1] as List<Map<String, dynamic>>;
        _hasNoteSequence = hasNoteSequence;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = FriendlyError.humanize(
          'No se pudieron cargar las notas de crédito: $e',
        );
        _loading = false;
      });
    }
  }

  String _money(Object? value) => currentBusinessCurrencyOrFallback(
    ref,
  ).formatter.format((value as num?)?.toDouble() ?? 0);

  String _when(Object? iso) {
    final at = AppTime.tryParseServerToAst(iso);
    return at == null ? '—' : _date.format(at);
  }

  // ── Nueva nota ─────────────────────────────────────────────────────────

  Future<void> _newCreditNote() async {
    final businessId = _businessId;
    if (businessId == null) return;
    final doc = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _FindInvoiceDialog(businessId: businessId, money: _money),
    );
    if (doc == null || !mounted) return;

    final outcome = await runSaleAnnulment(
      context,
      ref,
      paymentId: doc['payment_id'].toString(),
      orderId: doc['payment_order_id']?.toString() ?? '',
      checkId: doc['payment_check_id']?.toString(),
      defaultReason: 'Nota de crédito',
      confirmMessage:
          'Se anulará la venta de ${doc['ncf_number']} '
          '(${_money(doc['total'])}) y se emitirá su nota de crédito. Esta '
          'acción no se puede deshacer y ajustará el balance de caja.',
    );
    if (outcome == null || !mounted) return;
    _reportOutcome(outcome);
  }

  Future<void> _newDebitNote() async {
    final businessId = _businessId;
    if (businessId == null) return;
    final result = await showDialog<DebitNoteDialogResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => DebitNoteDialog(businessId: businessId, money: _money),
    );
    if (result == null || !mounted) return;

    final noteId = result.server['debit_note_id']?.toString() ?? '';
    final repo = ref.read(salesRepositoryProvider);
    // Mismo patrón que la nota de crédito: empujarla ya a la DGII para que el
    // papel salga con el QR. Si no alcanza, el cron de respaldo la manda.
    if (result.server['is_electronic'] == true && noteId.isNotEmpty) {
      try {
        await Supabase.instance.client.functions
            .invoke('emit-document', body: {'fiscal_document_id': noteId})
            .timeout(const Duration(seconds: 10));
      } catch (_) {
        // Queda en la cola de emisión.
      }
    }
    try {
      final note = noteId.isEmpty ? null : await repo.getFiscalDocumentById(noteId);
      if (note != null && mounted) {
        await CreditNotePrinting.printDebitThermal(
          context,
          ref,
          note: note,
          originalNcf: result.original['ncf_number']?.toString() ?? '',
          originalIssuedAt: AppTime.tryParseServerToAst(
            result.original['issued_at'],
          ),
          reason: result.reason,
          lines: [
            for (final l in result.lines)
              DebitNoteTicketLine(
                concept: l.concept.trim(),
                amount: l.amount,
                itbisRate: l.itbisRate.toDouble(),
              ),
          ],
        );
      }
    } catch (_) {
      // La nota ya está emitida; se puede reimprimir desde la lista.
    }
    if (!mounted) return;
    AppToast.success(context, debitNoteResultMessage(result.server));
    _load();
  }

  void _reportOutcome(AnnulmentProcessOutcome outcome) {
    if (!outcome.annulled && outcome.error != null) {
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('No se pudo anular'),
          content: Text(outcome.error!),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cerrar'),
            ),
          ],
        ),
      );
    } else {
      final pending = outcome.creditNotes.where((n) => n.needsAttention);
      if (pending.isNotEmpty) {
        AppToast.info(context, pending.first.message);
      } else if (outcome.creditNotes.any((n) => n.hasNote)) {
        AppToast.success(context, 'Nota de crédito emitida.');
      }
    }
    _load();
  }

  // ── Pendientes y reimpresión ───────────────────────────────────────────

  Future<void> _issuePending(Map<String, dynamic> row) async {
    final id = row['id']?.toString() ?? '';
    if (id.isEmpty) return;
    final reason = row['cancellation_reason']?.toString().trim() ?? '';
    final outcome = await showCreditNoteRetryDialog(
      context,
      ref,
      fiscalDocumentId: id,
      reason: reason.isEmpty ? 'Anulación' : reason,
    );
    if (!mounted) return;
    _reportOutcome(outcome);
  }

  Future<void> _reprint(Map<String, dynamic> row) async {
    final id = row['id']?.toString() ?? '';
    if (id.isEmpty) return;
    try {
      final repo = ref.read(salesRepositoryProvider);
      final note = await repo.getFiscalDocumentById(id);
      if (note == null || !mounted) return;
      if (_isDebit(row)) {
        final lines = await repo.getFiscalDocumentItems(id);
        if (!mounted) return;
        await CreditNotePrinting.printDebitThermal(
          context,
          ref,
          note: note,
          originalNcf: row['original_ncf']?.toString() ?? '',
          originalIssuedAt: AppTime.tryParseServerToAst(
            row['original_issued_at'],
          ),
          reason: row['modification_reason']?.toString(),
          lines: [for (final l in lines) DebitNoteTicketLine.fromRow(l)],
          isReprint: true,
        );
        return;
      }
      await CreditNotePrinting.printThermal(
        context,
        ref,
        note: note,
        originalNcf: row['original_ncf']?.toString() ?? '',
        originalIssuedAt: AppTime.tryParseServerToAst(row['original_issued_at']),
        reason: row['modification_reason']?.toString(),
        isReprint: true,
      );
    } catch (e) {
      if (!mounted) return;
      AppToast.info(context, FriendlyError.humanize('No se pudo reimprimir: $e'));
    }
  }

  // ── UI ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.black87),
          onPressed: () => context.go(AppRoutes.settings),
        ),
        title: const Text(
          'Notas de crédito y débito',
          style: TextStyle(color: Colors.black87, fontWeight: FontWeight.bold),
        ),
        backgroundColor: Colors.white,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: 'Actualizar',
            icon: const Icon(Icons.refresh, color: Colors.black87),
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    _IntroCard(
                      onNew: _businessId == null ? null : _newCreditNote,
                      onNewDebit: _businessId == null ? null : _newDebitNote,
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      _Banner(message: _error!, color: AppColors.destructive),
                    ],
                    if (!_hasNoteSequence) ...[
                      const SizedBox(height: 12),
                      _Banner(
                        message:
                            'No hay secuencia de notas de crédito activa '
                            '(B04 para papel, E34 para electrónica). Sin ella '
                            'la venta se anula pero la nota queda pendiente.',
                        color: AppColors.warning,
                        actionLabel: 'Cargar secuencia',
                        onAction: () =>
                            context.go(AppRoutes.settingsFiscalReceipts),
                      ),
                    ],
                    if (_pending.isNotEmpty) ...[
                      const SizedBox(height: 20),
                      _SectionTitle(
                        title: 'Pendientes (${_pending.length})',
                        subtitle:
                            'Facturas de crédito fiscal anuladas que todavía no '
                            'tienen su nota.',
                      ),
                      for (final row in _pending)
                        _PendingTile(
                          ncf: row['ncf_number']?.toString() ?? '—',
                          when: _when(row['cancelled_at']),
                          total: _money(row['total']),
                          reason: row['cancellation_reason']?.toString(),
                          onIssue: () => _issuePending(row),
                        ),
                    ],
                    const SizedBox(height: 20),
                    _SectionTitle(
                      title: 'Emitidas (${_notes.length})',
                      subtitle: 'Las más recientes primero.',
                    ),
                    if (_notes.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 24),
                        child: Center(
                          child: Text(
                            'Todavía no hay notas de crédito ni de débito.',
                            style: TextStyle(color: MangoColors.muted),
                          ),
                        ),
                      ),
                    for (final row in _notes)
                      _NoteTile(
                        isDebit: _isDebit(row),
                        ncf: row['ncf_number']?.toString() ?? '—',
                        originalNcf: row['original_ncf']?.toString(),
                        customer: row['customer_name']?.toString(),
                        when: _when(row['issued_at']),
                        total: _money(row['total']),
                        status: _statusLabel(row),
                        statusColor: _statusColor(row),
                        onReprint: () => _reprint(row),
                      ),
                  ],
                ),
              ),
      ),
    );
  }

  static bool _isDebit(Map<String, dynamic> row) =>
      const {'E33', 'B03'}.contains(row['ncf_type']?.toString());

  static String _statusLabel(Map<String, dynamic> row) {
    if (row['status']?.toString() == 'cancelled') return 'Anulada';
    if (row['is_electronic'] != true) return 'Papel';
    switch (row['ecf_status']?.toString()) {
      case 'accepted':
        return 'Aceptada DGII';
      case 'sent':
        return 'Enviada';
      case 'rejected':
        return 'Rechazada DGII';
      default:
        return 'En cola';
    }
  }

  static Color _statusColor(Map<String, dynamic> row) {
    if (row['status']?.toString() == 'cancelled') return MangoColors.muted;
    if (row['is_electronic'] != true) return MangoColors.darkGray;
    switch (row['ecf_status']?.toString()) {
      case 'accepted':
        return AppColors.success;
      case 'rejected':
        return AppColors.destructive;
      default:
        return AppColors.warning;
    }
  }
}

/// Buscar la factura por NCF y confirmar. Devuelve la fila del comprobante
/// (con su pago) si se puede anular con nota; null si se cerró.
class _FindInvoiceDialog extends ConsumerStatefulWidget {
  const _FindInvoiceDialog({required this.businessId, required this.money});

  final String businessId;
  final String Function(Object?) money;

  @override
  ConsumerState<_FindInvoiceDialog> createState() => _FindInvoiceDialogState();
}

class _FindInvoiceDialogState extends ConsumerState<_FindInvoiceDialog> {
  final _ncf = TextEditingController();
  bool _searching = false;
  String? _message;
  Map<String, dynamic>? _doc;

  @override
  void dispose() {
    _ncf.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final ncf = _ncf.text.trim();
    if (ncf.isEmpty || _searching) return;
    setState(() {
      _searching = true;
      _message = null;
      _doc = null;
    });
    try {
      final doc = await ref
          .read(salesRepositoryProvider)
          .findFiscalDocumentForCreditNote(widget.businessId, ncf);
      if (!mounted) return;
      setState(() {
        _searching = false;
        if (doc == null) {
          _message = 'No hay un comprobante ${ncf.toUpperCase()} en este '
              'negocio.';
        } else {
          _message = creditNoteBlockReason(doc);
          _doc = _message == null ? doc : null;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _message = FriendlyError.humanize('No se pudo buscar: $e');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final doc = _doc;
    return AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      title: const Text(
        'Nueva nota de crédito',
        style: TextStyle(fontWeight: FontWeight.w800),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Escribe el NCF de la factura de crédito fiscal (B01 o E31). La '
              'nota cubre la factura completa y la venta se anula.',
              style: TextStyle(color: MangoColors.muted, fontSize: 13),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _ncf,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _search(),
              decoration: InputDecoration(
                labelText: 'NCF',
                hintText: 'Ej: E310000000123',
                border: const OutlineInputBorder(),
                suffixIcon: _searching
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : IconButton(
                        tooltip: 'Buscar',
                        icon: const Icon(Icons.search),
                        onPressed: _search,
                      ),
              ),
            ),
            if (_message != null) ...[
              const SizedBox(height: 12),
              _Banner(message: _message!, color: AppColors.warning),
            ],
            if (doc != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  border: Border.all(color: MangoColors.cardBorder),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      doc['ncf_number']?.toString() ?? '',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        doc['customer_name']?.toString() ?? '',
                        if ((doc['customer_rnc']?.toString() ?? '').isNotEmpty)
                          'RNC ${doc['customer_rnc']}',
                      ].where((s) => s.isNotEmpty).join(' · '),
                      style: const TextStyle(color: MangoColors.muted),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Total ${widget.money(doc['total'])}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: MangoColors.primaryOrange,
            foregroundColor: Colors.white,
          ),
          onPressed: doc == null ? null : () => Navigator.pop(context, doc),
          child: const Text('Anular y emitir nota'),
        ),
      ],
    );
  }
}

class _IntroCard extends StatelessWidget {
  const _IntroCard({required this.onNew, required this.onNewDebit});

  final VoidCallback? onNew;
  final VoidCallback? onNewDebit;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: MangoColors.cardBorder),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Solo las facturas de crédito fiscal (B01 y E31) llevan nota de '
            'crédito. Sale sola al anular la venta en el Historial; aquí '
            'puedes emitirla buscando la factura por su NCF, terminar las '
            'pendientes y reimprimir las emitidas. La nota de débito suma un '
            'cargo a cualquier factura de venta sin anularla.',
            style: TextStyle(color: MangoColors.darkGray, height: 1.4),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: MangoColors.primaryOrange,
                  foregroundColor: Colors.white,
                ),
                onPressed: onNew,
                icon: const Icon(Icons.add),
                label: const Text('Nueva nota de crédito'),
              ),
              OutlinedButton.icon(
                onPressed: onNewDebit,
                icon: const Icon(Icons.add),
                label: const Text('Nueva nota de débito'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: MangoColors.darkGray,
            ),
          ),
          Text(
            subtitle,
            style: const TextStyle(fontSize: 12, color: MangoColors.muted),
          ),
        ],
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.message,
    required this.color,
    this.actionLabel,
    this.onAction,
  });

  final String message;
  final Color color;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        border: Border.all(color: color.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            message,
            style: TextStyle(color: color, fontWeight: FontWeight.w600),
          ),
          if (actionLabel != null && onAction != null)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(onPressed: onAction, child: Text(actionLabel!)),
            ),
        ],
      ),
    );
  }
}

class _PendingTile extends StatelessWidget {
  const _PendingTile({
    required this.ncf,
    required this.when,
    required this.total,
    required this.reason,
    required this.onIssue,
  });

  final String ncf;
  final String when;
  final String total;
  final String? reason;
  final VoidCallback onIssue;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: Colors.white,
      surfaceTintColor: Colors.white,
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(ncf, style: const TextStyle(fontWeight: FontWeight.w800)),
                Text(
                  'Anulada $when · $total',
                  style: const TextStyle(color: MangoColors.muted),
                ),
                if (reason != null && reason!.trim().isNotEmpty)
                  Text(
                    reason!,
                    style: const TextStyle(
                      color: MangoColors.muted,
                      fontSize: 12,
                    ),
                  ),
              ],
            ),
            OutlinedButton(
              onPressed: onIssue,
              child: const Text('Emitir nota'),
            ),
          ],
        ),
      ),
    );
  }
}

class _NoteTile extends StatelessWidget {
  const _NoteTile({
    required this.isDebit,
    required this.ncf,
    required this.originalNcf,
    required this.customer,
    required this.when,
    required this.total,
    required this.status,
    required this.statusColor,
    required this.onReprint,
  });

  final bool isDebit;
  final String ncf;
  final String? originalNcf;
  final String? customer;
  final String when;
  final String total;
  final String status;
  final Color statusColor;
  final VoidCallback onReprint;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: Colors.white,
      surfaceTintColor: Colors.white,
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        ncf,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      Text(
                        status,
                        style: TextStyle(
                          color: statusColor,
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                  Text(
                    '${isDebit ? 'Débito · modifica' : 'Crédito · anula'} '
                    '${originalNcf ?? '—'} · $when',
                    style: const TextStyle(color: MangoColors.muted),
                  ),
                  if (customer != null && customer!.trim().isNotEmpty)
                    Text(
                      customer!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: MangoColors.muted,
                        fontSize: 12,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(total, style: const TextStyle(fontWeight: FontWeight.w800)),
            IconButton(
              tooltip: 'Reimprimir',
              icon: const Icon(Icons.print_outlined),
              onPressed: onReprint,
            ),
          ],
        ),
      ),
    );
  }
}
