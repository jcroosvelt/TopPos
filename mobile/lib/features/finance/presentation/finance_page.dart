import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/shell/app_shell.dart';
import '../../../app/theme/app_theme.dart';
import '../../operations/currency_picker.dart';
import '../../../app/theme/brand_colors.dart';
import '../../../core/format/amount.dart';
import '../../catalog/presentation/products_page.dart';
import '../../sales/presentation/sales_providers.dart';
import '../domain/finance_models.dart';
import 'finance_providers.dart';

/// Finances de gestion : synthèse sur une période, comptes de trésorerie et dépenses.
/// Ce n'est PAS une comptabilité réglementaire (voir l'avis affiché sous la synthèse).
class FinancePage extends ConsumerWidget {
  const FinancePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = profileOf(ref);
    final canReport = profile?.can('reports.view') ?? false;
    final canManage = profile?.can('expenses.manage') ?? false;
    return AppShell(
      title: 'Finances',
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000),
          child: ListView(
            padding: const EdgeInsets.all(AppSpacing.md),
            children: [
              if (canReport) const _SummarySection(),
              if (canReport) const _AccountsSection(),
              if (canManage) const _ExpensesSection(),
              if (!canReport && !canManage)
                const Text("Vous n'avez accès à aucune rubrique financière."),
            ],
          ),
        ),
      ),
    );
  }
}

class _SummarySection extends ConsumerWidget {
  const _SummarySection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final period = ref.watch(summaryPeriodProvider);
    final summary = ref.watch(summaryProvider);
    Widget chip(String label, int? days) => ChoiceChip(
      label: Text(label),
      selected: period == days,
      onSelected: (_) => ref.read(summaryPeriodProvider.notifier).set(days),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: AppSpacing.sm,
          children: [
            chip("Aujourd'hui", 1),
            chip('7 jours', 7),
            chip('30 jours', 30),
            chip('Tout', null),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        summary.when(
          loading: () => const Padding(
            padding: EdgeInsets.all(AppSpacing.lg),
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (e, _) => Text(errorText(e)),
          data: (s) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: AppSpacing.md,
                runSpacing: AppSpacing.md,
                children: [
                  _Kpi('Chiffre d\'affaires HT', s.revenueExTax, s.currency),
                  _Kpi('Coût des ventes', s.costOfGoodsSold, s.currency),
                  _Kpi('Marge brute', s.grossMargin, s.currency),
                  _Kpi('Dépenses', s.expenses, s.currency),
                  _Kpi(
                    'Résultat estimé',
                    s.estimatedResult,
                    s.currency,
                    strong: true,
                  ),
                  _Kpi('Créances clients', s.receivables, s.currency),
                  _Kpi('Dettes fournisseurs', s.payables, s.currency),
                  _Kpi(
                    'Valeur du stock (coût)',
                    s.stockValueAtCost,
                    s.currency,
                  ),
                  _Kpi('Trésorerie (comptes)', s.accountsTotal, s.currency),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(s.notice, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
      ],
    );
  }
}

class _Kpi extends StatelessWidget {
  const _Kpi(this.label, this.value, this.currency, {this.strong = false});

  final String label;
  final String value;
  final String currency;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final negative = value.startsWith('-');
    return SizedBox(
      width: 220,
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
                '${showAmount(value)} $currency',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: strong ? FontWeight.w800 : FontWeight.w600,
                  color: negative ? BrandColors.error : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AccountsSection extends ConsumerWidget {
  const _AccountsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accounts = ref.watch(accountsProvider);
    final canManage = profileOf(ref)?.can('expenses.manage') ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Comptes de trésorerie',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (canManage)
              TextButton.icon(
                onPressed: () => _add(context, ref),
                icon: const Icon(Icons.add),
                label: const Text('Compte'),
              ),
          ],
        ),
        accounts.when(
          loading: () => const LinearProgressIndicator(),
          error: (e, _) => Text(errorText(e)),
          data: (list) => list.isEmpty
              ? const Text(
                  'Aucun compte. Créez-en un pour suivre vos paiements et dépenses.',
                )
              : Card(
                  color: Colors.white,
                  child: Column(
                    children: [
                      for (final a in list)
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.account_balance_outlined),
                          title: Text(a.name),
                          subtitle: Text(_kind(a.kind)),
                          trailing: Text(
                            showAmount(a.balance),
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                    ],
                  ),
                ),
        ),
        const SizedBox(height: AppSpacing.lg),
      ],
    );
  }

