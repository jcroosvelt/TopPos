import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/shell/app_shell.dart';
import '../../../app/theme/app_theme.dart';
import '../../../app/theme/brand_colors.dart';
import '../../catalog/presentation/products_page.dart';
import 'sector_providers.dart';

final restaurantTablesProvider = FutureProvider.autoDispose
    .family<List<Map<String, dynamic>>, String>(
      (ref, branchId) => ref.watch(sectorsRepositoryProvider).tables(branchId),
    );

final openOrdersProvider = FutureProvider.autoDispose
    .family<List<Map<String, dynamic>>, String>(
      (ref, branchId) =>
          ref.watch(sectorsRepositoryProvider).openOrders(branchId),
    );

/// Restaurant : plan de salle et commandes à emporter. Exige une connexion : plusieurs
/// serveurs et la cuisine partagent les mêmes commandes.
class RestaurantPage extends StatelessWidget {
  const RestaurantPage({super.key});

  @override
  Widget build(BuildContext context) => AppShell(
    title: 'Restaurant',
    child: BranchGate(builder: (_, id) => _Room(branchId: id)),
  );
}

class _Room extends ConsumerWidget {
  const _Room({required this.branchId});

  final String branchId;

  void _refresh(WidgetRef ref) {
    ref.invalidate(restaurantTablesProvider(branchId));
    ref.invalidate(openOrdersProvider(branchId));
  }

  Future<void> _go(BuildContext context, WidgetRef ref, String id) async {
    await context.push('/restaurant/orders/$id');
    if (context.mounted) _refresh(ref);
  }

