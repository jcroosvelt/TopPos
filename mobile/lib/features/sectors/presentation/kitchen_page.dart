import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/shell/app_shell.dart';
import '../../../app/theme/app_theme.dart';
import '../../catalog/presentation/products_page.dart';
import '../domain/sector_pricing.dart';
import 'sector_providers.dart';

final _kitchenProvider = FutureProvider.autoDispose
    .family<List<Map<String, dynamic>>, String>(
      (ref, branchId) => ref.watch(sectorsRepositoryProvider).kitchen(branchId),
    );

/// Période de relecture des bons en cuisine.
const kitchenRefresh = Duration(seconds: 10);

const _next = {
  'queued': ('preparing', 'Commencer'),
  'preparing': ('ready', 'Prêt'),
  'ready': ('served', 'Servi'),
};

/// Écran de cuisine : bons à préparer, du plus ancien au plus récent.
class KitchenPage extends StatelessWidget {
  const KitchenPage({super.key});

  @override
  Widget build(BuildContext context) => AppShell(
    title: 'Cuisine',
    child: BranchGate(builder: (_, id) => _Tickets(branchId: id)),
  );
}

class _Tickets extends ConsumerStatefulWidget {
  const _Tickets({required this.branchId});

  final String branchId;

  @override
  ConsumerState<_Tickets> createState() => _TicketsState();
}

class _TicketsState extends ConsumerState<_Tickets> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(kitchenRefresh, (_) => _refresh());
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  void _refresh() => ref.invalidate(_kitchenProvider(widget.branchId));

  Future<void> _advance(Map<String, dynamic> t, String status) async {
    await runAction(
      context,
      () => ref
          .read(sectorsRepositoryProvider)
          .setTicketStatus(
            t['id'] as String,
            status,
            (t['version'] as num).toInt(),
          ),
    );
    if (mounted) _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final tickets = ref.watch(_kitchenProvider(widget.branchId));
    final list = tickets.value;
    return Column(
      children: [
        // Les derniers bons lus restent affichés ; la coupure est signalée.
        if (tickets.hasError)
          Container(
            width: double.infinity,
            color: const Color(0xFFFDECEA),
            padding: const EdgeInsets.all(AppSpacing.sm),
            child: Text(
              '${errorText(tickets.error!)} Les bons affichés peuvent être dépassés.',
            ),
          ),
        Expanded(
          child: list == null
              ? (tickets.hasError
                    ? const SizedBox.shrink()
                    : const Center(child: CircularProgressIndicator()))
              : list.isEmpty
              ? const Center(child: Text('Rien à préparer.'))
              : Align(
                  alignment: Alignment.topLeft,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: Wrap(
                      spacing: AppSpacing.md,
                      runSpacing: AppSpacing.md,
                      children: [for (final t in list) _ticket(t)],
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _ticket(Map<String, dynamic> t) {
    final status = t['status'] as String;
    final since = DateTime.now()
        .difference(DateTime.parse(t['createdAt'] as String).toLocal())
        .inMinutes;
    final color = switch (status) {
      'ready' => const Color(0xFFE3F4E8),
      'preparing' => const Color(0xFFFFF3D6),
      _ => Colors.white,
    };
    final next = _next[status];
    return SizedBox(
      width: 280,
      child: Card(
        color: color,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                t['tableName'] == null
                    ? 'À emporter'
                    : 'Table ${t['tableName']}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Text('${t['number']} · ${t['orderNumber']} · $since min'),
              if (t['orderNote'] != null)
                Text(
                  '${t['orderNote']}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              const Divider(),
              for (final i
                  in (t['items'] as List).cast<Map<String, dynamic>>()) ...[
                Text(
                  '${shortQty(i['quantity'] as String)} × ${i['name']}'
                  '${i['cancelled'] == true ? ' (annulé)' : ''}',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    decoration: i['cancelled'] == true
                        ? TextDecoration.lineThrough
                        : null,
                  ),
                ),
                if (i['note'] != null) Text('   ${i['note']}'),
              ],
              const SizedBox(height: AppSpacing.md),
              if (next != null)
                FilledButton(
                  onPressed: () => _advance(t, next.$1),
                  child: Text(next.$2),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
