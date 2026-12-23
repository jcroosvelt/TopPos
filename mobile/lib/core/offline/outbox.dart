import 'package:sembast/sembast.dart';

import 'local_db.dart';

enum OpStatus {
  pending,
  inProgress,
  synced,
  failed,
  needsReview;

  static OpStatus parse(String s) => OpStatus.values.firstWhere(
    (e) => e.name == s,
    orElse: () => OpStatus.pending,
  );
}

/// Opération à envoyer au serveur. `id` naît à la création de la vente (pas à
/// chaque essai) : c'est la clé d'idempotence côté serveur.
class OutboxOp {
  OutboxOp({
    required this.id,
    required this.type,
    required this.createdAt,
    required this.payload,
    required this.tenantId,
    required this.userId,
    this.branchId,
    this.schemaVersion = 1,
    this.status = OpStatus.pending,
    this.attempts = 0,
    this.lastCode,
    this.lastError,
    this.saleId,
    this.number,
    this.total,
    this.syncedAt,
    this.takenOverBy,
  });

  factory OutboxOp.fromJson(JsonMap j) => OutboxOp(
    id: j['id']! as String,
    type: j['type']! as String,
    createdAt: DateTime.parse(j['createdAt']! as String),
    payload: Map<String, dynamic>.from(j['payload']! as Map),
    tenantId: j['tenantId']! as String,
    userId: j['userId']! as String,
    branchId: j['branchId'] as String?,
    schemaVersion: (j['schemaVersion'] as int?) ?? 1,
    status: OpStatus.parse(j['status']! as String),
    attempts: (j['attempts'] as int?) ?? 0,
    lastCode: j['lastCode'] as String?,
    lastError: j['lastError'] as String?,
    saleId: j['saleId'] as String?,
    number: j['number'] as String?,
    total: j['total'] as String?,
    syncedAt: j['syncedAt'] == null
        ? null
        : DateTime.parse(j['syncedAt']! as String),
    takenOverBy: j['takenOverBy'] as String?,
  );

  final String id;
  final String type;
  final int schemaVersion;
  final DateTime createdAt;
  final Map<String, dynamic> payload;
  final String tenantId;
  final String userId;
  final String? branchId;
  OpStatus status;
  int attempts;
  String? lastCode;
  String? lastError;
  String? saleId;
  String? number;
  String? total;
  DateTime? syncedAt;

  /// Responsable qui envoie la vente à la place de son auteur ([userId]).
  String? takenOverBy;

  /// Compte sous lequel l'opération part au serveur.
  String get sender => takenOverBy ?? userId;

  JsonMap toJson() => {
    'id': id,
    'type': type,
    'schemaVersion': schemaVersion,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'payload': payload,
    'tenantId': tenantId,
    'userId': userId,
    'branchId': branchId,
    'status': status.name,
    'attempts': attempts,
    'lastCode': lastCode,
    'lastError': lastError,
    'saleId': saleId,
    'number': number,
    'total': total,
    'syncedAt': syncedAt?.toUtc().toIso8601String(),
    if (takenOverBy != null) 'takenOverBy': takenOverBy,
  };

  /// Corps envoyé à `POST /sync/push`.
  Map<String, dynamic> toWire() => {
    'id': id,
    'type': type,
    'schemaVersion': schemaVersion,
    'createdAt': createdAt.toUtc().toIso8601String(),
    if (branchId != null) 'branchId': branchId,
    if (takenOverBy != null) 'originalUserId': userId,
    'payload': payload,
  };
}

class OutboxCounts {
  const OutboxCounts({this.pending = 0, this.failed = 0, this.needsReview = 0});

  /// En attente d'envoi (y compris en cours).
  final int pending;
  final int failed;
  final int needsReview;

  int get total => pending + failed + needsReview;
  bool get hasProblem => failed + needsReview > 0;
}

/// Accès à la file d'envoi. Règle : une opération n'est JAMAIS supprimée avant
/// une confirmation durable du serveur ; les « synced » ne sont purgées que par ancienneté.
class OutboxRepository {
  OutboxRepository(this._local);

  final LocalDb _local;

  RecordRef<String, JsonMap> _ref(String id) => LocalDb.outbox.record(id);

  Future<OutboxOp?> get(String id) async {
    final j = await _ref(id).get(_local.db);
    return j == null ? null : OutboxOp.fromJson(j);
  }

  Future<List<OutboxOp>> all() async {
    final rows = await LocalDb.outbox.find(
      _local.db,
      finder: Finder(sortOrders: [SortOrder('createdAt', false)]),
    );
    return [for (final r in rows) OutboxOp.fromJson(r.value)];
  }

  /// Ajoute l'opération dans la transaction fournie (atomique avec la vente locale).
  Future<void> enqueue(OutboxOp op, DatabaseClient client) =>
      _ref(op.id).put(client, op.toJson());

