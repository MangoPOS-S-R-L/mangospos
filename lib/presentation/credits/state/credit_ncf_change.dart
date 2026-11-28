// Cambiar el comprobante de una venta a crédito (20261123_0006).
//
// El cliente se llevó la mercancía fiada con B02/E32 y vuelve pidiendo
// crédito fiscal, o al revés. `fn_credit_change_ncf_type` anula el
// comprobante y emite el nuevo con la misma venta y los mismos montos; si el
// viejo ya existe para la DGII (e-CF aceptado o B01), primero la nota de
// crédito que lo anula. Aquí vive lo que la app necesita para pedirlo y
// explicarlo antes de que el usuario confirme.

import 'package:mangopos/core/fiscal/ncf_types.dart';

/// El comprobante activo de una venta a crédito, tal como lo lee la lista.
class CreditInvoiceInfo {
  final String id;
  final String ncf;
  final String type;
  final bool isElectronic;
  final String? ecfStatus;

  /// Ya salió hacia la DGII (tiene `alanube_document_id`).
  final bool sentToDgii;
  final String? customerRnc;
  final String? customerName;
  final double total;

  const CreditInvoiceInfo({
    required this.id,
    required this.ncf,
    required this.type,
    required this.isElectronic,
    this.ecfStatus,
    this.sentToDgii = false,
    this.customerRnc,
    this.customerName,
    this.total = 0,
  });

  factory CreditInvoiceInfo.fromRow(Map<String, dynamic> row) =>
      CreditInvoiceInfo(
        id: '${row['id']}',
        ncf: '${row['ncf_number'] ?? ''}',
        type: '${row['ncf_type'] ?? ''}'.toUpperCase(),
        isElectronic: row['is_electronic'] == true,
        ecfStatus: row['ecf_status'] as String?,
        sentToDgii: '${row['alanube_document_id'] ?? ''}'.isNotEmpty,
        customerRnc: (row['customer_rnc'] as String?)?.trim(),
        customerName: (row['customer_name'] as String?)?.trim(),
        total: row['total'] is num ? (row['total'] as num).toDouble() : 0,
      );

  static CreditInvoiceInfo? of(Map<String, dynamic> credit) {
    final raw = credit['invoice'];
    return raw is CreditInvoiceInfo ? raw : null;
  }
}

/// Qué pasa con el comprobante viejo. Espejo del paso 4 de la función.
enum NcfChangeEffect {
  /// Se anula sin nota: B02 en papel, o e-CF que nunca llegó a la DGII.
  annulOnly,

  /// Nota de crédito B04 (el viejo es B01 en papel).
  paperNote,

  /// Nota de crédito E34 (el viejo es un e-CF aceptado).
  electronicNote,

  /// El e-CF está esperando respuesta de la DGII: no se puede todavía.
  waitDgii,
}

NcfChangeEffect ncfChangeEffect(CreditInvoiceInfo current) {
  if (current.isElectronic) {
    if (!current.sentToDgii) return NcfChangeEffect.annulOnly;
    if (current.ecfStatus == 'accepted') return NcfChangeEffect.electronicNote;
    if (current.ecfStatus == 'rejected') return NcfChangeEffect.annulOnly;
    return NcfChangeEffect.waitDgii;
  }
  return fullNcfCode(current.type) == 'B01'
      ? NcfChangeEffect.paperNote
      : NcfChangeEffect.annulOnly;
}

/// La frase que explica el cambio antes de confirmarlo.
String ncfChangeExplanation(CreditInvoiceInfo current, String target) {
  final t = '$target (${ncfTypeName(target)})';
  return switch (ncfChangeEffect(current)) {
    NcfChangeEffect.electronicNote =>
      'La DGII ya aceptó ${current.ncf}: se emite una nota de crédito E34 '
          'que lo anula y un $t nuevo con los mismos montos.',
    NcfChangeEffect.paperNote =>
      'Se emite una nota de crédito B04 que anula ${current.ncf} y un $t '
          'nuevo con los mismos montos.',
    NcfChangeEffect.annulOnly => current.isElectronic
        ? '${current.ncf} nunca llegó a la DGII: se anula y se emite un $t '
            'nuevo con los mismos montos.'
        : '${current.ncf} se anula y se emite un $t nuevo con los mismos '
            'montos.',
    NcfChangeEffect.waitDgii =>
      '${current.ncf} todavía espera respuesta de la DGII. Intenta en unos '
          'minutos.',
  };
}

