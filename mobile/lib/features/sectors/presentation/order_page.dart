import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/shell/app_shell.dart';
import '../../../app/theme/app_theme.dart';
import '../../../app/theme/brand_colors.dart';
import '../../../core/format/amount.dart';
import '../../catalog/domain/catalog_models.dart';
import '../../catalog/presentation/products_page.dart';
import '../../license/license_banner.dart';
import '../../sales/domain/money.dart';
import '../../sales/presentation/payment_dialog.dart';
import '../../sales/presentation/sales_providers.dart';
import '../domain/order_bill.dart';
import '../domain/sector_pricing.dart';
import 'restaurant_page.dart';
import 'sector_providers.dart';

final _orderProvider = FutureProvider.autoDispose
    .family<Map<String, dynamic>, String>(
      (ref, id) => ref.watch(sectorsRepositoryProvider).order(id),
    );

const _ticketLabels = {
  'queued': 'en attente',
  'preparing': 'en préparation',
  'ready': 'prêt',
  'served': 'servi',
  'cancelled': 'annulé',
};

/// Une commande : articles, envoi en cuisine, déplacement et additions (entières ou partagées).
class OrderPage extends ConsumerStatefulWidget {
  const OrderPage({required this.orderId, super.key});

  final String orderId;

  @override
  ConsumerState<OrderPage> createState() => _OrderPageState();
}

class _OrderPageState extends ConsumerState<OrderPage> {
  /// Lignes choisies mais pas encore confirmées par le serveur. Conservées après une coupure :
  /// le renvoi porte les mêmes identifiants, donc rien n'est ajouté deux fois.
  List<Map<String, dynamic>> _unsent = const [];
  bool _busy = false;

  void _refresh() => ref.invalidate(_orderProvider(widget.orderId));

  Future<void> _run(Future<void> Function() action, {String? done}) async {
    setState(() => _busy = true);
    await runAction(context, action, done: done);
    if (!mounted) return;
    setState(() => _busy = false);
    _refresh();
  }

  Future<void> _add() async {
    final items = await showDialog<List<Map<String, dynamic>>>(
      context: context,
      builder: (_) => const _ItemsPicker(),
    );
    if (items == null || items.isEmpty || !mounted) return;
    _unsent = [..._unsent, ...items];
    await _flush();
  }

  Future<void> _flush() => _run(() async {
    await ref.read(sectorsRepositoryProvider).addItems(widget.orderId, _unsent);
    _unsent = const [];
  });

  Future<void> _cancelItem(Map<String, dynamic> item) async {
    final reason = await askText(
      context,
      title: 'Annuler « ${item['name']} »',
      label: 'Motif',
      minLength: 3,
      confirm: 'Annuler la ligne',
    );
    if (reason == null || !mounted) return;
    await _run(
      () => ref
          .read(sectorsRepositoryProvider)
          .cancelItem(widget.orderId, item['id'] as String, reason),
    );
  }

  Future<void> _cancelOrder() async {
    final reason = await askText(
      context,
      title: 'Annuler la commande',
      label: 'Motif',
      minLength: 3,
      confirm: 'Annuler la commande',
    );
    if (reason == null || !mounted) return;
    await _run(
      () => ref
          .read(sectorsRepositoryProvider)
          .cancelOrder(widget.orderId, reason),
    );
  }

