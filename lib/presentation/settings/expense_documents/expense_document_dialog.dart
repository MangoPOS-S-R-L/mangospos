// Nuevo comprobante de compras (E41 / B11) o gasto menor (E43 / B13) —
// 20261116_0006.
//
// Compras: proveedor (nombre + RNC o cédula), contado o crédito, conceptos
// (cantidad, precio sin ITBIS, ITBIS 18 % o exento, bien o servicio) y el %
// que se le retiene a los servicios. Desde una compra llega todo lleno
// ([ExpenseDocumentPrefill]) y el NCF emitido queda en la compra.
// Gasto menor: conceptos exentos y una referencia opcional (no va a la DGII).
//
// Devuelve el resultado del servidor (status issued/already_issued), o null si
// se cerró.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import 'package:mangopos/app/theme/mango_colors.dart';
import 'package:mangopos/core/theme/app_colors.dart';
import 'package:mangopos/core/utils/friendly_error.dart';
import 'package:mangopos/presentation/sales/viewmodel/sales_viewmodel.dart';

import 'expense_document_rules.dart';

/// Datos con los que se abre el diálogo (por ejemplo, los de una compra).
class ExpenseDocumentPrefill {
  const ExpenseDocumentPrefill({
    this.supplierName,
    this.supplierRnc,
    this.lines = const [],
    this.purchaseOrderId,
    this.purchaseLabel,
    this.onCredit = false,
  });

  final String? supplierName;
  final String? supplierRnc;
  final List<ExpenseLine> lines;

  /// La compra a la que se le pone el NCF.
  final String? purchaseOrderId;

  /// Cómo se nombra la compra en el diálogo (ej. «Compra OC-0012»).
  final String? purchaseLabel;
  final bool onCredit;
}

class ExpenseDocumentDialogResult {
  const ExpenseDocumentDialogResult({
    required this.server,
    this.onCredit = false,
  });

  final Map<String, dynamic> server;

  /// Se emitió a crédito (solo compras).
  final bool onCredit;

  String get documentId => server['document_id']?.toString() ?? '';
  bool get isElectronic => server['is_electronic'] == true;
}

class ExpenseDocumentDialog extends ConsumerStatefulWidget {
  const ExpenseDocumentDialog({
    super.key,
    required this.businessId,
    required this.kind,
    required this.money,
    this.prefill = const ExpenseDocumentPrefill(),
  });

  final String businessId;
  final ExpenseDocumentKind kind;
  final String Function(Object?) money;
  final ExpenseDocumentPrefill prefill;

  @override
  ConsumerState<ExpenseDocumentDialog> createState() =>
      _ExpenseDocumentDialogState();
}

class _LineControllers {
  _LineControllers([ExpenseLine? line])
    : concept = TextEditingController(text: line?.concept ?? ''),
      quantity = TextEditingController(text: _num(line?.quantity ?? 1)),
      price = TextEditingController(
        text: line == null ? '' : _num(line.unitPrice),
      ),
      itbis = (line?.itbisRate ?? 0) > 0,
      isService = line?.isService ?? false;

  final TextEditingController concept;
  final TextEditingController quantity;
  final TextEditingController price;
  bool itbis;
  bool isService;

  void dispose() {
    concept.dispose();
    quantity.dispose();
    price.dispose();
  }

  ExpenseLine line({required bool allowItbis}) => ExpenseLine(
    concept: concept.text,
    quantity: _parse(quantity.text) ?? 0,
    unitPrice: _parse(price.text) ?? -1,
    itbisRate: allowItbis && itbis ? 18 : 0,
    isService: isService,
  );

  static String _num(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();
}

double? _parse(String raw) => double.tryParse(raw.replaceAll(',', '').trim());

class _ExpenseDocumentDialogState extends ConsumerState<ExpenseDocumentDialog> {
  late final _name = TextEditingController(
    text: widget.prefill.supplierName ?? '',
  );
  late final _rnc = TextEditingController(
    text: widget.prefill.supplierRnc ?? '',
  );
  final _itbisPct = TextEditingController(
    text: defaultItbisWithheldPct.toStringAsFixed(0),
  );
  final _isrPct = TextEditingController(
    text: defaultIsrWithheldPct.toStringAsFixed(0),
  );
  late final List<_LineControllers> _lines = widget.prefill.lines.isEmpty
      ? [_LineControllers()]
      : [for (final l in widget.prefill.lines) _LineControllers(l)];
  late bool _onCredit = widget.prefill.onCredit;

  /// Uno por diálogo: un doble toque devuelve el mismo comprobante.
  final String _requestId = const Uuid().v4();

  bool _issuing = false;
  String? _issueMessage;

  bool get _isPurchase => widget.kind == ExpenseDocumentKind.purchase;

