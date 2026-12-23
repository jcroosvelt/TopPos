import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:toppos/core/network/api_client.dart';
import 'package:toppos/core/offline/db_opener_io.dart';
import 'package:toppos/core/offline/local_db.dart';
import 'package:toppos/core/offline/local_db_provider.dart';
import 'package:toppos/core/offline/outbox.dart';
import 'package:toppos/core/offline/sync_service.dart';
import 'package:toppos/features/offline/data/local_sales.dart';
import 'package:toppos/features/sales/domain/sales_models.dart';

import '../../support/fake_api.dart';
import '../../support/fake_sync_server.dart';

const cashier = SyncIdentity(tenantId: 't1', userId: 'u1', branchId: 'br1');
const boss = SyncIdentity(tenantId: 't1', userId: 'u2', branchId: 'br1');

const _line = CartLine(
  variantId: 'v1',
  name: 'Savon',
  unitPrice: '10.5000',
  taxRate: '10.0000',
  quantity: '1',
  allowDecimal: false,
);

class Till {
  Till(this.local, FakeSyncServer server) : outbox = OutboxRepository(local) {
    sales = LocalSales(local, outbox);
    sync = SyncService(
      api: ApiClient(
        client: FakeApi((r, i) => server.handle(r)).client,
        baseUrl: 'http://x/api/v1',
      ),
      local: local,
      outbox: outbox,
    );
  }

  final LocalDb local;
  final OutboxRepository outbox;
  late final LocalSales sales;
  late final SyncService sync;

  Future<void> sell(String id, {DateTime? at, SyncIdentity who = cashier}) =>
      sales.create(
        opId: id,
        identity: who,
        cashierName: 'Jean',
        branchId: 'br1',
        lines: [_line],
        payments: [(methodId: 'pm1', amount: '11.55')],
        methodNames: const {'pm1': 'Espèces'},
        now: at,
      );

  Future<int> count(OpStatus s) async =>
      (await outbox.all()).where((o) => o.status == s).length;
}

String op(int n, [String till = 'a']) =>
    'op-$till-${n.toString().padLeft(12, '0')}';

