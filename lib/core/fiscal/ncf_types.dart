// Catálogo único de tipos de comprobante fiscal (NCF / e-NCF) de la DGII
// de República Dominicana.
//
// Antes este mapeo vivía duplicado en al menos 4 archivos del módulo de
// reportes y otros 9+ archivos del resto de la app — cada uno con un set
// distinto de códigos cubiertos. Si DGII agrega un código nuevo o
// renombra uno, había que tocar 13+ lugares. Y al divergir, distintas
// pantallas mostraban distintos nombres para el mismo código.
//
// Fuente: norma DGII para NCF (Bxx serie física) y e-CF (Exx serie
// electrónica). Cada par Bxx/Exx comparte el mismo tipo conceptual.

const Map<String, String> _ncfTypeNames = {
  // Crédito fiscal (B01) y e-CF (E31)
  'B01': 'Crédito Fiscal',
  'E31': 'Crédito Fiscal',
  // Consumo (B02 / E32)
  'B02': 'Consumo',
  'E32': 'Consumo',
  // Nota de débito (B03 / E33)
  'B03': 'Nota de Débito',
  'E33': 'Nota de Débito',
  // Nota de crédito (B04 / E34)
  'B04': 'Nota de Crédito',
  'E34': 'Nota de Crédito',
  // Compras (B11 / E41)
  'B11': 'Compras',
  'E41': 'Compras',
  // Registro único de ingresos (solo papel)
  'B12': 'Registro Único de Ingresos',
  // Gastos menores (B13 / E43)
  'B13': 'Gastos Menores',
  'E43': 'Gastos Menores',
  // Regímenes especiales (B14 / E44)
  'B14': 'Regímenes Especiales',
  'E44': 'Regímenes Especiales',
  // Gubernamental (B15 / E45)
  'B15': 'Gubernamental',
  'E45': 'Gubernamental',
  // Exportaciones (B16 / E46)
  'B16': 'Exportaciones',
  'E46': 'Exportaciones',
  // Pagos al exterior (B17 / E47)
  'B17': 'Pagos al Exterior',
  'E47': 'Pagos al Exterior',
  // 'NV' NO es un código DGII: es la marca interna de la NOTA DE VENTA, el
  // documento de venta no fiscal del POS. Vive aquí porque este catálogo es el
  // único traductor código→nombre de la app, y tenerlo fuera devolvería "NV"
  // pelado en cualquier pantalla que muestre el tipo de documento.
  salesNoteDocType: 'Nota de Venta',
};

/// Tipo interno de la NOTA DE VENTA en los listados de documentos (vista
/// `sales_documents`, reporte fiscal). No es un código DGII.
const String salesNoteDocType = 'NV';

/// Nombre legible del tipo de NCF dado el código DGII.
///
/// Si el código no está mapeado (típicamente porque DGII agregó uno nuevo
/// y este catálogo aún no se actualizó), devuelve el código tal cual —
/// preferimos mostrar "B17" que nada, así el usuario sabe que hay info
/// que no estamos interpretando.
///
/// Acepta strings vacíos o nulos defensivamente: devuelve "—".
String ncfTypeName(String? code) {
  if (code == null || code.trim().isEmpty) return '—';
  final clean = code.trim().toUpperCase();
  return _ncfTypeNames[clean] ?? clean;
}

/// Lista de todos los códigos NCF/e-NCF conocidos, ordenados por código.
/// Útil para dropdowns/filtros que necesiten enumerar opciones.
List<String> get allKnownNcfCodes =>
    _ncfTypeNames.keys.toList(growable: false)..sort();

// ---------------------------------------------------------------------------
// Serie: electronica (Exx) vs papel (Bxx)
// ---------------------------------------------------------------------------

/// Sufijos numericos de la serie ELECTRONICA (e-CF).
const Set<String> _electronicSuffixes = {
  '31', '32', '33', '34', '41', '43', '44', '45', '46', '47',
};

