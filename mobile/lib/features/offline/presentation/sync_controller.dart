import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/offline/local_db_provider.dart';
import '../../../core/offline/outbox.dart';
import '../../../core/offline/sync_service.dart';
import '../../auth/presentation/auth_controller.dart';
import '../data/local_sales.dart';

enum NetStatus { unknown, online, offline }

class SyncState {
  const SyncState({
    this.net = NetStatus.unknown,
    this.syncing = false,
    this.counts = const OutboxCounts(),
    this.lastSyncAt,
    this.lastError,
    this.persistent = true,
    this.revision = 0,
    this.restored,
  });

  /// Réseau (déduit des réponses de l'API) — distinct de l'état de synchronisation.
  final NetStatus net;
  final bool syncing;
  final OutboxCounts counts;
  final DateTime? lastSyncAt;
  final String? lastError;
  final bool persistent;

  /// Incrémenté à chaque écriture de catalogue : les écrans qui lisent le cache se rafraîchissent.
  final int revision;

  /// Le serveur a été restauré : nombre de ventes renvoyées depuis cet appareil.
  final int? restored;

  SyncState copyWith({
    NetStatus? net,
    bool? syncing,
    OutboxCounts? counts,
    DateTime? lastSyncAt,
    String? lastError,
    bool clearError = false,
    bool? persistent,
    int? revision,
    int? restored,
  }) => SyncState(
    net: net ?? this.net,
    syncing: syncing ?? this.syncing,
    counts: counts ?? this.counts,
    lastSyncAt: lastSyncAt ?? this.lastSyncAt,
    lastError: clearError ? null : (lastError ?? this.lastError),
    persistent: persistent ?? this.persistent,
    revision: revision ?? this.revision,
    restored: restored ?? this.restored,
  );
}

/// Période de la synchronisation automatique (null = désactivée, utile aux tests).
final syncIntervalProvider = Provider<Duration?>((ref) => null);

final outboxRepositoryProvider = FutureProvider<OutboxRepository>((ref) async {
  return OutboxRepository(await ref.watch(localDbProvider.future));
});

final localSalesProvider = FutureProvider<LocalSales>((ref) async {
  final db = await ref.watch(localDbProvider.future);
  return LocalSales(db, await ref.watch(outboxRepositoryProvider.future));
});

final syncServiceProvider = FutureProvider<SyncService>((ref) async {
  final db = await ref.watch(localDbProvider.future);
  return SyncService(
    api: ref.watch(apiClientProvider),
    local: db,
    outbox: await ref.watch(outboxRepositoryProvider.future),
  );
});

final syncControllerProvider = NotifierProvider<SyncController, SyncState>(
  SyncController.new,
);

class SyncController extends Notifier<SyncState> {
  Timer? _timer;
  Future<void>? _running;
  bool _disposed = false;

  @override
  SyncState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _timer?.cancel();
    });
    // Démarrage : reprise des opérations interrompues, puis première synchronisation.
    ref.listen(authControllerProvider, (prev, next) {
      if (next is Authenticated) unawaited(syncNow());
    });
    final interval = ref.watch(syncIntervalProvider);
    if (interval != null) {
      _timer = Timer.periodic(interval, (_) => unawaited(syncNow()));
    }
    unawaited(Future.microtask(_init));
    return const SyncState();
  }

  Future<void> _init() async {
    final db = await ref.read(localDbProvider.future);
    final outbox = await ref.read(outboxRepositoryProvider.future);
    await outbox.resetInProgress();
    await outbox.pruneSynced();
    if (_disposed) return;
    state = state.copyWith(
      persistent: db.persistent,
      counts: await outbox.counts(),
    );
    if (ref.read(authControllerProvider) is Authenticated) {
      unawaited(syncNow());
    }
  }

  Future<void> refreshCounts() async {
    final outbox = await ref.read(outboxRepositoryProvider.future);
    final counts = await outbox.counts();
    if (!_disposed) state = state.copyWith(counts: counts);
  }

  Future<SyncIdentity?> _identity() async {
    final auth = ref.read(authControllerProvider);
    if (auth is! Authenticated) return null;
    final db = await ref.read(localDbProvider.future);
    final session = await db.getMeta<Map<String, Object?>>('cashSession');
    return SyncIdentity(
      tenantId: auth.profile.tenantId,
      userId: auth.profile.userId,
      branchId:
          auth.profile.branchId ??
          (session?['branchId'] as String?) ??
          await db.getMeta<String>('branchId'),
    );
  }

  /// Envoi puis réception ; un seul cycle à la fois (les appels concurrents le rejoignent).
  Future<void> syncNow() => _running ??= _cycle().whenComplete(() {
    _running = null;
  });

  Future<void> _cycle() async {
    await ref.read(authControllerProvider.notifier).cacheSettled;
    final id = await _identity();
    if (id == null || _disposed) return;
    final service = await ref.read(syncServiceProvider.future);
    state = state.copyWith(syncing: true);
    SyncReport report;
    try {
      report = await service.run(id);
    } on Object catch (_) {
      report = const SyncReport(error: 'sync_failed');
    }
    final counts = await (await ref.read(outboxRepositoryProvider.future))
        .counts();
    if (_disposed) return;
    state = state.copyWith(
      syncing: false,
      counts: counts,
      net: report.offline ? NetStatus.offline : NetStatus.online,
      lastSyncAt: report.ok ? DateTime.now() : null,
      lastError: report.error,
      clearError: report.error == null,
      revision: state.revision + 1,
      restored: report.restored,
    );
  }

  /// Marque le réseau comme coupé quand un appel interactif échoue sans réponse.
  void markOffline() {
    if (!_disposed && state.net != NetStatus.offline) {
      state = state.copyWith(net: NetStatus.offline);
    }
  }

  void markOnline() {
    if (!_disposed && state.net != NetStatus.online) {
      state = state.copyWith(net: NetStatus.online);
    }
  }

  Future<void> retryOperation(String id) async {
    final outbox = await ref.read(outboxRepositoryProvider.future);
    await outbox.retry(id);
    await refreshCounts();
    unawaited(syncNow());
  }

  /// Envoie sous le compte connecté une vente laissée par un autre employé.
  Future<void> takeOver(String id) async {
    final auth = ref.read(authControllerProvider);
    if (auth is! Authenticated) return;
    final outbox = await ref.read(outboxRepositoryProvider.future);
    await outbox.takeOver(id, auth.profile.userId);
    await refreshCounts();
    unawaited(syncNow());
  }
}

/// Texte court de l'indicateur d'état.
({String label, SyncLevel level}) describe(SyncState s) {
  if (s.counts.needsReview > 0) {
    return (label: '${s.counts.needsReview} à vérifier', level: SyncLevel.warn);
  }
  if (s.counts.failed > 0) {
    return (label: '${s.counts.failed} en échec', level: SyncLevel.error);
  }
  if (s.syncing) return (label: 'Synchronisation…', level: SyncLevel.busy);
  if (s.net == NetStatus.offline) {
    return (
      label: s.counts.pending > 0
          ? 'Hors ligne · ${s.counts.pending} en attente'
          : 'Hors ligne',
      level: SyncLevel.offline,
    );
  }
  if (s.counts.pending > 0) {
    return (label: '${s.counts.pending} en attente', level: SyncLevel.busy);
  }
  return (
    label: s.net == NetStatus.online ? 'À jour' : 'En ligne',
    level: SyncLevel.ok,
  );
}

enum SyncLevel { ok, busy, offline, warn, error }
