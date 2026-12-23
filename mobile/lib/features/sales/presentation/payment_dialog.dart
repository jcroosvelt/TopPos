import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/format/amount.dart';
import '../../catalog/presentation/products_page.dart';
import '../../customers/domain/customer_models.dart';
import '../../customers/presentation/customers_providers.dart';
import '../../offline/data/local_sales.dart';
import '../domain/money.dart';
import '../domain/sales_models.dart';

class _PayRow {
  _PayRow(this.methodId, String amount)
    : controller = TextEditingController(text: amount);

  String methodId;
  final TextEditingController controller;
}

/// Ce que le caissier a saisi ; `customer` n'est renseigné que pour une vente à crédit.
class PaymentChoice {
  const PaymentChoice({
    required this.payments,
    required this.onCredit,
    this.customer,
  });

  final List<PaymentInput> payments;
  final bool onCredit;
  final Customer? customer;
}

/// Encaissement commun à la caisse et aux additions de restaurant.
class PaymentDialog extends ConsumerStatefulWidget {
  const PaymentDialog({
    required this.methods,
    required this.totalOf,
    required this.submit,
    this.initialCustomer,
    this.onCustomer,
    super.key,
  });

  final List<PaymentMethod> methods;

  /// Total à payer, relu à chaque affichage (il peut baisser avec le tarif du client).
  final int Function(WidgetRef ref) totalOf;

  /// Enregistre la vente ; sa valeur est renvoyée par la boîte de dialogue.
  final Future<Object?> Function(PaymentChoice choice) submit;
  final Customer? initialCustomer;
  final ValueChanged<Customer>? onCustomer;

  @override
  ConsumerState<PaymentDialog> createState() => PaymentDialogState();
}

class PaymentDialogState extends ConsumerState<PaymentDialog> {
  late final List<_PayRow> _rows;
  String? _error;
  bool _busy = false;

  /// Vente à crédit : le solde non encaissé devient une créance sur [_customer].
  bool _credit = false;
  late Customer? _customer = widget.initialCustomer;

  @override
  void initState() {
    super.initState();
    final total = widget.totalOf(ref);
    final cash = widget.methods.where((m) => m.isCash);
    final first = cash.isNotEmpty ? cash.first : widget.methods.first;
    _rows = [_PayRow(first.id, formatCents(total))];
  }

  @override
  void dispose() {
    for (final r in _rows) {
      r.controller.dispose();
    }
    super.dispose();
  }

  static final _amount = RegExp(r'^\d+(?:[.,]\d{1,2})?$');

  /// Montant saisi en centièmes, ou null si invalide (plus de 2 décimales compris).
  int? _cents(_PayRow r) {
    final t = r.controller.text.trim();
    if (!_amount.hasMatch(t)) return null;
    return parseScaled(t, 2);
  }

  Future<void> _submit() async {
    final total = widget.totalOf(ref);
    // En vente à crédit, une ligne vide vaut « rien encaissé avec ce moyen ».
    final used = [
      for (final r in _rows)
        if (!(_credit && r.controller.text.trim().isEmpty)) r,
    ];
    final cents = [for (final r in used) _cents(r)];
    if (cents.contains(null) || cents.any((c) => c == 0)) {
      setState(() => _error = 'Montant invalide (2 décimales maximum).');
      return;
    }
    final tendered = cents.fold<int>(0, (a, c) => a + c!);
    if (tendered < total) {
      if (!_credit) {
        setState(() => _error = 'Le montant encaissé est insuffisant.');
        return;
      }
      final c = _customer;
      if (c == null) {
        setState(() => _error = 'Choisissez le client à créditer.');
        return;
      }
      final available = parseScaled(c.availableCredit, 2) ?? 0;
      if (total - tendered > available) {
        setState(
          () => _error =
              'Limite de crédit dépassée (disponible : ${showAmount(c.availableCredit)}).',
        );
        return;
      }
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final done = await widget.submit(
        PaymentChoice(
          payments: [
            for (var i = 0; i < used.length; i++)
              (methodId: used[i].methodId, amount: formatCents(cents[i]!)),
          ],
          onCredit: _credit,
          customer: _credit ? _customer : null,
        ),
      );
      if (mounted) Navigator.pop(context, done);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = errorText(e);
        });
      }
    }
  }

  Widget _creditSection() {
    final customers = ref.watch(activeCustomersProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Vente à crédit'),
          subtitle: const Text('Le reste devient une créance sur le client'),
          value: _credit,
          onChanged: _busy
              ? null
              : (v) => setState(() {
                  _credit = v;
                  // À crédit : on saisit ce qui est encaissé maintenant (souvent rien).
                  _rows.first.controller.text = v
                      ? ''
                      : formatCents(widget.totalOf(ref));
                }),
        ),
        if (_credit)
          customers.when(
            loading: () => const LinearProgressIndicator(),
            error: (e, _) => const Text(
              'Liste des clients indisponible (hors ligne ?) : '
              'la vente à crédit exige une connexion.',
            ),
            data: (list) => DropdownButtonFormField<String>(
              initialValue: _customer?.id,
              isExpanded: true,
              hint: const Text('Client'),
              items: [
                for (final c in list)
                  DropdownMenuItem(
                    value: c.id,
                    child: Text(
                      '${c.name} · dispo ${showAmount(c.availableCredit)}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: _busy
                  ? null
                  : (id) {
                      final c = list.firstWhere((c) => c.id == id);
                      setState(() => _customer = c);
                      widget.onCustomer?.call(c);
                    },
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.totalOf(ref);
    final cents = [for (final r in _rows) _cents(r) ?? 0];
    final tendered = cents.fold<int>(0, (a, c) => a + c);
    final diff = tendered - total;
    final canCredit = profileOf(ref)?.can('sales.credit') ?? false;
    return AlertDialog(
      title: Text('Encaisser ${formatCents(total)}'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final r in _rows)
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: r.methodId,
                        items: [
                          for (final m in widget.methods)
                            DropdownMenuItem(value: m.id, child: Text(m.name)),
                        ],
                        onChanged: (v) =>
                            setState(() => r.methodId = v ?? r.methodId),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    SizedBox(
                      width: 110,
                      child: TextField(
                        controller: r.controller,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(labelText: 'Montant'),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                  ],
                ),
              TextButton.icon(
                onPressed: _busy || _rows.length >= 10
                    ? null
                    : () => setState(
                        () => _rows.add(
                          _PayRow(
                            widget.methods.first.id,
                            diff < 0 ? formatCents(-diff) : '',
                          ),
                        ),
                      ),
                icon: const Icon(Icons.add),
                label: const Text('Ajouter un paiement'),
              ),
              if (canCredit) _creditSection(),
              const SizedBox(height: AppSpacing.sm),
              Text(
                diff >= 0
                    ? 'Monnaie à rendre : ${formatCents(diff)}'
                    : _credit
                    ? 'À crédit : ${formatCents(-diff)}'
                    : 'Reste à payer : ${formatCents(-diff)}',
                style: const TextStyle(fontWeight: FontWeight.bold),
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
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(_busy ? 'Enregistrement…' : 'Valider la vente'),
        ),
      ],
    );
  }
}