  static String _kind(String k) => switch (k) {
    'cash' => 'Espèces',
    'bank' => 'Banque',
    'mobile' => 'Mobile money',
    _ => 'Autre',
  };

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => const _NewAccountDialog(),
    );
    if (ok == true) {
      ref.invalidate(accountsProvider);
      ref.invalidate(summaryProvider);
    }
  }
}

class _NewAccountDialog extends ConsumerStatefulWidget {
  const _NewAccountDialog();

  @override
  ConsumerState<_NewAccountDialog> createState() => _NewAccountDialogState();
}

class _NewAccountDialogState extends ConsumerState<_NewAccountDialog> {
  final _name = TextEditingController();
  final _opening = TextEditingController(text: '0');
  String _kind = 'bank';
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _opening.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final opening = parseInput(_opening.text);
    if (_name.text.trim().isEmpty || opening == null) {
      setState(() => _error = 'Nom et solde d\'ouverture valides requis.');
      return;
    }
    final repo = ref.read(financeRepositoryProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await repo.createAccount(
        name: _name.text,
        kind: _kind,
        openingBalance: opening,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = errorText(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Nouveau compte'),
    content: SizedBox(
      width: 380,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Nom'),
          ),
          DropdownButtonFormField<String>(
            initialValue: _kind,
            items: const [
              DropdownMenuItem(value: 'cash', child: Text('Espèces')),
              DropdownMenuItem(value: 'bank', child: Text('Banque')),
              DropdownMenuItem(value: 'mobile', child: Text('Mobile money')),
              DropdownMenuItem(value: 'other', child: Text('Autre')),
            ],
            onChanged: (v) => setState(() => _kind = v ?? _kind),
          ),
          TextField(
            controller: _opening,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: "Solde d'ouverture"),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
      FilledButton(
        onPressed: _busy ? null : _submit,
        child: Text(_busy ? 'Enregistrement…' : 'Créer'),
      ),
    ],
  );
}

class _ExpensesSection extends ConsumerWidget {
  const _ExpensesSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final expenses = ref.watch(expensesProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Dépenses',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            FilledButton.icon(
              onPressed: () => _add(context, ref),
              icon: const Icon(Icons.add),
              label: const Text('Nouvelle dépense'),
            ),
          ],
        ),
        expenses.when(
          loading: () => const LinearProgressIndicator(),
          error: (e, _) => Text(errorText(e)),
          data: (list) => list.isEmpty
              ? const Text('Aucune dépense.')
              : Card(
                  color: Colors.white,
                  child: Column(
                    children: [for (final e in list) _ExpenseTile(expense: e)],
                  ),
                ),
        ),
      ],
    );
  }

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _NewExpenseDialog(),
    );
    if (ok == true) {
      ref.invalidate(expensesProvider);
      ref.invalidate(accountsProvider);
      ref.invalidate(summaryProvider);
    }
  }
}

class _ExpenseTile extends ConsumerWidget {
  const _ExpenseTile({required this.expense});

  final Expense expense;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final e = expense;
    return ListTile(
      dense: true,
      title: Text(
        e.description,
        style: TextStyle(
          decoration: e.isVoided ? TextDecoration.lineThrough : null,
        ),
      ),
      subtitle: Text('${e.expenseDate}${e.isVoided ? ' · annulée' : ''}'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            showAmount(e.amount),
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          if (!e.isVoided)
            IconButton(
              tooltip: 'Annuler la dépense',
              icon: const Icon(Icons.undo),
              onPressed: () => _void(context, ref),
            ),
        ],
      ),
    );
  }

  Future<void> _void(BuildContext context, WidgetRef ref) async {
    final reason = TextEditingController();
    final repo = ref.read(financeRepositoryProvider);
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Annuler la dépense ?'),
        content: TextField(
          controller: reason,
          decoration: const InputDecoration(
            labelText: 'Motif (3 caractères minimum)',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Retour'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Annuler la dépense'),
          ),
        ],
      ),
    );
    final text = reason.text.trim();
    reason.dispose();
    if (go != true) return;
    if (text.length < 3) return;
    try {
      await repo.voidExpense(expense.id, text);
    } catch (_) {
      // L'erreur est visible au prochain rafraîchissement (état inchangé).
    }
    ref.invalidate(expensesProvider);
    ref.invalidate(accountsProvider);
    ref.invalidate(summaryProvider);
  }
}

