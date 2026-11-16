import 'ncf_types.dart';

/// Nota de venta: documento NO fiscal que el cajero elige A MANO en cada
/// cobro. Solo se ofrece a consumidor final (B02/E32) pagado completo en
/// efectivo; el servidor vuelve a exigir lo mismo al emitirla.
///
/// Nunca se preselecciona: el cobro arranca siempre con comprobante. No hay
/// cupo ni ciclo de «N notas por factura» (quitado el 16-nov-2026). El switch
/// del negocio se maneja desde el dashboard, no desde la POS.
class SalesNotePolicy {
  final bool enabled;

  const SalesNotePolicy({required this.enabled});

  static bool isConsumerFinal(String? fiscalType) =>
      const {'B02', 'E32'}.contains(fullNcfCode(fiscalType));

  /// Si el cajero PUEDE elegir nota de venta en este cobro.
  bool allowsNote({
    required String? fiscalType,
    required Iterable<String> paymentMethodCodes,
  }) {
    final methods = paymentMethodCodes.toList();
    return enabled &&
        isConsumerFinal(fiscalType) &&
        methods.isNotEmpty &&
        methods.every((code) => code.trim().toLowerCase() == 'cash');
  }
}
