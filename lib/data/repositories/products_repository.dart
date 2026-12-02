import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/utils/logger.dart';
import '../datasources/queries/products_queries.dart';
import '../utils/business_id_resolver.dart';

class ProductsRepository {
  final SupabaseClient _client;

  ProductsRepository(this._client);

  Future<String?> getBusinessIdForCurrentUser() async {
    return resolveBusinessIdOrNull(_client, 'auto');
  }

  /// Catálogo completo (products + categories + menus) en un solo
  /// round-trip via RPC. Reemplaza las 3 queries que hacía la pantalla
  /// de productos al inicializar (~4 round-trips contando el stock).
  ///
  /// Retorna `(products, categories, menus)` en el mismo shape que las
  /// 3 funciones individuales — products tiene `categories`, `menu_item_links`,
  /// `menu_item_taxes` y `stock` ya embebidos por el RPC.
  ///
  /// Si la base corta la RPC por lenta (57014, statement_timeout), arma lo
  /// mismo con las consultas sueltas que ya usa la pantalla después de
  /// guardar. Sin esto la pantalla quedaba vacía con «El servidor tardó
  /// demasiado» cada vez que la base estaba cargada.
  Future<
    ({
      List<Map<String, dynamic>> products,
      List<Map<String, dynamic>> categories,
      List<Map<String, dynamic>> menus,
    })
  > getProductsCatalog(String businessId) async {
    final dynamic response;
    try {
      response = await _client.rpc(
        'get_products_catalog',
        params: {'_business_id': businessId},
      );
    } on PostgrestException catch (e) {
      if (e.code != '57014') rethrow;
      AppLogger.w(
        'get_products_catalog cortada por statement_timeout; '
        'se arma con consultas sueltas',
        error: e,
      );
      final results = await Future.wait([
        getProducts(businessId),
        getCategories(businessId),
        getMenus(businessId),
      ]);
      return (
        products: results[0],
        categories: results[1],
        menus: results[2],
      );
    }

    if (response == null) {
      return (
        products: const <Map<String, dynamic>>[],
        categories: const <Map<String, dynamic>>[],
        menus: const <Map<String, dynamic>>[],
      );
    }

    final payload = Map<String, dynamic>.from(response as Map);

    List<Map<String, dynamic>> toList(dynamic raw) {
      if (raw is! List) return const [];
      return raw
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList(growable: false);
    }

    return (
      products: toList(payload['products']),
      categories: toList(payload['categories']),
      menus: toList(payload['menus']),
    );
  }

  Future<List<Map<String, dynamic>>> getProducts(String businessId) async {
    final response = await _client
        .from(ProductsQueries.tableMenuItems)
        .select(ProductsQueries.selectProducts)
        .eq('business_id', businessId)
        .order('created_at', ascending: false);

    final products = List<Map<String, dynamic>>.from(response);

    // Merge stock disponible por producto. Si la vista no existe (migración
    // no aplicada), ignoramos silenciosamente — el resto del query no debe
    // romperse por una migración faltante.
    try {
      final stockRows = await _client
          .from(ProductsQueries.viewMenuItemsStock)
          .select(ProductsQueries.selectMenuItemsStock);
      final stockByItem = <String, Map<String, dynamic>>{};
      for (final row in (stockRows as List)) {
        final map = Map<String, dynamic>.from(row as Map);
        final id = map['menu_item_id']?.toString();
        if (id != null) stockByItem[id] = map;
      }
      for (final p in products) {
        final id = p['id']?.toString();
        if (id != null && stockByItem.containsKey(id)) {
          p['stock'] = stockByItem[id];
        }
      }
    } catch (_) {
      // Vista no aplicada o sin permisos. No es crítico — productos
      // siguen apareciendo, solo sin la columna de stock.
    }

    return products;
  }

  static const int _stockPageSize = 1000;

