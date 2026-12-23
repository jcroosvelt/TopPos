import 'package:file_saver/file_saver.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../license/license_banner.dart';
import '../../../app/shell/app_shell.dart';
import '../../../app/theme/app_theme.dart';
import '../../../app/theme/brand_colors.dart';
import '../../../core/format/amount.dart';
import '../../catalog/presentation/products_page.dart';
import '../domain/report_models.dart';
import 'reports_providers.dart';

/// Tableau de bord, alertes et rapports. Lecture seule : aucune action ne modifie de donnée.
class ReportsPage extends ConsumerWidget {
  const ReportsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final allowed = profileOf(ref)?.can('reports.view') ?? false;
    return AppShell(
      title: 'Rapports',
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: allowed
              ? ListView(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  children: const [
                    _AlertsSection(),
                    _DashboardSection(),
                    SizedBox(height: AppSpacing.lg),
                    _ReportSection(),
                  ],
                )
              : const Padding(
                  padding: EdgeInsets.all(AppSpacing.md),
                  child: Text("Vous n'avez pas accès aux rapports."),
                ),
        ),
      ),
    );
  }
}

class _AlertsSection extends ConsumerWidget {
  const _AlertsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final alerts = ref.watch(alertsProvider).value ?? const <AppAlert>[];
    if (alerts.isEmpty) return const SizedBox.shrink();
    return Card(
      color: const Color(0xFFFFF4E5),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final a in alerts)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    const Icon(Icons.warning_amber_rounded, size: 18),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(child: Text(a.message)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DashboardSection extends ConsumerWidget {
  const _DashboardSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dash = ref.watch(dashboardProvider);
    return dash.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(AppSpacing.lg),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => Text(errorText(e)),
      data: (d) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: AppSpacing.sm),
          Text(
            "Aujourd'hui (${d.date})",
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.md,
            children: [
              _Tile('Ventes', '${d.salesCount}'),
              _Tile(
                'Chiffre d\'affaires',
                '${showAmount(d.salesTotal)} ${d.currency}',
              ),
              _Tile('Retours', '${showAmount(d.returnsTotal)} ${d.currency}'),
              _Tile('Dépenses', '${showAmount(d.expensesTotal)} ${d.currency}'),
              _Tile(
                'Créances clients',
                '${showAmount(d.receivables)} ${d.currency}',
              ),
              _Tile(
                'Dettes fournisseurs',
                '${showAmount(d.payables)} ${d.currency}',
              ),
              _Tile('Articles sous le seuil', '${d.lowStockCount}'),
              _Tile('Caisses ouvertes', '${d.openCashSessions}'),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          _WeekBars(d.last7Days, d.currency),
          if (d.topProducts.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Text(
              'Meilleurs articles du jour',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            for (final t in d.topProducts)
              ListTile(
                dense: true,
                title: Text(t.label),
                subtitle: Text('Quantité ${t.quantity}'),
                trailing: Text('${showAmount(t.netExTax)} ${d.currency}'),
              ),
          ],
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 230,
    child: Card(
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: AppSpacing.xs),
            Text(
              value,
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Barres des 7 derniers jours (chiffre d'affaires TTC). Les hauteurs sont purement visuelles.
class _WeekBars extends StatelessWidget {
  const _WeekBars(this.days, this.currency);
  final List<DayPoint> days;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final values = [for (final d in days) double.tryParse(d.total) ?? 0];
    final maxV = values.fold<double>(0, (a, b) => b > a ? b : a);
    return Card(
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '7 derniers jours',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: AppSpacing.sm),
            SizedBox(
              height: 110,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i < days.length; i++)
                    Expanded(
                      child: Tooltip(
                        message:
                            '${days[i].day} : ${showAmount(days[i].total)} $currency (${days[i].count} ventes)',
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Container(
                              height: maxV == 0 ? 2 : 2 + 80 * values[i] / maxV,
                              margin: const EdgeInsets.symmetric(horizontal: 6),
                              decoration: BoxDecoration(
                                color: BrandColors.blue,
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              days[i].day.substring(5),
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReportSection extends ConsumerWidget {
  const _ReportSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sel = ref.watch(reportSelectionProvider);
    final notifier = ref.read(reportSelectionProvider.notifier);
    final report = ref.watch(reportProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Rapports détaillés',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          children: [
            for (final d in reportDefs)
              ChoiceChip(
                label: Text(d.label),
                selected: sel.def.id == d.id,
                onSelected: (_) => notifier.pick(d),
              ),
          ],
        ),
        if (sel.def.groups.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            children: [
              for (final g in sel.def.groups)
                ChoiceChip(
                  label: Text(g.$2),
                  selected: sel.group == g.$1,
                  onSelected: (_) => notifier.group(g.$1),
                ),
            ],
          ),
        ],
        if (sel.def.hasPeriod) ...[
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            children: [
              for (final p in const [
                (1, "Aujourd'hui"),
                (7, '7 jours'),
                (30, '30 jours'),
                (90, '90 jours'),
              ])
                ChoiceChip(
                  label: Text(p.$2),
                  selected: sel.days == p.$1,
                  onSelected: (_) => notifier.days(p.$1),
                ),
            ],
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        report.when(
          loading: () => const Padding(
            padding: EdgeInsets.all(AppSpacing.lg),
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (e, _) => Text(errorText(e)),
          data: (t) => _ReportTableView(t, sel.path),
        ),
      ],
    );
  }
}

class _ReportTableView extends ConsumerWidget {
  const _ReportTableView(this.table, this.path);
  final ReportTable table;
  final String path;

  String _cell(ReportColumn c, Object? v) {
    if (v == null) return '—';
    if (c.type == 'money') return showAmount(v.toString());
    return v.toString();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${table.title} (${table.currency})',
                style: theme.textTheme.titleSmall,
              ),
            ),
            TextButton.icon(
              icon: const Icon(Icons.copy_all_outlined),
              label: const Text('Copier en CSV'),
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                try {
                  final text = await ref
                      .read(reportsRepositoryProvider)
                      .csv(path);
                  await Clipboard.setData(ClipboardData(text: text));
                  messenger.showSnackBar(
                    const SnackBar(
                      content: Text('CSV copié dans le presse-papiers.'),
                    ),
                  );
                } catch (e) {
                  messenger.showSnackBar(SnackBar(content: Text(errorText(e))));
                }
              },
            ),
            if (licenseOf(ref)?.hasModule('exports') ?? false)
              for (final f in const ['xlsx', 'pdf'])
                TextButton.icon(
                  icon: Icon(
                    f == 'pdf'
                        ? Icons.picture_as_pdf_outlined
                        : Icons.table_chart_outlined,
                  ),
                  label: Text(f.toUpperCase()),
                  onPressed: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    try {
                      final bytes = await ref
                          .read(reportsRepositoryProvider)
                          .binary(path, f);
                      await FileSaver.instance.saveFile(
                        name: 'rapport-${table.title}'.replaceAll(
                          RegExp(r'[^A-Za-z0-9._-]+'),
                          '_',
                        ),
                        bytes: Uint8List.fromList(bytes),
                        fileExtension: f,
                        mimeType: f == 'pdf'
                            ? MimeType.pdf
                            : MimeType.microsoftExcel,
                      );
                      messenger.showSnackBar(
                        SnackBar(content: Text('Export $f enregistré.')),
                      );
                    } catch (e) {
                      messenger.showSnackBar(
                        SnackBar(content: Text(errorText(e))),
                      );
                    }
                  },
                ),
          ],
        ),
        if (table.rows.isEmpty)
          const Padding(
            padding: EdgeInsets.all(AppSpacing.md),
            child: Text('Aucune donnée sur cette période.'),
          )
        else
          Card(
            color: Colors.white,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columns: [
                  for (final c in table.columns)
                    DataColumn(label: Text(c.label), numeric: c.numeric),
                ],
                rows: [
                  for (final r in table.rows)
                    DataRow(
                      cells: [
                        for (final c in table.columns)
                          DataCell(Text(_cell(c, r[c.key]))),
                      ],
                    ),
                  if (table.totals.isNotEmpty)
                    DataRow(
                      color: WidgetStatePropertyAll(Colors.grey.shade100),
                      cells: [
                        for (var i = 0; i < table.columns.length; i++)
                          DataCell(
                            Text(
                              i == 0
                                  ? 'Total'
                                  : table.totals.containsKey(
                                      table.columns[i].key,
                                    )
                                  ? _cell(
                                      table.columns[i],
                                      table.totals[table.columns[i].key],
                                    )
                                  : '',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        if (table.truncated)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Text(
              'Résultat tronqué : réduisez la période.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: BrandColors.error,
              ),
            ),
          ),
        const SizedBox(height: AppSpacing.sm),
        for (final n in table.notes)
          Text('• $n', style: theme.textTheme.bodySmall),
      ],
    );
  }
}