  Future<void> _move(Map<String, dynamic> order) async {
    final tables = await ref.read(
      restaurantTablesProvider(order['branchId'] as String).future,
    );
    if (!mounted) return;
    final id = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Changer de table'),
        children: [
          for (final t in tables)
            if (t['isActive'] == true && t['openOrder'] == null)
              ListTile(
                title: Text('${t['name']}'),
                subtitle: t['area'] == null ? null : Text('${t['area']}'),
                onTap: () => Navigator.pop(ctx, t['id'] as String),
              ),
        ],
      ),
    );
    if (id == null || !mounted) return;
    await _run(
      () => ref
          .read(sectorsRepositoryProvider)
          .moveOrder(widget.orderId, id, (order['version'] as num).toInt()),
    );
  }

  /// [selection] null = tout le reste à payer.
  Future<void> _bill(
    int totalCents,
    List<({String itemId, String quantity})>? selection,
  ) async {
    final methods = await ref.read(paymentMethodsProvider.future);
    if (!mounted) return;
    // Une clé par addition : un nouvel essai après une réponse perdue renvoie la même vente.
    final key = newIdempotencyKey();
    final repo = ref.read(sectorsRepositoryProvider);
    final saleId = await showDialog<Object?>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PaymentDialog(
        methods: methods,
        totalOf: (_) => totalCents,
        submit: (c) => repo.bill(
          widget.orderId,
          key: key,
          items: selection,
          payments: c.payments,
          customerId: c.customer?.id,
          onCredit: c.onCredit,
        ),
      ),
    );
    if (!mounted) return;
    _refresh();
    if (saleId == null) return;
    ref.invalidate(salesHistoryProvider);
    await context.push('/sales/$saleId');
  }

  Future<void> _split(List<Map<String, dynamic>> items) async {
    final r = await showDialog<_Split>(
      context: context,
      builder: (_) => _SplitDialog(items: items),
    );
    if (r == null || !mounted) return;
    await _bill(r.totalCents, r.items);
  }

  @override
  Widget build(BuildContext context) {
    final order = ref.watch(_orderProvider(widget.orderId));
    return AppShell(
      title: 'Commande',
      showBack: true,
      child: order.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(errorText(e)),
              const SizedBox(height: AppSpacing.sm),
              FilledButton(onPressed: _refresh, child: const Text('Réessayer')),
            ],
          ),
        ),
        data: _body,
      ),
    );
  }

  Widget _body(Map<String, dynamic> o) {
    final open = o['status'] == 'open';
    final items = (o['items'] as List).cast<Map<String, dynamic>>();
    final tickets = (o['tickets'] as List).cast<Map<String, dynamic>>();
    final bills = (o['bills'] as List).cast<Map<String, dynamic>>();
    final due = [
      for (final i in items)
        if (dueMilli(i) > 0) i,
    ];
    final pending = items.any((i) => i['status'] == 'pending');
    final totalDue = o['totalDue'] as String?;
    final locked = saleLockedByLicense(ref);
    final table = o['table'] as Map<String, dynamic>?;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.md),
          children: [
            Text(
              '${o['number']} · ${table == null ? 'à emporter' : 'table ${table['name']}'}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Text(
              [
                switch (o['status']) {
                  'closed' => 'Réglée',
                  'cancelled' => 'Annulée : ${o['cancelReason'] ?? ''}',
                  _ => 'Ouverte',
                },
                if (table != null) '${o['guests']} couvert(s)',
                if (o['note'] != null) '${o['note']}',
              ].join(' · '),
            ),
            if (tickets.isNotEmpty)
              Text(
                'Cuisine : ${[for (final t in tickets) '${t['number']} ${_ticketLabels[t['status']] ?? ''}'].join(', ')}',
              ),
            const SizedBox(height: AppSpacing.md),
            if (_unsent.isNotEmpty)
              Card(
                color: const Color(0xFFFFF4E5),
                child: ListTile(
                  leading: const Icon(Icons.cloud_off_outlined),
                  title: Text(
                    '${_unsent.length} ligne(s) pas encore enregistrée(s)',
                  ),
                  trailing: Wrap(
                    children: [
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => setState(() => _unsent = const []),
                        child: const Text('Abandonner'),
                      ),
                      FilledButton(
                        onPressed: _busy ? null : _flush,
                        child: const Text('Renvoyer'),
                      ),
                    ],
                  ),
                ),
              ),
            if (items.isEmpty) const Text('Aucun article.'),
            for (final i in items) _item(i, open),
            if (bills.isNotEmpty) ...[
              const Divider(),
              for (final b in bills)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.receipt_long_outlined),
                  title: Text('Addition ${b['number']}'),
                  subtitle: b['status'] == 'voided'
                      ? const Text('Vente annulée')
                      : null,
                  trailing: Text(showAmount(b['total'] as String)),
                  onTap: () => context.push('/sales/${b['saleId']}'),
                ),
            ],
            const Divider(),
            if (open) ...[
              if (due.isNotEmpty)
                Text(
                  totalDue == null
                      ? 'Un article a été désactivé : annulez sa ligne avant l’addition.'
                      : 'Reste à payer : ${showAmount(totalDue)}',
                  key: const Key('order-due'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              const SizedBox(height: AppSpacing.md),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  FilledButton.icon(
                    onPressed: _busy ? null : _add,
                    icon: const Icon(Icons.add),
                    label: const Text('Ajouter'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: _busy || !pending
                        ? null
                        : () => _run(
                            () => ref
                                .read(sectorsRepositoryProvider)
                                .sendToKitchen(widget.orderId),
                            done: 'Envoyé en cuisine.',
                          ),
                    icon: const Icon(Icons.soup_kitchen_outlined),
                    label: const Text('Envoyer en cuisine'),
                  ),
                  FilledButton.icon(
                    key: const Key('bill-all'),
                    style: FilledButton.styleFrom(
                      backgroundColor: BrandColors.success,
                    ),
                    onPressed:
                        _busy ||
                            locked ||
                            _unsent.isNotEmpty ||
                            due.isEmpty ||
                            totalDue == null
                        ? null
                        : () => _bill(parseScaled(totalDue, 2)!, null),
                    icon: const Icon(Icons.payments_outlined),
                    label: const Text('Encaisser tout'),
                  ),
                  OutlinedButton.icon(
                    onPressed:
                        _busy || locked || _unsent.isNotEmpty || due.isEmpty
                        ? null
                        : () => _split(due),
                    icon: const Icon(Icons.call_split),
                    label: const Text('Partager l’addition'),
                  ),
                  OutlinedButton(
                    onPressed: _busy ? null : () => _move(o),
                    child: const Text('Changer de table'),
                  ),
                  if (bills.isEmpty)
                    TextButton(
                      onPressed: _busy ? null : _cancelOrder,
                      child: const Text('Annuler la commande'),
                    ),
                ],
              ),
              if (locked)
                const Padding(
                  padding: EdgeInsets.only(top: AppSpacing.sm),
                  child: Text('Licence : encaissement suspendu.'),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _item(Map<String, dynamic> i, bool open) {
    final cancelled = i['status'] == 'cancelled';
    final paid = parseScaled(i['paidQuantity'] as String, 3) ?? 0;
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(
        '${shortQty(i['quantity'] as String)} × ${i['name']}',
        style: cancelled
            ? const TextStyle(decoration: TextDecoration.lineThrough)
            : null,
      ),
      subtitle: Text(
        [
          if (cancelled)
            'Annulé : ${i['cancelReason'] ?? ''}'
          else if (i['status'] == 'pending')
            'À envoyer'
          else
            'En cuisine',
          if (paid > 0) 'réglé : ${shortMilli(paid)}',
          ?i['note'] as String?,
        ].join(' · '),
      ),
      trailing: open && !cancelled && paid == 0
          ? IconButton(
              tooltip: 'Annuler la ligne',
              icon: const Icon(Icons.close),
              onPressed: _busy ? null : () => _cancelItem(i),
            )
          : null,
    );
  }
}

// ───────────── Choix des articles ─────────────

class _Draft {
  _Draft(this.product, this.variant);

  final Product product;
  final Variant variant;
  final String id = newUuid();
  int count = 1;
  String? note;
}

class _ItemsPicker extends ConsumerStatefulWidget {
  const _ItemsPicker();

  @override
  ConsumerState<_ItemsPicker> createState() => _ItemsPickerState();
}

class _ItemsPickerState extends ConsumerState<_ItemsPicker> {
  final _drafts = <_Draft>[];
  String _q = '';

  void _tap(Product p, Variant v) => setState(() {
    for (final d in _drafts) {
      if (d.variant.id == v.id && d.note == null) {
        d.count++;
        return;
      }
    }
    _drafts.add(_Draft(p, v));
  });

  Future<void> _note(_Draft d) async {
    final n = await askText(
      context,
      title: variantLabel(d.product, d.variant),
      label: 'Consigne pour la cuisine',
      initial: d.note ?? '',
    );
    if (n != null && mounted) setState(() => d.note = n);
  }

  @override
  Widget build(BuildContext context) {
    final catalog = ref.watch(localCatalogProvider);
    return AlertDialog(
      title: const Text('Ajouter des articles'),
      content: SizedBox(
        width: 560,
        height: 560,
        child: catalog.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Text(errorText(e)),
          data: (all) {
            final shown = [
              for (final p in all)
                if (_q.isEmpty || productMatches(p, _q))
                  for (final v in p.variants) (p, v),
            ];
            return Column(
              children: [
                TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    labelText: 'Rechercher un article',
                  ),
                  onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
                ),
                Expanded(
                  flex: 3,
                  child: ListView.builder(
                    itemCount: shown.length,
                    itemBuilder: (_, i) {
                      final (p, v) = shown[i];
                      return ListTile(
                        dense: true,
                        title: Text(variantLabel(p, v)),
                        trailing: Text(showAmount(v.promoPrice ?? v.salePrice)),
                        onTap: () => _tap(p, v),
                      );
                    },
                  ),
                ),
                if (_drafts.isNotEmpty) ...[
                  const Divider(),
                  Expanded(
                    flex: 2,
                    child: ListView(
                      children: [
                        for (final d in _drafts)
                          ListTile(
                            dense: true,
                            title: Text(
                              '${d.count} × ${variantLabel(d.product, d.variant)}',
                            ),
                            subtitle: d.note == null ? null : Text(d.note!),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: 'Consigne',
                                  icon: const Icon(Icons.edit_note),
                                  onPressed: () => _note(d),
                                ),
                                IconButton(
                                  tooltip: 'Moins',
                                  icon: const Icon(Icons.remove),
                                  onPressed: () => setState(() {
                                    if (--d.count == 0) _drafts.remove(d);
                                  }),
                                ),
                                IconButton(
                                  tooltip: 'Plus',
                                  icon: const Icon(Icons.add),
                                  onPressed: () => setState(() => d.count++),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: _drafts.isEmpty || _drafts.length > 100
              ? null
              : () => Navigator.pop(context, [
                  for (final d in _drafts)
                    <String, dynamic>{
                      'id': d.id,
                      'variantId': d.variant.id,
                      'quantity': '${d.count}',
                      'note': ?d.note,
                    },
                ]),
          child: Text('Ajouter (${_drafts.length})'),
        ),
      ],
    );
  }
}

// ───────────── Partage de l'addition ─────────────

typedef _Split = ({
  int totalCents,
  List<({String itemId, String quantity})> items,
});

class _SplitDialog extends ConsumerStatefulWidget {
  const _SplitDialog({required this.items});

  final List<Map<String, dynamic>> items;

  @override
  ConsumerState<_SplitDialog> createState() => _SplitDialogState();
}

class _SplitDialogState extends ConsumerState<_SplitDialog> {
  /// Quantité réglée par ligne, en millièmes.
  final _take = <String, int>{};

  void _change(Map<String, dynamic> i, int delta) => setState(() {
    final id = i['id'] as String;
    _take[id] = ((_take[id] ?? 0) + delta).clamp(0, dueMilli(i));
  });

  @override
  Widget build(BuildContext context) {
    final catalog = ref.watch(localCatalogProvider).asData?.value;
    final sectors = ref.watch(sectorDataProvider).asData?.value;
    final chosen = [
      for (final i in widget.items)
        if ((_take[i['id']] ?? 0) > 0) i,
    ];
    final total = chosen.isEmpty || catalog == null || sectors == null
        ? null
        : partialBillCents(
            [
              for (final i in chosen)
                (
                  variantId: i['variantId'] as String,
                  quantity: formatMilli(_take[i['id']]!),
                ),
            ],
            catalog,
            sectors,
          );
    return AlertDialog(
      title: const Text('Partager l’addition'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final i in widget.items)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${i['name']}'),
                  subtitle: Text('Reste : ${shortMilli(dueMilli(i))}'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Moins',
                        icon: const Icon(Icons.remove),
                        onPressed: () => _change(i, -1000),
                      ),
                      Text(shortMilli(_take[i['id']] ?? 0)),
                      IconButton(
                        tooltip: 'Plus',
                        icon: const Icon(Icons.add),
                        onPressed: () => _change(i, 1000),
                      ),
                    ],
                  ),
                ),
              if (chosen.isNotEmpty)
                Text(
                  total == null
                      ? 'Article absent de cet appareil : synchronisez ou encaissez tout.'
                      : 'Cette addition : ${formatCents(total)}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: total == null
              ? null
              : () => Navigator.pop<_Split>(context, (
                  totalCents: total,
                  items: [
                    for (final i in chosen)
                      (
                        itemId: i['id'] as String,
                        quantity: formatMilli(_take[i['id']]!),
                      ),
                  ],
                )),
          child: const Text('Encaisser'),
        ),
      ],
    );
  }
}
