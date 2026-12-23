import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/format/amount.dart';
import '../../sales/domain/money.dart';
import '../domain/lot_entry.dart';
import '../domain/sector_pricing.dart';
import 'sector_providers.dart';

/// « AAAA-MM-JJ » d'une date réelle (le 31 février est refusé).
bool isRealDate(String v) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v)) return false;
  final d = DateTime.tryParse('${v}T00:00:00Z');
  return d != null && d.toIso8601String().substring(0, 10) == v;
}

String isoDay(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

class _LotRow {
  final number = TextEditingController();
  final date = TextEditingController();
  final quantity = TextEditingController();

  void dispose() {
    number.dispose();
    date.dispose();
    quantity.dispose();
  }
}

/// Saisie des lots d'une entrée (articles suivis par lots). Un seul lot : sa quantité peut
/// rester vide, elle vaut alors toute l'entrée.
class LotFieldsController {
  final _rows = [_LotRow()];

  void dispose() {
    for (final r in _rows) {
      r.dispose();
    }
  }

  /// Lots saisis, ou le message d'erreur à afficher.
  ({List<LotEntry>? lots, String? error}) read(String total) {
    final out = <LotEntry>[];
    var sum = 0;
    for (final r in _rows) {
      final number = r.number.text.trim();
      final date = r.date.text.trim();
      if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._\-/ ]{0,63}$').hasMatch(number)) {
        return (lots: null, error: 'Numéro de lot manquant ou invalide.');
      }
      if (!isRealDate(date)) {
        return (lots: null, error: 'Péremption : date AAAA-MM-JJ requise.');
      }
      final raw = r.quantity.text.trim();
      final q = _rows.length == 1 && raw.isEmpty
          ? total
          : parseInput(raw, maxDecimals: 3);
      if (q == null || !isPositiveAmount(q)) {
        return (lots: null, error: 'Quantité du lot $number invalide.');
      }
      sum += parseScaled(q, 3) ?? 0;
      out.add(LotEntry(lotNumber: number, expiryDate: date, quantity: q));
    }
    if (sum != parseScaled(total, 3)) {
      return (
        lots: null,
        error:
            'La somme des lots (${shortMilli(sum)}) diffère de la quantité ($total).',
      );
    }
    return (lots: out, error: null);
  }
}

class LotFields extends StatefulWidget {
  const LotFields({required this.controller, super.key});

  final LotFieldsController controller;

  @override
  State<LotFields> createState() => _LotFieldsState();
}

class _LotFieldsState extends State<LotFields> {
  Future<void> _pickDate(_LotRow row) async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: DateTime(now.year + 1, now.month, now.day),
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 20),
    );
    if (d != null) setState(() => row.date.text = isoDay(d));
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.controller._rows;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: AppSpacing.sm),
        Text('Lots reçus', style: Theme.of(context).textTheme.titleSmall),
        for (final r in rows)
          Row(
            key: ObjectKey(r),
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: r.number,
                  decoration: const InputDecoration(labelText: 'N° de lot'),
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                flex: 4,
                child: TextField(
                  controller: r.date,
                  decoration: InputDecoration(
                    labelText: 'Péremption',
                    hintText: 'AAAA-MM-JJ',
                    suffixIcon: IconButton(
                      tooltip: 'Calendrier',
                      icon: const Icon(Icons.calendar_today, size: 18),
                      onPressed: () => _pickDate(r),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                flex: 2,
                child: TextField(
                  controller: r.quantity,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Qté',
                    hintText: rows.length == 1 ? 'tout' : null,
                  ),
                ),
              ),
              if (rows.length > 1)
                IconButton(
                  tooltip: 'Retirer ce lot',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () => setState(() {
                    rows.remove(r);
                    WidgetsBinding.instance.addPostFrameCallback(
                      (_) => r.dispose(),
                    );
                  }),
                ),
            ],
          ),
        TextButton.icon(
          onPressed: rows.length >= 50
              ? null
              : () => setState(() => rows.add(_LotRow())),
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Autre lot'),
        ),
      ],
    );
  }
}

typedef _LotKey = ({String branchId, String variantId});

final _variantLotsProvider = FutureProvider.autoDispose
    .family<List<Map<String, dynamic>>, _LotKey>((ref, k) async {
      final j = await ref
          .watch(sectorsRepositoryProvider)
          .lots(branchId: k.branchId, variantId: k.variantId, pageSize: 100);
      return [
        for (final i in j['items'] as List<dynamic>) i as Map<String, dynamic>,
      ];
    });

/// Lot d'où sort la marchandise ; null = le premier périmé d'abord (règle du serveur).
class LotPicker extends ConsumerWidget {
  const LotPicker({
    required this.branchId,
    required this.variantId,
    required this.value,
    required this.onChanged,
    this.defaultLabel = 'Premier périmé, premier sorti',
    super.key,
  });

  final String branchId;
  final String variantId;
  final String? value;
  final ValueChanged<String?> onChanged;

  /// Libellé du choix automatique.
  final String defaultLabel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lots = ref.watch(
      _variantLotsProvider((branchId: branchId, variantId: variantId)),
    );
    return lots.maybeWhen(
      data: (list) => DropdownButtonFormField<String?>(
        initialValue: value,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Lot'),
        items: [
          DropdownMenuItem(child: Text(defaultLabel)),
          for (final l in list)
            DropdownMenuItem(
              value: l['id'] as String,
              child: Text(
                '${l['lotNumber']} · ${l['expiryDate'] ?? 'sans date'} · '
                '${shortQty(l['quantity'] as String)}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: onChanged,
      ),
      orElse: () => const SizedBox.shrink(),
    );
  }
}
