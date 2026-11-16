// Nueva nota de débito (E33 / B03) — 20261116_0003.
//
// Se busca la factura por NCF, se escriben los cargos (concepto + monto sin
// ITBIS, con o sin ITBIS 18 %) y el motivo. Es SOLO el documento: el cargo
// queda a crédito y el cobro se registra aparte. La factura original sigue
// viva. Devuelve el resultado del servidor (status issued/already_issued) con
// la factura y las líneas, o null si se cerró.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import 'package:mangopos/app/theme/mango_colors.dart';
import 'package:mangopos/core/fiscal/ncf_types.dart';
import 'package:mangopos/core/theme/app_colors.dart';
import 'package:mangopos/core/utils/friendly_error.dart';
import 'package:mangopos/presentation/sales/viewmodel/sales_viewmodel.dart';

import 'debit_note_rules.dart';

/// Resultado de un diálogo que emitió la nota.
class DebitNoteDialogResult {
  const DebitNoteDialogResult({
    required this.server,
    required this.original,
    required this.lines,
    required this.reason,
  });

  final Map<String, dynamic> server;
  final Map<String, dynamic> original;
  final List<DebitNoteLine> lines;
  final String reason;
}

class DebitNoteDialog extends ConsumerStatefulWidget {
  const DebitNoteDialog({
    super.key,
    required this.businessId,
    required this.money,
  });

  final String businessId;
  final String Function(Object?) money;

  @override
  ConsumerState<DebitNoteDialog> createState() => _DebitNoteDialogState();
}

class _LineControllers {
  final concept = TextEditingController();
  final amount = TextEditingController();
  bool itbis = true;

  void dispose() {
    concept.dispose();
    amount.dispose();
  }

  DebitNoteLine get line => DebitNoteLine(
    concept: concept.text,
    amount: double.tryParse(amount.text.replaceAll(',', '').trim()) ?? 0,
    itbisRate: itbis ? 18 : 0,
  );
}

class _DebitNoteDialogState extends ConsumerState<DebitNoteDialog> {
  final _ncf = TextEditingController();
  final _reason = TextEditingController();
  final List<_LineControllers> _lines = [_LineControllers()];

  /// Uno por diálogo: si el botón se toca dos veces (o la red reintenta), el
  /// servidor devuelve la misma nota en vez de emitir otra.
  final String _requestId = const Uuid().v4();

  bool _searching = false;
  bool _issuing = false;
  String? _searchMessage;
  String? _issueMessage;
  Map<String, dynamic>? _doc;

