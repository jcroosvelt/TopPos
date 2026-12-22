import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/presentation/auth_controller.dart';
import '../data/reports_repository.dart';
import '../domain/report_models.dart';

final reportsRepositoryProvider = Provider<ReportsRepository>(
  (ref) => ReportsRepository(ref.watch(apiClientProvider)),
);

/// Un rapport proposé à l'écran : chemin d'API et variantes de regroupement.
class ReportDef {
  const ReportDef(this.id, this.label, this.path, {this.groups = const []});
  final String id;
  final String label;
  final String path;

  /// (valeur de `groupBy`/`kind`, libellé). Vide : pas de choix.
  final List<(String, String)> groups;
  bool get hasPeriod => id != 'stock' && id != 'debts' && id != 'aged';
}

const reportDefs = <ReportDef>[
  ReportDef(
    'sales',
    'Ventes',
    '/reports/sales',
    groups: [
      ('day', 'Par jour'),
      ('cashier', 'Par employé'),
      ('branch', 'Par succursale'),
      ('product', 'Par article'),
      ('category', 'Par catégorie'),
      ('payment', 'Paiements'),
    ],
  ),
  ReportDef('returns', 'Retours', '/reports/returns'),
  ReportDef(
    'stock',
    'Stock',
    '/reports/stock',
    groups: [('all', 'Tout'), ('low', 'Stock bas')],
  ),
  ReportDef(
    'purchases',
    'Achats',
    '/reports/purchases',
    groups: [('day', 'Par jour'), ('supplier', 'Par fournisseur')],
  ),
  ReportDef(
    'expenses',
    'Dépenses',
    '/reports/expenses',
    groups: [('category', 'Par catégorie'), ('day', 'Par jour')],
  ),
  ReportDef(
    'debts',
    'Créances et dettes',
    '/reports/debts',
    groups: [('customers', 'Clients'), ('suppliers', 'Fournisseurs')],
  ),
  ReportDef(
    'aged',
    'Balance âgée',
    '/reports/aged-debts',
    groups: [('customers', 'Clients'), ('suppliers', 'Fournisseurs')],
  ),
  ReportDef('cash', 'Sessions de caisse', '/reports/cash-sessions'),
];

class ReportSelection {
  const ReportSelection(this.def, this.group, this.days);
  final ReportDef def;
  final String? group;
  final int days;

  ReportSelection copyWith({ReportDef? def, String? group, int? days}) {
    final d = def ?? this.def;
    return ReportSelection(
      d,
      def != null ? (d.groups.isEmpty ? null : d.groups.first.$1) : group,
      days ?? this.days,
    );
  }

  String _day(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Chemin d'API avec les paramètres de la sélection.
  String get path {
    final q = <String>[];
    if (def.hasPeriod) {
      final now = DateTime.now().toUtc();
      q.add('from=${_day(now.subtract(Duration(days: days - 1)))}');
      q.add('to=${_day(now)}');
    }
    if (group != null) {
      switch (def.id) {
        case 'stock':
          if (group == 'low') q.add('lowOnly=true');
        case 'debts':
        case 'aged':
          q.add('kind=$group');
        default:
          q.add('groupBy=$group');
      }
    }
    return '${def.path}${q.isEmpty ? '' : '?${q.join('&')}'}';
  }
}

class ReportSelectionNotifier extends Notifier<ReportSelection> {
  @override
  ReportSelection build() =>
      ReportSelection(reportDefs.first, reportDefs.first.groups.first.$1, 30);
  void pick(ReportDef d) => state = state.copyWith(def: d);
  void group(String g) => state = state.copyWith(group: g);
  void days(int d) => state = state.copyWith(days: d);
}

final reportSelectionProvider =
    NotifierProvider<ReportSelectionNotifier, ReportSelection>(
      ReportSelectionNotifier.new,
    );

final reportProvider = FutureProvider.autoDispose<ReportTable>((ref) {
  final sel = ref.watch(reportSelectionProvider);
  return ref.watch(reportsRepositoryProvider).report(sel.path);
});

final dashboardProvider = FutureProvider.autoDispose<DashboardData>(
  (ref) => ref.watch(reportsRepositoryProvider).dashboard(),
);

final alertsProvider = FutureProvider.autoDispose<List<AppAlert>>(
  (ref) => ref.watch(reportsRepositoryProvider).alerts(),
);

final auditProvider = FutureProvider.autoDispose<List<AuditEntry>>(
  (ref) => ref.watch(reportsRepositoryProvider).audit(),
);

final settingsProvider = FutureProvider.autoDispose<BusinessSettings>(
  (ref) => ref.watch(reportsRepositoryProvider).settings(),
);
