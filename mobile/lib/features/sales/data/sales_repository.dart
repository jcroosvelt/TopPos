import '../../../core/network/api_client.dart';
import '../domain/sales_models.dart';

class SalesRepository {
  SalesRepository(this._api);

  final ApiClient _api;

  Future<List<PaymentMethod>> paymentMethods() async {
    final j = await _api.send('GET', '/payment-methods');
    return [
      for (final m in j!['items'] as List<dynamic>)
        PaymentMethod.fromJson(m as Map<String, dynamic>),
    ].where((m) => m.isActive).toList();
  }

  Future<CashSession?> currentSession() async {
    final j = await _api.send('GET', '/cash-sessions/current');
    final s = j!['session'];
    return s == null ? null : CashSession.fromJson(s as Map<String, dynamic>);
  }

  Future<CashSession> openSession({
    required String branchId,
    required String openingFloat,
  }) async {
    final j = await _api.send(
      'POST',
      '/cash-sessions',
      body: {'branchId': branchId, 'openingFloat': openingFloat},
    );
    return CashSession.fromJson(j!);
  }

  Future<CashReport> report(String sessionId) async {
    final j = await _api.send('GET', '/cash-sessions/$sessionId');
    return CashReport.fromJson(j!);
  }

  Future<void> addMovement(
    String sessionId, {
    required String type,
    required String amount,
    required String reason,
  }) async {
    await _api.send(
      'POST',
      '/cash-sessions/$sessionId/movements',
      body: {'type': type, 'amount': amount, 'reason': reason},
    );
  }

  Future<CashSession> closeSession(
    String sessionId, {
    required String countedCash,
  }) async {
    final j = await _api.send(
      'POST',
      '/cash-sessions/$sessionId/close',
      body: {'countedCash': countedCash},
    );
    return CashSession.fromJson(j!);
  }

  /// Création d'une vente. [idempotencyKey] est conservée tant que la vente n'a
  /// pas abouti : un nouvel essai après une réponse perdue ne crée pas de doublon.
  Future<Receipt> createSale({
    required String idempotencyKey,
    required List<CartLine> lines,
    required List<({String methodId, String amount})> payments,
  }) async {
    final j = await _api.send(
      'POST',
      '/sales',
      headers: {'Idempotency-Key': idempotencyKey},
      body: {
        'lines': [
          for (final l in lines)
            {
              'variantId': l.variantId,
              'quantity': l.quantity,
              if (l.wholesale) 'priceTier': 'wholesale',
              if (l.discountPercent != null)
                'discountPercent': l.discountPercent,
            },
        ],
        'payments': [
          for (final p in payments)
            {'methodId': p.methodId, 'amount': p.amount},
        ],
      },
    );
    return Receipt.fromJson(j!);
  }

  Future<List<SaleSummary>> sales({String? sessionId}) async {
    final q = sessionId == null ? '' : '&sessionId=$sessionId';
    final j = await _api.send('GET', '/sales?pageSize=50$q');
    return [
      for (final s in j!['items'] as List<dynamic>)
        SaleSummary.fromJson(s as Map<String, dynamic>),
    ];
  }

  Future<Receipt> sale(String id) async {
    final j = await _api.send('GET', '/sales/$id');
    return Receipt.fromJson(j!);
  }

  /// Retour/remboursement (en ligne uniquement). [lines] : (identifiant de ligne, quantité).
  Future<void> createReturn({
    required String saleId,
    required String idempotencyKey,
    required String reason,
    required String refundMethodId,
    required List<({String saleLineId, String quantity})> lines,
  }) async {
    await _api.send(
      'POST',
      '/sales/$saleId/returns',
      headers: {'Idempotency-Key': idempotencyKey},
      body: {
        'reason': reason,
        'refundMethodId': refundMethodId,
        'lines': [
          for (final l in lines)
            {'saleLineId': l.saleLineId, 'quantity': l.quantity},
        ],
      },
    );
  }

  Future<void> voidSale(String id, String reason) async {
    await _api.send('POST', '/sales/$id/void', body: {'reason': reason});
  }
}
