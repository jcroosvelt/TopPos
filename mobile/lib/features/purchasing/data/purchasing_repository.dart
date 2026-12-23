import '../../../core/network/api_client.dart';
import '../domain/purchasing_models.dart';

class PurchasingRepository {
  PurchasingRepository(this._api);

  final ApiClient _api;

  Future<List<SupplierRef>> suppliers() async {
    final j = await _api.send('GET', '/suppliers');
    return [
      for (final s in j!['items'] as List<dynamic>)
        if ((s as Map<String, dynamic>)['isActive'] != false)
          SupplierRef.fromJson(s),
    ];
  }

  Future<void> createSupplier(String name) async {
    await _api.send('POST', '/suppliers', body: {'name': name.trim()});
  }

  Future<List<SupplierBalance>> balances() async {
    final j = await _api.send('GET', '/supplier-balances');
    return [
      for (final b in j!['items'] as List<dynamic>)
        SupplierBalance.fromJson(b as Map<String, dynamic>),
    ];
  }

  Future<List<PurchaseSummary>> purchases() async {
    final j = await _api.send('GET', '/purchases?pageSize=50');
    return [
      for (final p in j!['items'] as List<dynamic>)
        PurchaseSummary.fromJson(p as Map<String, dynamic>),
    ];
  }

  /// [idempotencyKey] est conservée tant que l'achat n'a pas abouti : un nouvel essai
  /// après une réponse perdue ne crée ni second achat ni second mouvement de stock.
  Future<PurchaseSummary> create({
    required String idempotencyKey,
    required String supplierId,
    required String branchId,
    required List<PurchaseLineInput> items,
    String? invoiceRef,
    String? paidAccountId,
    String? paidAmount,
    String? currency,
    bool updateCostPrice = false,
  }) async {
    final j = await _api.send(
      'POST',
      '/purchases',
      headers: {'Idempotency-Key': idempotencyKey},
      body: {
        'supplierId': supplierId,
        'branchId': branchId,
        if (invoiceRef != null && invoiceRef.trim().isNotEmpty)
          'invoiceRef': invoiceRef.trim(),
        'items': [
          for (final i in items)
            {
              'variantId': i.variantId,
              'quantity': i.quantity,
              'unitCost': i.unitCost,
              if (i.lots != null) 'lots': [for (final l in i.lots!) l.toJson()],
            },
        ],
        if (paidAccountId != null && paidAmount != null)
          'payments': [
            {
              'accountId': paidAccountId,
              'amount': paidAmount,
              'currency': ?currency,
            },
          ],
        if (updateCostPrice) 'updateCostPrice': true,
      },
    );
    return PurchaseSummary.fromJson(j!);
  }

  Future<void> pay(
    String purchaseId, {
    required String idempotencyKey,
    required String accountId,
    required String amount,
    String? currency,
  }) async {
    await _api.send(
      'POST',
      '/purchases/$purchaseId/payments',
      headers: {'Idempotency-Key': idempotencyKey},
      body: {'accountId': accountId, 'amount': amount, 'currency': ?currency},
    );
  }
}
