import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/app_theme.dart';
import '../../core/format/amount.dart';
import '../catalog/presentation/products_page.dart';
import '../finance/presentation/finance_providers.dart';
import '../sales/presentation/sales_providers.dart';
import '../sectors/domain/sector_models.dart';
import '../sectors/presentation/lot_fields.dart';
import '../sectors/presentation/sector_providers.dart';
import 'operations_providers.dart';

/// Retour partiel de marchandises au fournisseur : quantités par article (≤ reste retournable),
/// motif obligatoire. La dette est réduite d'abord ; le surplus déjà payé est remboursé sur un compte.
class PurchaseReturnDialog extends ConsumerStatefulWidget {
  const PurchaseReturnDialog({
    super.key,
    required this.purchaseId,
    required this.number,
  });
  final String purchaseId;
  final String number;

  @override
  ConsumerState<PurchaseReturnDialog> createState() =>
      _PurchaseReturnDialogState();
}

class _PurchaseReturnDialogState extends ConsumerState<PurchaseReturnDialog> {
  final _key = newIdempotencyKey();
  final _reason = TextEditingController();
  final _qty = <String, TextEditingController>{};

  /// Lot rendu par article (extension pharmacie) ; absent = règle du serveur.
  final _lot = <String, String?>{};
  Map<String, dynamic>? _purchase;
  String? _accountId;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    ref
        .read(operationsRepositoryProvider)
        .purchase(widget.purchaseId)
        .then((p) {
          if (mounted) setState(() => _purchase = p);
        })
        .catchError((Object e) {
          if (mounted) setState(() => _error = errorText(e));
        });
  }

  @override
  void dispose() {
    _reason.dispose();
    for (final c in _qty.values) {
      c.dispose();
    }
    super.dispose();
  }

  /// Quantité restant retournable par variante (achetée − déjà retournée), en millièmes.
  Map<String, int> _remaining() {
    int milli(String s) {
      final p = s.split('.');
      final f = (p.length > 1 ? p[1] : '').padRight(3, '0').substring(0, 3);
      return int.parse(p.first) * 1000 + int.parse(f);
    }

    final out = <String, int>{};
    for (final i in _purchase!['items'] as List<dynamic>) {
      final m = i as Map<String, dynamic>;
      out[m['variantId'] as String] = milli(m['quantity'] as String);
    }
    for (final r in _purchase!['returns'] as List<dynamic>) {
      for (final i in (r as Map<String, dynamic>)['items'] as List<dynamic>) {
        final m = i as Map<String, dynamic>;
        out[m['variantId'] as String] =
            (out[m['variantId']] ?? 0) - milli(m['quantity'] as String);
      }
    }
    return out;
  }

  String _fmt(int milli) =>
      '${milli ~/ 1000}${milli % 1000 == 0 ? '' : '.${(milli % 1000).toString().padLeft(3, '0').replaceFirst(RegExp(r'0+$'), '')}'}';

  Future<void> _submit() async {
    final items = <({String variantId, String quantity, String? lotId})>[];
    for (final e in _qty.entries) {
      if (e.value.text.trim().isEmpty) continue;
      final q = parseInput(e.value.text, maxDecimals: 3);
      if (q == null || !isPositiveAmount(q)) {
        setState(() => _error = 'Quantité invalide.');
        return;
      }
      items.add((variantId: e.key, quantity: q, lotId: _lot[e.key]));
    }
    if (items.isEmpty || _reason.text.trim().isEmpty) {
      setState(() => _error = 'Au moins une quantité et un motif.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(operationsRepositoryProvider)
          .returnGoods(
            widget.purchaseId,
            _key,
            _reason.text.trim(),
            items,
            _accountId,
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
    final accounts = ref.watch(accountsProvider).asData?.value;
    return AlertDialog(
      title: Text('Retour fournisseur — ${widget.number}'),
      content: SizedBox(
        width: 440,
        child: _purchase == null
            ? (_error != null ? Text(_error!) : const LinearProgressIndicator())
            : SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final i in _purchase!['items'] as List<dynamic>) ...[
                      Builder(
                        builder: (_) {
                          final m = i as Map<String, dynamic>;
                          final id = m['variantId'] as String;
                          final left = _remaining()[id] ?? 0;
                          final name = m['variantName'] == null
                              ? '${m['productName']}'
                              : '${m['productName']} — ${m['variantName']}';
                          return TextField(
                            controller: _qty.putIfAbsent(
                              id,
                              () => TextEditingController(),
                            ),
                            enabled: left > 0,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: InputDecoration(
                              labelText: name,
                              helperText: 'Retournable : ${_fmt(left)}',
                            ),
                          );
                        },
                      ),
                      if (hasSector(ref, Sector.pharmacy) &&
                          (i as Map<String, dynamic>)['trackLots'] == true)
                        LotPicker(
                          branchId:
                              (_purchase!['branch']
                                      as Map<String, dynamic>)['id']
                                  as String,
                          variantId: i['variantId'] as String,
                          defaultLabel: 'Lots reçus par cet achat',
                          value: _lot[i['variantId']],
                          onChanged: (v) => setState(
                            () => _lot[i['variantId'] as String] = v,
                          ),
                        ),
                    ],
                    TextField(
                      controller: _reason,
                      decoration: const InputDecoration(labelText: 'Motif'),
                    ),
                    if (accounts != null)
                      DropdownButtonFormField<String>(
                        initialValue: _accountId,
                        hint: const Text('Compte de remboursement'),
                        items: [
                          for (final a in accounts)
                            DropdownMenuItem(value: a.id, child: Text(a.name)),
                        ],
                        onChanged: (v) => setState(() => _accountId = v),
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
          child: const Text('Fermer'),
        ),
        FilledButton(
          onPressed: _busy || _purchase == null ? null : _submit,
          child: const Text('Retourner'),
        ),
      ],
    );
  }
}
