import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/presentation/auth_controller.dart';
import '../data/finance_repository.dart';
import '../domain/finance_models.dart';

final financeRepositoryProvider = Provider<FinanceRepository>(
  (ref) => FinanceRepository(ref.watch(apiClientProvider)),
);

/// Période de la synthèse : nombre de jours glissants (null = tout l'historique).
class SummaryPeriod extends Notifier<int?> {
  @override
  int? build() => 30;
  void set(int? days) => state = days;
}

final summaryPeriodProvider = NotifierProvider<SummaryPeriod, int?>(
  SummaryPeriod.new,
);

String _day(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

final summaryProvider = FutureProvider.autoDispose<FinanceSummary>((ref) {
  final days = ref.watch(summaryPeriodProvider);
  final repo = ref.watch(financeRepositoryProvider);
  if (days == null) return repo.summary();
  final now = DateTime.now().toUtc();
  return repo.summary(
    from: _day(now.subtract(Duration(days: days - 1))),
    to: _day(now),
  );
});

final accountsProvider = FutureProvider.autoDispose<List<FinanceAccount>>(
  (ref) => ref.watch(financeRepositoryProvider).accounts(),
);

final expenseCategoriesProvider =
    FutureProvider.autoDispose<List<ExpenseCategory>>(
      (ref) => ref.watch(financeRepositoryProvider).categories(),
    );

final expensesProvider = FutureProvider.autoDispose<List<Expense>>(
  (ref) => ref.watch(financeRepositoryProvider).expenses(),
);
