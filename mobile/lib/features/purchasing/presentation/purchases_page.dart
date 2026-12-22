import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/shell/app_shell.dart';
import '../../../app/theme/app_theme.dart';
import '../../../app/theme/brand_colors.dart';
import '../../../core/format/amount.dart';
import '../../catalog/presentation/products_page.dart';
import '../../finance/presentation/finance_providers.dart';
import '../../sales/presentation/sales_providers.dart';
import '../domain/purchasing_models.dart';
import '../../operations/currency_picker.dart';
import '../../operations/operations_providers.dart';
import '../../operations/purchase_return_dialog.dart';
import 'purchasing_providers.dart';

/// Achats fournisseurs : dettes en cours, historique et règlement du reste dû.
class PurchasesPage extends ConsumerWidget {
  const PurchasesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final balances = ref.watch(supplierBalancesProvider);
    final purchases = ref.watch(purchasesProvider);
    return AppShell(
      title: 'Achats',
      child: Scaffold(
        backgroundColor: Colors.transparent,
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () async {
            final ok = await context.push<bool>('/purchases/new');
            if (ok == true) {
              ref.invalidate(purchasesProvider);
              ref.invalidate(supplierBalancesProvider);
            }
          },
          icon: const Icon(Icons.add_shopping_cart),
          label: const Text('Nouvel achat'),
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: ListView(
              padding: const EdgeInsets.all(AppSpacing.md),
              children: [
                Wrap(
                  spacing: AppSpacing.sm,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => context.push('/purchase-orders'),
                      icon: const Icon(Icons.assignment_outlined),
                      label: const Text('Bons de commande'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => context.push('/transfers'),
                      icon: const Icon(Icons.swap_horiz),
                      label: const Text('Transferts'),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  'Dettes fournisseurs',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: AppSpacing.sm),
                balances.when(
                  loading: () => const LinearProgressIndicator(),
                  error: (e, _) => Text(errorText(e)),
                  data: (list) {
                    final owed = list
                        .where((b) => isPositiveAmount(b.balance))
                        .toList();
                    return owed.isEmpty
                        ? const Text('Aucune dette en cours.')
                        : Card(
                            color: Colors.white,
                            child: Column(
                              children: [
                                for (final b in owed)
                                  ListTile(
                                    dense: true,
                                    title: Text(b.name),
                                    trailing: Text(
                                      showAmount(b.balance),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        color: BrandColors.error,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          );
                  },
                ),
                const SizedBox(height: AppSpacing.lg),
                Text('Achats', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: AppSpacing.sm),
                purchases.when(
                  loading: () => const LinearProgressIndicator(),
                  error: (e, _) => Text(errorText(e)),
                  data: (list) => list.isEmpty
                      ? const Text('Aucun achat.')
                      : Card(
                          color: Colors.white,
                          child: Column(
                            children: [
                              for (final p in list)
                                ListTile(
                                  title: Text(
                                    '${p.number} · ${p.supplierName}',
                                  ),
                                  subtitle: Text(
                                    'Total ${showAmount(p.total)} · payé ${showAmount(p.paid)}',
                                  ),
                                  onLongPress: () => _actions(context, ref, p),
                                  trailing: isPositiveAmount(p.due)
                                      ? TextButton(
                                          onPressed: () =>
                                              _pay(context, ref, p),
                                          child: Text(
                                            'Reste ${showAmount(p.due)}',
                                          ),
                                        )
                                      : const Icon(
                                          Icons.check_circle,
                                          color: BrandColors.success,
                                        ),
                                ),
                            ],
                          ),
                        ),
                ),
                const SizedBox(height: 80),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Appui long : retour partiel ou annulation complète.
  Future<void> _actions(
    BuildContext context,
    WidgetRef ref,
    PurchaseSummary p,
  ) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.undo),
              title: const Text('Retour partiel au fournisseur'),
              onTap: () => Navigator.pop(context, 'return'),
            ),
            ListTile(
              leading: const Icon(Icons.cancel_outlined),
              title: const Text("Annuler l'achat"),
              onTap: () => Navigator.pop(context, 'void'),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted || choice == null) return;
    if (choice == 'void') return _cancel(context, ref, p);
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => PurchaseReturnDialog(purchaseId: p.id, number: p.number),
    );
    if (ok == true) {
      ref.invalidate(purchasesProvider);
      ref.invalidate(supplierBalancesProvider);
      ref.invalidate(accountsProvider);
    }
  }

  /// Annulation : retourne tout le reste au fournisseur, motif obligatoire.
  Future<void> _cancel(
    BuildContext context,
    WidgetRef ref,
    PurchaseSummary p,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => _VoidDialog(purchase: p),
    );
    if (ok == true) {
      ref.invalidate(purchasesProvider);
      ref.invalidate(supplierBalancesProvider);
      ref.invalidate(accountsProvider);
    }
  }

  Future<void> _pay(
    BuildContext context,
    WidgetRef ref,
    PurchaseSummary p,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PayDialog(purchase: p),
    );
    if (ok == true) {
      ref.invalidate(purchasesProvider);
      ref.invalidate(supplierBalancesProvider);
      ref.invalidate(accountsProvider);
    }
  }
}

class _VoidDialog extends ConsumerStatefulWidget {
  const _VoidDialog({required this.purchase});
  final PurchaseSummary purchase;
  @override
  ConsumerState<_VoidDialog> createState() => _VoidDialogState();
}

class _VoidDialogState extends ConsumerState<_VoidDialog> {
  final _reason = TextEditingController();
  final _key = newIdempotencyKey();
  String? _accountId;
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_reason.text.trim().isEmpty) {
      setState(() => _error = 'Le motif est obligatoire.');
      return;
    }
    try {
      await ref
          .read(operationsRepositoryProvider)
          .voidPurchase(
            widget.purchase.id,
            _key,
            _reason.text.trim(),
            _accountId,
          );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      setState(() => _error = errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final accounts = ref.watch(accountsProvider);
    return AlertDialog(
      title: Text('Annuler ${widget.purchase.number}'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Le stock restant est sorti, la dette est réduite d\'abord ; '
              'le surplus déjà payé est remboursé sur le compte choisi.',
            ),
            TextField(
              controller: _reason,
              decoration: const InputDecoration(labelText: 'Motif'),
            ),
            accounts.maybeWhen(
              data: (list) => DropdownButtonFormField<String>(
                initialValue: _accountId,
                hint: const Text('Compte de remboursement'),
                items: [
                  for (final a in list)
                    DropdownMenuItem(value: a.id, child: Text(a.name)),
                ],
                onChanged: (v) => setState(() => _accountId = v),
              ),
              orElse: () => const SizedBox.shrink(),
            ),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fermer'),
        ),
        FilledButton(onPressed: _submit, child: const Text("Annuler l'achat")),
      ],
    );
  }
}

class _PayDialog extends ConsumerStatefulWidget {
  const _PayDialog({required this.purchase});

