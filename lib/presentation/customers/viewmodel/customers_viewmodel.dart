import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:mangopos/data/repositories/customers_repository.dart';
import 'package:mangopos/data/utils/business_id_resolver.dart';

final customersRepositoryProvider = Provider<CustomersRepository>((ref) {
  return CustomersRepository(Supabase.instance.client);
});

final customersViewModelProvider = ChangeNotifierProvider<CustomersViewModel>((
  ref,
) {
  return CustomersViewModel(ref.read(customersRepositoryProvider));
});

class CustomersViewModel extends ChangeNotifier {
  final CustomersRepository _repository;

  bool _isLoading = false;
  List<Map<String, dynamic>> _customers = [];
  String? _businessId;

  /// Búsqueda en pantalla: la recarga silenciosa la respeta.
  String _query = '';

  /// Sube con cada carga; una recarga silenciosa que termina después de otra
  /// carga más nueva (init/búsqueda) no pisa ese resultado.
  int _loadGeneration = 0;

  CustomersViewModel(this._repository);

  bool get isLoading => _isLoading;
  List<Map<String, dynamic>> get customers => _customers;
  String? get businessId => _businessId;

  Future<void> init() async {
    _loadGeneration++;
    _query = '';
    _isLoading = true;
    notifyListeners();
    try {
      final client = Supabase.instance.client;
      _businessId = await resolveBusinessIdOrNull(client, 'auto');
      if (_businessId != null) {
        await _fetchCustomers();
      }
    } catch (e) {
      debugPrint('Error loading customers: $e');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> _fetchCustomers() async {
    if (_businessId == null) return;
    _customers = await _repository.getCustomers(_businessId!);
  }

  Future<Map<String, dynamic>?> addCustomer(Map<String, dynamic> data) async {
    if (_businessId == null) return null;
    try {
      final payload = {...data, 'business_id': _businessId};
      final created = await _repository.createCustomer(payload);
      await _fetchCustomers();
      notifyListeners();
      return created;
    } catch (e) {
      rethrow;
    }
  }

  Future<void> updateCustomer(String id, Map<String, dynamic> data) async {
    try {
      await _repository.updateCustomer(id, data);
      await _fetchCustomers();
      notifyListeners();
    } catch (e) {
      rethrow;
    }
  }

  Future<void> deleteCustomer(String id) async {
    try {
      await _repository.deleteCustomer(id);
      await _fetchCustomers();
      notifyListeners();
    } catch (e) {
      rethrow;
    }
  }

  /// Recarga sin spinner (cambio desde otro equipo): conserva la búsqueda y,
  /// si falla, la lista que ya se ve.
  Future<void> refreshSilently() async {
    final businessId = _businessId;
    if (businessId == null || _isLoading) return;
    final generation = ++_loadGeneration;
    try {
      final rows = await _repository.getCustomers(businessId, query: _query);
      if (generation != _loadGeneration || businessId != _businessId) return;
      _customers = rows;
      notifyListeners();
    } catch (e) {
      debugPrint('Recarga silenciosa de clientes falló: $e');
    }
  }

  Future<void> search(String query) async {
    if (_businessId == null) return;
    _loadGeneration++;
    _query = query;
    _isLoading = true;
    notifyListeners();
    try {
      _customers = await _repository.getCustomers(_businessId!, query: query);
    } catch (e) {
      // Se conserva la lista anterior: antes el error escapaba del onChanged.
      debugPrint('Error buscando clientes: $e');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }
}