  /// Existencia de cada producto sumando TODOS los almacenes activos del
  /// negocio: menu_item_id → unidades. `v_menu_items_stock` suma solo los
  /// que alimentan el punto de venta (el del área del producto, o los
  /// marcados para venta) — eso es lo vendible, no lo que hay en total.
  /// Lanza si alguna lectura falla.
  Future<Map<String, int>> getStockAcrossWarehouses(String businessId) async {
    final results = await Future.wait<dynamic>([
      _client
          .from(ProductsQueries.viewMenuItemsStock)
          .select(ProductsQueries.selectMenuItemsStockLink),
      _client
          .from(ProductsQueries.tableWarehouses)
          .select('id, is_active')
          .eq('business_id', businessId),
    ]);
    final links = List<Map<String, dynamic>>.from(results[0] as List);
    final warehouseIds = [
      for (final w in (results[1] as List).cast<Map>())
        if (w['is_active'] != false) w['id'].toString(),
    ];

    final stockRows = <Map<String, dynamic>>[];
    if (warehouseIds.isNotEmpty) {
      // Paginado: con varios almacenes las filas pasan fácil del tope de
      // PostgREST y la suma saldría corta sin avisar.
      for (var from = 0; ; from += _stockPageSize) {
        final rows = await _client
            .from(ProductsQueries.tableInventoryStock)
            .select('item_id, quantity')
            .inFilter('warehouse_id', warehouseIds)
            .order('id')
            .range(from, from + _stockPageSize - 1);
        final page = List<Map<String, dynamic>>.from(rows as List);
        stockRows.addAll(page);
        if (page.length < _stockPageSize) break;
      }
    }
    return unitsAcrossWarehouses(links: links, stockRows: stockRows);
  }

  /// Unidades de cada producto con la existencia de [stockRows] (filas de
  /// `inventory_stock` de los almacenes a sumar): floor(suma / insumo por
  /// unidad), la misma cuenta que `v_menu_items_stock`.
  @visibleForTesting
  static Map<String, int> unitsAcrossWarehouses({
    required List<Map<String, dynamic>> links,
    required List<Map<String, dynamic>> stockRows,
  }) {
    double? toDouble(dynamic v) =>
        v is num ? v.toDouble() : double.tryParse(v?.toString() ?? '');

    final onHand = <String, double>{};
    for (final row in stockRows) {
      final itemId = row['item_id']?.toString();
      if (itemId == null) continue;
      onHand[itemId] = (onHand[itemId] ?? 0) + (toDouble(row['quantity']) ?? 0);
    }

    final units = <String, int>{};
    for (final link in links) {
      final menuItemId = link['menu_item_id']?.toString();
      final itemId = link['inventory_item_id']?.toString();
      final perUnit = toDouble(link['ingredient_per_unit']);
      if (menuItemId == null || itemId == null) continue;
      if (perUnit == null || perUnit <= 0) continue;
      // El margen evita que 0.3 / 0.1 = 2.999… baje a 2 (en SQL es exacto).
      units[menuItemId] = ((onHand[itemId] ?? 0) / perUnit + 1e-9).floor();
    }
    return units;
  }

  Future<List<Map<String, dynamic>>> getCategories(String businessId) async {
    final response = await _client
        .from(ProductsQueries.tableCategories)
        .select()
        .eq('business_id', businessId)
        .order('name');

    return List<Map<String, dynamic>>.from(response);
  }

  Future<List<Map<String, dynamic>>> getMenus(String businessId) async {
    final response = await _client
        .from(ProductsQueries.tableMenus)
        .select()
        .eq('business_id', businessId)
        .order('name');

    return List<Map<String, dynamic>>.from(response);
  }

  /// Carga en una sola query todas las asignaciones N:M de áreas de
  /// producción (`menu_item_print_areas`) para el negocio, con el nombre
  /// del área embebido. Devuelve un mapa `menu_item_id → [áreas]` listo
  /// para mostrar en la lista de productos (columna "Área de producción").
  ///
  /// El RPC `get_products_catalog` no incluye este join — agregarlo allá
  /// requeriría una migración. Mientras tanto este round-trip extra es
  /// barato (una tabla N:M con join interno por business_id).
  Future<Map<String, List<Map<String, dynamic>>>> getPrintAreasByProduct(
    String businessId,
  ) async {
    final rows = await _client
        .from('menu_item_print_areas')
        .select(
          'menu_item_id, print_areas!inner(id, name, code, business_id)',
        )
        .eq('print_areas.business_id', businessId);

    final result = <String, List<Map<String, dynamic>>>{};
    for (final row in (rows as List)) {
      final map = Map<String, dynamic>.from(row as Map);
      final itemId = map['menu_item_id']?.toString();
      final areaRaw = map['print_areas'];
      if (itemId == null || itemId.isEmpty || areaRaw is! Map) continue;
      result
          .putIfAbsent(itemId, () => <Map<String, dynamic>>[])
          .add(Map<String, dynamic>.from(areaRaw));
    }
    return result;
  }

