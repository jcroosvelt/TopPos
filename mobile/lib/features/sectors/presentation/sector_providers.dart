import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/offline/local_db_provider.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../catalog/domain/catalog_models.dart';
import '../../catalog/presentation/catalog_providers.dart';
import '../../catalog/presentation/products_page.dart';
import '../../license/license_banner.dart';
import '../../offline/presentation/sync_controller.dart';
import '../data/sectors_repository.dart';
import '../domain/sector_models.dart';

final sectorsRepositoryProvider = Provider<SectorsRepository>(
  (ref) => SectorsRepository(ref.watch(apiClientProvider)),
);

/// Règles des extensions reçues à la dernière synchronisation (disponibles hors ligne).
final sectorDataProvider = FutureProvider.autoDispose<SectorData>((ref) async {
  ref.watch(syncControllerProvider.select((s) => s.revision));
  final db = await ref.watch(localDbProvider.future);
  final j = await db.getMeta<Map<String, Object?>>('sectors');
  return SectorData.fromJson(j == null ? null : Map<String, dynamic>.from(j));
});

/// Articles vendables du cache local ; vide si l'appareil n'a jamais synchronisé.
final localCatalogProvider = FutureProvider.autoDispose<List<Product>>((
  ref,
) async {
  ref.watch(syncControllerProvider.select((s) => s.revision));
  final dbFuture = ref.watch(localDbProvider.future);
  final sync = ref.read(syncControllerProvider.notifier);
  final db = await dbFuture;
  var rows = await db.productRows();
  if (rows.isEmpty) {
    await sync.syncNow();
    rows = await db.productRows();
  }
  final out = <Product>[];
  for (final r in rows) {
    if (r['isActive'] == false) continue;
    final variants = [
      for (final v in (r['variants'] as List<dynamic>))
        if ((v as Map<String, dynamic>)['isActive'] != false) v,
    ];
    if (variants.isEmpty) continue;
    out.add(Product.fromJson({...r, 'variants': variants}));
  }
  out.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return out;
});

/// Recherche par nom, variante, SKU ou code-barres ([q] en minuscules).
bool productMatches(Product p, String q) =>
    p.name.toLowerCase().contains(q) ||
    p.variants.any(
      (v) =>
          v.sku.toLowerCase().contains(q) ||
          (v.name ?? '').toLowerCase().contains(q) ||
          v.barcodes.any((b) => b.toLowerCase().contains(q)),
    );

String variantLabel(Product p, Variant v) =>
    v.name == null || v.name!.isEmpty ? p.name : '${p.name} — ${v.name}';

/// Extension comprise dans le contrat (dernier état confirmé par le serveur).
bool hasSector(WidgetRef ref, String module) =>
    licenseOf(ref)?.hasModule(module) ?? false;

/// Identifiant v4 créé par l'appareil (lignes de commande renvoyables sans doublon).
String newUuid() {
  final r = Random.secure();
  final b = List.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

/// Succursale de travail : celle de l'utilisateur, l'unique, ou un choix explicite.
class BranchGate extends ConsumerStatefulWidget {
  const BranchGate({required this.builder, super.key});

  final Widget Function(BuildContext context, String branchId) builder;

  @override
  ConsumerState<BranchGate> createState() => _BranchGateState();
}

class _BranchGateState extends ConsumerState<BranchGate> {
  String? _picked;

  @override
  Widget build(BuildContext context) {
    final fixed = profileOf(ref)?.branchId;
    if (fixed != null) return widget.builder(context, fixed);
    return ref
        .watch(branchesProvider)
        .when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text(errorText(e))),
          data: (list) {
            final id = _picked ?? (list.length == 1 ? list.first.id : null);
            if (list.length == 1) return widget.builder(context, id!);
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: DropdownButtonFormField<String>(
                    initialValue: _picked,
                    decoration: const InputDecoration(labelText: 'Succursale'),
                    items: [
                      for (final b in list)
                        DropdownMenuItem(value: b.id, child: Text(b.name)),
                    ],
                    onChanged: (v) => setState(() => _picked = v),
                  ),
                ),
                Expanded(
                  child: id == null
                      ? const Center(child: Text('Choisissez une succursale.'))
                      : KeyedSubtree(
                          key: ValueKey(id),
                          child: widget.builder(context, id),
                        ),
                ),
              ],
            );
          },
        );
  }
}

/// Demande un texte court (motif, nom…) ; null si annulé.
Future<String?> askText(
  BuildContext context, {
  required String title,
  required String label,
  String initial = '',
  int minLength = 1,
  String confirm = 'Valider',
}) => showDialog<String>(
  context: context,
  builder: (_) => _TextDialog(
    title: title,
    label: label,
    initial: initial,
    minLength: minLength,
    confirm: confirm,
  ),
);

class _TextDialog extends StatefulWidget {
  const _TextDialog({
    required this.title,
    required this.label,
    required this.initial,
    required this.minLength,
    required this.confirm,
  });

  final String title;
  final String label;
  final String initial;
  final int minLength;
  final String confirm;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _c = TextEditingController(text: widget.initial);
  String? _error;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _submit() {
    final v = _c.text.trim();
    if (v.length < widget.minLength) {
      setState(() => _error = '${widget.minLength} caractère(s) au minimum.');
      return;
    }
    Navigator.pop(context, v);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _c,
      autofocus: true,
      onSubmitted: (_) => _submit(),
      decoration: InputDecoration(labelText: widget.label, errorText: _error),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
      FilledButton(onPressed: _submit, child: Text(widget.confirm)),
    ],
  );
}

/// Exécute une action et affiche l'erreur éventuelle ; vrai si elle a réussi.
Future<bool> runAction(
  BuildContext context,
  Future<void> Function() action, {
  String? done,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await action();
    if (done != null) messenger.showSnackBar(SnackBar(content: Text(done)));
    return true;
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(errorText(e))));
    return false;
  }
}