/// Los tipos a los que se puede cambiar, con el mismo criterio que el cobro
/// ([offeredSaleNcfType]): de venta, con secuencia disponible, sin el papel
/// cuando está su e-CF, y un e-CF nunca vuelve a papel.
List<String> ncfChangeTargets({
  required String currentType,
  required bool currentIsElectronic,
  required Iterable<String> availableTypes,
  bool ecfEnabled = false,
}) {
  final available = availableTypes.map(fullNcfCode).whereType<String>().toSet();
  final current = fullNcfCode(currentType);
  final targets = available.where((t) {
    if (t == current) return false;
    if (!offeredSaleNcfType(t, available)) return false;
    if (!isElectronicNcf(t) && (currentIsElectronic || ecfEnabled)) return false;
    return true;
  }).toList()
    ..sort();
  return targets;
}

/// Lo que devuelve `fn_credit_change_ncf_type`.
class CreditNcfChangeResult {
  final String originalNcf;
  final String? noteId;
  final String? noteNcf;
  final String newId;
  final String newNcf;
  final String newType;
  final bool isElectronic;

  const CreditNcfChangeResult({
    required this.originalNcf,
    required this.newId,
    required this.newNcf,
    required this.newType,
    this.noteId,
    this.noteNcf,
    this.isElectronic = false,
  });

  factory CreditNcfChangeResult.fromMap(Map<String, dynamic> map) {
    String? opt(Object? v) {
      final s = v?.toString().trim() ?? '';
      return s.isEmpty ? null : s;
    }

    return CreditNcfChangeResult(
      originalNcf: '${map['original_ncf'] ?? ''}',
      noteId: opt(map['note_id']),
      noteNcf: opt(map['note_ncf']),
      newId: '${map['new_id'] ?? ''}',
      newNcf: '${map['new_ncf'] ?? ''}',
      newType: '${map['new_type'] ?? ''}',
      isElectronic: map['is_electronic'] == true,
    );
  }

  /// «B0200000040 → B0100000011 (nota B0400000001).»
  String get summary => '$originalNcf → $newNcf'
      '${noteNcf == null ? '' : ' (nota $noteNcf)'}.';
}

/// Mensaje para el usuario de un error del cambio de comprobante. Los códigos
/// `NCF_CHANGE_*` traen la explicación después de los dos puntos.
String creditNcfChangeErrorMessage(Object error) {
  final raw = error.toString();
  if (raw.contains('fn_credit_change_ncf_type') &&
      (raw.contains('PGRST202') ||
          raw.contains('42883') ||
          raw.contains('Could not find the function'))) {
    return 'Este servidor todavía no permite cambiar el comprobante '
        '(falta la actualización 20261123_0006).';
  }
  if (raw.contains('NCF_CHANGE_DENIED')) {
    return 'No tienes permiso para cambiar comprobantes.';
  }
  if (raw.contains('CREDIT_NOT_FOUND')) {
    return 'No se encontró el crédito. Actualiza la lista.';
  }
  final match = RegExp(
    r'NCF_CHANGE_[A-Z_]+:\s*(.+?)(?=, code: |, details: |\n|$)',
  ).firstMatch(raw);
  if (match != null) {
    return match.group(1)!.replaceAll(RegExp(r'[",}]+$'), '').trim();
  }
  return 'No se pudo cambiar el comprobante: '
      '${raw.replaceFirst('Exception: ', '')}';
}