class _NewExpenseDialog extends ConsumerStatefulWidget {
  const _NewExpenseDialog();

  @override
  ConsumerState<_NewExpenseDialog> createState() => _NewExpenseDialogState();
}

class _NewExpenseDialogState extends ConsumerState<_NewExpenseDialog> {
  final _amount = TextEditingController();
  final _description = TextEditingController();
  final _category = TextEditingController();
  String? _categoryId;
  String? _accountId;
  String? _currency;
  String? _error;
  bool _busy = false;
  final String _key = newIdempotencyKey();

  @override
  void dispose() {
    _amount.dispose();
    _description.dispose();
    _category.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final amount = parseInput(_amount.text);
    if (amount == null || !isPositiveAmount(amount)) {
      setState(() => _error = 'Montant invalide (2 décimales maximum).');
      return;
    }
    if (_description.text.trim().isEmpty ||
        _accountId == null ||
        (_categoryId == null && _category.text.trim().isEmpty)) {
      setState(
        () => _error = 'Catégorie, compte et description sont obligatoires.',
      );
      return;
    }
    final repo = ref.read(financeRepositoryProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      var categoryId = _categoryId;
      if (categoryId == null) {
        await repo.createCategory(_category.text);
        final cats = await repo.categories();
        categoryId = cats.firstWhere((c) => c.name == _category.text.trim()).id;
      }
      await repo.createExpense(
        idempotencyKey: _key,
        categoryId: categoryId,
        accountId: _accountId!,
        amount: amount,
        currency: _currency,
        description: _description.text,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = errorText(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cats = ref.watch(expenseCategoriesProvider);
    final accounts = ref.watch(accountsProvider);
    return AlertDialog(
      title: const Text('Nouvelle dépense'),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _amount,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(labelText: 'Montant'),
              ),
              CurrencyPicker(
                value: _currency,
                onChanged: (v) => setState(() => _currency = v),
              ),
              TextField(
                controller: _description,
                decoration: const InputDecoration(labelText: 'Description'),
              ),
              cats.when(
                loading: () => const LinearProgressIndicator(),
                error: (e, _) => Text(errorText(e)),
                data: (list) => Column(
                  children: [
                    if (list.isNotEmpty)
                      DropdownButtonFormField<String>(
                        initialValue: _categoryId,
                        hint: const Text('Catégorie'),
                        items: [
                          for (final c in list)
                            DropdownMenuItem(value: c.id, child: Text(c.name)),
                        ],
                        onChanged: (v) => setState(() => _categoryId = v),
                      ),
                    if (_categoryId == null)
                      TextField(
                        controller: _category,
                        decoration: InputDecoration(
                          labelText: list.isEmpty
                              ? 'Nouvelle catégorie'
                              : 'ou nouvelle catégorie',
                        ),
                      ),
                  ],
                ),
              ),
              accounts.when(
                loading: () => const LinearProgressIndicator(),
                error: (e, _) => Text(errorText(e)),
                data: (list) => DropdownButtonFormField<String>(
                  initialValue: _accountId,
                  hint: const Text('Payé depuis le compte'),
                  items: [
                    for (final a in list)
                      DropdownMenuItem(value: a.id, child: Text(a.name)),
                  ],
                  onChanged: (v) => setState(() => _accountId = v),
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(_busy ? 'Enregistrement…' : 'Enregistrer'),
        ),
      ],
    );
  }
}