  Future<void> _open(
    BuildContext context,
    WidgetRef ref, {
    Map<String, dynamic>? table,
  }) async {
    final String? answer = await askText(
      context,
      title: table == null ? 'À emporter' : 'Table ${table['name']}',
      label: table == null ? 'Nom ou repère du client' : 'Nombre de couverts',
      initial: table == null ? '' : '${table['seats']}',
      confirm: 'Ouvrir la commande',
    );
    if (answer == null || !context.mounted) return;
    final guests = table == null ? 1 : int.tryParse(answer);
    if (guests == null || guests < 1 || guests > 500) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Nombre de couverts invalide.')),
      );
      return;
    }
    String? id;
    final ok = await runAction(context, () async {
      final o = await ref
          .read(sectorsRepositoryProvider)
          .openOrder(
            branchId,
            tableId: table?['id'] as String?,
            guests: guests,
            note: table == null ? answer : null,
          );
      id = o['id'] as String;
    });
    if (!context.mounted) return;
    if (ok) {
      await _go(context, ref, id!);
    } else {
      _refresh(ref); // table prise entre-temps, par exemple
    }
  }

  Future<void> _editTable(
    BuildContext context,
    WidgetRef ref, [
    Map<String, dynamic>? table,
  ]) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => _TableDialog(branchId: branchId, table: table),
    );
    if (ok == true) _refresh(ref);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tables = ref.watch(restaurantTablesProvider(branchId));
    final orders = ref.watch(openOrdersProvider(branchId));
    final canManage = profileOf(ref)?.can('settings.manage') ?? false;
    final takeaway = [
      for (final o in orders.asData?.value ?? const <Map<String, dynamic>>[])
        if (o['kind'] == 'takeaway') o,
    ];
    return RefreshIndicator(
      onRefresh: () async => _refresh(ref),
      child: ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              FilledButton.icon(
                onPressed: () => _open(context, ref),
                icon: const Icon(Icons.takeout_dining_outlined),
                label: const Text('Commande à emporter'),
              ),
              OutlinedButton.icon(
                onPressed: () => _refresh(ref),
                icon: const Icon(Icons.refresh),
                label: const Text('Actualiser'),
              ),
              if (canManage)
                OutlinedButton.icon(
                  onPressed: () => _editTable(context, ref),
                  icon: const Icon(Icons.add),
                  label: const Text('Nouvelle table'),
                ),
            ],
          ),
          if (orders.hasError)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.md),
              child: Text(errorText(orders.error!)),
            ),
          if (takeaway.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Text('À emporter', style: Theme.of(context).textTheme.titleMedium),
            for (final o in takeaway)
              Card(
                color: Colors.white,
                child: ListTile(
                  leading: const Icon(Icons.takeout_dining_outlined),
                  title: Text('${o['number']}'),
                  subtitle: Text('${o['items']} ligne(s)'),
                  onTap: () => _go(context, ref, o['id'] as String),
                ),
              ),
          ],
          const SizedBox(height: AppSpacing.md),
          Text('Tables', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: AppSpacing.sm),
          tables.when(
            loading: () => const LinearProgressIndicator(),
            error: (e, _) => Text(errorText(e)),
            data: (list) {
              final shown = [
                for (final t in list)
                  if (canManage || t['isActive'] == true) t,
              ];
              if (shown.isEmpty) return const Text('Aucune table.');
              return Wrap(
                spacing: AppSpacing.md,
                runSpacing: AppSpacing.md,
                children: [
                  for (final t in shown)
                    _TableTile(
                      table: t,
                      onTap: t['isActive'] != true
                          ? null
                          : () {
                              final o = t['openOrder'] as Map<String, dynamic>?;
                              if (o == null) {
                                _open(context, ref, table: t);
                              } else {
                                _go(context, ref, o['id'] as String);
                              }
                            },
                      onEdit: canManage
                          ? () => _editTable(context, ref, t)
                          : null,
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _TableTile extends StatelessWidget {
  const _TableTile({required this.table, this.onTap, this.onEdit});

  final Map<String, dynamic> table;
  final VoidCallback? onTap;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final order = table['openOrder'] as Map<String, dynamic>?;
    final active = table['isActive'] == true;
    final ready = order?['ready'] == true;
    final (color, status) = !active
        ? (const Color(0xFFEEF0F4), 'Désactivée')
        : order == null
        ? (Colors.white, 'Libre · ${table['seats']} places')
        : ready
        ? (const Color(0xFFE3F4E8), 'Plat prêt à servir')
        : (const Color(0xFFFFE9DC), 'Occupée · ${order['guests']} couverts');
    return SizedBox(
      width: 168,
      height: 116,
      child: Material(
        color: color,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: ready ? BrandColors.success : const Color(0xFFE3E7EE),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${table['name']}',
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    if (onEdit != null)
                      IconButton(
                        tooltip: 'Modifier la table',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        onPressed: onEdit,
                      ),
                  ],
                ),
                if (table['area'] != null)
                  Text(
                    '${table['area']}',
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                const Spacer(),
                Text(status, maxLines: 2, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TableDialog extends ConsumerStatefulWidget {
  const _TableDialog({required this.branchId, this.table});

  final String branchId;
  final Map<String, dynamic>? table;

  @override
  ConsumerState<_TableDialog> createState() => _TableDialogState();
}

class _TableDialogState extends ConsumerState<_TableDialog> {
  late final _name = TextEditingController(
    text: widget.table?['name'] as String? ?? '',
  );
  late final _area = TextEditingController(
    text: widget.table?['area'] as String? ?? '',
  );
  late final _seats = TextEditingController(
    text: '${widget.table?['seats'] ?? 4}',
  );
  late bool _active = widget.table?['isActive'] as bool? ?? true;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _area.dispose();
    _seats.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final area = _area.text.trim().isEmpty ? null : _area.text.trim();
    final seats = int.tryParse(_seats.text.trim());
    if (name.isEmpty || seats == null || seats < 1 || seats > 200) {
      setState(() => _error = 'Nom et nombre de places (1 à 200) requis.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final repo = ref.read(sectorsRepositoryProvider);
    try {
      final t = widget.table;
      if (t == null) {
        await repo.createTable(
          widget.branchId,
          name: name,
          area: area,
          seats: seats,
        );
      } else {
        await repo.updateTable(
          t['id'] as String,
          version: (t['version'] as num).toInt(),
          name: name,
          area: area,
          seats: seats,
          isActive: _active,
        );
      }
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
    title: Text(widget.table == null ? 'Nouvelle table' : 'Modifier la table'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Nom ou numéro'),
          ),
          TextField(
            controller: _area,
            decoration: const InputDecoration(labelText: 'Zone (facultatif)'),
          ),
          TextField(
            controller: _seats,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Places'),
          ),
          if (widget.table != null)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Active'),
              value: _active,
              onChanged: (v) => setState(() => _active = v),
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