  Future<Map<String, dynamic>> createProduct({
    required String businessId,
    required String name,
    required double price,
    required String? categoryId,
    String taxMode = 'exclusive',
    String? sku,
    String? description,
    String? menuId,
    double? cost,
    String? barcode,
    bool hasVariants = false,
    bool isActive = true,
    String itemType = 'standard',
    String? printAreaCode,
    String? presentation,
    String? imagePath,
    String? imageUrl,
    List<String> taxIds = const [],
    // 👇 inventario por producto
    bool isInventoryTracked = false,
    double initialStock = 0,
    // Stock inicial repartido por bodega {warehouseId: cantidad}.
    // Null/vacío = initialStock va a la bodega principal.
    Map<String, double>? initialStockByWarehouse,
    bool allowNegativeSale = false,
    // Conversión del insumo ligado (solo al crear inventariable): unidad base
    // + unidad de compra + contenido por empaque.
    String? baseUnit,
    String? purchaseUnit,
    double? packSize,
  }) async {
    final created = await _client
        .from(ProductsQueries.tableMenuItems)
        .insert(
          {
            'business_id': businessId,
            'name': name,
            'price': price,
            'tax_mode': taxMode,
            'category_id': categoryId,
            'sku': sku,
            'is_active': isActive,
            'description': description,
            'cost': cost,
            'barcode': barcode,
            'has_variants': hasVariants,
            'item_type': itemType,
            'print_area_code': printAreaCode,
            'presentation': presentation,
            'image_path': imagePath,
            'image_url': imageUrl,
            'allow_negative_sale': allowNegativeSale,
          }..removeWhere((key, value) => value == null),
        )
        .select()
        .single();

    final itemId = created['id'] as String;

    if (menuId != null && menuId.isNotEmpty) {
      await _client.from(ProductsQueries.tableMenuItemLinks).insert({
        'item_id': itemId,
        'menu_id': menuId,
        'position': 0,
      });
    }

    if (taxIds.isNotEmpty) {
      final taxLinks = taxIds
          .map((taxId) => {'item_id': itemId, 'tax_id': taxId})
          .toList();
      await _client.from(ProductsQueries.tableMenuItemTaxes).insert(taxLinks);
    }

    // Si se pide tracking, llamar la RPC que crea inventory_item + receta
    // 1:1 + opcionalmente registra stock inicial en la bodega principal.
    if (isInventoryTracked) {
      await _activateInventoryTracking(
        menuItemId: itemId,
        initialStock: initialStock,
        initialStockByWarehouse: initialStockByWarehouse,
      );
      // El RPC crea el insumo ligado en unidad por defecto; aquí le aplicamos
      // la unidad base + empaque elegidos en el form (1 botella = 700 ml).
      await _applyLinkedInventoryUnit(
        menuItemId: itemId,
        baseUnit: baseUnit,
        purchaseUnit: purchaseUnit,
        packSize: packSize,
      );
    }

    return Map<String, dynamic>.from(created);
  }

  /// Id del insumo ligado a un producto inventariable, o null si el producto
  /// no lleva stock propio.
  ///
  /// Lo usa el conteo físico: un producto recién creado se cuenta a través de
  /// su insumo (`fn_menu_item_set_inventory_tracked` lo crea y deja el enlace
  /// en `menu_items.inventory_item_id`), no del `menu_item`.
  Future<String?> getLinkedInventoryItemId(String menuItemId) async {
    final row = await _client
        .from(ProductsQueries.tableMenuItems)
        .select('inventory_item_id')
        .eq('id', menuItemId)
        .maybeSingle();
    final id = row?['inventory_item_id']?.toString();
    return (id == null || id.isEmpty) ? null : id;
  }

