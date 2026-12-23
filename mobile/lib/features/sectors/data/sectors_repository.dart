import '../../../core/network/api_client.dart';
import '../domain/sector_models.dart';

typedef Json = Map<String, dynamic>;

/// Accès API des extensions sectorielles. Le serveur vérifie module, droits et succursale.
class SectorsRepository {
  SectorsRepository(this._api);

  final ApiClient _api;

  Future<Json> _one(String method, String path, [Json? body]) async =>
      (await _api.send(method, path, body: body)) ?? const {};

  Future<List<Json>> _list(String path) async => [
    for (final i
        in ((await _api.send('GET', path))?['items'] as List<dynamic>? ??
            const []))
      i as Json,
  ];

  // ───────────── Boutique ─────────────

  Future<Json> matrix(String productId) =>
      _one('GET', '/boutique/products/$productId/matrix');

  Future<Json> generateMatrix(
    String productId, {
    required List<({String name, List<String> values})> axes,
    required String salePrice,
    String? costPrice,
    bool replaceDefault = false,
  }) => _one('POST', '/boutique/products/$productId/matrix', {
    'axes': [
      for (final a in axes) {'name': a.name, 'values': a.values},
    ],
    'salePrice': salePrice,
    'costPrice': ?costPrice,
    if (replaceDefault) 'replaceDefault': true,
  });

  // ───────────── Supermarché ─────────────

  Future<List<Json>> aisles(String branchId) =>
      _list('/supermarket/aisles?branchId=$branchId');

  Future<void> createAisle(String branchId, String code, String name) => _one(
    'POST',
    '/supermarket/aisles',
    {'branchId': branchId, 'code': code, 'name': name},
  );

  Future<void> updateAisle(
    String id, {
    required int version,
    String? name,
    bool? isActive,
  }) => _one('PATCH', '/supermarket/aisles/$id', {
    'version': version,
    'name': ?name,
    'isActive': ?isActive,
  });

  Future<void> placeProducts(String aisleId, List<String> productIds) => _one(
    'PUT',
    '/supermarket/aisles/$aisleId/products',
    {'productIds': productIds},
  );

  Future<void> removeFromAisle(String aisleId, String productId) =>
      _one('DELETE', '/supermarket/aisles/$aisleId/products/$productId');

  Future<Json> scale() => _one('GET', '/supermarket/scale');

  Future<void> setScaleFormats(List<ScaleFormat> formats) =>
      _one('PUT', '/supermarket/scale/formats', {
        'formats': [
          for (final f in formats) {'prefix': f.prefix, 'decimals': f.decimals},
        ],
      });

  Future<void> setPlu(String variantId, String? code) =>
      _one('PUT', '/supermarket/variants/$variantId/plu', {'code': code});

  // ───────────── Pharmacie ─────────────

  Future<Json> lots({
    String? branchId,
    String? variantId,
    String? status,
    String query = '',
    int page = 1,
    int pageSize = 50,
  }) => _one(
    'GET',
    '/pharmacy/lots?page=$page&pageSize=$pageSize'
        '${branchId == null ? '' : '&branchId=$branchId'}'
        '${variantId == null ? '' : '&variantId=$variantId'}'
        '${status == null ? '' : '&status=$status'}'
        '${query.trim().isEmpty ? '' : '&q=${Uri.encodeQueryComponent(query.trim())}'}',
  );

  Future<Json> lotTrace(String id) => _one('GET', '/pharmacy/lots/$id/trace');

  Future<void> updateLot(
    String id, {
    required int version,
    required String reason,
    bool? isBlocked,
    String? expiryDate,
  }) => _one('PATCH', '/pharmacy/lots/$id', {
    'version': version,
    'reason': reason,
    'isBlocked': ?isBlocked,
    'expiryDate': ?expiryDate,
  });

  Future<void> setLotTracking(String productId, bool enabled) => _one(
    'PUT',
    '/pharmacy/products/$productId/lot-tracking',
    {'enabled': enabled},
  );

  // ───────────── Quincaillerie et grossiste ─────────────

  Future<List<SaleUnit>> saleUnits(String variantId) async => [
    for (final u in await _list('/sale-units?variantId=$variantId'))
      SaleUnit.fromJson(u),
  ];

  Future<void> createSaleUnit(
    String variantId, {
    required String name,
    required String factor,
    String? salePrice,
    String? barcode,
  }) => _one('POST', '/sale-units', {
    'variantId': variantId,
    'name': name,
    'factor': factor,
    'salePrice': ?salePrice,
    'barcode': ?barcode,
  });

