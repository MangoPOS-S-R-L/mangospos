import 'package:flutter/material.dart';
import 'package:mangopos/core/fiscal/ncf_types.dart';
import 'package:mangopos/core/theme/app_colors.dart';
import 'package:mangopos/core/theme/app_spacing.dart';
import 'package:mangopos/services/dgii_lookup_service.dart';

import '../../state/credit_ncf_change.dart';

/// Lo que el usuario confirmó en [ChangeCreditNcfDialog].
class ChangeCreditNcfRequest {
  final String type;
  final String? rnc;
  final String? name;
  final String? reason;

  const ChangeCreditNcfRequest({
    required this.type,
    this.rnc,
    this.name,
    this.reason,
  });
}

/// Elegir el comprobante nuevo de una venta a crédito y el comprador.
class ChangeCreditNcfDialog extends StatefulWidget {
  /// El comprobante actual; null si la lista no pudo saber cuál es (cuenta
  /// dividida): el servidor lo resuelve al confirmar.
  final CreditInvoiceInfo? current;
  final List<String> targets;
  final String customerLabel;
  final String? initialRnc;
  final String? initialName;
  final DgiiLookupService? lookup;

  const ChangeCreditNcfDialog({
    super.key,
    required this.current,
    required this.targets,
    required this.customerLabel,
    this.initialRnc,
    this.initialName,
    this.lookup,
  });

  @override
  State<ChangeCreditNcfDialog> createState() => _ChangeCreditNcfDialogState();
}

class _ChangeCreditNcfDialogState extends State<ChangeCreditNcfDialog> {
  late final TextEditingController _rncCtrl;
  late final TextEditingController _nameCtrl;
  final TextEditingController _reasonCtrl = TextEditingController();
  String? _type;
  bool _looking = false;
  String? _lookupMessage;

  @override
  void initState() {
    super.initState();
    _rncCtrl = TextEditingController(text: widget.initialRnc ?? '');
    _nameCtrl = TextEditingController(text: widget.initialName ?? '');
    // Lo que el cliente suele venir a pedir: crédito fiscal.
    _type = widget.targets.firstWhere(
      (t) => fullNcfCode(t) == 'E31' || fullNcfCode(t) == 'B01',
      orElse: () => widget.targets.length == 1 ? widget.targets.first : '',
    );
    if (_type!.isEmpty) _type = null;
  }

  @override
  void dispose() {
    _rncCtrl.dispose();
    _nameCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
  }

  String get _rncDigits => _rncCtrl.text.replaceAll(RegExp(r'\D'), '');

  bool get _rncOk => _rncDigits.length == 9 || _rncDigits.length == 11;

  bool get _needsRnc => _type != null && ncfRequiresBuyerRnc(_type);

  bool get _canSubmit => _type != null && (!_needsRnc || _rncOk);

  Future<void> _lookupRnc() async {
    if (!_rncOk) {
      setState(() => _lookupMessage =
          'El RNC lleva 9 dígitos y la cédula 11.');
      return;
    }
    setState(() {
      _looking = true;
      _lookupMessage = null;
    });
    try {
      final info =
          await (widget.lookup ?? DgiiLookupService()).lookupByRnc(_rncDigits);
      if (!mounted) return;
      setState(() {
        if (info == null) {
          _lookupMessage = 'La DGII no tiene ese RNC registrado.';
        } else {
          final name = (info.nombreRazonSocial ?? '').trim();
          if (name.isNotEmpty) _nameCtrl.text = name;
          _lookupMessage = (info.estado ?? '').trim().isEmpty
              ? null
              : 'DGII: ${info.estado}';
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() =>
            _lookupMessage = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _looking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.current;
    final type = _type;
    return AlertDialog(
      title: const Text('Cambiar comprobante'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                [
                  widget.customerLabel,
                  if (current != null)
                    'Actual: ${current.ncf} (${ncfTypeName(current.type)})',
                ].join(' · '),
                style: const TextStyle(color: AppColors.mutedForeground),
              ),
              const SizedBox(height: AppSpacing.lg),
              const Text(
                'Nuevo comprobante',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  for (final t in widget.targets)
                    ChoiceChip(
                      label: Text('$t · ${ncfTypeName(t)}'),
                      selected: type == t,
                      onSelected: (_) => setState(() => _type = t),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.lg),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _rncCtrl,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setState(() => _lookupMessage = null),
                      decoration: InputDecoration(
                        labelText: _needsRnc
                            ? 'RNC o cédula del cliente'
                            : 'RNC o cédula (opcional)',
                        border: const OutlineInputBorder(),
                        errorText: _needsRnc &&
                                _rncCtrl.text.isNotEmpty &&
                                !_rncOk
                            ? '9 dígitos (RNC) u 11 (cédula)'
                            : null,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: IconButton.outlined(
                      tooltip: 'Buscar en la DGII',
                      onPressed: _looking ? null : _lookupRnc,
                      icon: _looking
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.search),
                    ),
                  ),
                ],
              ),
              if (_lookupMessage != null)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.xs),
                  child: Text(
                    _lookupMessage!,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.mutedForeground,
                    ),
                  ),
                ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Nombre o razón social',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                controller: _reasonCtrl,
                decoration: const InputDecoration(
                  labelText: 'Motivo (opcional)',
                  hintText: 'Ej.: el cliente pidió crédito fiscal',
                  border: OutlineInputBorder(),
                ),
              ),
              if (type != null) ...[
                const SizedBox(height: AppSpacing.lg),
                Container(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    current == null
                        ? 'El comprobante actual se anula (con nota de '
                            'crédito si ya existe para la DGII) y se emite un '
                            '$type nuevo con los mismos montos.'
                        : ncfChangeExplanation(current, type),
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Volver'),
        ),
        FilledButton(
          onPressed: _canSubmit
              ? () {
                  String? opt(String v) => v.trim().isEmpty ? null : v.trim();
                  Navigator.pop(
                    context,
                    ChangeCreditNcfRequest(
                      type: type!,
                      rnc: _rncOk ? _rncDigits : null,
                      name: opt(_nameCtrl.text),
                      reason: opt(_reasonCtrl.text),
                    ),
                  );
                }
              : null,
          child: const Text('Cambiar comprobante'),
        ),
      ],
    );
  }
}