  /// Ajusta la unidad base + empaque del insumo LIGADO a un producto
  /// (creado por `fn_menu_item_set_inventory_tracked`). No-op si no hay
  /// insumo ligado o no se pasó nada. Ver core/inventory/unit_conversion.
  Future<void> _applyLinkedInventoryUnit({
    required String menuItemId,
    String? baseUnit,
    String? purchaseUnit,
    double? packSize,
  }) async {
    final hasBase = baseUnit != null && baseUnit.trim().isNotEmpty;
    final hasPurchase = purchaseUnit != null && purchaseUnit.trim().isNotEmpty;
    if (!hasBase && !hasPurchase && packSize == null) return;

    final row = await _client
        .from(ProductsQueries.tableMenuItems)
        .select('inventory_item_id')
        .eq('id', menuItemId)
        .maybeSingle();
    final invId = row?['inventory_item_id']?.toString();
    if (invId == null || invId.isEmpty) return;

    final payload = <String, dynamic>{};
    if (hasBase) payload['unit'] = baseUnit.trim();
    if (purchaseUnit != null) {
      payload['purchase_unit'] =
          purchaseUnit.trim().isEmpty ? null : purchaseUnit.trim();
    }
    if (packSize != null) payload['pack_size'] = packSize <= 0 ? 1 : packSize;
    if (payload.isEmpty) return;

    try {
      await _client
          .from('inventory_items')
          .update(payload)
          .eq('id', invId);
    } catch (e) {
      // Con stock inicial el insumo ya tiene existencia, y el candado de
      // 20261123_0001 no deja cambiar la unidad con un UPDATE suelto. Ese
      // stock se tecleó YA en la unidad elegida en el formulario: es corregir
      // el nombre de la unidad (factor 1), no convertir.
      if (!hasBase ||
          !'$e'.contains('INVENTORY_UNIT_CHANGE_NEEDS_CONVERSION')) {
        rethrow;
      }
      await _client.rpc(
        'fn_inventory_item_change_unit',
        params: {
          'p_item_id': invId,
          'p_new_unit': baseUnit.trim(),
          'p_factor': 1,
          'p_reason': 'Unidad elegida al crear el producto',
        },
      );
      payload.remove('unit');
      if (payload.isNotEmpty) {
        await _client.from('inventory_items').update(payload).eq('id', invId);
      }
    }
  }

  /// Activa el tracking de un producto y registra el stock inicial,
  /// opcionalmente repartido en VARIAS bodegas.
  ///
  /// La RPC `fn_menu_item_set_inventory_tracked` solo acepta UNA bodega,
  /// así que la primera entrada del reparto va dentro de la RPC (mantiene
  /// su nota/reference de siempre) y las demás se registran con
  /// `fn_inventory_record_movement` — mismo `reference_type`
  /// ('initial_stock') y misma nota, para que el Kardex se lea igual.
  Future<void> _activateInventoryTracking({
    required String menuItemId,
    double initialStock = 0,
    Map<String, double>? initialStockByWarehouse,
  }) async {
    final byWarehouse = <String, double>{
      for (final entry in (initialStockByWarehouse ?? const {}).entries)
        if (entry.value > 0) entry.key: entry.value,
    };

    if (byWarehouse.isEmpty) {
      // Camino clásico: todo el stock inicial a la bodega principal.
      await setInventoryTracked(
        menuItemId: menuItemId,
        tracked: true,
        initialStock: initialStock,
      );
      return;
    }

    final first = byWarehouse.entries.first;
    final result = await setInventoryTracked(
      menuItemId: menuItemId,
      tracked: true,
      initialStock: first.value,
      warehouseId: first.key,
    );

    final rest = byWarehouse.entries.skip(1).toList(growable: false);
    if (rest.isEmpty) return;

    final inventoryItemId = result['inventory_item_id']?.toString();
    if (inventoryItemId == null || inventoryItemId.isEmpty) return;

    final row = await _client
        .from(ProductsQueries.tableMenuItems)
        .select('business_id, cost, name')
        .eq('id', menuItemId)
        .maybeSingle();
    final businessId = row?['business_id']?.toString();
    if (businessId == null || businessId.isEmpty) return;
    final cost = (row?['cost'] as num?)?.toDouble();
    final name = row?['name']?.toString() ?? '';

    for (final entry in rest) {
      await _client.rpc(
        'fn_inventory_record_movement',
        params: {
          'p_business_id': businessId,
          'p_warehouse_id': entry.key,
          'p_item_id': inventoryItemId,
          'p_movement_type': 'purchase',
          'p_quantity': entry.value,
          if (cost != null && cost > 0) 'p_cost_per_unit': cost,
          'p_reference_id': menuItemId,
          'p_reference_type': 'initial_stock',
          'p_notes':
              'Stock inicial al activar tracking del producto "$name"',
        },
      );
    }
  }

