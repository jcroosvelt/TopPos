import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/presentation/auth_controller.dart';
import '../data/catalog_repository.dart';
import '../domain/catalog_models.dart';

final catalogRepositoryProvider = Provider<CatalogRepository>(
  (ref) => CatalogRepository(ref.watch(apiClientProvider)),
);

final unitsProvider = FutureProvider.autoDispose<List<UnitRef>>(
  (ref) => ref.watch(catalogRepositoryProvider).units(),
);

final branchesProvider = FutureProvider.autoDispose<List<Branch>>(
  (ref) => ref.watch(catalogRepositoryProvider).branches(),
);

class ProductSearch extends Notifier<String> {
  @override
  String build() => '';
  void set(String value) => state = value;
}

final productSearchProvider = NotifierProvider<ProductSearch, String>(
  ProductSearch.new,
);

final productsProvider = FutureProvider.autoDispose<List<Product>>(
  (ref) => ref
      .watch(catalogRepositoryProvider)
      .products(query: ref.watch(productSearchProvider)),
);

final balancesProvider = FutureProvider.autoDispose
    .family<List<StockBalance>, String>(
      (ref, branchId) =>
          ref.watch(catalogRepositoryProvider).balances(branchId),
    );

final alertsProvider = FutureProvider.autoDispose
    .family<List<StockAlert>, String>(
      (ref, branchId) => ref.watch(catalogRepositoryProvider).alerts(branchId),
    );
