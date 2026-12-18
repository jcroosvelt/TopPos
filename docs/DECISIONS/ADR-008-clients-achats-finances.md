# ADR-008 — Clients, crédit, achats, dépenses et trésorerie (Phase 5)

Statut : accepté (Phase 5). Migration `20261223000000_customers_purchases_finance`.

## Principe directeur
TopPos est un **outil de gestion commerciale**, pas une comptabilité réglementaire. Les journaux ci-dessous
rendent chaque mouvement d'argent traçable ; la « synthèse financière » est une estimation de gestion
(résultat estimé = marge brute − dépenses) et l'API l'affiche explicitement (`notice`).

## Décisions
1. **Journaux en ajout seul, solde = somme.** `customer_ledger_entries` (positif = le client doit),
   `supplier_ledger_entries` (positif = nous devons), `financial_transactions` (positif = entrée d'argent).
   Aucun solde n'est stocké : il se calcule, donc ne peut pas dériver. Triggers `forbid_mutation` + privilèges
   révoqués. Une annulation ou une correction est une **nouvelle écriture de signe opposé**.
2. **Vente à crédit.** `sales.credit_amount = max(total − encaissé, 0)` (contrainte CHECK en base) et
   `sales.customer_id`. Le reste dû crée une écriture `sale_credit`. Permission dédiée **`sales.credit`**
   (donnée à owner/admin/manager, **pas** au caissier) et limite par client (`credit_limit`, 0 = aucun crédit).
   La limite est vérifiée sous `SELECT … FOR UPDATE` de la fiche client : des ventes simultanées ne peuvent
   pas la dépasser (test : 6 ventes en parallèle, 3 acceptées).
3. **Annulation d'une vente à crédit** : écriture `void_credit`. Si le client avait déjà réglé, son solde devient
   négatif = **avance en sa faveur** (jamais une perte silencieuse). **Retour sur vente à crédit** (complément,
   migration `20261224000000_credit_sale_returns`) : la valeur retournée réduit **d'abord la créance restante** de la vente
   (écriture `return_credit`, négative, liée à la vente, sous verrou client) ; seul le reste est remboursé (réponse :
   `creditReduction`, `cashRefund`). Le code `credit_sale_return_unsupported` n'est plus émis.
4. **Règlement d'une créance** (`POST /customers/:id/payments`) : ≤ solde dû, `Idempotency-Key` obligatoire,
   verrou client. Espèces → `cash_movements` de type `deposit` sur la caisse ouverte de l'appelant (aucun nouveau
   type enum). Autre moyen → compte de trésorerie obligatoire (`customer_payment`).
5. **Achats.** Un achat (numéro `A-<succursale>-000001`) crée les lignes, une écriture fournisseur `purchase`,
   une **entrée de stock `receipt`** par article suivi (coût d'achat), et éventuellement des paiements. Le reste
   est une dette. Option `updateCostPrice` (audité). `purchases`, `purchase_items`, `purchase_payments` sont en
   ajout seul : le reste dû = total − Σ paiements. Les règlements ultérieurs verrouillent la **fiche fournisseur**
   (la table `purchases` n'a pas de droit UPDATE, donc pas de `FOR UPDATE` possible dessus — défaut trouvé par
   les tests et corrigé).
6. **Dépenses.** Catégories + dépenses ; chaque dépense débite un compte de trésorerie. Une dépense n'est
   jamais supprimée ni modifiée ; seule la transition `recorded → voided` (une fois, compare-and-set) est permise
   et poste une écriture inverse.
7. **Comptes de trésorerie** (`cash|bank|mobile|other`) : solde d'ouverture figé + mouvements. **Une seule devise**
   (celle de l'entreprise) ; un compte dans une autre devise est refusé (`account_currency_mismatch`).
8. **Synthèse** (`GET /finance/summary`, `reports.view`) : CA hors taxe, coût des ventes, marge, dépenses, résultat
   estimé, créances, dettes, valeur du stock au coût, soldes des comptes. Ventes retenues : non annulées, par
   `occurred_at` ; retours rattachés à la vente d'origine.
9. **Hors ligne.** L'option « Vente à crédit » du POS exige une **connexion pour choisir le client** (liste en
   ligne) ; la vente elle-même peut ensuite être mise en file. À la synchronisation, le serveur **revalide** tout :
   limite dépassée → `needs_review` (la vente reste visible, rien n'est perdu). Les règlements, achats et dépenses
   sont **en ligne seulement**.
10. **Permissions** : 24 au total (`customers.view`, `sales.credit` ajoutées). Les rôles existants reçoivent
    `customers.view` (owner, admin, manager, cashier, accountant) et `sales.credit` (owner, admin, manager) par la migration.

## Hors périmètre (documenté, non fait)
Bons de commande (`purchase_orders`), retours fournisseurs, annulation d'un achat, taux de change et multi-devises,
virements entre comptes, programme de fidélité, relances, export comptable.

## Risques et parades
| Risque | Parade |
| --- | --- |
| Dépassement de la limite par concurrence | verrou de la fiche client, test de concurrence |
| Double encaissement / double paiement | `Idempotency-Key` obligatoire, contrainte unique, compare-and-set |
| Solde falsifié | pas de solde stocké ; journaux en ajout seul ; test d'immutabilité |
| Crédit abusif par un caissier | permission `sales.credit` non donnée au caissier ; limite 0 par défaut |
| Retour arrière destructif | le script refuse de s'exécuter si des ventes à crédit existent |
| Données financières d'un autre tenant | RLS forcée sur les 10 nouvelles tables, test d'isolation |
