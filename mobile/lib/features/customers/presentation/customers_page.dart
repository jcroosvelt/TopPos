import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/shell/app_shell.dart';
import '../../../app/theme/app_theme.dart';
import '../../../app/theme/brand_colors.dart';
import '../../../core/format/amount.dart';
import '../../catalog/presentation/products_page.dart';
import 'customers_providers.dart';

/// Liste des clients avec leur solde (créances).
class CustomersPage extends ConsumerWidget {
  const CustomersPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final customers = ref.watch(customersProvider);
    final canManage = profileOf(ref)?.can('customers.manage') ?? false;
    return AppShell(
      title: 'Clients',
      child: Scaffold(
        backgroundColor: Colors.transparent,
        floatingActionButton: canManage
            ? FloatingActionButton.extended(
                onPressed: () => _create(context, ref),
                icon: const Icon(Icons.person_add_alt),
                label: const Text('Nouveau client'),
              )
            : null,
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: TextField(
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  labelText: 'Rechercher (nom, téléphone, e-mail)',
                ),
                onSubmitted: (v) =>
                    ref.read(customerSearchProvider.notifier).set(v),
              ),
            ),
            Expanded(
              child: customers.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(errorText(e)),
                      const SizedBox(height: AppSpacing.sm),
                      FilledButton(
                        onPressed: () => ref.invalidate(customersProvider),
                        child: const Text('Réessayer'),
                      ),
                    ],
                  ),
                ),
                data: (items) => items.isEmpty
                    ? const Center(child: Text('Aucun client.'))
                    : Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 900),
                          child: Card(
                            color: Colors.white,
                            margin: const EdgeInsets.fromLTRB(
                              AppSpacing.md,
                              0,
                              AppSpacing.md,
                              AppSpacing.md,
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: ListView.separated(
                              itemCount: items.length,
                              separatorBuilder: (_, _) =>
                                  const Divider(height: 1),
                              itemBuilder: (context, i) {
                                final c = items[i];
                                final owes = isPositiveAmount(c.balance);
                                return ListTile(
                                  title: Text(c.name),
                                  subtitle: Text(
                                    [
                                      if (c.phone != null) c.phone!,
                                      if (isPositiveAmount(c.creditLimit))
                                        'Limite ${showAmount(c.creditLimit)}'
                                      else
                                        'Sans crédit',
                                      if (!c.isActive) 'désactivé',
                                    ].join(' · '),
                                  ),
                                  trailing: Text(
                                    owes
                                        ? 'Doit ${showAmount(c.balance)}'
                                        : '—',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: owes ? BrandColors.error : null,
                                    ),
                                  ),
                                  onTap: () =>
                                      context.push('/customers/${c.id}'),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final created = await showDialog<bool>(
      context: context,
      builder: (_) => const _NewCustomerDialog(),
    );
    if (created == true) ref.invalidate(customersProvider);
  }
}

class _NewCustomerDialog extends ConsumerStatefulWidget {
  const _NewCustomerDialog();

  @override
  ConsumerState<_NewCustomerDialog> createState() => _NewCustomerDialogState();
}

class _NewCustomerDialogState extends ConsumerState<_NewCustomerDialog> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _limit = TextEditingController(text: '0');
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _limit.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final limit = parseInput(_limit.text);
    if (_name.text.trim().isEmpty) {
      setState(() => _error = 'Le nom est obligatoire.');
      return;
    }
    if (limit == null) {
      setState(
        () => _error = 'Limite de crédit invalide (2 décimales maximum).',
      );
      return;
    }
    // La référence est lue avant l'attente : le dialogue peut être fermé entre-temps.
    final repo = ref.read(customersRepositoryProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await repo.create(
        name: _name.text,
        phone: _phone.text,
        creditLimit: limit,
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
    return AlertDialog(
      title: const Text('Nouveau client'),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _name,
                decoration: const InputDecoration(labelText: 'Nom'),
              ),
              TextField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Téléphone'),
              ),
              TextField(
                controller: _limit,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Limite de crédit',
                  helperText: '0 = aucun crédit autorisé',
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
          child: Text(_busy ? 'Enregistrement…' : 'Créer'),
        ),
      ],
    );
  }
}
