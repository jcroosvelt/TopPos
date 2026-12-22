import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'operations_providers.dart';

/// Choix de la devise d'un paiement saisi en ligne. N'apparaît que si des taux de change existent
/// (sinon tout reste en devise de base). `null` = devise de base ; le serveur convertit au dernier taux.
class CurrencyPicker extends ConsumerWidget {
  const CurrencyPicker({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final String? value;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rates = ref.watch(ratesProvider).asData?.value;
    if (rates == null) return const SizedBox.shrink();
    final items = (rates['items'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    if (items.isEmpty) return const SizedBox.shrink();
    return DropdownButtonFormField<String?>(
      initialValue: value,
      decoration: const InputDecoration(labelText: 'Devise du montant'),
      items: [
        DropdownMenuItem<String?>(
          value: null,
          child: Text('${rates['baseCurrency']} (devise de base)'),
        ),
        for (final i in items)
          DropdownMenuItem<String?>(
            value: i['currency'] as String,
            child: Text('${i['currency']} (1 = ${i['rate']})'),
          ),
      ],
      onChanged: onChanged,
    );
  }
}
