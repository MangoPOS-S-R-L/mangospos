import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/network/connectivity_service.dart';
import '../../core/offline/customers_offline_cache.dart';
import '../../core/offline/offline_pos_service.dart';
import '../datasources/queries/customers_queries.dart';

class CustomersRepository {
  final SupabaseClient _client;

  CustomersRepository(this._client);

  /// Clientes del negocio. Sin red (o si la consulta falla por red) sale de
  /// la última lista guardada en este equipo, filtrada localmente, en vez
  /// de esperar el timeout y devolver nada.
  Future<List<Map<String, dynamic>>> getCustomers(
    String businessId, {
    String? query,
  }) async {
    final normalized = query?.trim() ?? '';
    final cache = CustomersOfflineCache.instance;
    Future<List<Map<String, dynamic>>> fromCache() async =>
        CustomersOfflineCache.filter(await cache.load(businessId), normalized);

    if (!ConnectivityService().isConnected) return fromCache();

    try {
      final rows = await _fetchCustomers(
        businessId,
        normalized,
      ).timeout(const Duration(seconds: 5));
      // Solo la lista completa es la foto a guardar; una búsqueda no.
      if (normalized.isEmpty) unawaited(cache.save(businessId, rows));
      return rows;
    } catch (e) {
      if (e is! TimeoutException && !OfflinePosService.isTransportError(e)) {
        rethrow;
      }
      ConnectivityService().reportTransportFailure();
      return fromCache();
    }
  }

  Future<List<Map<String, dynamic>>> _fetchCustomers(
    String businessId,
    String normalized,
  ) async {
    Future<List<Map<String, dynamic>>> run({required bool hideDeleted}) async {
      var dbQuery = _client
          .from(CustomersQueries.tableCustomers)
          .select(CustomersQueries.selectBase)
          .eq('business_id', businessId);
      // Los eliminados (mig 20261123_0004) se quedan en la base por su
      // historial, pero no se listan en ninguna pantalla ni en el cobro.
      if (hideDeleted) dbQuery = dbQuery.isFilter('deleted_at', null);

      if (normalized.isNotEmpty) {
        final escaped = normalized.replaceAll(',', '');
        dbQuery = dbQuery.or(
          CustomersQueries.searchFields.replaceAll('{q}', escaped),
        );
      }

      final response = await dbQuery.order('name');
      return List<Map<String, dynamic>>.from(response);
    }

    try {
      return await run(hideDeleted: true);
    } on PostgrestException catch (e) {
      // Servidor sin la columna todavía: lista como antes.
      if (e.code != '42703') rethrow;
      return run(hideDeleted: false);
    }
  }

  Future<Map<String, dynamic>> createCustomer(Map<String, dynamic> data) async {
    final response = await _client
        .from(CustomersQueries.tableCustomers)
        .insert(data)
        .select(CustomersQueries.selectBase)
        .single();
    return Map<String, dynamic>.from(response);
  }

  Future<Map<String, dynamic>> updateCustomer(
    String id,
    Map<String, dynamic> data,
  ) async {
    final response = await _client
        .from(CustomersQueries.tableCustomers)
        .update(data)
        .eq('id', id)
        .select(CustomersQueries.selectBase)
        .single();
    return Map<String, dynamic>.from(response);
  }

  /// Elimina el cliente de la lista sin borrar su historial: sus ventas,
  /// facturas y créditos siguen apuntando a él (mig 20261123_0004). El
  /// servidor no deja eliminar a quien todavía debe un crédito.
  Future<void> deleteCustomer(String id) async {
    await _client.rpc('fn_customer_archive', params: {'p_customer_id': id});
  }
}

/// Mensaje para el usuario de un error al eliminar un cliente.
String customerDeleteErrorMessage(Object e) {
  final raw = '$e';
  if (raw.contains('fn_customer_archive') &&
      (raw.contains('PGRST202') || raw.contains('Could not find the function'))) {
    return 'Este servidor todavía no permite eliminar clientes con ventas '
        '(falta la actualización 20261123_0004).';
  }
  if (raw.contains('CUSTOMER_ARCHIVE_DENIED')) {
    return 'No tienes permiso para eliminar clientes.';
  }
  if (raw.contains('CUSTOMER_NOT_FOUND')) {
    return 'Ese cliente ya no existe.';
  }
  final m = RegExp(r'CUSTOMER_HAS_PENDING_CREDIT:\s*(.+?)(?=, code: |, details: |\n|$)')
      .firstMatch(raw);
  if (m != null) return m.group(1)!.trim();
  return 'No se pudo eliminar el cliente: $raw';
}
