import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:mangopos/core/currency/business_currency.dart';
import 'package:mangopos/core/theme/app_colors.dart';
import 'package:mangopos/core/theme/app_radius.dart';
import 'package:mangopos/core/theme/app_spacing.dart';

import '../../state/customer_credit_group.dart';

/// Una tarjeta por cliente en Cuentas por Cobrar: lo que debe sumando todas
/// sus facturas, con «Abonar» al total. Al abrirla salen sus facturas una
/// por una ([creditBuilder]), en el orden en que se pagan.
class CustomerCreditGroupCard extends StatelessWidget {
  final CustomerCreditGroup group;
  final BusinessCurrency currency;
  final bool expanded;
  final VoidCallback onToggle;

  /// null = sin permiso para abonar o sin saldo.
  final VoidCallback? onAbono;
  final Widget statusChip;
  final Widget Function(Map<String, dynamic> credit) creditBuilder;

  const CustomerCreditGroupCard({
    super.key,
    required this.group,
    required this.currency,
    required this.expanded,
    required this.onToggle,
    required this.onAbono,
    required this.statusChip,
    required this.creditBuilder,
  });

  @override
  Widget build(BuildContext context) {
    final dateFmt = DateFormat('dd/MM/yyyy');
    final due = group.nextDueDate;
    final count = group.credits.length;
    final ncfs = [
      for (final c in group.credits)
        if ((c['ncf'] as String? ?? '').isNotEmpty) c['ncf'] as String,
    ];

    return Container(
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(
          color: group.hasOverdue
              ? Colors.redAccent.withValues(alpha: 0.5)
              : AppColors.border,
        ),
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(AppRadius.card),
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
                vertical: AppSpacing.md,
              ),
              child: Row(
                children: [
                  Icon(
                    expanded ? Icons.expand_less : Icons.expand_more,
                    color: AppColors.mutedForeground,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    flex: 3,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          group.name,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            color: AppColors.foreground,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [
                            '$count factura${count == 1 ? '' : 's'}',
                            if (ncfs.isNotEmpty)
                              ncfs.length <= 2
                                  ? ncfs.join(', ')
                                  : '${ncfs.take(2).join(', ')}…',
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.mutedForeground,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    flex: 2,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Próximo vencimiento',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.mutedForeground,
                          ),
                        ),
                        Text(
                          due != null ? dateFmt.format(due) : '—',
                          style: TextStyle(
                            fontWeight: FontWeight.w500,
                            color: group.hasOverdue
                                ? Colors.redAccent
                                : AppColors.foreground,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    flex: 2,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Debe',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.mutedForeground,
                          ),
                        ),
                        Text(
                          currency.formatAmount(group.openBalance),
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            color: AppColors.foreground,
                          ),
                        ),
                        if (group.openOriginal > 0)
                          Text(
                            'de ${currency.formatAmount(group.openOriginal)}',
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.mutedForeground,
                            ),
                          ),
                      ],
                    ),
                  ),
                  statusChip,
                  const SizedBox(width: AppSpacing.lg),
                  if (onAbono != null)
                    FilledButton.tonal(
                      onPressed: onAbono,
                      child: const Text('Abonar'),
                    ),
                  // Mismo ancho que el menú de las tarjetas sueltas: los
                  // botones quedan alineados en la lista.
                  const SizedBox(width: 48),
                ],
              ),
            ),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.xxl,
                0,
                AppSpacing.md,
                AppSpacing.md,
              ),
              child: Column(
                children: [
                  for (final c in group.credits) ...[
                    const SizedBox(height: AppSpacing.sm),
                    creditBuilder(c),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}
