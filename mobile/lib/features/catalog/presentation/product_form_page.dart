import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/shell/app_shell.dart';
import '../../../app/theme/app_theme.dart';
import '../domain/catalog_models.dart';
import 'catalog_providers.dart';
import 'products_page.dart';

String? _money(String? v, {bool required = false}) {
  final t = (v ?? '').trim();
  if (t.isEmpty) return required ? 'Obligatoire' : null;
  return moneyPattern.hasMatch(t) ? null : 'Montant invalide (ex. 12.50)';
}

/// Création d'un produit à une variante (les variantes supplémentaires se gèrent via l'API pour l'instant).
class ProductFormPage extends ConsumerStatefulWidget {
  const ProductFormPage({super.key});

  @override
  ConsumerState<ProductFormPage> createState() => _ProductFormPageState();
}

class _ProductFormPageState extends ConsumerState<ProductFormPage> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _sale = TextEditingController();
  final _cost = TextEditingController();
  final _sku = TextEditingController();
  final _barcode = TextEditingController();
  final _min = TextEditingController();
  String? _unitId;
  bool _track = true;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_name, _sale, _cost, _sku, _barcode, _min]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(catalogRepositoryProvider)
          .createProduct(
            name: _name.text,
            unitId: _unitId!,
            salePrice: _sale.text.trim(),
            costPrice: _cost.text.trim().isEmpty ? null : _cost.text.trim(),
            sku: _sku.text,
            barcode: _barcode.text,
            minStock: _min.text.trim().isEmpty ? null : _min.text.trim(),
            trackStock: _track,
          );
      ref.invalidate(productsProvider);
      if (mounted) context.pop();
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _newUnit() async {
    final u = await showDialog<UnitRef>(
      context: context,
      builder: (_) => const _UnitDialog(),
    );
    if (u == null || !mounted) return;
    ref.invalidate(unitsProvider);
    await ref.read(unitsProvider.future);
    if (mounted) setState(() => _unitId = u.id);
  }

  @override
  Widget build(BuildContext context) {
    final units = ref.watch(unitsProvider);
    return AppShell(
      title: 'Nouveau produit',
      showBack: true,
      child: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.md),
          children: [
            TextFormField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Nom *'),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Obligatoire' : null,
            ),
            const SizedBox(height: AppSpacing.md),
            units.when(
              loading: () => const LinearProgressIndicator(),
              error: (e, _) => Text(errorText(e)),
              data: (list) => DropdownButtonFormField<String>(
                key: ValueKey((_unitId, list.length)),
                initialValue: _unitId,
                decoration: InputDecoration(
                  labelText: 'Unité *',
                  icon: (profileOf(ref)?.can('products.edit') ?? false)
                      ? IconButton(
                          tooltip: 'Nouvelle unité',
                          icon: const Icon(Icons.add),
                          onPressed: _newUnit,
                        )
                      : null,
                ),
                items: [
                  for (final u in list)
                    DropdownMenuItem(value: u.id, child: Text(u.code)),
                ],
                onChanged: (v) => setState(() => _unitId = v),
                validator: (v) => v == null ? 'Obligatoire' : null,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            TextFormField(
              controller: _sale,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Prix de vente *'),
              validator: (v) => _money(v, required: true),
            ),
            const SizedBox(height: AppSpacing.md),
            TextFormField(
              controller: _cost,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: "Prix d'achat"),
              validator: _money,
            ),
            const SizedBox(height: AppSpacing.md),
            TextFormField(
              controller: _sku,
              decoration: const InputDecoration(
                labelText: 'SKU (généré si vide)',
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            TextFormField(
              controller: _barcode,
              decoration: const InputDecoration(labelText: 'Code-barres'),
            ),
            const SizedBox(height: AppSpacing.md),
            TextFormField(
              controller: _min,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: "Seuil d'alerte de stock",
              ),
              validator: (v) =>
                  (v ?? '').trim().isEmpty ||
                      quantityPattern.hasMatch(v!.trim())
                  ? null
                  : 'Quantité invalide',
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Suivre le stock'),
              value: _track,
              onChanged: (v) => setState(() => _track = v),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            FilledButton(
              onPressed: _busy ? null : _submit,
              child: Text(_busy ? 'Enregistrement…' : 'Enregistrer'),
            ),
          ],
        ),
      ),
    );
  }
}

class _UnitDialog extends ConsumerStatefulWidget {
  const _UnitDialog();

  @override
  ConsumerState<_UnitDialog> createState() => _UnitDialogState();
}

class _UnitDialogState extends ConsumerState<_UnitDialog> {
  final _code = TextEditingController();
  final _name = TextEditingController();
  bool _decimal = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_code.text.trim().isEmpty || _name.text.trim().isEmpty) {
      setState(() => _error = 'Code et nom obligatoires.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final u = await ref
          .read(catalogRepositoryProvider)
          .createUnit(_code.text.trim(), _name.text.trim(), _decimal);
      if (mounted) Navigator.pop(context, u);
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
    title: const Text('Nouvelle unité'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _code,
          decoration: const InputDecoration(labelText: 'Code (ex. m2)'),
        ),
        TextField(
          controller: _name,
          decoration: InputDecoration(
            labelText: 'Nom (ex. Mètre carré)',
            errorText: _error,
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Quantités décimales'),
          value: _decimal,
          onChanged: (v) => setState(() => _decimal = v),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
      FilledButton(onPressed: _busy ? null : _save, child: const Text('Créer')),
    ],
  );
}
