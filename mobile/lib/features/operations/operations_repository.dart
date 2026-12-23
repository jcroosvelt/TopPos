import '../../core/network/api_client.dart';
import '../purchasing/domain/purchasing_models.dart';

/// Accès API des compléments : bons de commande, transferts, retours, fidélité, taux, exports.
class OperationsRepository {
  OperationsRepository(this._api);
  final ApiClient _api;

  Map<String, String> _k(String key) => {'Idempotency-Key': key};

  List<Map<String, dynamic>> _items(Map<String, dynamic>? j) => [
    for (final i in (j?['items'] as List<dynamic>? ?? const []))
      i as Map<String, dynamic>,
  ];

  // ── Bons de commande ──
  Future<List<Map<String, dynamic>>> orders() async =>
      _items(await _api.send('GET', '/purchase-orders?pageSize=50'));

  Future<void> createOrder({
    required String key,
    required String supplierId,
    required String branchId,
    required List<PurchaseLineInput> items,
    String? note,
  }) => _api.send(
    'POST',
    '/purchase-orders',
    headers: _k(key),
    body: {
      'supplierId': supplierId,
      'branchId': branchId,
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      'items': [
        for (final i in items)
          {
            'variantId': i.variantId,
            'quantity': i.quantity,
            'unitCost': i.unitCost,
          },
      ],
    },
  );

  Future<void> orderAction(String id, String action) =>
      _api.send('POST', '/purchase-orders/$id/$action');

  /// [lots] : `{variantId, lotNumber, expiryDate, quantity}` des articles suivis par lots.
  Future<void> receiveOrder(
    String id,
    String key, {
    List<Map<String, dynamic>>? lots,
  }) => _api.send(
    'POST',
    '/purchase-orders/$id/receive',
    headers: _k(key),
    body: {'lots': ?lots},
  );

  // ── Retours / annulation d'achat ──
  Future<Map<String, dynamic>> purchase(String id) async =>
      (await _api.send('GET', '/purchases/$id'))!;

  Future<void> voidPurchase(
    String id,
    String key,
    String reason,
    String? accountId,
  ) => _api.send(
    'POST',
    '/purchases/$id/void',
    headers: _k(key),
    body: {'reason': reason, 'refundAccountId': ?accountId},
  );

  Future<void> returnGoods(
    String id,
    String key,
    String reason,
    List<({String variantId, String quantity, String? lotId})> items,
    String? accountId,
  ) => _api.send(
    'POST',
    '/purchases/$id/returns',
    headers: _k(key),
    body: {
      'reason': reason,
      'refundAccountId': ?accountId,
      'items': [
        for (final i in items)
          {'variantId': i.variantId, 'quantity': i.quantity, 'lotId': ?i.lotId},
      ],
    },
  );

  // ── Transferts ──
  Future<List<Map<String, dynamic>>> stockTransfers() async =>
      _items(await _api.send('GET', '/stock-transfers?pageSize=30'));

  Future<void> stockTransfer(
    String key,
    String from,
    String to,
    List<({String variantId, String quantity})> items,
  ) => _api.send(
    'POST',
    '/stock-transfers',
    headers: _k(key),
    body: {
      'fromBranchId': from,
      'toBranchId': to,
      'items': [
        for (final i in items)
          {'variantId': i.variantId, 'quantity': i.quantity},
      ],
    },
  );

  Future<List<Map<String, dynamic>>> accountTransfers() async =>
      _items(await _api.send('GET', '/finance/transfers?pageSize=30'));

  Future<void> accountTransfer(
    String key,
    String from,
    String to,
    String amount,
  ) => _api.send(
    'POST',
    '/finance/transfers',
    headers: _k(key),
    body: {'fromAccountId': from, 'toAccountId': to, 'amount': amount},
  );

  // ── Fidélité ──
  Future<Map<String, dynamic>> loyaltyProgram() async =>
      (await _api.send('GET', '/loyalty/program'))!;

  Future<void> saveLoyaltyProgram(bool enabled, String spend, String value) =>
      _api.send(
        'PUT',
        '/loyalty/program',
        body: {'enabled': enabled, 'spendPerPoint': spend, 'pointValue': value},
      );

  Future<Map<String, dynamic>> customerLoyalty(String customerId) async =>
      (await _api.send('GET', '/customers/$customerId/loyalty'))!;

  // ── Taux de change ──
  Future<Map<String, dynamic>> rates() async =>
      (await _api.send('GET', '/exchange-rates'))!;

  Future<void> addRate(String currency, String rate) => _api.send(
    'POST',
    '/exchange-rates',
    body: {'currency': currency.toUpperCase(), 'rate': rate},
  );
}
