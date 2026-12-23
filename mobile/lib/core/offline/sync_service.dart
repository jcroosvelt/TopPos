import 'package:sembast/sembast.dart';

import '../network/api_client.dart';
import 'local_db.dart';
import 'outbox.dart';

/// Identité authentifiée pour laquelle on synchronise. Les opérations d'un autre
/// utilisateur / d'une autre entreprise restent en file, intactes.
class SyncIdentity {
  const SyncIdentity({
    required this.tenantId,
    required this.userId,
    this.branchId,
  });

  final String tenantId;
  final String userId;
  final String? branchId;
}

class SyncReport {
  const SyncReport({
    this.sent = 0,
    this.synced = 0,
    this.failed = 0,
    this.needsReview = 0,
    this.retry = 0,
    this.pulledProducts = 0,
    this.offline = false,
    this.error,
  });

  final int sent;
  final int synced;
  final int failed;
  final int needsReview;
  final int retry;
  final int pulledProducts;

  /// Aucune réponse du serveur : on reste hors ligne, rien n'est perdu.
  final bool offline;
  final String? error;

  bool get ok => !offline && error == null;
}

/// Protocole de synchronisation (voir docs/SYNC_PROTOCOL.md) : envoi des
/// opérations par lots, puis téléchargement incrémental du catalogue.
class SyncService {
  SyncService({
    required this.api,
    required this.local,
    required this.outbox,
    this.batchSize = 50,
    this.maxPullPages = 20,
    this.pullPageSize = 200,
  });

  final ApiClient api;
  final LocalDb local;
  final OutboxRepository outbox;
  final int batchSize;
  final int maxPullPages;
  final int pullPageSize;

  /// Envoi puis réception. N'élève jamais d'exception : le résultat dit tout.
  Future<SyncReport> run(SyncIdentity id) async {
    final pushed = await push(id);
    if (pushed.offline || pushed.error != null) return pushed;
    final pulled = await pull(id);
    return SyncReport(
      sent: pushed.sent,
      synced: pushed.synced,
      failed: pushed.failed,
      needsReview: pushed.needsReview,
      retry: pushed.retry,
      pulledProducts: pulled.pulledProducts,
      offline: pulled.offline,
      error: pulled.error,
    );
  }

  Future<SyncReport> push(SyncIdentity id) async {
    var sent = 0, synced = 0, failed = 0, review = 0, retry = 0;
    final attempted = <String>{};
    while (true) {
      final batch = await outbox.pendingFor(
        tenantId: id.tenantId,
        userId: id.userId,
        exclude: attempted,
        limit: batchSize,
      );
      if (batch.isEmpty) break;
      attempted.addAll(batch.map((o) => o.id));
      for (final op in batch) {
        op
          ..status = OpStatus.inProgress
          ..attempts += 1;
        await outbox.save(op);
      }
      Map<String, dynamic>? res;
      try {
        res = await api.send(
          'POST',
          '/sync/push',
          body: {
            'operations': [for (final o in batch) o.toWire()],
          },
        );
      } on ApiException catch (e) {
        // Rien n'a été confirmé : les opérations repartent en attente, intactes.
        for (final op in batch) {
          op
            ..status = OpStatus.pending
            ..lastCode = e.isNetwork ? 'offline' : e.code
            ..lastError = e.message;
          await outbox.save(op);
        }
        return SyncReport(
          sent: sent,
          synced: synced,
          failed: failed,
          needsReview: review,
          retry: retry,
          offline: e.isNetwork,
          error: e.isNetwork ? null : e.code,
        );
      }
      sent += batch.length;
      final Map<String, Map<String, dynamic>> byId;
      try {
        byId = {
          for (final r in (res?['results'] as List<dynamic>? ?? const []))
            (r as Map<String, dynamic>)['id'] as String: r,
        };
      } on Error catch (_) {
        // Réponse illisible : rien n'est confirmé, on garde tout en attente.
        for (final op in batch) {
          op
            ..status = OpStatus.pending
            ..lastCode = 'invalid_response'
            ..lastError = 'Réponse du serveur illisible.';
          await outbox.save(op);
        }
        return SyncReport(
          sent: sent,
          synced: synced,
          failed: failed,
          needsReview: review,
          retry: retry + batch.length,
          error: 'invalid_response',
        );
      }
      for (final op in batch) {
        final r = byId[op.id];
        final status = r?['status'] as String? ?? 'retry';
        switch (status) {
          case 'synced':
            op
              ..status = OpStatus.synced
              ..saleId = r!['saleId'] as String?
              ..number = r['number'] as String?
              ..total = r['total'] as String?
              ..syncedAt = DateTime.now().toUtc()
              ..lastCode = null
              ..lastError = null;
            synced++;
          case 'needs_review':
            op
              ..status = OpStatus.needsReview
              ..lastCode = r!['code'] as String?
              ..lastError = r['message'] as String?;
            review++;
          case 'failed':
            op
              ..status = OpStatus.failed
              ..lastCode = r!['code'] as String?
              ..lastError = r['message'] as String?;
            failed++;
          default: // 'retry' ou résultat absent : on garde et on réessaiera
            op
              ..status = OpStatus.pending
              ..lastCode = r?['code'] as String? ?? 'no_result'
              ..lastError = r?['message'] as String?;
            retry++;
        }
        await outbox.save(op);
      }
    }
    return SyncReport(
      sent: sent,
      synced: synced,
      failed: failed,
      needsReview: review,
      retry: retry,
    );
  }

