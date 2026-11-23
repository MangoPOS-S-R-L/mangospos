import 'ncf_types.dart';

/// Nota de venta: documento NO fiscal para consumidor final (B02/E32) pagado
/// completo en efectivo. Cuando está habilitada, se preselecciona por defecto
/// respetando el ciclo de notas antes de requerir una factura con comprobante.
/// El switch y el límite se configuran desde la app dashboard; la POS solo los lee.
class SalesNotePolicy {
  final bool enabled;
  final int notesBeforeInvoice;
  final int currentCount;

  const SalesNotePolicy({
    required this.enabled,
    this.notesBeforeInvoice = 3,
    this.currentCount = 0,
  });

  static bool isConsumerFinal(String? fiscalType) =>
      const {'B02', 'E32'}.contains(fullNcfCode(fiscalType));

  /// Si este cobro califica para nota de venta según método de pago,
  /// comprobante y límite del ciclo vigente.
  bool allowsNote({
    required String? fiscalType,
    required Iterable<String> paymentMethodCodes,
  }) {
    final methods = paymentMethodCodes.toList();
    return enabled &&
        notesBeforeInvoice > 0 &&
        currentCount < notesBeforeInvoice &&
        isConsumerFinal(fiscalType) &&
        methods.isNotEmpty &&
        methods.every((code) => code.trim().toLowerCase() == 'cash');
  }

  /// Indica si la nota de venta debe preseleccionarse automáticamente al
  /// configurar el cobro.
  bool shouldSelectNote({
    required String? fiscalType,
    required Iterable<String> paymentMethodCodes,
  }) => allowsNote(
    fiscalType: fiscalType,
    paymentMethodCodes: paymentMethodCodes,
  );
}
