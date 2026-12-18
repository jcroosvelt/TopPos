import '../../../core/network/api_client.dart';
import '../domain/customer_models.dart';

class CustomersRepository {
  CustomersRepository(this._api);

  final ApiClient _api;

  Future<List<Customer>> list({
    String query = '',
    bool activeOnly = false,
  }) async {
    final q = query.trim().isEmpty
        ? ''
        : '&q=${Uri.encodeQueryComponent(query.trim())}';
    final a = activeOnly ? '&activeOnly=true' : '';
    final j = await _api.send('GET', '/customers?pageSize=100$q$a');
    return [
      for (final c in j!['items'] as List<dynamic>)
        Customer.fromJson(c as Map<String, dynamic>),
    ];
  }

  Future<Customer> get(String id) async =>
      Customer.fromJson((await _api.send('GET', '/customers/$id'))!);

  Future<Customer> create({
    required String name,
    String? phone,
    String? creditLimit,
  }) async {
    final j = await _api.send(
      'POST',
      '/customers',
      body: {
        'name': name.trim(),
        if (phone != null && phone.trim().isNotEmpty) 'phone': phone.trim(),
        'creditLimit': ?creditLimit,
      },
    );
    return Customer.fromJson(j!);
  }

  Future<CustomerLedger> ledger(String id) async => CustomerLedger.fromJson(
    (await _api.send('GET', '/customers/$id/ledger?pageSize=50'))!,
  );

  /// [idempotencyKey] reste identique pour tous les essais d'un même règlement.
  Future<Customer> pay(
    String id, {
    required String idempotencyKey,
    required String amount,
    required String methodId,
    String? accountId,
  }) async {
    final j = await _api.send(
      'POST',
      '/customers/$id/payments',
      headers: {'Idempotency-Key': idempotencyKey},
      body: {'amount': amount, 'methodId': methodId, 'accountId': ?accountId},
    );
    return Customer.fromJson(j!['customer'] as Map<String, dynamic>);
  }
}
