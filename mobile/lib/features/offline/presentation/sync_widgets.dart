import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/brand_colors.dart';
import 'sync_controller.dart';

/// Indicateur d'état (barre supérieure) : hors ligne, en ligne, synchronisation,
/// opérations en attente, terminé, erreur, conflit. Touche = ouvre le détail.
class SyncStatusChip extends ConsumerWidget {
  const SyncStatusChip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(syncControllerProvider);
    final d = describe(state);
    final (bg, fg, icon) = switch (d.level) {
      SyncLevel.ok => (
        const Color(0xFFE3F4E8),
        const Color(0xFF1B6A35),
        Icons.cloud_done_outlined,
      ),
      SyncLevel.busy => (const Color(0xFFE6EDF8), BrandColors.blue, Icons.sync),
      SyncLevel.offline => (
        const Color(0xFFEEF0F4),
        const Color(0xFF374151),
        Icons.cloud_off_outlined,
      ),
      SyncLevel.warn => (
        const Color(0xFFFFF3D6),
        const Color(0xFF7A5200),
        Icons.rule,
      ),
      SyncLevel.error => (
        const Color(0xFFFBE4E2),
        const Color(0xFF9B1C1C),
        Icons.error_outline,
      ),
    };
    final label = state.persistent
        ? d.label
        : '${d.label} · stockage non persistant';
    return Semantics(
      label: 'État de synchronisation : $label',
      button: true,
      child: InkWell(
        key: const Key('sync-chip'),
        borderRadius: BorderRadius.circular(20),
        onTap: () => context.push('/sync'),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: fg),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: fg,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
