/// Aviso cuando el servidor ya no tiene nada por enviar a cocina.
const String kAlreadyInKitchenMessage =
    'Esos productos ya estaban en cocina. Recargando la cuenta…';

/// Textos con los que el envío a cocina avisa que no quedaba nada por enviar:
/// - «No hay items nuevos pendientes de enviar a cocina»: el servidor ya no
///   tiene líneas en borrador al armar la comanda.
/// - «Ya estaba en cocina…» (`KitchenRoundAlreadySentException`): el servidor
///   confirmó 0 líneas de la ronda porque otro equipo ya la mandó; no se
///   imprimió nada. Se reconoce por texto para no depender de esa clase.
const List<String> _alreadyInKitchenNeedles = [
  'no hay items nuevos pendientes de enviar a cocina',
  'ya estaba en cocina',
];

/// El envío a cocina falló porque el servidor ya no tiene productos por
/// enviar: otro equipo los envió (o confirmó su impresión por LAN) mientras
/// esta pantalla los seguía mostrando «por enviar». No es una falla que se
/// arregle reintentando: basta recargar la cuenta. Antes salía como «Error al
/// enviar el pedido. Intenta de nuevo.» y el cajero volvía a tocar el botón.
bool isNothingPendingForKitchen(Object error) {
  final text = error.toString().toLowerCase();
  return _alreadyInKitchenNeedles.any(text.contains);
}
