# ADR-005 — Catalogue et stocks (Phase 2)

Statut : accepté (Phase 2).

## Décisions
1. **Variantes** : tout produit possède au moins une variante ; prix, SKU, codes-barres et seuil de stock vivent sur la variante.
2. **Argent et quantités** : prix `numeric(18,4)` (devise de base de l'entreprise), quantités `numeric(18,3)` ; transportés en **chaînes décimales** (jamais de nombre JSON) et validés par regex (`src/common/decimal.ts`). Unités sans décimales (« pièce ») refusent les fractions.
3. **Source de vérité du stock** : journal `stock_movements` en ajout seul (triggers + privilèges UPDATE/DELETE/TRUNCATE retirés). Le solde `inventories` est matérialisé et mis à jour dans la même transaction par `UPDATE … WHERE quantity+delta >= 0` ; un solde négatif est impossible (409 `insufficient_stock`). `GET /stock/reconciliation` compare solde et somme du journal.
4. **Idempotence** : en-tête `Idempotency-Key`, unique `(tenant_id, idempotency_key)` ; rejeu → 200, charge différente → 422, course concurrente gérée par retry sur contrainte unique. Prérequis de la synchronisation hors ligne (Phase 4).
5. **Prix** : modifier un prix exige `products.edit_price` et est audité (`variant.price_changed`, avant/après).
6. **Concurrence** : colonne `version` ; 409 `version_conflict` sur mise à jour périmée.
7. **Inventaire physique** : ouvert → saisie → clôture ; le théorique est relevé à la clôture, seuls les écarts créent des mouvements `count_correction` ; un seul inventaire ouvert par succursale (index unique partiel).
8. **Succursales** : un membre rattaché à une succursale ne voit et n'opère que sur celle-ci (`branch_forbidden`).
9. **Privilèges SQL** : la migration n'accorde des droits qu'aux nouvelles tables (un `GRANT … ON ALL TABLES` ré-ouvrirait les tables en ajout seul des phases précédentes — détecté par les tests).

## Limites connues (non faites)
Transferts entre succursales, lots/péremption, valorisation au coût moyen pondéré (valorisation au prix d'achat actuel), import/export CSV, étiquettes, envoi d'images, gestion hors ligne des conflits de stock (Phase 4).
