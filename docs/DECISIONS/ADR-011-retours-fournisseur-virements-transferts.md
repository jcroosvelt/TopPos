# ADR-011 — Retours fournisseur, annulation d'achat, virements, transferts de stock, bons de commande

**Statut** : accepté (2026-12-19). Migrations `20261225000000_stock_movement_kinds` et `20261226000000_purchase_returns_transfers` (+ retours arrière).

## Décisions
- **Retour fournisseur / annulation d'achat** : `purchase_returns` + `purchase_return_items` (ajout seul). Un retour porte sur des quantités
  de l'achat (borne : quantité achetée − déjà retournée). L'**annulation** est un retour de tout le restant (`is_void`, une seule par achat).
  Valeur retournée = quantité × coût d'achat de la ligne. **La dette est effacée d'abord** (`debt_reduction`), le reste est un
  **remboursement fournisseur** (`refund_amount`) crédité sur un compte obligatoire dans ce cas. Journal fournisseur : `return` (−) et `refund` (+).
  Stock : mouvement `supplier_return` ; refusé (409 `insufficient_stock`) si la marchandise n'est plus en stock. Reste dû = max(total − retourné − (payé − remboursé), 0).
  Opérations sérialisées par verrou de la fiche fournisseur (les tables d'achat sont en ajout seul).
- **Virements entre comptes** : `account_transfers` (ajout seul) + deux écritures `transfer_out`/`transfer_in` ; verrou des deux comptes
  (ordre stable) ; solde source suffisant (409 `insufficient_funds`). Devise de base uniquement (comme les autres opérations).
- **Transferts de stock** : `stock_transfers` + lignes, exécution **immédiate** (sortie à la source puis entrée à destination, une transaction).
  Pas de statut « en transit » (hors périmètre). Un utilisateur limité à une succursale ne sort que de la sienne. Coût unitaire = prix de revient.
- **Bons de commande** : `purchase_orders` (brouillon → commandé → reçu | annulé) ; lignes figées. La **réception crée un achat** (même
  chemin que `POST /purchases`, mêmes effets) dans la même transaction et lie le bon. Garde en base : seul le statut change, transitions
  contrôlées, jamais de suppression. Réception partielle non gérée (créer un nouveau bon pour le reste).
- Permissions réutilisées (aucune nouvelle) : `purchases.manage`, `expenses.manage` (virements), `inventory.adjust` (transferts).

## Limites
Pas de virement multi-devises, pas de transfert « en transit » ni de réception partielle de bon de commande, pas d'écran Flutter pour ces fonctions.
