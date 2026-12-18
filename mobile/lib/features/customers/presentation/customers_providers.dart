import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/presentation/auth_controller.dart';
import '../data/customers_repository.dart';
import '../domain/customer_models.dart';

final customersRepositoryProvider = Provider<CustomersRepository>(
  (ref) => CustomersRepository(ref.watch(apiClientProvider)),
);

class CustomerSearch extends Notifier<String> {
  @override
  String build() => '';
  void set(String value) => state = value;
}

final customerSearchProvider = NotifierProvider<CustomerSearch, String>(
  CustomerSearch.new,
);

final customersProvider = FutureProvider.autoDispose<List<Customer>>(
  (ref) => ref
      .watch(customersRepositoryProvider)
      .list(query: ref.watch(customerSearchProvider)),
);

/// Clients actifs (sélecteur de la vente à crédit) : requiert le réseau.
final activeCustomersProvider = FutureProvider.autoDispose<List<Customer>>(
  (ref) => ref.watch(customersRepositoryProvider).list(activeOnly: true),
);

final customerProvider = FutureProvider.autoDispose.family<Customer, String>(
  (ref, id) => ref.watch(customersRepositoryProvider).get(id),
);

final customerLedgerProvider = FutureProvider.autoDispose
    .family<CustomerLedger, String>(
      (ref, id) => ref.watch(customersRepositoryProvider).ledger(id),
    );
