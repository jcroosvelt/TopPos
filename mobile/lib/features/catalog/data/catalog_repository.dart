import '../../../core/network/api_client.dart';
import '../../sectors/domain/lot_entry.dart';
import '../domain/catalog_models.dart';

class CatalogRepository {
  CatalogRepository(this._api);

  final ApiClient _api;

  Future<List<UnitRef>> units() async {
    final j = await _api.send('GET', '/units');
    return [
      for (final u in j!['items'] as List<dynamic>)
        UnitRef.fromJson(u as Map<String, dynamic>),
    ];
  }

  Future<UnitRef> createUnit(String code, String name, bool decimal) async =>
      UnitRef.fromJson(
        (await _api.send(
          'POST',
          '/units',
          body: {'code': code, 'name': name, 'allowDecimal': decimal},
        ))!,
      );

  Future<List<Branch>> branches() async {
    final j = await _api.send('GET', '/branches');
    return [
      for (final b in j!['items'] as List<dynamic>)
        Branch.fromJson(b as Map<String, dynamic>),
    ];
  }

  Future<List<Category>> categories() async {
    final j = await _api.send('GET', '/categories');
    return [
      for (final c in j!['items'] as List<dynamic>)
        Category.fromJson(c as Map<String, dynamic>),
    ];
  }

  Future<List<Product>> products({
    String query = '',
    String? categoryId,
  }) async {
    final q = query.trim().isEmpty
        ? ''
        : '&q=${Uri.encodeQueryComponent(query.trim())}';
    final cat = categoryId == null ? '' : '&categoryId=$categoryId';
    final j = await _api.send('GET', '/products?pageSize=100$q$cat');
    return [
      for (final p in j!['items'] as List<dynamic>)
        Product.fromJson(p as Map<String, dynamic>),
    ];
  }

  Future<Product> createProduct({
    required String name,
    required String unitId,
    required String salePrice,
    String? costPrice,
    String? sku,
    String? barcode,
    String? minStock,
    bool trackStock = true,
  }) async {
    final j = await _api.send(
      'POST',
      '/products',
      body: {
        'name': name.trim(),
        'unitId': unitId,
        'trackStock': trackStock,
        'variants': [
          {
            'salePrice': salePrice,
            'costPrice': ?costPrice,
            if (sku != null && sku.trim().isNotEmpty) 'sku': sku.trim(),
            if (barcode != null && barcode.trim().isNotEmpty)
              'barcodes': [barcode.trim()],
            'minStock': ?minStock,
          },
        ],
      },
    );
    return Product.fromJson(j!);
  }

  Future<Product> getProduct(String id) async {
    final j = await _api.send('GET', '/products/$id');
    return Product.fromJson(j!);
  }

  Future<void> updateProduct(
    String id, {
    required int version,
    String? name,
    bool? trackStock,
    bool? isActive,
    String? taxRate,
  }) async {
    await _api.send(
      'PATCH',
      '/products/$id',
      body: {
        'version': version,
        'name': ?name?.trim(),
        'trackStock': ?trackStock,
        'isActive': ?isActive,
        'taxRate': ?taxRate,
      },
    );
  }

  Future<void> addVariant(
    String productId, {
    required String salePrice,
    String? name,
    String? costPrice,
    String? sku,
    String? barcode,
    String? minStock,
  }) async {
    await _api.send(
      'POST',
      '/products/$productId/variants',
      body: {
        'salePrice': salePrice,
        if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
        'costPrice': ?costPrice,
        if (sku != null && sku.trim().isNotEmpty) 'sku': sku.trim(),
        if (barcode != null && barcode.trim().isNotEmpty)
          'barcodes': [barcode.trim()],
        'minStock': ?minStock,
      },
    );
  }

  /// Les champs de prix exigent `products.edit_price` côté serveur.
  Future<void> updateVariant(
    String id, {
    required int version,
    String? name,
    String? salePrice,
    String? costPrice,
    String? minStock,
    bool? isActive,
  }) async {
    await _api.send(
      'PATCH',
      '/variants/$id',
      body: {
        'version': version,
        'name': ?name?.trim(),
        'salePrice': ?salePrice,
        'costPrice': ?costPrice,
        'minStock': ?minStock,
        'isActive': ?isActive,
      },
    );
  }

  Future<void> addBarcode(String variantId, String code) async {
    await _api.send(
      'POST',
      '/variants/$variantId/barcodes',
      body: {'code': code.trim()},
    );
  }

  Future<List<StockBalance>> balances(String branchId) async {
    final j = await _api.send(
      'GET',
      '/stock/balances?branchId=$branchId&pageSize=100',
    );
    return [
      for (final b in j!['items'] as List<dynamic>)
        StockBalance.fromJson(b as Map<String, dynamic>),
    ];
  }

  Future<List<StockAlert>> alerts(String branchId) async {
    final j = await _api.send('GET', '/stock/alerts?branchId=$branchId');
    return [
      for (final a in j!['items'] as List<dynamic>)
        StockAlert.fromJson(a as Map<String, dynamic>),
    ];
  }

  /// `idempotencyKey` est généré une fois par saisie : un rejeu réseau ne double jamais le mouvement.
  Future<void> createMovement({
    required String branchId,
    required String variantId,
    required MovementKind kind,
    required String quantity,
    required String idempotencyKey,
    String? reason,
    List<LotEntry>? lots,
    String? lotId,
  }) async {
    await _api.send(
      'POST',
      '/stock/movements',
      headers: {'Idempotency-Key': idempotencyKey},
      body: {
        'branchId': branchId,
        'variantId': variantId,
        'type': kind.apiType,
        'quantity': quantity,
        'direction': ?kind.direction,
        if (lots != null) 'lots': [for (final l in lots) l.toJson()],
        'lotId': ?lotId,
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      },
    );
  }
}