  Future<void> setSaleUnitActive(SaleUnit u, bool active) => _one(
    'PATCH',
    '/sale-units/${u.id}',
    {'version': u.version, 'isActive': active},
  );

  Future<void> setMeasure(String productId, String? kind) =>
      _one('PUT', '/hardware/products/$productId/measure', {'kind': kind});

  Future<List<PriceTier>> tiers(String variantId) async => [
    for (final t in await _list('/wholesale/variants/$variantId/tiers'))
      PriceTier.fromJson(t),
  ];

  Future<void> setTiers(String variantId, List<PriceTier> tiers) =>
      _one('PUT', '/wholesale/variants/$variantId/tiers', {
        'tiers': [
          for (final t in tiers)
            {'minQuantity': t.minQuantity, 'unitPrice': t.unitPrice},
        ],
      });

  Future<void> setPriceGroup(String customerId, String group) => _one(
    'PUT',
    '/wholesale/customers/$customerId/price-group',
    {'priceGroup': group},
  );

  // ───────────── Restaurant ─────────────

  Future<List<Json>> tables(String branchId) =>
      _list('/restaurant/tables?branchId=$branchId');

  Future<void> createTable(
    String branchId, {
    required String name,
    String? area,
    int? seats,
  }) => _one('POST', '/restaurant/tables', {
    'branchId': branchId,
    'name': name,
    'area': ?area,
    'seats': ?seats,
  });

  Future<void> updateTable(
    String id, {
    required int version,
    String? name,
    String? area,
    int? seats,
    bool? isActive,
  }) => _one('PATCH', '/restaurant/tables/$id', {
    'version': version,
    'name': ?name,
    'area': ?area,
    'seats': ?seats,
    'isActive': ?isActive,
  });

  Future<List<Json>> openOrders(String branchId) =>
      _list('/restaurant/orders?branchId=$branchId&status=open&pageSize=100');

  Future<Json> openOrder(
    String branchId, {
    String? tableId,
    int guests = 1,
    String? note,
  }) => _one('POST', '/restaurant/orders', {
    'branchId': branchId,
    'tableId': ?tableId,
    'guests': guests,
    'note': ?note,
  });

  Future<Json> order(String id) => _one('GET', '/restaurant/orders/$id');

  /// Chaque ligne porte un identifiant créé par l'appareil : un renvoi ne la double pas.
  Future<void> addItems(String orderId, List<Json> items) =>
      _one('POST', '/restaurant/orders/$orderId/items', {'items': items});

  Future<void> cancelItem(String orderId, String itemId, String reason) => _one(
    'POST',
    '/restaurant/orders/$orderId/items/$itemId/cancel',
    {'reason': reason},
  );

  Future<void> sendToKitchen(String orderId) =>
      _one('POST', '/restaurant/orders/$orderId/send');

  Future<void> moveOrder(String orderId, String tableId, int version) => _one(
    'POST',
    '/restaurant/orders/$orderId/move',
    {'tableId': tableId, 'version': version},
  );

  Future<void> cancelOrder(String orderId, String reason) =>
      _one('POST', '/restaurant/orders/$orderId/cancel', {'reason': reason});

  /// Renvoie l'identifiant de la vente créée. [key] : une par addition.
  Future<String> bill(
    String orderId, {
    required String key,
    required List<({String methodId, String amount})> payments,
    List<({String itemId, String quantity})>? items,
    String? customerId,
    bool onCredit = false,
  }) async {
    final j = await _api.send(
      'POST',
      '/restaurant/orders/$orderId/bills',
      headers: {'Idempotency-Key': key},
      body: {
        if (items != null)
          'items': [
            for (final i in items) {'itemId': i.itemId, 'quantity': i.quantity},
          ],
        'payments': [
          for (final p in payments)
            {'methodId': p.methodId, 'amount': p.amount},
        ],
        'customerId': ?customerId,
        if (onCredit) 'onCredit': true,
      },
    );
    return (j!['sale'] as Json)['id'] as String;
  }

  Future<List<Json>> kitchen(String branchId) =>
      _list('/restaurant/kitchen?branchId=$branchId');

  Future<void> setTicketStatus(String id, String status, int version) => _one(
    'PATCH',
    '/restaurant/kitchen/$id',
    {'status': status, 'version': version},
  );
}
