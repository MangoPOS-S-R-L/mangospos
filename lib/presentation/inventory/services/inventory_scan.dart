// Pistola de código de barras en el módulo de Inventario.
//
// La infraestructura del lector ya existe (`ScanDispatcher` +
// `BarcodeScanListener`, en el módulo de ventas): un solo handler de teclado
// para toda la app y una pila de suscriptores, para que el escaneo llegue
// SOLO a la pantalla de arriba.
//
// Lo que falta acá es la otra mitad: convertir el código en un insumo. Y eso
// no puede ser la misma búsqueda que usa una persona.

import 'package:flutter/material.dart';

import '../../../core/utils/app_toast.dart';
import '../../sales/widgets/pos_barcode_scanner.dart';
import '../state/inventory_state.dart';

/// Cómo termina un escaneo.
enum ScanOutcome {
  /// Un solo insumo, sin ambigüedad.
  resolved,

  /// El código no corresponde a ningún insumo conocido.
  notFound,

  /// Varios insumos comparten ese código. No se elige por el usuario: se le
  /// avisa, porque adivinar acá mete mercancía en el insumo equivocado.
  ambiguous,
}

class ScanResult {
  final ScanOutcome outcome;
  final InventoryItemSummary? item;
  final List<InventoryItemSummary> candidates;

  const ScanResult._(this.outcome, this.item, this.candidates);

  const ScanResult.resolved(InventoryItemSummary item)
      : this._(ScanOutcome.resolved, item, const []);
  const ScanResult.notFound() : this._(ScanOutcome.notFound, null, const []);
  const ScanResult.ambiguous(List<InventoryItemSummary> candidates)
      : this._(ScanOutcome.ambiguous, null, candidates);

  bool get isResolved => outcome == ScanOutcome.resolved;
}

/// Código de barras de un PRODUCTO de venta ligado a un insumo
/// (`menu_items.inventory_item_id`). En la mercancía que se vende tal cual
/// (bebidas, snacks) el código suele estar cargado solo en el producto: sin
/// esto la pistola del conteo no la encontraba y ofrecía darla de alta otra
/// vez, que es como nacen los duplicados.
typedef LinkedBarcode = ({String code, String itemId});

/// Resuelve un código escaneado contra el catálogo de insumos.
///
/// POR QUÉ NO SE REUSA LA BÚSQUEDA DE LA PANTALLA:
///   La búsqueda que teclea una persona es un `contains` sobre nombre, SKU,
///   descripción y código — está bien para buscar "harina". Para una pistola
///   es peligroso: escanear `7461` casaría con cualquier insumo cuyo NOMBRE
///   contenga esos dígitos, y el operador no se entera de que agregó otra
///   cosa. Un código de barras es una identidad, no un texto parecido.
///
/// PRECEDENCIA, de más fuerte a más débil:
///   1. Código de barras EXACTO, del insumo o de un producto ligado a él.
///   2. SKU EXACTO.
///   3. El MISMO GTIN escrito de otra forma ([sameGtin]): con ceros a la
///      izquierda de más o de menos (UPC-A ↔ EAN-13 ↔ GTIN-14, o la planilla
///      que se comió el 0), o guardado sin el dígito verificador.
///   4. Un único insumo cuyo código o SKU CONTENGA lo escaneado. Cubre al
///      lector que corta un dígito; sólo se acepta cuando hay uno y nada más
///      que uno.
///
/// Si dos insumos comparten el mismo código, devuelve `ambiguous` en vez de
/// elegir: son datos mal cargados y hay que arreglarlos, no taparlos.
ScanResult resolveScannedItem(
  List<InventoryItemSummary> items,
  String rawCode, {
  bool onlyActive = true,
  List<LinkedBarcode> linkedCodes = const [],
}) {
  final code = rawCode.trim().toLowerCase();
  if (code.isEmpty) return const ScanResult.notFound();

  final universo = onlyActive
      ? items.where((i) => i.isActive).toList(growable: false)
      : items;
  final porId = {for (final i in universo) i.id: i};

  // Todos los códigos de barras de cada insumo: el suyo y los de sus
  // productos. Un producto ligado a un insumo inactivo no responde.
  final codigos = <(String, InventoryItemSummary)>[
    for (final i in universo)
      if (i.barcode.trim().isNotEmpty) (i.barcode.trim().toLowerCase(), i),
    for (final l in linkedCodes)
      if (l.code.trim().isNotEmpty && porId[l.itemId] != null)
        (l.code.trim().toLowerCase(), porId[l.itemId]!),
  ];

  // El mismo insumo por dos caminos (su código y el de su producto) es UNO.
  ScanResult? decidir(Iterable<InventoryItemSummary> hits) {
    final unicos = {for (final h in hits) h.id: h}.values.toList(growable: false);
    if (unicos.length == 1) return ScanResult.resolved(unicos.first);
    if (unicos.length > 1) return ScanResult.ambiguous(unicos);
    return null;
  }

  String sku(InventoryItemSummary i) => i.sku.trim().toLowerCase();

  return decidir([for (final (c, i) in codigos) if (c == code) i]) ??
      decidir(universo.where((i) => sku(i) == code)) ??
      decidir([for (final (c, i) in codigos) if (sameGtin(c, code)) i]) ??
      decidir([
        for (final (c, i) in codigos) if (c.contains(code)) i,
        for (final i in universo)
          if (sku(i).isNotEmpty && sku(i).contains(code)) i,
      ]) ??
      const ScanResult.notFound();
}

