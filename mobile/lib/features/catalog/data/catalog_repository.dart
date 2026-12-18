import '../../../core/network/api_client.dart';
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
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      },
    );
  }
}
