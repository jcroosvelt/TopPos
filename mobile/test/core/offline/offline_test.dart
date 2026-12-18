import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_io.dart';
import 'package:toppos/core/network/api_client.dart';
import 'package:toppos/core/offline/local_db.dart';
import 'package:toppos/core/offline/local_db_provider.dart';
import 'package:toppos/core/offline/outbox.dart';
import 'package:toppos/core/offline/sync_service.dart';
import 'package:toppos/features/offline/data/local_sales.dart';
import 'package:toppos/features/sales/domain/sales_models.dart';

import '../../support/fake_api.dart';
import '../../support/fake_sync_server.dart';

const id1 = SyncIdentity(tenantId: 't1', userId: 'u1', branchId: 'br1');

const line = CartLine(
  variantId: 'v1',
  name: 'Savon',
  unitPrice: '10.5000',
  taxRate: '10.0000',
  quantity: '1',
  allowDecimal: false,
);

class Env {
  Env(this.local, this.server) {
    outbox = OutboxRepository(local);
    sales = LocalSales(local, outbox);
    api = ApiClient(
      client: FakeApi((r, i) => server.handle(r)).client,
      baseUrl: 'http://x/api/v1',
    );
    sync = SyncService(api: api, local: local, outbox: outbox);
  }

  final LocalDb local;
  final FakeSyncServer server;
  late final OutboxRepository outbox;
  late final LocalSales sales;
  late final ApiClient api;
  late final SyncService sync;

  Future<Receipt> sell(String key, {String qty = '1', String paid = '11.55'}) =>
      sales.create(
        opId: key,
        identity: id1,
        cashierName: 'Jean',
        branchId: 'br1',
        lines: [line.copyWith(quantity: qty)],
        payments: [(methodId: 'pm1', amount: paid)],
        methodNames: {'pm1': 'Espèces'},
      );
}

Future<Env> newEnv({FakeSyncServer? server}) async =>
    Env(await openMemoryDb(), server ?? FakeSyncServer());

const k1 = 'op-0000000000000001';
const k2 = 'op-0000000000000002';

