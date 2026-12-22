import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/presentation/auth_controller.dart';
import 'operations_repository.dart';

final operationsRepositoryProvider = Provider<OperationsRepository>(
  (ref) => OperationsRepository(ref.watch(apiClientProvider)),
);

final purchaseOrdersProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>(
      (ref) => ref.watch(operationsRepositoryProvider).orders(),
    );
final stockTransfersProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>(
      (ref) => ref.watch(operationsRepositoryProvider).stockTransfers(),
    );
final accountTransfersProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>(
      (ref) => ref.watch(operationsRepositoryProvider).accountTransfers(),
    );
final loyaltyProgramProvider = FutureProvider.autoDispose<Map<String, dynamic>>(
  (ref) => ref.watch(operationsRepositoryProvider).loyaltyProgram(),
);
final ratesProvider = FutureProvider.autoDispose<Map<String, dynamic>>(
  (ref) => ref.watch(operationsRepositoryProvider).rates(),
);
final customerLoyaltyProvider = FutureProvider.autoDispose
    .family<Map<String, dynamic>, String>(
      (ref, id) => ref.watch(operationsRepositoryProvider).customerLoyalty(id),
    );
