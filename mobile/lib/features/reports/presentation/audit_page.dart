import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/shell/app_shell.dart';
import '../../../app/theme/app_theme.dart';
import '../../catalog/presentation/products_page.dart';
import 'reports_providers.dart';

/// Journal d'audit en lecture seule (les 50 dernières entrées).
class AuditPage extends ConsumerWidget {
  const AuditPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final allowed = profileOf(ref)?.can('audit.view') ?? false;
    final audit = ref.watch(auditProvider);
    return AppShell(
      title: "Journal d'audit",
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000),
          child: !allowed
              ? const Padding(
                  padding: EdgeInsets.all(AppSpacing.md),
                  child: Text("Vous n'avez pas accès au journal d'audit."),
                )
              : audit.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (e, _) => Center(child: Text(errorText(e))),
                  data: (items) => items.isEmpty
                      ? const Center(child: Text("Aucune entrée d'audit."))
                      : ListView.separated(
                          padding: const EdgeInsets.all(AppSpacing.md),
                          itemCount: items.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (_, i) {
                            final e = items[i];
                            return ListTile(
                              dense: true,
                              title: Text(e.action),
                              subtitle: Text(
                                '${e.entityType}${e.entityId == null ? '' : ' · ${e.entityId}'}',
                              ),
                              trailing: Text(
                                e.createdAt
                                    .replaceFirst('T', ' ')
                                    .substring(0, 16),
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            );
                          },
                        ),
                ),
        ),
      ),
    );
  }
}