void main() {
  test('vente hors ligne : écrite localement avant tout réseau, stock indicatif ajusté', () async {
    final e = await newEnv();
    e.server.online = false;
    await e.sync.pull(id1); // échoue sans rien casser
    await LocalDb.balances.record('v1').put(e.local.db, {'quantity': '5.000'});

    final r = await e.sell(k1);
    expect(r.isLocal, isTrue);
    expect(r.syncState, 'pending');
    expect(r.number, startsWith('LOCAL-'));
    expect(r.total, '11.55');
    expect((await e.outbox.counts()).pending, 1);
    expect((await e.local.balanceMap())['v1'], '4.000');
    expect(e.server.pushCount, 0); // aucun appel réseau n'a été nécessaire
  });

  test('double appui / reprise : même identifiant = une seule vente, un seul décrément', () async {
    final e = await newEnv();
    await LocalDb.balances.record('v1').put(e.local.db, {'quantity': '5.000'});
    final a = await e.sell(k1);
    final b = await e.sell(k1);
    expect(b.number, a.number);
    expect((await e.outbox.all()), hasLength(1));
    expect((await e.local.balanceMap())['v1'], '4.000');
  });

  test(
    'retour du réseau : envoi, numéro officiel du serveur, opération confirmée',
    () async {
      final e = await newEnv();
      e.server.online = false;
      await e.sell(k1);
      final off = await e.sync.push(id1);
      expect(off.offline, isTrue);
      var op = (await e.outbox.get(k1))!;
      expect(op.status, OpStatus.pending); // intacte, rien de perdu
      expect(op.lastCode, 'offline');

      e.server.online = true;
      final on = await e.sync.push(id1);
      expect(on.synced, 1);
      op = (await e.outbox.get(k1))!;
      expect(op.status, OpStatus.synced);
      expect(op.number, 'V-PRI-000001');
      expect(op.saleId, 's1');
      expect((await e.outbox.counts()).total, 0);
    },
  );

  test(
    'réponse perdue après acceptation : le renvoi ne crée pas de doublon',
    () async {
      final e = await newEnv();
      await e.sell(k1);
      e.server.loseNextPushResponse = true;
      final lost = await e.sync.push(id1);
      expect(lost.offline, isTrue);
      expect(e.server.salesCreated, 1); // le serveur a bien enregistré
      expect((await e.outbox.get(k1))!.status, OpStatus.pending);

      final again = await e.sync.push(id1);
      expect(again.synced, 1);
      expect(e.server.salesCreated, 1); // toujours une seule vente
      expect((await e.outbox.get(k1))!.number, 'V-PRI-000001');
    },
  );

  test(
    'requête répétée : un deuxième envoi après confirmation ne renvoie rien',
    () async {
      final e = await newEnv();
      await e.sell(k1);
      await e.sync.push(id1);
      final n = e.server.pushCount;
      final again = await e.sync.push(id1);
      expect(again.sent, 0);
      expect(e.server.pushCount, n);
    },
  );

  test('succès partiel : chaque opération garde son propre état, rien n\'est supprimé', () async {
    final e = await newEnv();
    await e.sell(k1);
    await e.sell(k2);
    e.server.forced[k2] = {
      'status': 'needs_review',
      'code': 'insufficient_stock',
      'message': 'Stock insuffisant.',
    };
    final r = await e.sync.push(id1);
    expect((r.synced, r.needsReview), (1, 1));
    expect((await e.outbox.get(k1))!.status, OpStatus.synced);
    final bad = (await e.outbox.get(k2))!;
    expect(bad.status, OpStatus.needsReview);
    expect(bad.lastCode, 'insufficient_stock');
    final c = await e.outbox.counts();
    expect((c.pending, c.needsReview, c.hasProblem), (0, 1, true));
    // Aucun renvoi automatique d'une opération « à vérifier ».
    expect((await e.sync.push(id1)).sent, 0);
  });

  test('deux appareils hors ligne vendent le même article : le conflit est visible puis rejouable', () async {
    final server = FakeSyncServer()..stock['v1'] = '1.000';
    final a = await newEnv(server: server);
    final b = await newEnv(server: server);
    await a.sell(k1);
    await b.sell(k2);
    await a.sync.push(id1);
    server.forced[k2] = {
      'status': 'needs_review',
      'code': 'insufficient_stock',
      'message': 'Stock insuffisant.',
    };
    await b.sync.push(id1);
    final op = (await b.outbox.get(k2))!;
    expect(op.status, OpStatus.needsReview);
    // Un responsable réapprovisionne ; le caissier relance explicitement.
    server.forced.remove(k2);
    await b.outbox.retry(k2);
    expect((await b.outbox.get(k2))!.status, OpStatus.pending);
    expect((await b.sync.push(id1)).synced, 1);
    expect(server.salesCreated, 2);
  });

  test('envoi par lots de 50 au plus ; reprise de ce qui reste', () async {
    final e = await newEnv();
    for (var i = 0; i < 120; i++) {
      await e.sell('op-${i.toString().padLeft(16, '0')}');
    }
    final r = await e.sync.push(id1);
    expect(r.synced, 120);
    final sizes = [
      for (final b in e.server.pushedBodies) (b['operations'] as List).length,
    ];
    expect(sizes, [50, 50, 20]);
  });

  test('appareil révoqué / droit retiré : les ventes restent en file, jamais supprimées', () async {
    final e = await newEnv();
    await e.sell(k1);
    e.server.rejectPushWith = 403;
    final r = await e.sync.push(id1);
    expect(r.error, 'device_revoked');
    expect(r.offline, isFalse);
    final op = (await e.outbox.get(k1))!;
    expect(op.status, OpStatus.pending);
    expect(op.lastCode, 'device_revoked');
    expect(await e.outbox.all(), hasLength(1));
  });

  test('réponse du serveur illisible : tout reste en attente', () async {
    final e = await newEnv();
    await e.sell(k1);
    final api = ApiClient(
      client: FakeApi((r, i) => jsonResponse(200, {'results': 'oops'})).client,
      baseUrl: 'http://x/api/v1',
    );
    final s = SyncService(api: api, local: e.local, outbox: e.outbox);
    final r = await s.push(id1);
    expect(r.error, 'invalid_response');
    expect((await e.outbox.get(k1))!.status, OpStatus.pending);
  });

  test('un autre utilisateur ou une autre entreprise n\'envoie jamais les ventes d\'autrui', () async {
    final e = await newEnv();
    await e.sell(k1);
    const other = SyncIdentity(tenantId: 't2', userId: 'u9');
    expect((await e.sync.push(other)).sent, 0);
    const sameTenantOtherUser = SyncIdentity(tenantId: 't1', userId: 'u2');
    expect((await e.sync.push(sameTenantOtherUser)).sent, 0);
    expect((await e.outbox.get(k1))!.status, OpStatus.pending);
    expect((await e.sync.push(id1)).synced, 1);
  });

  test('redémarrage de l\'appareil : la file survit, une opération « en cours » est reprise', () async {
    final dir = await Directory.systemTemp.createTemp('toppos_offline_');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/db.sembast';
    var local = LocalDb(await databaseFactoryIo.openDatabase(path));
    var e = Env(local, FakeSyncServer());
    await e.sell(k1);
    // Arrêt brutal pendant l'envoi : l'opération est restée « en cours ».
    final op = (await e.outbox.get(k1))!..status = OpStatus.inProgress;
    await e.outbox.save(op);
    await local.close();

    local = LocalDb(await databaseFactoryIo.openDatabase(path));
    e = Env(local, FakeSyncServer());
    expect((await e.outbox.get(k1))!.status, OpStatus.inProgress);
    expect(await e.outbox.resetInProgress(), 1);
    expect((await e.sales.receipt(k1))!.number, startsWith('LOCAL-'));
    expect((await e.sync.push(id1)).synced, 1);
    await local.close();
  });

  test('mise à jour de l\'application : une opération d\'une ancienne version reste lisible', () async {
    final e = await newEnv();
    // Enregistrement tel qu'écrit par une version antérieure (champs optionnels absents).
    await LocalDb.outbox.record(k1).put(e.local.db, {
      'id': k1,
      'type': 'sale.create',
      'createdAt': '2026-12-01T10:00:00.000Z',
      'payload': {
        'lines': [
          {'variantId': 'v1', 'quantity': '1'},
        ],
        'payments': [
          {'methodId': 'pm1', 'amount': '11.55'},
        ],
      },
      'tenantId': 't1',
      'userId': 'u1',
      'status': 'pending',
    });
    expect((await e.sync.push(id1)).synced, 1);
    final sent = e.server.pushedBodies.single['operations'] as List;
    expect((sent.single as Map)['schemaVersion'], 1);
  });

  test(
    'conservation : seules les opérations confirmées et anciennes sont purgées',
    () async {
      final e = await newEnv();
      await e.sell(k1);
      await e.sell(k2);
      e.server.forced[k2] = {'status': 'failed', 'code': 'invalid_payload'};
      await e.sync.push(id1);
      final far = DateTime.now().toUtc().add(const Duration(days: 30));
      expect(await e.outbox.pruneSynced(now: far), 1);
      expect(await e.outbox.get(k1), isNull);
      expect((await e.outbox.get(k2))!.status, OpStatus.failed); // conservée
    },
  );

  group('téléchargement', () {
    test('premier téléchargement : catalogue, moyens de paiement, soldes, entreprise', () async {
      final e = await newEnv();
      final r = await e.sync.pull(id1);
      expect(r.ok, isTrue);
      expect(r.pulledProducts, 1);
      expect(await e.local.productRows(), hasLength(1));
      expect((await e.local.paymentMethodRows()).single['code'], 'cash');
      expect((await e.local.balanceMap())['v1'], '5.000');
      expect(
        (await e.local.getMeta<Map<String, Object?>>('business'))!['currency'],
        'HTG',
      );
      // Aucun prix d'achat n'est jamais stocké sur l'appareil de vente.
      expect(
        e.local.productRows().then((r) => r.toString()),
        completion(isNot(contains('costPrice'))),
      );
    });

    test('les ventes encore locales restent déduites des soldes après un téléchargement', () async {
      final e = await newEnv();
      await e.sync.pull(id1);
      e.server.online = false;
      await e.sell(k1, qty: '2', paid: '23.10');
      expect((await e.local.balanceMap())['v1'], '3.000');
      e.server.online = true;
      await e.sync.pull(id1); // le serveur dit encore 5, mais 2 sont en file
      expect((await e.local.balanceMap())['v1'], '3.000');
    });

    test(
      'serveur restauré d\'une sauvegarde : rechargement complet du catalogue',
      () async {
        final e = await newEnv();
        await e.sync.pull(id1);
        expect(await e.local.getMeta<String>('cursor'), isNotNull);
        // Le serveur « revient en arrière » (sauvegarde restaurée) avec un autre catalogue.
        e.server
          ..serverTime = DateTime.utc(2026, 12, 18, 8)
          ..products = [FakeSyncServer.savon(id: 'p9', v: 'v9')];
        final r = await e.sync.pull(id1);
        expect(r.ok, isTrue);
        final ids = [for (final p in await e.local.productRows()) p['id']];
        expect(ids, ['p9']); // l'ancien cache n'a pas survécu
      },
    );

    test(
      'erreur serveur ou réponse invalide : le curseur n\'avance pas',
      () async {
        final e = await newEnv();
        await e.sync.pull(id1);
        final before = await e.local.getMeta<String>('cursor');
        final api = ApiClient(
          client: FakeApi((r, i) => jsonResponse(200, {'oops': 1})).client,
          baseUrl: 'http://x/api/v1',
        );
        final s = SyncService(api: api, local: e.local, outbox: e.outbox);
        expect((await s.pull(id1)).error, 'invalid_response');
        expect(await e.local.getMeta<String>('cursor'), before);
      },
    );
  });
}