/// Sufijos numericos de la serie de PAPEL (NCF tradicional).
const Set<String> _paperSuffixes = {
  '01', '02', '03', '04', '11', '12', '13', '14', '15', '16', '17',
};

/// Todos los tipos DGII de una serie ('B' papel, 'E' electrónica), por
/// código. Es lo que se puede cargar como secuencia.
List<String> ncfCodesForSerie(String serie) {
  final s = serie.trim().toUpperCase();
  final suffixes = s == 'E' ? _electronicSuffixes : _paperSuffixes;
  return [for (final suffix in suffixes) '$s$suffix']..sort();
}

// ---------------------------------------------------------------------------
// Para qué sirve cada tipo
// ---------------------------------------------------------------------------

/// Tipos con los que se FACTURA una venta en el cobro.
///
/// Fuera quedan las notas (03/04/33/34: siempre modifican otro comprobante;
/// la de crédito sale sola al anular), los que emite el negocio cuando
/// COMPRA o gasta (11/13/17/41/43/47), el registro único de ingresos (12) y
/// la exportación electrónica (46), que la app todavía no envía a la DGII.
const Set<String> _saleCodes = {
  'B01', 'B02', 'B14', 'B15', 'B16',
  'E31', 'E32', 'E44', 'E45',
};

/// True si [code] puede elegirse al cobrar. Acepta el código pelado ('15').
bool isSaleNcfType(String? code) => _saleCodes.contains(fullNcfCode(code));

/// El e-CF que reemplaza a un comprobante de venta en papel. Espejo de
/// fn_payments_paper_sale_type_to_electronic (20261118_0002). B16
/// (exportación) no tiene: la app todavía no envía E46.
String? electronicTwinOfPaperSale(String? code) => switch (fullNcfCode(code)) {
      'B01' => 'E31',
      'B02' => 'E32',
      'B14' => 'E44',
      'B15' => 'E45',
      _ => null,
    };

/// Si [code] se ofrece al cobrar, dado lo que el negocio tiene disponible
/// ([availableCodes], con o sin serie). Fuera los que no son de venta, y el
/// de papel cuando está su e-CF equivalente: en un negocio electrónico
/// «Crédito Fiscal (01)» al lado de «Elect. Crédito Fiscal (31)» emitía B01
/// (AGORA, ECOBAR, MEDIO TIEMPO, 16-nov-2026).
bool offeredSaleNcfType(String? code, Iterable<String?> availableCodes) {
  if (!isSaleNcfType(code)) return false;
  final twin = electronicTwinOfPaperSale(code);
  if (twin == null) return true;
  return !availableCodes.any((c) => fullNcfCode(c) == twin);
}

/// e-CF que la app sabe enviar a la DGII. Espejo de
/// `alanubeEndpointForNcfType` en `supabase/functions/_shared/ecf-payload.ts`:
/// si se agrega un tipo allá, se agrega aquí. E33 (nota de débito) desde el
/// 16-nov-2026 (20261116_0003); E41 (compras) y E43 (gastos menores) desde
/// 20261116_0006.
const Set<String> _emittableElectronicCodes = {
  'E31', 'E32', 'E33', 'E34', 'E41', 'E43', 'E44', 'E45',
};

/// True si el tipo se puede usar: todo el papel, y de los e-CF solo los que
/// la app envía a la DGII. Una secuencia E46 cargada hoy no podría emitirse.
bool canUseNcfType(String? code) {
  final full = fullNcfCode(code);
  if (full == null) return false;
  if (!isElectronicNcf(full)) return _paperSuffixes.contains(full.substring(1));
  return _emittableElectronicCodes.contains(full);
}

/// Comprobantes que emite el negocio cuando COMPRA o GASTA (compras 11/41,
/// gastos menores 13/43, pagos al exterior 17/47). No son ventas: van al 606,
/// nunca a los reportes de ventas ni al 607.
bool isExpenseNcfType(String? code) {
  final suffix = fullNcfCode(code)?.substring(1);
  return const {'11', '13', '17', '41', '43', '47'}.contains(suffix);
}

