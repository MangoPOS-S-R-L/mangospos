import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../../data/models/sales_models.dart';

/// Qué decidió el cajero ante productos sin enviar al pedir la Pre-Cuenta.
enum UnsentPrecheckChoice { send, printAnyway, cancel }

/// A partir de esta edad lo más probable es que el producto ya haya salido
/// desde otro equipo y solo falte la confirmación (p. ej. impreso por LAN).
const Duration kUnsentLikelyAlreadySentAge = Duration(minutes: 10);

const Color _textSecondary = Color(0xFF7A7A7A);
const Color _warning = Color(0xFFB45309);

/// «hace 58 min», «hace 1 h 5 min». Una hora futura (reloj corrido) cuenta
/// como recién agregado.
String unsentItemAgeLabel(Duration age) {
  final minutes = age.isNegative ? 0 : age.inMinutes;
  if (minutes < 1) return 'hace menos de 1 min';
  if (minutes < 60) return 'hace $minutes min';
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  return rest == 0 ? 'hace $hours h' : 'hace $hours h $rest min';
}

/// Pre-Cuenta con productos que el servidor todavía tiene sin enviar a cocina.
///
/// «Imprimir igual» es la acción principal: el caso real (17-oct) fue una
/// ronda que ya había salido por LAN desde otra tablet con la confirmación
/// pendiente; el cajero tocó «Enviar a cocina» al final de la comida y la
/// cocina recibió la comanda entera otra vez. Enviar sigue disponible, pero
/// pide confirmación. Null = se cerró sin elegir.
Future<UnsentPrecheckChoice?> showUnsentItemsPrecheckDialog(
  BuildContext context,
  List<OrderItem> unsent, {
  required bool canSend,
  DateTime Function() now = DateTime.now,
}) {
  final qty = NumberFormat('#,##0.##');
  final at = now();
  Duration ageOf(OrderItem item) => at.difference(item.createdAt);
  final oldest = unsent.isEmpty
      ? Duration.zero
      : unsent.map(ageOf).reduce((a, b) => a > b ? a : b);
  final likelyAlreadySent = oldest > kUnsentLikelyAlreadySentAge;

  return showDialog<UnsentPrecheckChoice>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Hay productos sin enviar a cocina'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final item in unsent)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text.rich(
                  TextSpan(
                    text: '${qty.format(item.quantity)} × ${item.productName}',
                    children: [
                      TextSpan(
                        text: ' · ${unsentItemAgeLabel(ageOf(item))}',
                        style: const TextStyle(color: _textSecondary),
                      ),
                    ],
                  ),
                ),
              ),
            if (likelyAlreadySent) ...[
              const SizedBox(height: 12),
              const Text(
                'Llevan más de 10 minutos: es probable que ya hayan salido '
                'desde otro equipo.',
                style: TextStyle(color: _warning, fontWeight: FontWeight.w600),
              ),
            ],
            const SizedBox(height: 12),
            const Text(
              'Si ya salieron de la barra o la cocina, puedes imprimir la '
              'precuenta igual.',
              style: TextStyle(color: _textSecondary),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(UnsentPrecheckChoice.cancel),
          child: const Text('Cancelar'),
        ),
        if (canSend)
          TextButton(
            onPressed: () async {
              final confirmed = await _confirmSendAgain(ctx);
              if (confirmed && ctx.mounted) {
                Navigator.of(ctx).pop(UnsentPrecheckChoice.send);
              }
            },
            child: const Text('Enviar a cocina'),
          ),
        FilledButton(
          onPressed: () =>
              Navigator.of(ctx).pop(UnsentPrecheckChoice.printAnyway),
          child: const Text('Imprimir igual'),
        ),
      ],
    ),
  );
}

Future<bool> _confirmSendAgain(BuildContext context) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('¿Enviar a cocina?'),
      content: const Text(
        'Si estos productos ya salieron desde otro equipo, la cocina los '
        'recibirá dos veces. ¿Enviar de todas formas?',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('No enviar'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Enviar de todas formas'),
        ),
      ],
    ),
  );
  return confirmed == true;
}