  @override
  void dispose() {
    _ncf.dispose();
    _reason.dispose();
    for (final l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  List<DebitNoteLine> get _validLines =>
      _lines.map((c) => c.line).where((l) => l.isValid).toList();

  bool get _canIssue =>
      _doc != null &&
      !_issuing &&
      _reason.text.trim().isNotEmpty &&
      _lines.isNotEmpty &&
      _lines.every((c) => c.line.isValid);

  Future<void> _search() async {
    final ncf = _ncf.text.trim();
    if (ncf.isEmpty || _searching || _issuing) return;
    setState(() {
      _searching = true;
      _searchMessage = null;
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
          _searchMessage =
              'No hay un comprobante ${ncf.toUpperCase()} en este negocio.';
        } else {
          _searchMessage = debitNoteBlockReason(doc);
          _doc = _searchMessage == null ? doc : null;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _searchMessage = FriendlyError.humanize('No se pudo buscar: $e');
      });
    }
  }

  Future<void> _issue() async {
    final doc = _doc;
    if (doc == null || !_canIssue) return;
    final lines = _lines.map((c) => c.line).toList();
    final reason = _reason.text.trim();
    setState(() {
      _issuing = true;
      _issueMessage = null;
    });
    try {
      final result = await ref
          .read(salesRepositoryProvider)
          .issueDebitNote(
            fiscalDocumentId: doc['id'].toString(),
            lines: [for (final l in lines) l.toRpc()],
            reason: reason,
            requestId: _requestId,
          );
      if (!mounted) return;
      final status = result['status']?.toString();
      if (status == 'issued' || status == 'already_issued') {
        Navigator.pop(
          context,
          DebitNoteDialogResult(
            server: result,
            original: doc,
            lines: lines,
            reason: reason,
          ),
        );
        return;
      }
      setState(() {
        _issuing = false;
        _issueMessage = debitNoteResultMessage(result);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _issuing = false;
        _issueMessage = FriendlyError.humanize(
          'No se pudo emitir la nota de débito: $e',
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final doc = _doc;
    final totals = DebitNoteTotals.of(_validLines);
    return AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      title: const Text(
        'Nueva nota de débito',
        style: TextStyle(fontWeight: FontWeight.w800),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Suma un cargo a una factura ya emitida (crédito fiscal, '
                'consumo, regímenes especiales o gubernamental). La factura '
                'sigue igual; el cargo queda a crédito y se cobra aparte.',
                style: TextStyle(color: MangoColors.muted, fontSize: 13),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _ncf,
                autofocus: true,
                enabled: !_issuing,
                textCapitalization: TextCapitalization.characters,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _search(),
                decoration: InputDecoration(
                  labelText: 'NCF de la factura',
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
              if (_searchMessage != null) ...[
                const SizedBox(height: 12),
                _Note(message: _searchMessage!, color: AppColors.warning),
              ],
              if (doc != null) ...[
                const SizedBox(height: 12),
                _InvoiceSummary(doc: doc, money: widget.money),
                const SizedBox(height: 16),
                const Text(
                  'Cargos',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                for (var i = 0; i < _lines.length; i++)
                  _LineEditor(
                    key: ObjectKey(_lines[i]),
                    controllers: _lines[i],
                    enabled: !_issuing,
                    canRemove: _lines.length > 1,
                    onChanged: () => setState(() {}),
                    onRemove: () => setState(() {
                      _lines.removeAt(i).dispose();
                    }),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _issuing || _lines.length >= 50
                        ? null
                        : () => setState(() => _lines.add(_LineControllers())),
                    icon: const Icon(Icons.add),
                    label: const Text('Agregar concepto'),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _reason,
                  enabled: !_issuing,
                  maxLength: 90,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Motivo (va a la DGII)',
                    hintText: 'Ej: Servicio adicional no facturado',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                _TotalsBox(totals: totals, money: widget.money),
              ],
              if (_issueMessage != null) ...[
                const SizedBox(height: 12),
                _Note(message: _issueMessage!, color: AppColors.destructive),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _issuing ? null : () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: MangoColors.primaryOrange,
            foregroundColor: Colors.white,
          ),
          onPressed: _canIssue ? _issue : null,
          child: _issuing
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : Text(
                  totals.total > 0
                      ? 'Emitir nota de ${widget.money(totals.total)}'
                      : 'Emitir nota de débito',
                ),
        ),
      ],
    );
  }
}

class _InvoiceSummary extends StatelessWidget {
  const _InvoiceSummary({required this.doc, required this.money});

  final Map<String, dynamic> doc;
  final String Function(Object?) money;

  @override
  Widget build(BuildContext context) {
    return Container(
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
            '${doc['ncf_number']} · ${ncfTypeName(doc['ncf_type']?.toString())}',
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
            'Total factura ${money(doc['total'])}',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

class _LineEditor extends StatelessWidget {
  const _LineEditor({
    super.key,
    required this.controllers,
    required this.enabled,
    required this.canRemove,
    required this.onChanged,
    required this.onRemove,
  });

  final _LineControllers controllers;
  final bool enabled;
  final bool canRemove;
  final VoidCallback onChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: controllers.concept,
                  enabled: enabled,
                  maxLength: 80,
                  onChanged: (_) => onChanged(),
                  decoration: const InputDecoration(
                    labelText: 'Concepto',
                    isDense: true,
                    counterText: '',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: TextField(
                  controller: controllers.amount,
                  enabled: enabled,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                  ],
                  onChanged: (_) => onChanged(),
                  decoration: const InputDecoration(
                    labelText: 'Monto sin ITBIS',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              if (canRemove)
                IconButton(
                  tooltip: 'Quitar concepto',
                  onPressed: enabled ? onRemove : null,
                  icon: const Icon(Icons.close),
                ),
            ],
          ),
          Row(
            children: [
              Checkbox(
                value: controllers.itbis,
                onChanged: enabled
                    ? (v) {
                        controllers.itbis = v ?? true;
                        onChanged();
                      }
                    : null,
              ),
              const Text('Lleva ITBIS 18 %'),
            ],
          ),
        ],
      ),
    );
  }
}

class _TotalsBox extends StatelessWidget {
  const _TotalsBox({required this.totals, required this.money});

  final DebitNoteTotals totals;
  final String Function(Object?) money;

  @override
  Widget build(BuildContext context) {
    Widget row(String label, double value, {bool bold = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
              ),
            ),
          ),
          Text(
            money(value),
            style: TextStyle(
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
            ),
          ),
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: MangoColors.sidebarBg.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          if (totals.taxable > 0) row('Gravado', totals.taxable),
          if (totals.exempt > 0) row('Exento', totals.exempt),
          if (totals.itbis > 0) row('ITBIS 18 %', totals.itbis),
          row('Total de la nota', totals.total, bold: true),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.message, required this.color});

  final String message;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(message, style: TextStyle(color: color, fontSize: 13)),
    );
  }
}