/// Notas de débito/crédito: modifican otro comprobante, no son una venta.
bool isNcfNote(String? code) {
  final suffix = fullNcfCode(code)?.substring(1);
  return suffix == '03' || suffix == '04' || suffix == '33' || suffix == '34';
}

/// True si la secuencia necesita la fecha de vencimiento de la DGII para
/// emitir. Espejo de `needsDueDate` en `emit-document`: todos los e-CF menos
/// E32 y la nota de crédito E34 (su esquema no lleva el campo).
bool ncfRequiresSequenceDueDate(String? code) {
  final full = fullNcfCode(code);
  if (full == null || !isElectronicNcf(full)) return false;
  return full != 'E32' && full != 'E34';
}

/// True si el comprobante exige el RNC del comprador: crédito fiscal,
/// regímenes especiales y gubernamental. Sin él la DGII rechaza el e-CF.
bool ncfRequiresBuyerRnc(String? code) {
  final suffix = fullNcfCode(code)?.substring(1);
  return const {'01', '14', '15', '31', '44', '45'}.contains(suffix);
}

/// Para qué se usa un tipo que NO sale en el cobro, para explicarlo en la
/// pantalla de secuencias. Null si es un tipo de venta.
String? ncfTypeUsageHint(String? code) {
  if (isSaleNcfType(code)) return null;
  if (!canUseNcfType(code)) {
    return 'La app todavía no envía este e-CF a la DGII.';
  }
  final suffix = fullNcfCode(code)?.substring(1);
  if (suffix == '04' || suffix == '34') {
    return 'Se usa en las notas de crédito: salen solas al anular una '
        'factura de crédito fiscal y desde Notas de crédito y débito.';
  }
  if (suffix == '03' || suffix == '33') {
    return 'Se usa en las notas de débito: cargos que se suman a una '
        'factura ya emitida, desde Notas de crédito y débito.';
  }
  if (suffix == '11' || suffix == '41') {
    return 'Comprobante de compras: lo emite el negocio cuando le compra a '
        'alguien sin NCF, desde la compra o desde Compras y gastos menores.';
  }
  if (suffix == '13' || suffix == '43') {
    return 'Gastos menores: parqueos, peajes y gastos chiquitos sin factura, '
        'desde Compras y gastos menores.';
  }
  return 'No sale en el cobro: es un comprobante que no se usa para '
      'facturar ventas.';
}

/// True si el comprobante es electronico (e-CF).
///
/// Acepta las tres formas en que el codigo circula por la app: con letra
/// ('E32', 'B02') y **pelado** ('32', '02'). El pelado no es un caso raro:
/// `SalesViewModel._normalizeFiscalTypeValue` le quita la letra antes de
/// guardarlo en el estado de la orden, asi que es exactamente lo que recibe
/// el modal de cobro. Un `startsWith('E')` sobre ese valor da false siempre y
/// hace creer que un e-CF es papel.
bool isElectronicNcf(String? code) {
  final c = code?.trim().toUpperCase();
  if (c == null || c.isEmpty) return false;
  if (c.startsWith('E')) return true;
  if (c.startsWith('B')) return false;
  return _electronicSuffixes.contains(c);
}

/// Codigo DGII completo, reponiendo la letra si viene pelado.
/// '32' -> 'E32', '02' -> 'B02', 'E31' -> 'E31'.
///
/// Devuelve el valor tal cual si no reconoce el sufijo: preferimos mostrar
/// algo raro a inventarle una serie que no es.
String? fullNcfCode(String? code) {
  final c = code?.trim().toUpperCase();
  if (c == null || c.isEmpty) return null;
  if (c.startsWith('E') || c.startsWith('B')) return c;
  if (_electronicSuffixes.contains(c)) return 'E$c';
  if (_paperSuffixes.contains(c)) return 'B$c';
  return c;
}
