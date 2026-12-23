import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/shell/app_shell.dart';
import '../../operations/operations_providers.dart';
import '../../../app/theme/app_theme.dart';
import '../../../app/theme/brand_colors.dart';
import '../../../core/format/amount.dart';
import '../../catalog/presentation/products_page.dart';
import '../../finance/presentation/finance_providers.dart';
import '../../sales/domain/sales_models.dart';
import '../../sales/presentation/sales_providers.dart';
import '../../sectors/domain/sector_models.dart';
import '../../sectors/presentation/sector_providers.dart';
import '../domain/customer_models.dart';
import 'customers_providers.dart';

/// Fiche client : solde, limite, historique des mouvements et règlement d'une créance.
class CustomerDetailPage extends ConsumerWidget {
  const CustomerDetailPage({required this.customerId, super.key});

  final String customerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final customer = ref.watch(customerProvider(customerId));
    final ledger = ref.watch(customerLedgerProvider(customerId));
    return AppShell(
      title: 'Client',
      showBack: true,
      child: customer.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text(errorText(e))),
        data: (c) => Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: ListView(
              padding: const EdgeInsets.all(AppSpacing.md),
              children: [
                Card(
                  color: Colors.white,
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          c.name,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        if (c.phone != null) Text(c.phone!),
                        const SizedBox(height: AppSpacing.md),
                        Wrap(
                          spacing: AppSpacing.lg,
                          runSpacing: AppSpacing.sm,
                          children: [
                            _Figure(
                              'Solde dû',
                              showAmount(c.balance),
                              color: isPositiveAmount(c.balance)
                                  ? BrandColors.error
                                  : null,
                            ),
                            _Figure(
                              'Limite de crédit',
                              showAmount(c.creditLimit),
                            ),
                            _Figure(
                              'Crédit disponible',
                              showAmount(c.availableCredit),
                            ),
                          ],
                        ),
                        ref
                            .watch(customerLoyaltyProvider(customerId))
                            .maybeWhen(
                              data: (l) => Padding(
                                padding: const EdgeInsets.only(
                                  top: AppSpacing.sm,
                                ),
                                child: Text(
                                  'Points fidélité : ${l['balance']}',
                                ),
                              ),
                              orElse: () => const SizedBox.shrink(),
                            ),
                        if (hasSector(ref, Sector.wholesale))
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Tarif de gros'),
                            subtitle: const Text(
                              'Prix de gros appliqué automatiquement à ses achats',
                            ),
                            value: c.priceGroup == 'wholesale',
                            onChanged:
                                (profileOf(ref)?.can('customers.manage') ??
                                        false) &&
                                    (profileOf(ref)
                                            ?.can('products.edit_price') ??
                                        false)
                                ? (v) async {
                                    final ok = await runAction(
                                      context,
                                      () => ref
                                          .read(sectorsRepositoryProvider)
                                          .setPriceGroup(
                                            c.id,
                                            v ? 'wholesale' : 'retail',
                                          ),
                                    );
                                    if (!ok) return;
                                    ref.invalidate(
                                      customerProvider(customerId),
                                    );
                                    ref.invalidate(customersProvider);
                                    ref.invalidate(activeCustomersProvider);
                                  }
                                : null,
                          ),
                        if (isPositiveAmount(c.balance) &&
                            (profileOf(ref)?.can('customers.view') ?? false))
                          Padding(
                            padding: const EdgeInsets.only(top: AppSpacing.md),
                            child: FilledButton.icon(
                              onPressed: () => _settle(context, ref, c),
                              icon: const Icon(Icons.payments_outlined),
                              label: const Text('Encaisser un règlement'),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  'Mouvements',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: AppSpacing.sm),
                ledger.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (e, _) => Text(errorText(e)),
                  data: (l) => l.items.isEmpty
                      ? const Text('Aucun mouvement.')
                      : Card(
                          color: Colors.white,
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            children: [
                              for (final e in l.items)
                                ListTile(
                                  dense: true,
                                  title: Text(e.label),
                                  subtitle: Text(
                                    '${e.createdAt.toLocal().toString().substring(0, 16)}'
                                    '${e.note == null ? '' : ' · ${e.note}'}',
                                  ),
                                  trailing: Text(
                                    showAmount(e.amount),
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: e.amount.startsWith('-')
                                          ? BrandColors.success
                                          : BrandColors.error,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _settle(BuildContext context, WidgetRef ref, Customer c) async {
    final methods = await ref.read(paymentMethodsProvider.future);
    if (!context.mounted) return;
    final done = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SettleDialog(customer: c, methods: methods),
    );
    if (done == true) {
      ref.invalidate(customerProvider(customerId));
      ref.invalidate(customerLedgerProvider(customerId));
      ref.invalidate(customersProvider);
    }
  }
}

class _Figure extends StatelessWidget {
  const _Figure(this.label, this.value, {this.color});

  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: Theme.of(context).textTheme.bodySmall),
      Text(
        value,
        style: Theme.of(context).textTheme.titleLarge?.copyWith(color: color),
      ),
    ],
  );
}

class _SettleDialog extends ConsumerStatefulWidget {
  const _SettleDialog({required this.customer, required this.methods});

  final Customer customer;
  final List<PaymentMethod> methods;

  @override
  ConsumerState<_SettleDialog> createState() => _SettleDialogState();
}

class _SettleDialogState extends ConsumerState<_SettleDialog> {
  late final TextEditingController _amount;
  late String _methodId;
  String? _accountId;
  String? _error;
  bool _busy = false;

  /// Une seule clé par règlement : un nouvel essai ne l'inscrit jamais deux fois.
  final String _key = newIdempotencyKey();

  @override
  void initState() {
    super.initState();
    _amount = TextEditingController(
      text: showAmount(widget.customer.balance).replaceAll('\u202F', ''),
    );
    final cash = widget.methods.where((m) => m.isCash);
    _methodId = (cash.isNotEmpty ? cash.first : widget.methods.first).id;
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  bool get _isCash =>
      widget.methods.firstWhere((m) => m.id == _methodId).isCash;

  Future<void> _submit() async {
    final amount = parseInput(_amount.text);
    if (amount == null || !isPositiveAmount(amount)) {
      setState(() => _error = 'Montant invalide (2 décimales maximum).');
      return;
    }
    if (!_isCash && _accountId == null) {
      setState(() => _error = 'Choisissez le compte à créditer.');
      return;
    }
    final repo = ref.read(customersRepositoryProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await repo.pay(
        widget.customer.id,
        idempotencyKey: _key,
        amount: amount,
        methodId: _methodId,
        accountId: _isCash ? null : _accountId,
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
      title: const Text('Règlement'),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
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
                  helperText:
                      'Solde dû : ${showAmount(widget.customer.balance)}',
                ),
              ),
              DropdownButtonFormField<String>(
                initialValue: _methodId,
                items: [
                  for (final m in widget.methods)
                    DropdownMenuItem(value: m.id, child: Text(m.name)),
                ],
                onChanged: (v) => setState(() => _methodId = v ?? _methodId),
              ),
              if (!_isCash)
                accounts.when(
                  loading: () => const LinearProgressIndicator(),
                  error: (e, _) => const Padding(
                    padding: EdgeInsets.only(top: AppSpacing.sm),
                    child: Text(
                      'Comptes indisponibles : règlement en espèces uniquement.',
                    ),
                  ),
                  data: (list) => DropdownButtonFormField<String>(
                    initialValue: _accountId,
                    hint: const Text('Compte à créditer'),
                    items: [
                      for (final a in list)
                        DropdownMenuItem(value: a.id, child: Text(a.name)),
                    ],
                    onChanged: (v) => setState(() => _accountId = v),
                  ),
                )
              else
                const Padding(
                  padding: EdgeInsets.only(top: AppSpacing.sm),
                  child: Text(
                    'Les espèces sont ajoutées à votre caisse ouverte.',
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
          child: Text(_busy ? 'Enregistrement…' : 'Valider'),
        ),
      ],
    );
  }
}
