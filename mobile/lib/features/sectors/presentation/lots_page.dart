import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/shell/app_shell.dart';
import '../../../app/theme/app_theme.dart';
import '../../../app/theme/brand_colors.dart';
import '../../catalog/presentation/products_page.dart';
import '../domain/sector_pricing.dart';
import 'lot_fields.dart';
import 'sector_providers.dart';

typedef _Filter = ({String branchId, String? status, String query, int page});

final _lotsProvider = FutureProvider.autoDispose
    .family<Map<String, dynamic>, _Filter>(
      (ref, f) => ref
          .watch(sectorsRepositoryProvider)
          .lots(
            branchId: f.branchId,
            status: f.status,
            query: f.query,
            page: f.page,
          ),
    );

final _traceProvider = FutureProvider.autoDispose
    .family<Map<String, dynamic>, String>(
      (ref, id) => ref.watch(sectorsRepositoryProvider).lotTrace(id),
    );

const _filters = {
  null: 'Tous',
  'expired': 'Périmés',
  'expiring': 'Bientôt périmés',
  'blocked': 'Bloqués',
  'available': 'Vendables',
};

/// Pharmacie : lots en stock, péremptions, blocage (rappel) et traçabilité.
class LotsPage extends StatelessWidget {
  const LotsPage({super.key});

  @override
  Widget build(BuildContext context) => AppShell(
    title: 'Lots et péremption',
    child: BranchGate(builder: (_, branchId) => _Lots(branchId: branchId)),
  );
}

class _Lots extends ConsumerStatefulWidget {
  const _Lots({required this.branchId});

  final String branchId;

  @override
  ConsumerState<_Lots> createState() => _LotsState();
}

class _LotsState extends ConsumerState<_Lots> {
  String? _status;
  String _query = '';
  int _page = 1;

  _Filter get _filter =>
      (branchId: widget.branchId, status: _status, query: _query, page: _page);

  Future<void> _edit(Map<String, dynamic> lot) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => _LotDialog(lot: lot),
    );
    if (ok == true) ref.invalidate(_lotsProvider);
  }

  @override
  Widget build(BuildContext context) {
    final lots = ref.watch(_lotsProvider(_filter));
    final canAdjust = profileOf(ref)?.can('inventory.adjust') ?? false;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              labelText: 'Numéro de lot ou produit',
            ),
            onSubmitted: (v) => setState(() {
              _query = v.trim();
              _page = 1;
            }),
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: Row(
              children: [
                for (final f in _filters.entries)
                  Padding(
                    padding: const EdgeInsets.only(right: AppSpacing.sm),
                    child: ChoiceChip(
                      label: Text(f.value),
                      selected: _status == f.key,
                      onSelected: (_) => setState(() {
                        _status = f.key;
                        _page = 1;
                      }),
                    ),
                  ),
              ],
            ),
          ),
        ),
        Expanded(
          child: lots.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text(errorText(e))),
            data: (j) {
              final items = (j['items'] as List<dynamic>)
                  .cast<Map<String, dynamic>>();
              final total = (j['total'] as num).toInt();
              final size = (j['pageSize'] as num).toInt();
              if (items.isEmpty) {
                return const Center(child: Text('Aucun lot en stock.'));
              }
              return ListView(
                padding: const EdgeInsets.all(AppSpacing.md),
                children: [
                  for (final l in items)
                    Card(
                      color: Colors.white,
                      child: ListTile(
                        leading: _StateIcon(l['state'] as String),
                        title: Text(
                          (l['variantName'] as String? ?? '').isEmpty
                              ? '${l['productName']}'
                              : '${l['productName']} — ${l['variantName']}',
                        ),
                        subtitle: Text(
                          'Lot ${l['lotNumber']} · ${_expiry(l)}'
                          '${l['blockReason'] == null ? '' : '\n${l['blockReason']}'}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              shortQty(l['quantity'] as String),
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Traçabilité',
                              icon: const Icon(Icons.route_outlined),
                              onPressed: () => showDialog<void>(
                                context: context,
                                builder: (_) =>
                                    _TraceDialog(id: l['id'] as String),
                              ),
                            ),
                            if (canAdjust)
                              IconButton(
                                tooltip: 'Bloquer ou corriger',
                                icon: const Icon(Icons.edit_outlined),
                                onPressed: () => _edit(l),
                              ),
                          ],
                        ),
                      ),
                    ),
                  if (total > size)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          tooltip: 'Page précédente',
                          onPressed: _page > 1
                              ? () => setState(() => _page--)
                              : null,
                          icon: const Icon(Icons.chevron_left),
                        ),
                        Text('$_page / ${(total + size - 1) ~/ size}'),
                        IconButton(
                          tooltip: 'Page suivante',
                          onPressed: _page * size < total
                              ? () => setState(() => _page++)
                              : null,
                          icon: const Icon(Icons.chevron_right),
                        ),
                      ],
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

String _expiry(Map<String, dynamic> l) {
  final date = l['expiryDate'] as String?;
  final days = (l['daysLeft'] as num?)?.toInt();
  if (date == null || days == null) return 'sans date de péremption';
  if (days < 0) return 'périmé depuis le $date';
  if (days == 0) return "dernier jour aujourd'hui ($date)";
  return 'jusqu’au $date ($days j)';
}

