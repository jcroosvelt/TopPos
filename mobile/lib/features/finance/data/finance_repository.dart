import '../../../core/network/api_client.dart';
import '../domain/finance_models.dart';

class FinanceRepository {
  FinanceRepository(this._api);

  final ApiClient _api;

  Future<FinanceSummary> summary({String? from, String? to}) async {
    final q = [if (from != null) 'from=$from', if (to != null) 'to=$to'];
    final j = await _api.send(
      'GET',
      '/finance/summary${q.isEmpty ? '' : '?${q.join('&')}'}',
    );
    return FinanceSummary.fromJson(j!);
  }

  Future<List<FinanceAccount>> accounts() async {
    final j = await _api.send('GET', '/finance/accounts');
    return [
      for (final a in j!['items'] as List<dynamic>)
        FinanceAccount.fromJson(a as Map<String, dynamic>),
    ];
  }

  Future<void> createAccount({
    required String name,
    required String kind,
    String? openingBalance,
  }) async {
    await _api.send(
      'POST',
      '/finance/accounts',
      body: {
        'name': name.trim(),
        'kind': kind,
        'openingBalance': ?openingBalance,
      },
    );
  }

  Future<List<ExpenseCategory>> categories() async {
    final j = await _api.send('GET', '/expense-categories');
    return [
      for (final c in j!['items'] as List<dynamic>)
        ExpenseCategory.fromJson(c as Map<String, dynamic>),
    ];
  }

  Future<void> createCategory(String name) async {
    await _api.send('POST', '/expense-categories', body: {'name': name.trim()});
  }

  Future<List<Expense>> expenses() async {
    final j = await _api.send('GET', '/expenses?pageSize=50');
    return [
      for (final e in j!['items'] as List<dynamic>)
        Expense.fromJson(e as Map<String, dynamic>),
    ];
  }

  Future<void> createExpense({
    required String idempotencyKey,
    required String categoryId,
    required String accountId,
    required String amount,
    required String description,
    String? currency,
  }) async {
    await _api.send(
      'POST',
      '/expenses',
      headers: {'Idempotency-Key': idempotencyKey},
      body: {
        'categoryId': categoryId,
        'accountId': accountId,
        'amount': amount,
        'currency': ?currency,
        'description': description.trim(),
      },
    );
  }

  Future<void> voidExpense(String id, String reason) async {
    await _api.send('POST', '/expenses/$id/void', body: {'reason': reason});
  }
}