  /// Activa/desactiva el tracking de inventario de un producto. Llama la
  /// RPC `fn_menu_item_set_inventory_tracked`. Si `tracked=true` e
  /// `initialStock > 0`, registra un movimiento purchase en la bodega
  /// principal del business.
  Future<Map<String, dynamic>> setInventoryTracked({
    required String menuItemId,
    required bool tracked,
    double initialStock = 0,
    String? warehouseId,
  }) async {
    final response = await _client.rpc(
      'fn_menu_item_set_inventory_tracked',
      params: {
        'p_menu_item_id': menuItemId,
        'p_tracked': tracked,
        'p_initial_stock': initialStock,
        if (warehouseId != null) 'p_warehouse_id': warehouseId,
      },
    );
    return response is Map
        ? Map<String, dynamic>.from(response)
        : <String, dynamic>{};
  }

  Future<void> updateProduct({
    required String id,
    required String name,
    required double price,
    required String? categoryId,
    required bool isActive,
    String taxMode = 'exclusive',
    String? sku,
    String? description,
    String? menuId,
    double? cost,
    String? barcode,
    bool hasVariants = false,
    String itemType = 'standard',
    String? printAreaCode,
    // Etiqueta de presentación. Se setea SIEMPRE (incluso null) para poder
    // limpiarla; el dialog manda el valor actual del campo (vacío = null).
    String? presentation,
    String? imagePath,
    String? imageUrl,
    List<String> taxIds = const [],
    // 👇 inventario por producto. Si difiere del valor actual, después del
    // update llama la RPC para sincronizar receta/inventory_item/stock.
    bool? isInventoryTracked,
    double initialStock = 0,
    // Stock inicial por bodega al activar. Null/vacío = principal.
    Map<String, double>? initialStockByWarehouse,
    bool? allowNegativeSale,
  }) async {
    final updates = <String, dynamic>{
      'name': name,
      'price': price,
      'tax_mode': taxMode,
      'category_id': categoryId,
      'sku': sku,
      'is_active': isActive,
      'description': description,
      'cost': cost,
      'barcode': barcode,
      'has_variants': hasVariants,
      'item_type': itemType,
      'print_area_code': printAreaCode,
      if (allowNegativeSale != null) 'allow_negative_sale': allowNegativeSale,
    };

    if (imagePath != null) {
      updates['image_path'] = imagePath;
      updates['image_url'] = imageUrl;
    }

    updates.removeWhere((key, value) => value == null);

    // Presentación: solo se manda cuando hay valor. NO siempre-set para no
    // romper la edición de productos si la columna aún no existe (migración
    // 20260608_0001 sin aplicar). Limitación conocida: para "quitar" una
    // etiqueta hay que dejarla vacía y requiere la columna presente — por
    // ahora priorizamos no romper ediciones normales pre-migración.
    final pres = presentation?.trim();
    if (pres != null && pres.isNotEmpty) {
      updates['presentation'] = pres;
    }

    // Un UPDATE que el RLS no deja pasar NO lanza error: responde 204 con 0
    // filas. `menu_items_write` solo deja a owner/admin; a cualquier otro rol
    // la edición entera «se guardaba» sin tocar nada (y los impuestos marcados
    // desaparecían al volver a abrir). Se pide la fila de vuelta y, si no
    // vuelve, se avisa como lo que es: falta de permiso.
    final updated = await _client
        .from(ProductsQueries.tableMenuItems)
        .update(updates)
        .eq('id', id)
        .select('id');
    if (updated.isEmpty) {
      throw const PostgrestException(
        message: 'menu_items: el servidor no actualizó el producto (0 filas)',
        code: '42501',
      );
    }

    await _client
        .from(ProductsQueries.tableMenuItemLinks)
        .delete()
        .eq('item_id', id);

    if (menuId != null && menuId.isNotEmpty) {
      await _client.from(ProductsQueries.tableMenuItemLinks).insert({
        'item_id': id,
        'menu_id': menuId,
        'position': 0,
      });
    }

    await replaceTaxLinks(id, taxIds);

    // Sincronizar flag de inventario si el caller lo proveyó. Si se activa,
    // la RPC crea receta/inventory_item y opcionalmente registra stock
    // inicial. Si se desactiva, baja el flag preservando histórico.
    if (isInventoryTracked != null) {
      if (isInventoryTracked) {
        await _activateInventoryTracking(
          menuItemId: id,
          initialStock: initialStock,
          initialStockByWarehouse: initialStockByWarehouse,
        );
      } else {
        await setInventoryTracked(menuItemId: id, tracked: false);
      }
    }
  }

