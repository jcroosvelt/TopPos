import 'dart:convert';

import 'package:http/http.dart' as http;

import 'fake_api.dart';

/// Faux serveur de synchronisation : mêmes règles que `POST /sync/push` et
/// `GET /sync/pull` du backend (idempotence par identifiant d'opération, résultats
/// par opération, curseur), avec des commutateurs de panne pour les scénarios hors ligne.
class FakeSyncServer {
  FakeSyncServer({List<Map<String, dynamic>>? products}) {
    this.products = products ?? [savon()];
  }

  late List<Map<String, dynamic>> products;
  final Map<String, String> stock = {'v1': '5.000'};

  /// Réseau coupé : toute requête échoue sans réponse.
  bool online = true;

  /// Le serveur traite l'envoi mais la réponse est perdue (délai / coupure).
  bool loseNextPushResponse = false;

  /// Refus global du push (ex. appareil révoqué).
  int? rejectPushWith;
  String rejectCode = 'device_revoked';

  /// Résultat imposé pour une opération (ex. conflit de stock).
  final Map<String, Map<String, String>> forced = {};

  /// Opérations déjà acceptées : identifiant → résultat mémorisé.
  final Map<String, Map<String, dynamic>> accepted = {};
  final List<Map<String, dynamic>> pushedBodies = [];
  var salesCreated = 0;
  var serverTime = DateTime.utc(2026, 12, 18, 10);

  /// Change après une restauration de la base.
  var epoch = 'epoque-1';

  /// Le serveur ne traite que les premières opérations de chaque lot (budget de temps).
  int? budget;

  /// Restauration : on perd tout ce qui n'est pas dans la sauvegarde.
  void restore(Set<String> kept, {bool newEpoch = true}) {
    accepted.removeWhere((id, _) => !kept.contains(id));
    if (newEpoch) epoch = 'epoque-2';
  }

  static Map<String, dynamic> savon({String id = 'p1', String v = 'v1'}) => {
    'id': id,
    'name': 'Savon',
    'categoryId': null,
    'unit': {'id': 'u1', 'code': 'pce', 'allowDecimal': false},
    'trackStock': true,
    'taxRate': '10.0000',
    'isActive': true,
    'variants': [
      {
        'id': v,
        'name': null,
        'sku': 'SAV',
        'barcodes': [
          {'id': 'b1', 'code': '123'},
        ],
        'salePrice': '10.5000',
        'wholesalePrice': null,
        'promoPrice': null,
        'minStock': '0.000',
        'isActive': true,
      },
    ],
  };

  int get pushCount => pushedBodies.length;

  http.Response handle(http.Request r) {
    if (!online) throw http.ClientException('hors ligne');
    final path = r.url.path;
    if (path.endsWith('/sync/pull')) return _pull(r);
    if (path.endsWith('/sync/push')) return _push(r);
    return jsonResponse(404, errorJson(404, 'not_found'));
  }

  http.Response _pull(http.Request r) {
    return jsonResponse(200, {
      'products': products,
      'categories': <Object>[],
      'paymentMethods': [
        {
          'id': 'pm1',
          'code': 'cash',
          'name': 'Espèces',
          'kind': 'cash',
          'isActive': true,
        },
      ],
      'balances': [
        for (final e in stock.entries)
          {'variantId': e.key, 'quantity': e.value},
      ],
      'business': {'name': 'Acme', 'currency': 'HTG'},
      'branch': {'id': 'br1', 'name': 'Principale'},
      'branchId': 'br1',
      'dataEpoch': epoch,
      'lostOperations':
          r.url.queryParameters['lastOp'] != null &&
          !accepted.containsKey(r.url.queryParameters['lastOp']),
      'cursor': serverTime.toIso8601String(),
      'hasMore': false,
      'serverTime': serverTime.toIso8601String(),
    });
  }

  http.Response _push(http.Request r) {
    if (rejectPushWith != null) {
      return jsonResponse(
        rejectPushWith!,
        errorJson(rejectPushWith!, rejectCode),
      );
    }
    final body = jsonDecode(r.body) as Map<String, dynamic>;
    pushedBodies.add(body);
    final results = <Map<String, dynamic>>[];
    for (final op in body['operations'] as List<dynamic>) {
      final o = op as Map<String, dynamic>;
      final id = o['id'] as String;
      if (budget != null && results.length >= budget!) {
        results.add({'id': id, 'status': 'retry', 'code': 'time_budget'});
        continue;
      }
      if (accepted.containsKey(id)) {
        results.add({...accepted[id]!, 'replayed': true});
        continue;
      }
      final f = forced[id];
      if (f != null) {
        results.add({'id': id, ...f});
        continue;
      }
      salesCreated++;
      final res = {
        'id': id,
        'status': 'synced',
        'saleId': 's$salesCreated',
        'number': 'V-PRI-${salesCreated.toString().padLeft(6, '0')}',
        'total': '11.55',
      };
      accepted[id] = res;
      for (final l
          in (o['payload'] as Map<String, dynamic>)['lines'] as List<dynamic>) {
        final line = l as Map<String, dynamic>;
        final cur = double.parse(stock[line['variantId']] ?? '0');
        stock[line['variantId'] as String] =
            (cur - double.parse(line['quantity'] as String)).toStringAsFixed(3);
      }
      results.add(res);
    }
    if (loseNextPushResponse) {
      loseNextPushResponse = false;
      throw http.ClientException('réponse perdue');
    }
    return jsonResponse(200, {'results': results});
  }
}