  @override
  void dispose() {
    _name.dispose();
    _rnc.dispose();
    _itbisPct.dispose();
    _isrPct.dispose();
    for (final l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  List<ExpenseLine> get _currentLines => [
    for (final c in _lines) c.line(allowItbis: _isPurchase),
  ];

  double? get _itbisPctValue => _isPurchase ? _parse(_itbisPct.text) : 0;
  double? get _isrPctValue => _isPurchase ? _parse(_isrPct.text) : 0;

  bool _pctOk(double? v) => v != null && v >= 0 && v <= 100;

  bool get _hasServices => _lines.any((c) => c.isService);

  String? get _supplierProblem {
    if (!_isPurchase) return null;
    if (_name.text.trim().isEmpty) return 'Falta el nombre del proveedor.';
    if (supplierTaxIdDigits(_rnc.text) == null) {
      return 'El RNC (9 dígitos) o la cédula (11) del proveedor no es válido.';
    }
    return null;
  }

  bool get _canIssue =>
      !_issuing &&
      _supplierProblem == null &&
      _lines.isNotEmpty &&
      _currentLines.every((l) => l.isValid) &&
      _pctOk(_itbisPctValue) &&
      _pctOk(_isrPctValue);

  Future<void> _issue() async {
    if (!_canIssue) return;
    final lines = _currentLines;
    setState(() {
      _issuing = true;
      _issueMessage = null;
    });
    try {
      final result = await ref
          .read(salesRepositoryProvider)
          .issueExpenseDocument(
            businessId: widget.businessId,
            kind: widget.kind.rpc,
            lines: [for (final l in lines) l.toRpc()],
            supplierName: _name.text.trim().isEmpty ? null : _name.text.trim(),
            supplierRnc: _isPurchase ? supplierTaxIdDigits(_rnc.text) : null,
            purchaseOrderId: widget.prefill.purchaseOrderId,
            paymentType: _isPurchase && _onCredit ? 2 : 1,
            itbisWithheldPct: _itbisPctValue ?? 0,
            isrWithheldPct: _isrPctValue ?? 0,
            requestId: _requestId,
          );
      if (!mounted) return;
      final status = result['status']?.toString();
      if (status == 'issued' || status == 'already_issued') {
        Navigator.pop(
          context,
          ExpenseDocumentDialogResult(
            server: result,
            onCredit: _isPurchase && _onCredit,
          ),
        );
        return;
      }
      setState(() {
        _issuing = false;
        _issueMessage = expenseDocumentResultMessage(result);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _issuing = false;
        _issueMessage = FriendlyError.humanize(
          'No se pudo emitir el comprobante: $e',
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final totals = ExpenseTotals.of(
      _currentLines,
      itbisPct: _pctOk(_itbisPctValue) ? _itbisPctValue! : 0,
      isrPct: _pctOk(_isrPctValue) ? _isrPctValue! : 0,
    );
    final purchaseLabel = widget.prefill.purchaseLabel;
    return AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      title: Text(
        _isPurchase ? 'Comprobante de compras' : 'Gasto menor',
        style: const TextStyle(fontWeight: FontWeight.w800),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _isPurchase
                    ? 'Para lo que se le compra a alguien que no da NCF (un '
                          'informal o una persona física). El negocio emite el '
                          'comprobante a nombre del proveedor.'
                    : 'Para gastos chiquitos sin factura: parqueos, peajes, '
                          'taxis. Va todo exento y sin proveedor.',
                style: const TextStyle(color: MangoColors.muted, fontSize: 13),
              ),
              if (purchaseLabel != null) ...[
                const SizedBox(height: 8),
                Text(
                  '$purchaseLabel: el NCF emitido queda en la compra.',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ],
              const SizedBox(height: 16),
              if (_isPurchase) ...[
                TextField(
                  controller: _name,
                  enabled: !_issuing,
                  maxLength: 150,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Proveedor',
                    counterText: '',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _rnc,
                  enabled: !_issuing,
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9-]')),
                  ],
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'RNC o cédula del proveedor',
                    hintText: '9 u 11 dígitos',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Contado')),
                    ButtonSegment(value: true, label: Text('Crédito')),
                  ],
                  selected: {_onCredit},
                  onSelectionChanged: _issuing
                      ? null
                      : (v) => setState(() => _onCredit = v.first),
                ),
              ] else
                TextField(
                  controller: _name,
                  enabled: !_issuing,
                  maxLength: 150,
                  decoration: const InputDecoration(
                    labelText: 'Referencia (opcional, no va a la DGII)',
                    hintText: 'Ej: Parqueo Ágora',
                    counterText: '',
                    border: OutlineInputBorder(),
                  ),
                ),
              const SizedBox(height: 16),
              const Text(
                'Conceptos',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              for (var i = 0; i < _lines.length; i++)
                _LineEditor(
                  key: ObjectKey(_lines[i]),
                  controllers: _lines[i],
                  allowItbis: _isPurchase,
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
                  onPressed: _issuing || _lines.length >= maxExpenseLines
                      ? null
                      : () => setState(() => _lines.add(_LineControllers())),
                  icon: const Icon(Icons.add),
                  label: const Text('Agregar concepto'),
                ),
              ),
              if (_isPurchase && _hasServices) ...[
                const SizedBox(height: 8),
                const Text(
                  'Retención a los servicios',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: _PctField(
                        controller: _itbisPct,
                        label: 'ITBIS retenido %',
                        enabled: !_issuing,
                        onChanged: () => setState(() {}),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _PctField(
                        controller: _isrPct,
                        label: 'ISR retenido %',
                        enabled: !_issuing,
                        onChanged: () => setState(() {}),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              _TotalsBox(
                totals: totals,
                money: widget.money,
                isPurchase: _isPurchase,
              ),
              if (_supplierProblem != null &&
                  (_name.text.isNotEmpty || _rnc.text.isNotEmpty)) ...[
                const SizedBox(height: 12),
                _Note(message: _supplierProblem!, color: AppColors.warning),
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
                      ? 'Emitir comprobante de ${widget.money(totals.total)}'
                      : 'Emitir comprobante',
                ),
        ),
      ],
    );
  }
}

class _LineEditor extends StatelessWidget {
  const _LineEditor({
    super.key,
    required this.controllers,
    required this.allowItbis,
    required this.enabled,
    required this.canRemove,
    required this.onChanged,
    required this.onRemove,
  });

  final _LineControllers controllers;
  final bool allowItbis;
  final bool enabled;
  final bool canRemove;
  final VoidCallback onChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final numbers = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))];
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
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
              if (canRemove)
                IconButton(
                  tooltip: 'Quitar concepto',
                  onPressed: enabled ? onRemove : null,
                  icon: const Icon(Icons.close),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: controllers.quantity,
                  enabled: enabled,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: numbers,
                  onChanged: (_) => onChanged(),
                  decoration: const InputDecoration(
                    labelText: 'Cantidad',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: TextField(
                  controller: controllers.price,
                  enabled: enabled,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: numbers,
                  onChanged: (_) => onChanged(),
                  decoration: InputDecoration(
                    labelText: allowItbis ? 'Precio sin ITBIS' : 'Precio',
                    isDense: true,
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
            ],
          ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              if (allowItbis)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Checkbox(
                      value: controllers.itbis,
                      onChanged: enabled
                          ? (v) {
                              controllers.itbis = v ?? false;
                              onChanged();
                            }
                          : null,
                    ),
                    const Text('ITBIS 18 %'),
                  ],
                ),
              ChoiceChip(
                label: const Text('Bien'),
                selected: !controllers.isService,
                onSelected: enabled
                    ? (_) {
                        controllers.isService = false;
                        onChanged();
                      }
                    : null,
              ),
              ChoiceChip(
                label: const Text('Servicio'),
                selected: controllers.isService,
                onSelected: enabled
                    ? (_) {
                        controllers.isService = true;
                        onChanged();
                      }
                    : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PctField extends StatelessWidget {
  const _PctField({
    required this.controller,
    required this.label,
    required this.enabled,
    required this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final bool enabled;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final value = _parse(controller.text);
    final bad = value == null || value < 0 || value > 100;
    return TextField(
      controller: controller,
      enabled: enabled,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
      onChanged: (_) => onChanged(),
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        errorText: bad ? '0 a 100' : null,
        border: const OutlineInputBorder(),
      ),
    );
  }
}

class _TotalsBox extends StatelessWidget {
  const _TotalsBox({
    required this.totals,
    required this.money,
    required this.isPurchase,
  });

  final ExpenseTotals totals;
  final String Function(Object?) money;
  final bool isPurchase;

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
    final withheld = totals.itbisWithheld > 0 || totals.isrWithheld > 0;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: MangoColors.sidebarBg.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          if (totals.taxable > 0) row('Gravado', totals.taxable),
          if (totals.exempt > 0 && isPurchase) row('Exento', totals.exempt),
          if (totals.itbis > 0) row('ITBIS 18 %', totals.itbis),
          row('Total', totals.total, bold: true),
          if (withheld) ...[
            if (totals.itbisWithheld > 0)
              row('ITBIS retenido', -totals.itbisWithheld),
            if (totals.isrWithheld > 0)
              row('ISR retenido', -totals.isrWithheld),
            row('Neto a pagar al proveedor', totals.netToPay, bold: true),
          ],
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
