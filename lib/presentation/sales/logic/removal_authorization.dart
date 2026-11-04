import 'package:mangopos/services/session/session_controller.dart';

/// ¿Quitar o reducir algo que YA salió a cocina necesita el PIN de un
/// supervisor/administrador?
///
/// El servidor (fn_delete_item) revisa el permiso `ventas.orden.eliminar_item`
/// de la CUENTA conectada en el equipo, no el del mesero identificado por
/// PIN. Con la cuenta de un mesero y la mesa abierta con el PIN de un
/// administrador, la app veía el permiso del PIN, no pedía nada y el servidor
/// rechazaba el borrado (20-oct). Si la cuenta no tiene el permiso, se pide el
/// PIN: con él el servidor emite la aprobación (20261020_0002) y lo acepta.
bool removalNeedsSupervisorPin({
  required bool operatorIsOwner,
  required bool operatorCan,
  required bool accountCan,
}) {
  if (!operatorIsOwner && !operatorCan) return true;
  return !accountCan;
}

/// ¿La CUENTA conectada puede quitar lo enviado sin PIN? Es lo que revisa el
/// servidor (fn_delete_item): el permiso `ventas.orden.eliminar_item`, que la
/// sesión ya da completo al dueño/administrador del negocio (20261101_0001
/// hizo lo mismo en el servidor).
bool accountCanRemoveSent(SessionState session, SessionController controller) =>
    session.isOwner || controller.hasPermission('ventas.orden.eliminar_item');
