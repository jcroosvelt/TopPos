import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/format/amount.dart';
import '../../catalog/domain/catalog_models.dart';
import '../domain/sector_models.dart';
import '../domain/sector_pricing.dart';

/// Vente à la dimension : longueur (et largeur) × nombre de pièces → quantité facturée.
Future<Cut?> askCut(BuildContext context, Product product) => showDialog<Cut>(
  context: context,
  builder: (_) => _CutDialog(product: product),
);

class _CutDialog extends StatefulWidget {
  const _CutDialog({required this.product});

  final Product product;

  @override
  State<_CutDialog> createState() => _CutDialogState();
}

class _CutDialogState extends State<_CutDialog> {
  final _length = TextEditingController();
  final _width = TextEditingController();
  final _pieces = TextEditingController(text: '1');

  bool get _area => widget.product.measureKind == 'area';

  @override
  void dispose() {
    _length.dispose();
    _width.dispose();
    _pieces.dispose();
    super.dispose();
  }

  Cut? get _cut {
    final l = parseInput(_length.text, maxDecimals: 3);
    final w = _area ? parseInput(_width.text, maxDecimals: 3) : null;
    final n = int.tryParse(_pieces.text.trim());
    if (l == null || (_area && w == null)) return null;
    if (n == null || n < 1 || n > 10000) return null;
    final cut = Cut(length: l, width: w, pieces: n);
    return cutMilli(cut) == null ? null : cut;
  }

  Widget _field(String label, TextEditingController c) => TextField(
    controller: c,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    decoration: InputDecoration(labelText: label),
    onChanged: (_) => setState(() {}),
  );

  @override
  Widget build(BuildContext context) {
    final cut = _cut;
    return AlertDialog(
      title: Text(widget.product.name),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _field('Longueur (m)', _length),
          if (_area) _field('Largeur (m)', _width),
          _field('Nombre de pièces', _pieces),
          const SizedBox(height: AppSpacing.md),
          Text(
            cut == null
                ? 'Saisissez les dimensions.'
                : 'Quantité facturée : ${formatMilli(cutMilli(cut)!)} '
                      '${widget.product.unit.code}',
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: cut == null ? null : () => Navigator.pop(context, cut),
          child: const Text('Ajouter'),
        ),
      ],
    );
  }
}