  /// Téléchargement incrémental. Le curseur n'avance qu'après écriture complète de la page.
  Future<SyncReport> pull(SyncIdentity id) async {
    var products = 0;
    var restarted = false;
    try {
      for (var page = 0; page < maxPullPages; page++) {
        final cursor = await local.getMeta<String>('cursor');
        final q = StringBuffer('/sync/pull?limit=$pullPageSize');
        if (cursor != null) {
          q.write('&cursor=${Uri.encodeQueryComponent(cursor)}');
        }
        if (id.branchId != null) q.write('&branchId=${id.branchId}');
        final j = (await api.send('GET', q.toString()))!;
        final list = (j['products'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
        // Horloge du serveur en retard sur la précédente synchronisation : le serveur a été
        // restauré d'une sauvegarde. Le curseur n'est plus fiable → rechargement complet.
        final prev = await local.getMeta<String>('serverTime');
        final now = DateTime.parse(j['serverTime'] as String);
        if (!restarted &&
            cursor != null &&
            prev != null &&
            now.isBefore(
              DateTime.parse(prev).subtract(const Duration(minutes: 1)),
            )) {
          restarted = true;
          await local.db.transaction((t) async {
            await LocalDb.products.delete(t);
            await local.setMeta('cursor', null, t);
            await local.setMeta('serverTime', null, t);
          });
          continue;
        }
        await local.db.transaction((t) async {
          for (final p in list) {
            await LocalDb.products.record(p['id'] as String).put(t, p);
          }
          await LocalDb.categories.delete(t);
          for (final c in (j['categories'] as List<dynamic>)) {
            final m = c as Map<String, dynamic>;
            await LocalDb.categories.record(m['id'] as String).put(t, m);
          }
          await LocalDb.paymentMethods.delete(t);
          for (final c in (j['paymentMethods'] as List<dynamic>)) {
            final m = c as Map<String, dynamic>;
            await LocalDb.paymentMethods.record(m['id'] as String).put(t, m);
          }
          final balances = j['balances'] as List<dynamic>?;
          if (balances != null) {
            await LocalDb.balances.delete(t);
            for (final b in balances) {
              final m = b as Map<String, dynamic>;
              await LocalDb.balances.record(m['variantId'] as String).put(t, {
                'quantity': m['quantity'],
              });
            }
          }
          await local.setMeta('business', j['business'], t);
          await local.setMeta('branch', j['branch'], t);
          await local.setMeta('sectors', j['sectors'], t);
          await local.setMeta('branchId', j['branchId'], t);
          await local.setMeta('serverTime', j['serverTime'], t);
          await local.setMeta('cursor', j['cursor'], t);
          await local.setMeta(
            'lastPullAt',
            DateTime.now().toUtc().toIso8601String(),
            t,
          );
        });
        products += list.length;
        if (j['balances'] != null) await reapplyUnsynced(id);
        if (j['hasMore'] != true) break;
      }
    } on ApiException catch (e) {
      return SyncReport(
        pulledProducts: products,
        offline: e.isNetwork,
        error: e.isNetwork ? null : e.code,
      );
    } on Exception catch (_) {
      return SyncReport(pulledProducts: products, error: 'invalid_response');
    } on Error catch (_) {
      // Réponse non conforme (champ absent / mauvais type) : on ignore la page, curseur inchangé.
      return SyncReport(pulledProducts: products, error: 'invalid_response');
    }
    return SyncReport(pulledProducts: products);
  }

  /// Les soldes du serveur ignorent les ventes encore locales : on les retire de
  /// nouveau pour que l'affichage hors ligne reste cohérent (indicatif).
  Future<void> reapplyUnsynced(SyncIdentity id) async {
    final ops = await outbox.all();
    await local.db.transaction((t) async {
      for (final op in ops) {
        if (op.status == OpStatus.synced ||
            op.tenantId != id.tenantId ||
            op.userId != id.userId) {
          continue;
        }
        await adjustBalances(local, t, op.payload, sign: -1);
      }
    });
  }
}

/// Ajuste le solde local (indicatif) des lignes d'une vente. `sign` -1 = sortie.
Future<void> adjustBalances(
  LocalDb local,
  DatabaseClient client,
  Map<String, dynamic> payload, {
  required int sign,
}) async {
  for (final l in (payload['lines'] as List<dynamic>)) {
    final line = l as Map<String, dynamic>;
    final variantId = line['variantId'] as String;
    final rec = LocalDb.balances.record(variantId);
    final cur = await rec.get(client);
    // Article sans suivi de stock ou inconnu de la succursale : rien à ajuster.
    if (cur == null) continue;
    final qty =
        _milli(cur['quantity']! as String) +
        sign * _milli(line['quantity']! as String);
    await rec.put(client, {'quantity': _fmtMilli(qty)});
  }
}

int _milli(String s) {
  final neg = s.startsWith('-');
  final m = RegExp(r'^-?(\d+)(?:\.(\d*))?$').firstMatch(s)!;
  final frac = (m.group(2) ?? '').padRight(3, '0').substring(0, 3);
  final v = int.parse(m.group(1)!) * 1000 + int.parse(frac);
  return neg ? -v : v;
}

String _fmtMilli(int v) {
  final neg = v < 0;
  final a = v.abs();
  final s = '${a ~/ 1000}.${(a % 1000).toString().padLeft(3, '0')}';
  return neg ? '-$s' : s;
}
