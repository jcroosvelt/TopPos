import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/shell/app_shell.dart';
import '../../../app/theme/app_theme.dart';
import '../../catalog/presentation/catalog_providers.dart';
import '../../catalog/presentation/products_page.dart';
import '../domain/money.dart';
import '../domain/sales_models.dart';
import 'sales_providers.dart';

/// Session de caisse : ouverture (fonds), rapport, mouvements manuels, clôture.
class CashPage extends ConsumerStatefulWidget {
  const CashPage({super.key});

  @override
  ConsumerState<CashPage> createState() => _CashPageState();
}

class _CashPageState extends ConsumerState<CashPage> {
  final _float = TextEditingController(text: '0');
  String? _branchId;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _float.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(currentSessionProvider);
    return AppShell(
      title: 'Session de caisse',
      showBack: true,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: session.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text(errorText(e))),
            data: (s) => ListView(
              padding: const EdgeInsets.all(AppSpacing.md),
              children: [
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.md),
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                if (s == null) _openForm(context) else _report(context, s),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _openForm(BuildContext context) {
    final profile = profileOf(ref);
    final fixed = profile?.branchId;
    final branches = ref.watch(branchesProvider);
    final all = branches.asData?.value;
    final auto = all != null && all.length == 1 ? all.first.id : null;
    final branchId = fixed ?? _branchId ?? auto;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Aucune caisse ouverte',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: AppSpacing.md),
        if (fixed == null)
          branches.when(
            loading: () => const LinearProgressIndicator(),
            error: (e, _) => Text(errorText(e)),
            data: (list) => DropdownButtonFormField<String>(
              initialValue: _branchId ?? auto,
              decoration: const InputDecoration(labelText: 'Succursale'),
              items: [
                for (final b in list)
                  DropdownMenuItem(value: b.id, child: Text(b.name)),
              ],
              onChanged: (v) => setState(() => _branchId = v),
            ),
          ),
        const SizedBox(height: AppSpacing.md),
        TextField(
          controller: _float,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Fonds de caisse'),
        ),
        const SizedBox(height: AppSpacing.md),
        FilledButton(
          onPressed: _busy || branchId == null
              ? null
              : () => _run(() async {
                  await ref
                      .read(salesRepositoryProvider)
                      .openSession(
                        branchId: branchId,
                        openingFloat: _float.text.trim().replaceAll(',', '.'),
                      );
                  ref.invalidate(currentSessionProvider);
                }),
          child: const Text('Ouvrir la caisse'),
        ),
      ],
    );
  }

  Widget _report(BuildContext context, CashSession s) {
    final report = ref.watch(cashReportProvider(s.id));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        report.when(
          loading: () => const LinearProgressIndicator(),
          error: (e, _) => Text(errorText(e)),
          data: (r) => Card(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Caisse ouverte',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  _row('Fonds de caisse', r.openingFloat),
                  _row('Ventes (${r.salesCount})', r.salesTotal),
                  _row('Entrées espèces', r.salesIn),
                  _row('Remboursements espèces', r.refundsOut),
                  _row('Dépôts', r.deposits),
                  _row('Retraits', r.withdrawals),
                  _row('Dépenses', r.expenses),
                  const Divider(),
                  _row('Espèces attendues', r.expected, bold: true),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        OutlinedButton.icon(
          onPressed: _busy ? null : () => _movement(s),
          icon: const Icon(Icons.swap_vert),
          label: const Text('Mouvement de caisse'),
        ),
        const SizedBox(height: AppSpacing.sm),
        FilledButton.icon(
          onPressed: _busy ? null : () => _close(s),
          icon: const Icon(Icons.lock_outline),
          label: const Text('Clôturer la caisse'),
        ),
      ],
    );
  }

  Widget _row(String label, String value, {bool bold = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label),
        Text(
          value,
          style: TextStyle(fontWeight: bold ? FontWeight.bold : null),
        ),
      ],
    ),
  );

  Future<void> _movement(CashSession s) async {
    final amount = TextEditingController();
    final reason = TextEditingController();
    var type = 'deposit';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Mouvement de caisse'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: type,
                items: const [
                  DropdownMenuItem(value: 'deposit', child: Text('Dépôt')),
                  DropdownMenuItem(value: 'withdrawal', child: Text('Retrait')),
                  DropdownMenuItem(value: 'expense', child: Text('Dépense')),
                ],
                onChanged: (v) => setLocal(() => type = v ?? type),
              ),
              TextField(
                controller: amount,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(labelText: 'Montant'),
              ),
              TextField(
                controller: reason,
                decoration: const InputDecoration(labelText: 'Motif'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await _run(() async {
      await ref
          .read(salesRepositoryProvider)
          .addMovement(
            s.id,
            type: type,
            amount: amount.text.trim().replaceAll(',', '.'),
            reason: reason.text.trim(),
          );
      ref.invalidate(cashReportProvider(s.id));
    });
  }

  Future<void> _close(CashSession s) async {
    final counted = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clôturer la caisse'),
        content: TextField(
          controller: counted,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Espèces comptées'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clôturer'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _run(() async {
      final closed = await ref
          .read(salesRepositoryProvider)
          .closeSession(
            s.id,
            countedCash: counted.text.trim().replaceAll(',', '.'),
          );
      ref.invalidate(currentSessionProvider);
      if (!mounted) return;
      final diff =
          parseScaled(closed.difference?.replaceFirst('-', '') ?? '0', 2) ?? 0;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            diff == 0
                ? 'Caisse clôturée : aucun écart.'
                : 'Caisse clôturée : écart de ${closed.difference}.',
          ),
        ),
      );
    });
  }
}
