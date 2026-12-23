import 'package:sembast/sembast.dart';

import '../../../core/offline/local_db.dart';
import '../../../core/offline/outbox.dart';
import '../../../core/offline/sync_service.dart';
import '../../sales/domain/money.dart';
import '../../sales/domain/sales_models.dart';
import '../../sectors/domain/sector_pricing.dart';

typedef PaymentInput = ({String methodId, String amount});

/// Vente « local d'abord » : écrite d'un seul bloc (opération + reçu + stock
/// indicatif) dans la base locale, avant tout appel réseau.
class LocalSales {
  LocalSales(this._local, this._outbox);

  final LocalDb _local;
  final OutboxRepository _outbox;

  static String receiptKey(String opId) => 'local-$opId';
  static bool isLocalId(String id) => id.startsWith('local-');
  static String opIdOf(String receiptId) => receiptId.substring(6);

  /// [opId] = clé d'idempotence stable de la vente. Rappeler avec le même [opId]
  /// (double appui, reprise après plantage) ne crée jamais de seconde vente.
  Future<Receipt> create({
    required String opId,
    required SyncIdentity identity,
    required String cashierName,
    required String? branchId,
    required List<CartLine> lines,
    required List<PaymentInput> payments,
    required Map<String, String> methodNames,
    String? customerId,
    String? customerName,
    bool onCredit = false,
    DateTime? now,
  }) async {
    final existing = await LocalDb.receipts.record(opId).get(_local.db);
    if (existing != null) return _toReceipt(existing, await _outbox.get(opId));

    final subtotal = lines.fold<int>(0, (a, l) => a + l.grossCents);
    final discount = lines.fold<int>(0, (a, l) => a + l.discountCents);
    final tax = lines.fold<int>(0, (a, l) => a + l.taxCentsValue);
    final total = subtotal - discount + tax;
    final paid = [for (final p in payments) parseScaled(p.amount, 2) ?? 0];
    final tendered = paid.fold<int>(0, (a, c) => a + c);
    if (lines.isEmpty) throw ArgumentError('Vente vide.');
    if (tendered < total && (!onCredit || customerId == null)) {
      throw ArgumentError(
        'Montant insuffisant (ou client manquant pour le crédit).',
      );
    }
    final credit = tendered < total ? total - tendered : 0;
    final change = tendered > total ? tendered - total : 0;
    final createdAt = (now ?? DateTime.now()).toUtc();
    final business =
        (await _local.getMeta<Map<String, Object?>>('business')) ??
        const <String, Object?>{};
    final branch =
        (await _local.getMeta<Map<String, Object?>>('branch')) ??
        const <String, Object?>{};

    final op = OutboxOp(
      id: opId,
      type: 'sale.create',
      createdAt: createdAt,
      tenantId: identity.tenantId,
      userId: identity.userId,
      branchId: branchId,
      total: formatCents(total),
      payload: {
        'lines': [
          for (final l in lines)
            {
              'variantId': l.variantId,
              'quantity': l.quantity,
              if (l.wholesale) 'priceTier': 'wholesale',
              if (l.discountPercent != null)
                'discountPercent': l.discountPercent,
              if (l.unit != null) 'saleUnitId': l.unit!.id,
              if (l.cut != null) 'cut': l.cut!.toJson(),
            },
        ],
        'payments': [
          for (final p in payments)
            {'methodId': p.methodId, 'amount': p.amount},
        ],
        'customerId': ?customerId,
        if (onCredit) 'onCredit': true,
      },
    );
    final number = 'LOCAL-${opId.substring(0, 6).toUpperCase()}';
    final receipt = <String, Object?>{
      'id': receiptKey(opId),
      'number': number,
      'status': 'completed',
      'createdAt': createdAt.toIso8601String(),
      'business': {'name': business['name'] ?? 'TopPos'},
      'branch': {'name': branch['name'] ?? ''},
      'cashier': {'name': cashierName},
      'currency': business['currency'] ?? '',
      'subtotal': formatCents(subtotal),
      'discountTotal': formatCents(discount),
      'taxTotal': formatCents(tax),
      'total': formatCents(total),
      'tendered': formatCents(tendered),
      'changeGiven': formatCents(change),
      'creditAmount': formatCents(credit),
      if (customerName != null) 'customer': {'name': customerName},
      'returns': <Object?>[],
      'lines': [
        for (final l in lines)
          {
            'productName': l.name,
            'variantName': null,
            'quantity': l.quantity,
            'unitPrice': l.effectivePrice,
            'lineTotal': formatCents(l.totalCents),
            if (l.unit != null)
              'saleUnit': {
                'name': l.unit!.name,
                'quantity': formatMilli(l.countMilli),
                'price': l.packPrice,
              },
            if (l.cut != null) 'dimensions': cutLabel(l.cut!),
          },
      ],
      'payments': [
        for (var i = 0; i < payments.length; i++)
          {
            'methodName': methodNames[payments[i].methodId] ?? 'Paiement',
            'amount': formatCents(paid[i]),
          },
      ],
    };
    await _local.db.transaction((t) async {
      await _outbox.enqueue(op, t);
      await LocalDb.receipts.record(opId).put(t, receipt);
      await adjustBalances(_local, t, op.payload, sign: -1);
    });
    return _toReceipt(receipt, op);
  }

  /// Reçu local d'une vente, avec son état de synchronisation courant.
  Future<Receipt?> receipt(String opId) async {
    final j = await LocalDb.receipts.record(opId).get(_local.db);
    return j == null ? null : _toReceipt(j, await _outbox.get(opId));
  }

  /// Ventes locales pas encore confirmées (pour l'historique).
  Future<List<SaleSummary>> unsynced() async {
    final out = <SaleSummary>[];
    for (final op in await _outbox.all()) {
      if (op.status == OpStatus.synced || op.type != 'sale.create') continue;
      out.add(
        SaleSummary(
          id: receiptKey(op.id),
          number: 'LOCAL-${op.id.substring(0, 6).toUpperCase()}',
          status: _stateOf(op) ?? 'pending',
          total: op.total ?? '',
          createdAt: op.createdAt,
        ),
      );
    }
    return out;
  }

  static String? _stateOf(OutboxOp? op) {
    if (op == null) return 'pending';
    return switch (op.status) {
      OpStatus.pending || OpStatus.inProgress => 'pending',
      OpStatus.needsReview => 'needs_review',
      OpStatus.failed => 'failed',
      OpStatus.synced => null,
    };
  }

  Receipt _toReceipt(JsonMap j, OutboxOp? op) => Receipt.fromJson({
    ...j,
    'syncState': _stateOf(op) ?? 'pending',
    'syncMessage': op?.lastError,
  });
}