  final PurchaseSummary purchase;

  @override
  ConsumerState<_PayDialog> createState() => _PayDialogState();
}

class _PayDialogState extends ConsumerState<_PayDialog> {
  late final TextEditingController _amount;
  String? _accountId;
  String? _currency;
  String? _error;
  bool _busy = false;
  final String _key = newIdempotencyKey();

  @override
  void initState() {
    super.initState();
    _amount = TextEditingController(
      text: showAmount(widget.purchase.due).replaceAll('\u202F', ''),
    );
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final amount = parseInput(_amount.text);
    if (amount == null || !isPositiveAmount(amount) || _accountId == null) {
      setState(() => _error = 'Montant valide et compte obligatoires.');
      return;
    }
    final repo = ref.read(purchasingRepositoryProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await repo.pay(
        widget.purchase.id,
        idempotencyKey: _key,
        accountId: _accountId!,
        amount: amount,
        currency: _currency,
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
    final accounts = ref.watch(accountsProvider);
    return AlertDialog(
      title: Text('Régler ${widget.purchase.number}'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: 'Montant',
                helperText: 'Reste dû : ${showAmount(widget.purchase.due)}',
              ),
            ),
            CurrencyPicker(
              value: _currency,
              onChanged: (v) => setState(() => _currency = v),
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
          child: Text(_busy ? 'Enregistrement…' : 'Payer'),
        ),
      ],
    );
  }
}