class _StateIcon extends StatelessWidget {
  const _StateIcon(this.state);

  final String state;

  @override
  Widget build(BuildContext context) {
    final (icon, color, label) = switch (state) {
      'blocked' => (Icons.block, BrandColors.error, 'Bloqué'),
      'expired' => (Icons.event_busy, BrandColors.error, 'Périmé'),
      'expiring' => (
        Icons.hourglass_bottom,
        const Color(0xFF9A5B00),
        'Bientôt périmé',
      ),
      'undated' => (Icons.help_outline, const Color(0xFF4A5568), 'Sans date'),
      _ => (Icons.check_circle_outline, BrandColors.success, 'Vendable'),
    };
    return Tooltip(
      message: label,
      child: Icon(icon, color: color, semanticLabel: label),
    );
  }
}

class _LotDialog extends ConsumerStatefulWidget {
  const _LotDialog({required this.lot});

  final Map<String, dynamic> lot;

  @override
  ConsumerState<_LotDialog> createState() => _LotDialogState();
}

class _LotDialogState extends ConsumerState<_LotDialog> {
  late bool _blocked = widget.lot['state'] == 'blocked';
  late final _date = TextEditingController(
    text: widget.lot['expiryDate'] as String? ?? '',
  );
  final _reason = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _date.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final wasBlocked = widget.lot['state'] == 'blocked';
    final date = _date.text.trim();
    final dateChanged = date != (widget.lot['expiryDate'] ?? '');
    final reason = _reason.text.trim();
    String? problem;
    if (_blocked == wasBlocked && !dateChanged) {
      problem = 'Aucune modification.';
    } else if (dateChanged && !isRealDate(date)) {
      problem = 'Date AAAA-MM-JJ requise.';
    } else if (reason.length < 3) {
      problem = 'Un motif est obligatoire (3 caractères au minimum).';
    }
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(sectorsRepositoryProvider)
          .updateLot(
            widget.lot['id'] as String,
            version: (widget.lot['version'] as num).toInt(),
            reason: reason,
            isBlocked: _blocked == wasBlocked ? null : _blocked,
            expiryDate: dateChanged ? date : null,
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
    title: Text('Lot ${widget.lot['lotNumber']}'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Bloqué'),
            subtitle: const Text('Rappel ou quarantaine : vente impossible'),
            value: _blocked,
            onChanged: (v) => setState(() => _blocked = v),
          ),
          TextField(
            controller: _date,
            decoration: const InputDecoration(
              labelText: 'Péremption (AAAA-MM-JJ)',
            ),
          ),
          TextField(
            controller: _reason,
            decoration: const InputDecoration(labelText: 'Motif *'),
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
        onPressed: _busy ? null : _save,
        child: const Text('Enregistrer'),
      ),
    ],
  );
}

const _movementLabels = {
  'opening': 'Reprise du stock',
  'initial': 'Stock initial',
  'receipt': 'Réception',
  'issue': 'Sortie',
  'adjustment': 'Ajustement',
  'loss': 'Perte',
  'damage': 'Casse',
  'count_correction': 'Inventaire',
  'supplier_return': 'Retour fournisseur',
  'transfer_in': 'Transfert reçu',
  'transfer_out': 'Transfert envoyé',
};

class _TraceDialog extends ConsumerWidget {
  const _TraceDialog({required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final trace = ref.watch(_traceProvider(id));
    return AlertDialog(
      title: const Text('Traçabilité du lot'),
      content: SizedBox(
        width: 520,
        height: 460,
        child: trace.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Text(errorText(e)),
          data: (t) => ListView(
            children: [
              Text(
                '${t['productName']} · lot ${t['lotNumber']}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              Text('Péremption : ${t['expiryDate'] ?? 'sans date'}'),
              for (final b
                  in (t['balances'] as List).cast<Map<String, dynamic>>())
                Text(
                  '${b['branch']} : ${shortQty(b['quantity'] as String)} en stock',
                ),
              const Divider(),
              for (final m
                  in (t['movements'] as List).cast<Map<String, dynamic>>())
                _movement(m),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fermer'),
        ),
      ],
    );
  }

  Widget _movement(Map<String, dynamic> m) {
    final sale = m['sale'] as Map<String, dynamic>?;
    final customer = sale?['customer'] as Map<String, dynamic>?;
    final at = DateTime.parse(m['at'] as String).toLocal().toString();
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(
        sale == null
            ? _movementLabels[m['type']] ?? '${m['type']}'
            : (m['quantityDelta'] as String).startsWith('-')
            ? 'Vente'
            : 'Retour client ou annulation',
      ),
      subtitle: Text(
        [
          at.substring(0, 16),
          '${m['branch']}',
          if (sale != null) '${sale['number']}' else ?m['reference'] as String?,
          if (customer != null)
            [customer['name'], ?customer['phone']].join(' '),
        ].join(' · '),
      ),
      trailing: Text(
        '${m['quantityDelta']}',
        style: const TextStyle(fontWeight: FontWeight.bold),
      ),
    );
  }
}