/// ¿[stored] y [scanned] son el mismo GTIN (UPC/EAN)? Solo para códigos
/// numéricos de 7 a 14 dígitos:
///   · los ceros a la izquierda no cuentan: `012345678905` (UPC-A),
///     `0012345678905` (EAN-13) y `12345678905` (Excel) son el mismo;
///   · [stored] sin el dígito verificador también vale, pero solo si el
///     dígito que trae [scanned] es el correcto para esos números.
bool sameGtin(String stored, String scanned) {
  final a = _gtinBody(stored);
  final b = _gtinBody(scanned);
  if (a == null || b == null) return false;
  if (a == b) return true;
  return b.length == a.length + 1 && b == '$a${gtinCheckDigit(a)}';
}

final _gtinDigits = RegExp(r'^\d{7,14}$');

String? _gtinBody(String code) {
  final c = code.trim();
  if (!_gtinDigits.hasMatch(c)) return null;
  final body = c.replaceFirst(RegExp(r'^0+'), '');
  // Lo que queda tras los ceros tiene que seguir pareciendo un código.
  return body.length < 6 ? null : body;
}

/// Dígito verificador GTIN (módulo 10, pesos 3-1 desde la derecha) de los
/// números SIN el dígito. Los ceros a la izquierda no lo cambian.
int gtinCheckDigit(String body) {
  var sum = 0;
  for (var i = 0; i < body.length; i++) {
    final d = body.codeUnitAt(body.length - 1 - i) - 48;
    sum += i.isEven ? d * 3 : d;
  }
  return (10 - sum % 10) % 10;
}

/// Envuelve una pantalla de inventario para que la pistola funcione ahí.
///
/// Se apoya en [BarcodeScanListener], así que hereda su comportamiento: sólo
/// la pantalla de más arriba recibe el escaneo, y un tecleo humano no lo
/// dispara.
///
/// [onItem] recibe el insumo ya resuelto. [onUnresolved] es opcional: sirve
/// para reintentar contra la red cuando el insumo pudo darse de alta en otra
/// terminal. Si no se pasa, el aviso lo da este widget.
class InventoryScanListener extends StatelessWidget {
  const InventoryScanListener({
    super.key,
    required this.enabled,
    required this.items,
    required this.onItem,
    required this.child,
    this.onUnresolved,
    this.onlyActive = true,
    this.linkedCodes = const [],
  });

  final bool enabled;
  final List<InventoryItemSummary> items;
  final ValueChanged<InventoryItemSummary> onItem;
  final void Function(String code)? onUnresolved;
  final bool onlyActive;

  /// Códigos de los productos ligados a cada insumo (ver [LinkedBarcode]).
  final List<LinkedBarcode> linkedCodes;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return BarcodeScanListener(
      enabled: enabled,
      onScan: (code) {
        final resultado = resolveScannedItem(
          items,
          code,
          onlyActive: onlyActive,
          linkedCodes: linkedCodes,
        );
        switch (resultado.outcome) {
          case ScanOutcome.resolved:
            onItem(resultado.item!);
          case ScanOutcome.notFound:
            if (onUnresolved != null) {
              onUnresolved!(code.trim());
            } else {
              AppToast.warning(
                context,
                'Ningún insumo con el código "${code.trim()}".',
              );
            }
          case ScanOutcome.ambiguous:
            // Decir CUÁNTOS y pedir que se arregle: elegir uno al azar
            // metería mercancía en el insumo equivocado.
            AppToast.warning(
              context,
              '${resultado.candidates.length} insumos comparten el código '
              '"${code.trim()}". Corrige el duplicado en Insumos.',
            );
        }
      },
      child: child,
    );
  }
}
