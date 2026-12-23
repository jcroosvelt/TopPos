import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:printing/printing.dart';

import '../../../app/shell/app_shell.dart';
import '../../../app/theme/app_theme.dart';
import '../../../app/theme/brand_colors.dart';
import '../../../core/format/amount.dart';
import '../../catalog/presentation/products_page.dart';
import '../domain/receipt_pdf.dart';
import '../domain/sales_models.dart';
import 'sales_providers.dart';

/// Historique des ventes.
class SalesHistoryPage extends ConsumerWidget {
  const SalesHistoryPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sales = ref.watch(salesHistoryProvider);
    return AppShell(
      title: 'Ventes',
      showBack: true,
      child: sales.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(errorText(e)),
              const SizedBox(height: AppSpacing.sm),
              FilledButton(
                onPressed: () => ref.invalidate(salesHistoryProvider),
                child: const Text('Réessayer'),
              ),
            ],
          ),
        ),
        data: (list) => list.isEmpty
            ? const Center(child: Text('Aucune vente.'))
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: ListView(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    children: [
                      Card(
                        color: Colors.white,
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            for (var i = 0; i < list.length; i++) ...[
                              if (i > 0) const Divider(height: 1),
                              ListTile(
                                minVerticalPadding: 14,
                                leading: CircleAvatar(
                                  backgroundColor: list[i].isVoided
                                      ? const Color(0xFFFBE4E2)
                                      : const Color(0xFFE3F4E8),
                                  foregroundColor: list[i].isVoided
                                      ? BrandColors.error
                                      : BrandColors.success,
                                  child: Icon(
                                    list[i].isVoided
                                        ? Icons.block
                                        : list[i].isPending
                                        ? Icons.schedule
                                        : Icons.check,
                                  ),
                                ),
                                title: Text(
                                  list[i].number,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                subtitle: Text(
                                  list[i].createdAt
                                      .toLocal()
                                      .toString()
                                      .substring(0, 16),
                                ),
                                trailing: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      list[i].total,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        decoration: list[i].isVoided
                                            ? TextDecoration.lineThrough
                                            : null,
                                      ),
                                    ),
                                    if (list[i].isPending)
                                      Text(
                                        _pendingLabel(list[i].status),
                                        style: TextStyle(
                                          color: list[i].status == 'pending'
                                              ? const Color(0xFF9A3A00)
                                              : BrandColors.error,
                                          fontSize: 12,
                                        ),
                                      ),
                                    if (list[i].isVoided)
                                      const Text(
                                        'Annulée',
                                        style: TextStyle(
                                          color: BrandColors.error,
                                          fontSize: 12,
                                        ),
                                      ),
                                  ],
                                ),
                                onTap: () =>
                                    context.push('/sales/${list[i].id}'),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}

/// Reçu d'une vente (instantané enregistré) et annulation contrôlée.
class ReceiptPage extends ConsumerWidget {
  const ReceiptPage({required this.saleId, super.key});

  final String saleId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final receipt = ref.watch(receiptProvider(saleId));
    final canVoid = profileOf(ref)?.can('sales.cancel') ?? false;
    final canRefund = profileOf(ref)?.can('sales.refund') ?? false;
    return AppShell(
      title: 'Reçu',
      showBack: true,
      child: receipt.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text(errorText(e))),
        data: (r) => Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(
              padding: const EdgeInsets.all(AppSpacing.md),
              children: [
                Card(
                  color: Colors.white,
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          r.businessName,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        Text(r.branchName, textAlign: TextAlign.center),
                        Text(
                          '${r.number} · ${r.createdAt.toLocal().toString().substring(0, 16)}',
                          textAlign: TextAlign.center,
                        ),
                        Text(
                          'Caissier : ${r.cashierName}',
                          textAlign: TextAlign.center,
                        ),
                        if (r.isLocal) _SyncBanner(receipt: r),
                        if (r.isVoided)
                          Padding(
                            padding: const EdgeInsets.only(top: AppSpacing.sm),
                            child: Text(
                              'VENTE ANNULÉE — ${r.voidReason ?? ''}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        const Divider(),
                        for (final l in r.lines)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(l.name),
                            subtitle: Text(l.detail(showPrice)),
                            trailing: Text(showAmount(l.lineTotal)),
                          ),
                        const Divider(),
                        _line('Sous-total', showAmount(r.subtotal)),
                        _line('Remises', showAmount(r.discountTotal)),
                        _line('Taxes', showAmount(r.taxTotal)),
                        _line(
                          'Total ${r.currency}',
                          showAmount(r.total),
                          bold: true,
                        ),
                        const Divider(),
                        for (final p in r.payments)
                          _line(p.name, showAmount(p.amount)),
                        _line('Monnaie rendue', showAmount(r.changeGiven)),
                        if (r.hasCredit) ...[
                          _line(
                            'À crédit',
                            showAmount(r.creditAmount),
                            bold: true,
                          ),
                          if (r.customerName != null)
                            _line('Client', r.customerName!),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                FilledButton.icon(
                  onPressed: () => _print(context, r),
                  icon: const Icon(Icons.print_outlined),
                  label: const Text('Imprimer le reçu'),
                ),
                const SizedBox(height: AppSpacing.sm),
                if (canRefund && !r.isVoided && !r.isLocal)
                  OutlinedButton.icon(
                    onPressed: () => _return(context, ref, r),
                    icon: const Icon(Icons.assignment_return_outlined),
                    label: const Text('Retour / remboursement'),
                  ),
                const SizedBox(height: AppSpacing.sm),
                if (canVoid && !r.isVoided && !r.hasReturns && !r.isLocal)
                  OutlinedButton.icon(
                    onPressed: () => _void(context, ref, r.id),
                    icon: const Icon(Icons.cancel_outlined),
                    label: const Text('Annuler la vente'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _line(String a, String b, {bool bold = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(a),
        Text(b, style: TextStyle(fontWeight: bold ? FontWeight.bold : null)),
      ],
    ),
  );

  /// Retour partiel ou total : quantités par ligne, mode de remboursement, motif.
  Future<void> _return(BuildContext context, WidgetRef ref, Receipt r) async {
    final methods = await ref.read(paymentMethodsProvider.future);
    if (!context.mounted) return;
    final qty = {
      for (final l in r.lines)
        if (l.id != null) l.id!: TextEditingController(),
    };
    final reason = TextEditingController();
    var methodId = methods.first.id;
    final key = newIdempotencyKey();
    final done = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('Retour / remboursement'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final l in r.lines)
                    if (l.id != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                        child: TextField(
                          controller: qty[l.id!],
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: '${l.name} (vendu : ${l.quantity})',
                            hintText: 'Quantité retournée',
                          ),
                        ),
                      ),
                  DropdownButtonFormField<String>(
                    initialValue: methodId,
                    decoration: const InputDecoration(
                      labelText: 'Remboursé par',
                    ),
                    items: [
                      for (final m in methods)
                        DropdownMenuItem(value: m.id, child: Text(m.name)),
                    ],
                    onChanged: (v) => setState(() => methodId = v ?? methodId),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  TextField(
                    controller: reason,
                    decoration: const InputDecoration(
                      labelText: 'Motif (obligatoire)',
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Retour'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Rembourser'),
            ),
          ],
        ),
      ),
    );
    if (done != true || !context.mounted) return;
    final lines = [
      for (final e in qty.entries)
        if (e.value.text.trim().isNotEmpty &&
            parseInput(e.value.text, maxDecimals: 3) != null)
          (
            saleLineId: e.key,
            quantity: parseInput(e.value.text, maxDecimals: 3)!,
          ),
    ];
    final messenger = ScaffoldMessenger.of(context);
    if (lines.isEmpty || reason.text.trim().length < 3) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Indiquez une quantité et un motif (3 caractères).'),
        ),
      );
      return;
    }
    try {
      await ref
          .read(salesRepositoryProvider)
          .createReturn(
            saleId: r.id, // identifiant serveur du reçu (la route peut porter un identifiant local)
            idempotencyKey: key,
            reason: reason.text.trim(),
            refundMethodId: methodId,
            lines: lines,
          );
      ref.invalidate(receiptProvider(saleId));
      ref.invalidate(salesHistoryProvider);
      ref.invalidate(cashReportProvider);
      messenger.showSnackBar(
        const SnackBar(content: Text('Retour enregistré.')),
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(errorText(e))));
    }
  }

  /// Ouvre la boîte d'impression du système (ou l'enregistrement PDF sur le Web).
  /// Le ticket est produit localement : aucune connexion n'est nécessaire.
  Future<void> _print(BuildContext context, Receipt r) async {
    try {
      await Printing.layoutPdf(
        name: 'Reçu ${r.number}',
        onLayout: (_) => buildReceiptPdf(r),
      );
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Impression impossible sur cet appareil.'),
          ),
        );
      }
    }
  }

  Future<void> _void(BuildContext context, WidgetRef ref, String realId) async {
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Annuler la vente'),
        content: TextField(
          controller: reason,
          decoration: const InputDecoration(labelText: 'Motif (obligatoire)'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Retour'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("Confirmer l'annulation"),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      await ref
          .read(salesRepositoryProvider)
          .voidSale(realId, reason.text.trim());
      ref.invalidate(receiptProvider(saleId));
      ref.invalidate(salesHistoryProvider);
      ref.invalidate(cashReportProvider);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(errorText(e))));
      }
    }
  }
}

String _pendingLabel(String status) => switch (status) {
  'needs_review' => 'À vérifier',
  'failed' => 'Échec',
  _ => 'En attente de synchronisation',
};

/// Bandeau d'état d'une vente enregistrée localement et pas encore confirmée.
class _SyncBanner extends StatelessWidget {
  const _SyncBanner({required this.receipt});

  final Receipt receipt;

  @override
  Widget build(BuildContext context) {
    final (text, color) = switch (receipt.syncState) {
      'needs_review' => (
        'À vérifier : le serveur n\'a pas pu enregistrer cette vente '
            '(${receipt.syncMessage ?? 'conflit'}). Elle est conservée.',
        BrandColors.error,
      ),
      'failed' => (
        'Échec de synchronisation (${receipt.syncMessage ?? 'erreur'}). '
            'La vente est conservée sur cet appareil.',
        BrandColors.error,
      ),
      _ => (
        'En attente de synchronisation — numéro provisoire, '
            'le numéro officiel sera attribué par le serveur.',
        BrandColors.orange,
      ),
    };
    return Container(
      margin: const EdgeInsets.only(top: AppSpacing.sm),
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color),
      ),
      child: Text(text, textAlign: TextAlign.center),
    );
  }
}