  Future<void> save(OutboxOp op, [DatabaseClient? client]) =>
      _ref(op.id).put(client ?? _local.db, op.toJson());

  /// Écrit un lot en une seule transaction (un seul accès disque).
  Future<void> saveAll(Iterable<OutboxOp> ops) =>
      _local.db.transaction((t) async {
        for (final op in ops) {
          await save(op, t);
        }
      });

  /// Dernière opération confirmée : le serveur doit la connaître, sinon il a été restauré.
  Future<String?> lastSyncedId(String tenantId) async {
    final row = await LocalDb.outbox.findFirst(
      _local.db,
      finder: Finder(
        filter: Filter.and([
          Filter.equals('status', OpStatus.synced.name),
          Filter.equals('tenantId', tenantId),
        ]),
        sortOrders: [SortOrder('syncedAt', false)],
      ),
    );
    return row?.key;
  }

  /// Serveur restauré d'une sauvegarde : tout ce qui est encore gardé repart. Le serveur
  /// reconnaît par leur identifiant les ventes qu'il possède déjà.
  Future<int> requeueSynced(DatabaseClient client) async {
    final rows = await LocalDb.outbox.find(
      client,
      finder: Finder(filter: Filter.equals('status', OpStatus.synced.name)),
    );
    for (final r in rows) {
      final op = OutboxOp.fromJson(r.value)
        ..status = OpStatus.pending
        ..saleId = null
        ..number = null
        ..syncedAt = null;
      await save(op, client);
    }
    return rows.length;
  }

  /// Un responsable prend en charge une vente laissée par un autre employé
  /// (compte suspendu, parti…). L'auteur d'origine reste transmis et audité.
  Future<void> takeOver(String id, String userId) async {
    final op = await get(id);
    if (op == null || op.status == OpStatus.synced) return;
    op
      ..takenOverBy = userId == op.userId ? null : userId
      ..status = OpStatus.pending
      ..lastCode = null
      ..lastError = null;
    await save(op);
  }

  /// Opérations à envoyer pour cette identité, de la plus ancienne à la plus récente.
  Future<List<OutboxOp>> pendingFor({
    required String tenantId,
    required String userId,
    Set<String> exclude = const {},
    int? limit,
  }) async {
    final rows = await LocalDb.outbox.find(
      _local.db,
      finder: Finder(
        filter: Filter.and([
          Filter.equals('status', OpStatus.pending.name),
          Filter.equals('tenantId', tenantId),
          Filter.custom((r) => (r['takenOverBy'] ?? r['userId']) == userId),
        ]),
        sortOrders: [SortOrder('createdAt'), SortOrder('id')],
      ),
    );
    final ids = rows.where((r) => !exclude.contains(r.key));
    return [
      for (final r in limit == null ? ids : ids.take(limit))
        OutboxOp.fromJson(r.value),
    ];
  }

  Future<OutboxCounts> counts() async {
    var pending = 0, failed = 0, review = 0;
    final rows = await LocalDb.outbox.find(_local.db);
    for (final r in rows) {
      switch (OpStatus.parse(r.value['status']! as String)) {
        case OpStatus.pending || OpStatus.inProgress:
          pending++;
        case OpStatus.failed:
          failed++;
        case OpStatus.needsReview:
          review++;
        case OpStatus.synced:
          break;
      }
    }
    return OutboxCounts(pending: pending, failed: failed, needsReview: review);
  }

  /// Après un arrêt brutal : une opération « en cours » est remise en attente
  /// (le serveur dédoublonne par identifiant, le renvoi est sans risque).
  Future<int> resetInProgress() async {
    final rows = await LocalDb.outbox.find(
      _local.db,
      finder: Finder(filter: Filter.equals('status', OpStatus.inProgress.name)),
    );
    for (final r in rows) {
      final op = OutboxOp.fromJson(r.value)..status = OpStatus.pending;
      await save(op);
    }
    return rows.length;
  }

  /// Remet une opération en conflit / en échec dans la file (action explicite de l'utilisateur).
  Future<void> retry(String id) async {
    final op = await get(id);
    if (op == null || op.status == OpStatus.synced) return;
    op
      ..status = OpStatus.pending
      ..lastCode = null
      ..lastError = null;
    await save(op);
  }

  /// Purge des seules opérations confirmées, au-delà de [keepDays].
  Future<int> pruneSynced({int keepDays = 14, DateTime? now}) async {
    final limit = (now ?? DateTime.now().toUtc()).subtract(
      Duration(days: keepDays),
    );
    final rows = await LocalDb.outbox.find(
      _local.db,
      finder: Finder(filter: Filter.equals('status', OpStatus.synced.name)),
    );
    var n = 0;
    for (final r in rows) {
      final at = r.value['syncedAt'] as String?;
      if (at != null && DateTime.parse(at).isBefore(limit)) {
        await _ref(r.key).delete(_local.db);
        n++;
      }
    }
    return n;
  }
}
