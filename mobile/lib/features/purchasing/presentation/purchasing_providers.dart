import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/presentation/auth_controller.dart';
import '../data/purchasing_repository.dart';
import '../domain/purchasing_models.dart';

final purchasingRepositoryProvider = Provider<PurchasingRepository>(
  (ref) => PurchasingRepository(ref.watch(apiClientProvider)),
);

final suppliersProvider = FutureProvider.autoDispose<List<SupplierRef>>(
  (ref) => ref.watch(purchasingRepositoryProvider).suppliers(),
);

final supplierBalancesProvider =
    FutureProvider.autoDispose<List<SupplierBalance>>(
      (ref) => ref.watch(purchasingRepositoryProvider).balances(),
    );

final purchasesProvider = FutureProvider.autoDispose<List<PurchaseSummary>>(
  (ref) => ref.watch(purchasingRepositoryProvider).purchases(),
);
