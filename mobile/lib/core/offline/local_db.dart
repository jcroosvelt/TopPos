import 'package:sembast/sembast.dart';

typedef JsonMap = Map<String, Object?>;

/// Base locale (sembast) : cache de catalogue, soldes indicatifs, file d'envoi
/// (« outbox ») et reçus des ventes faites hors ligne.
///
/// Aucun secret n'y est stocké : les jetons restent dans le stockage sécurisé.
class LocalDb {
  LocalDb(this.db, {this.persistent = true});

  final Database db;

  /// Faux = repli mémoire (stockage indisponible) : rien ne survit à un redémarrage.
  final bool persistent;

  static final products = stringMapStoreFactory.store('products');
  static final categories = stringMapStoreFactory.store('categories');
  static final paymentMethods = stringMapStoreFactory.store('payment_methods');
  static final balances = stringMapStoreFactory.store('balances');
  static final outbox = stringMapStoreFactory.store('outbox');
  static final receipts = stringMapStoreFactory.store('local_receipts');
  static final meta = stringMapStoreFactory.store('meta');

  Future<T?> getMeta<T>(String key, [DatabaseClient? c]) async {
    final v = await meta.record(key).get(c ?? db);
    return v?['v'] as T?;
  }

  Future<void> setMeta(String key, Object? value, [DatabaseClient? c]) async {
    await meta.record(key).put(c ?? db, {'v': value});
  }

  Future<void> removeMeta(String key) => meta.record(key).delete(db);

  /// Vide le cache de catalogue (changement d'entreprise). La file d'envoi est conservée.
  Future<void> clearCatalog() async {
    await db.transaction((t) async {
      await products.delete(t);
      await categories.delete(t);
      await paymentMethods.delete(t);
      await balances.delete(t);
      for (final k in const [
        'cursor',
        'branchId',
        'business',
        'lastPullAt',
        'cashSession',
        'sectors',
      ]) {
        await meta.record(k).delete(t);
      }
    });
  }

  Future<List<Map<String, dynamic>>> _all(
    StoreRef<String, JsonMap> store,
  ) async => [
    for (final r in await store.find(db)) Map<String, dynamic>.from(r.value),
  ];

  Future<List<Map<String, dynamic>>> productRows() => _all(products);
  Future<List<Map<String, dynamic>>> categoryRows() => _all(categories);
  Future<List<Map<String, dynamic>>> paymentMethodRows() =>
      _all(paymentMethods);

  /// Soldes locaux indicatifs : `variantId` → quantité.
  Future<Map<String, String>> balanceMap() async => {
    for (final r in await balances.find(db))
      r.key: r.value['quantity']! as String,
  };

  Future<void> close() => db.close();
}