  /// Deja en `menu_item_taxes` exactamente [taxIds] para el producto.
  ///
  /// Primero agrega los que faltan y después quita los que sobran. Antes era
  /// al revés (borrar todo e insertar): si el insert fallaba (permiso, red),
  /// el producto se quedaba sin ningún impuesto y vendía con ITBIS 0. Así, un
  /// fallo deja los impuestos como estaban. Los que ya estaban no se tocan, y
  /// el historial de cambios muestra solo lo que cambió.
  @visibleForTesting
  Future<void> replaceTaxLinks(String itemId, List<String> taxIds) async {
    final ids = taxIds.toSet().toList(growable: false);
    if (ids.isNotEmpty) {
      await _client
          .from(ProductsQueries.tableMenuItemTaxes)
          .upsert(
            [
              for (final taxId in ids) {'item_id': itemId, 'tax_id': taxId},
            ],
            onConflict: 'item_id,tax_id',
            ignoreDuplicates: true,
          );
    }

    var sobran = _client
        .from(ProductsQueries.tableMenuItemTaxes)
        .delete()
        .eq('item_id', itemId);
    if (ids.isNotEmpty) {
      sobran = sobran.not('tax_id', 'in', '(${ids.join(',')})');
    }
    await sobran;
  }

  Future<void> toggleAvailability({
    required String id,
    required bool isActive,
  }) async {
    await _client
        .from(ProductsQueries.tableMenuItems)
        .update({'is_active': isActive})
        .eq('id', id);
  }

  /// Elimina un producto del menú definitivamente.
  ///
  /// Las FKs que apuntan a `menu_items` están configuradas para que el
  /// delete sea siempre seguro:
  ///   - `order_items.product_id`        → ON DELETE SET NULL (preserva el
  ///                                        ticket histórico con su nombre
  ///                                        y precio snapshotted)
  ///   - `recipes.menu_item_id`          → ON DELETE CASCADE (la receta
  ///                                        muere con el producto)
  ///   - `menu_item_groups/links/taxes`  → ON DELETE CASCADE
  ///   - `menu_item_print_areas`         → ON DELETE CASCADE
  ///
  /// Resultado: el catálogo queda limpio y los reportes/tickets viejos
  /// siguen funcionando porque `order_items` ya tenía denormalizado el
  /// `product_name`, `unit_price`, etc.
  ///
  /// Borramos primero `menu_item_links` y `menu_item_taxes` aunque ya
  /// cascadeen, por una razón pragmática: algunos ambientes viejos donde
  /// el CASCADE no estaba aún (instalaciones pre-migration) necesitan el
  /// cleanup explícito. Es no-op cuando las FKs ya cascadan.
  Future<void> deleteProduct(String id) async {
    await _client
        .from(ProductsQueries.tableMenuItemLinks)
        .delete()
        .eq('item_id', id);
    await _client
        .from(ProductsQueries.tableMenuItemTaxes)
        .delete()
        .eq('item_id', id);
    await _client.from(ProductsQueries.tableMenuItems).delete().eq('id', id);
  }
}