void main() {
  test('serveur restauré : les ventes absentes de la sauvegarde repartent, sans doublon', () async {
    final server = FakeSyncServer();
    final t = Till(await openMemoryDb(), server);
    for (var i = 0; i < 5; i++) {
      await t.sell(op(i));
    }
    expect((await t.sync.run(cashier)).restored, isNull);
    expect(server.salesCreated, 5);

    server.restore({op(0), op(1), op(2)});
    final r = await t.sync.run(cashier);
    expect(r.ok, isTrue);
    expect(r.restored, 5);
    expect(server.accepted, hasLength(5));
    expect(server.salesCreated, 7); // 2 recréées, 3 reconnues
    expect(await t.count(OpStatus.synced), 5);
    // Une seule reprise : le cycle suivant ne renvoie rien.
    final pushes = server.pushCount;
    expect((await t.sync.run(cashier)).restored, isNull);
    expect(server.pushCount, pushes);
  });

  test('restauration sans changement d’époque : la dernière vente inconnue suffit à la détecter', () async {
    final server = FakeSyncServer();
    final t = Till(await openMemoryDb(), server);
    await t.sell(op(1));
    await t.sync.run(cashier);
    server.restore({}, newEpoch: false);
    expect((await t.sync.run(cashier)).restored, 1);
    expect(server.accepted.keys, [op(1)]);
  });

  test(
    'coupure pendant la reprise : rien n’est perdu, la suite reprend',
    () async {
      final server = FakeSyncServer();
      final t = Till(await openMemoryDb(), server);
      await t.sell(op(1));
      await t.sync.run(cashier);
      server.restore({});
      server.loseNextPushResponse = true;
      final r = await t.sync.run(cashier);
      expect(r.offline, isTrue);
      expect(r.restored, 1);
      expect(await t.count(OpStatus.pending), 1);
      expect((await t.sync.run(cashier)).ok, isTrue);
      expect(server.accepted, hasLength(1));
      expect(
        server.salesCreated,
        2,
      ); // la vente d'origine, puis une seule recréation
    },
  );

  test(
    'mise à jour depuis une version sans époque : aucune fausse alerte',
    () async {
      final server = FakeSyncServer();
      final t = Till(await openMemoryDb(), server);
      await t.sell(op(1));
      await t.sync.run(cashier);
      await t.local.removeMeta('dataEpoch');
      expect((await t.sync.run(cashier)).restored, isNull);
      expect(await t.local.getMeta<String>('dataEpoch'), 'epoque-1');
    },
  );

  test(
    'budget de temps du serveur : le reste du lot repart dans le même cycle',
    () async {
      final server = FakeSyncServer()..budget = 7;
      final t = Till(await openMemoryDb(), server);
      for (var i = 0; i < 30; i++) {
        await t.sell(op(i));
      }
      final r = await t.sync.push(cashier);
      expect([r.synced, r.retry], [30, 0]);
      // Serveur qui n'avance plus du tout : on n'insiste pas en boucle.
      server.budget = 0;
      await t.sell(op(99));
      expect((await t.sync.push(cashier)).retry, 1);
    },
  );

  test(
    'reprise par un responsable : l’auteur d’origine est transmis',
    () async {
      final server = FakeSyncServer();
      final t = Till(await openMemoryDb(), server);
      await t.sell(op(1));
      expect((await t.sync.push(boss)).sent, 0); // jamais automatique
      await t.outbox.takeOver(op(1), boss.userId);
      expect((await t.sync.push(cashier)).sent, 0);
      expect((await t.sync.push(boss)).synced, 1);
      final sent =
          (server.pushedBodies.last['operations'] as List).single as Map;
      expect(sent['originalUserId'], 'u1');
    },
  );

  test('coupure prolongée : 3 caisses, 7 jours, 3 000 ventes, base chiffrée, redémarrages', () async {
    final dir = await Directory.systemTemp.createTemp('toppos-endurance');
    addTearDown(() => dir.delete(recursive: true));
    final key = List<int>.generate(32, (i) => i);
    final server = FakeSyncServer()..stock['v1'] = '3000.000';
    Future<Till> start(String name) async => Till(
      LocalDb(await openEncryptedDatabase('${dir.path}/$name.db', key)),
      server,
    );

    final from = DateTime.utc(2026, 12, 1, 8);
    final watch = Stopwatch()..start();
    for (final name in ['a', 'b', 'c']) {
      for (var day = 0; day < 7; day++) {
        // Chaque matin l'application redémarre et relit son fichier.
        final t = await start(name);
        expect((await t.outbox.counts()).pending, (day * 1000 / 7).ceil());
        final first = (day * 1000 / 7).ceil();
        final last = ((day + 1) * 1000 / 7).ceil();
        for (var i = first; i < last; i++) {
          await t.sell(
            op(i, name),
            at: from.add(Duration(days: day, seconds: i)),
          );
        }
        await t.local.close();
      }
    }
    final selling = watch.elapsedMilliseconds / 3000;

    // Retour du réseau : une réponse perdue, une coupure, puis reprise après redémarrage.
    watch.reset();
    for (final name in ['a', 'b', 'c']) {
      var t = await start(name);
      server.loseNextPushResponse = true;
      expect((await t.sync.run(cashier)).offline, isTrue);
      await t.local.close();
      t = await start(name);
      await t.outbox.resetInProgress();
      expect((await t.sync.run(cashier)).ok, isTrue);
      expect(await t.count(OpStatus.synced), 1000);
      expect((await t.outbox.counts()).total, 0);
      await t.local.close();
    }
    expect(server.accepted, hasLength(3000));
    expect(server.salesCreated, 3000);
    expect(server.stock['v1'], '0.000');
    // Une vente reste instantanée et l'envoi de 3 000 ventes reste de l'ordre des secondes.
    printOnFailure('vente $selling ms, envoi ${watch.elapsedMilliseconds} ms');
    expect(selling, lessThan(50));
    expect(watch.elapsed, lessThan(const Duration(seconds: 30)));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
