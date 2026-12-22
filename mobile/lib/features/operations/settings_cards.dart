import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/app_theme.dart';
import '../../core/format/amount.dart';
import '../catalog/presentation/products_page.dart';
import 'operations_providers.dart';

/// Programme de fidélité et taux de change (réservés à `settings.manage`).
class OperationsSettingsCards extends ConsumerWidget {
  const OperationsSettingsCards({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!(profileOf(ref)?.can('settings.manage') ?? false)) {
      return const SizedBox.shrink();
    }
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: AppSpacing.lg),
        _LoyaltyCard(),
        SizedBox(height: AppSpacing.md),
        _RatesCard(),
      ],
    );
  }
}

class _LoyaltyCard extends ConsumerStatefulWidget {
  const _LoyaltyCard();
  @override
  ConsumerState<_LoyaltyCard> createState() => _LoyaltyCardState();
}

class _LoyaltyCardState extends ConsumerState<_LoyaltyCard> {
  final _spend = TextEditingController();
  final _value = TextEditingController();
  bool _enabled = false;
  bool _loaded = false;
  String? _error;

  @override
  void dispose() {
    _spend.dispose();
    _value.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final spend = parseInput(_spend.text);
    final value = parseInput(_value.text);
    if (spend == null ||
        value == null ||
        !isPositiveAmount(spend) ||
        !isPositiveAmount(value)) {
      setState(() => _error = 'Montants valides (> 0) obligatoires.');
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(operationsRepositoryProvider)
          .saveLoyaltyProgram(_enabled, spend, value);
      ref.invalidate(loyaltyProgramProvider);
      setState(() => _error = null);
      messenger.showSnackBar(
        const SnackBar(content: Text('Programme enregistré.')),
      );
    } catch (e) {
      setState(() => _error = errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final program = ref.watch(loyaltyProgramProvider);
    program.whenData((p) {
      if (_loaded) return;
      _loaded = true;
      _enabled = p['enabled'] == true;
      _spend.text = (p['spendPerPoint'] as String?) ?? '';
      _value.text = (p['pointValue'] as String?) ?? '';
    });
    return Card(
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Fidélité', style: Theme.of(context).textTheme.titleMedium),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _enabled,
              onChanged: (v) => setState(() => _enabled = v),
              title: const Text('Programme actif'),
            ),
            TextField(
              controller: _spend,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Dépense pour gagner 1 point',
              ),
            ),
            TextField(
              controller: _value,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: "Valeur d'1 point à l'utilisation",
              ),
            ),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const SizedBox(height: AppSpacing.sm),
            FilledButton(
              onPressed: _save,
              child: const Text('Enregistrer le programme'),
            ),
          ],
        ),
      ),
    );
  }
}

class _RatesCard extends ConsumerStatefulWidget {
  const _RatesCard();
  @override
  ConsumerState<_RatesCard> createState() => _RatesCardState();
}

class _RatesCardState extends ConsumerState<_RatesCard> {
  final _currency = TextEditingController();
  final _rate = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _currency.dispose();
    _rate.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final cur = _currency.text.trim().toUpperCase();
    final rate = parseInput(_rate.text, maxDecimals: 8);
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(cur) ||
        rate == null ||
        !isPositiveAmount(rate)) {
      setState(() => _error = 'Devise (3 lettres) et taux > 0 obligatoires.');
      return;
    }
    try {
      await ref.read(operationsRepositoryProvider).addRate(cur, rate);
      ref.invalidate(ratesProvider);
      _currency.clear();
      _rate.clear();
      setState(() => _error = null);
    } catch (e) {
      setState(() => _error = errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final rates = ref.watch(ratesProvider);
    return Card(
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Taux de change',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            rates.when(
              loading: () => const LinearProgressIndicator(),
              error: (e, _) => Text(errorText(e)),
              data: (r) {
                final items = (r['items'] as List<dynamic>)
                    .cast<Map<String, dynamic>>();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '1 unité de devise étrangère = X ${r['baseCurrency']}',
                    ),
                    if (items.isEmpty) const Text('Aucun taux enregistré.'),
                    for (final i in items)
                      ListTile(
                        dense: true,
                        title: Text('${i['currency']}'),
                        trailing: Text('${i['rate']}'),
                      ),
                  ],
                );
              },
            ),
            Row(
              children: [
                SizedBox(
                  width: 100,
                  child: TextField(
                    controller: _currency,
                    maxLength: 3,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                      labelText: 'Devise',
                      counterText: '',
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: TextField(
                    controller: _rate,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(labelText: 'Taux'),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                FilledButton(onPressed: _add, child: const Text('Ajouter')),
              ],
            ),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
    );
  }
}
