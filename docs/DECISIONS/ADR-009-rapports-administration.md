# ADR-009 — Rapports, tableau de bord, exports, audit, paramètres, alertes (Phase 6)

Statut : accepté (Phase 6). **Aucune migration** : tout est en lecture sur les tables existantes.

## Principe directeur
Les rapports sont une **vue de lecture** des transactions. Ils ne stockent rien, ne modifient rien et ne
peuvent donc pas diverger des données : chaque chiffre est recalculé en base, sur `numeric`, à chaque requête.
La cohérence avec les transactions est un critère d'acceptation testé (voir « Tests »).

## Décisions
1. **Forme commune** : tous les rapports renvoient `{ title, currency, period, columns[], rows[], totals, truncated, notes[] }`.
   L'application affiche n'importe quel rapport avec un seul composant et l'export CSV est généré depuis la même structure
   (même permission, mêmes filtres, mêmes chiffres que l'écran).
2. **Une seule permission** : `reports.view` pour tous les rapports, le tableau de bord et les alertes ; `audit.view` pour le
   journal d'audit ; `settings.manage` pour modifier les paramètres. Aucune nouvelle permission, donc aucune migration de rôles.
   Un utilisateur rattaché à une succursale ne voit **que** sa succursale (403 `branch_forbidden` s'il en demande une autre).
3. **Montants** : chaînes décimales exactes (jamais de flottant). Les écrans n'arrondissent qu'à l'affichage.
4. **Définitions explicites** (reprises dans `notes` de chaque rapport) :
   - ventes = ventes **terminées** ; les annulées sont exclues ; les retours ne sont pas déduits (rapport « Retours » séparé,
     daté du jour du retour) ;
   - paiements : encaissé − monnaie rendue = total des ventes − part à crédit ;
   - marge brute par article/catégorie = net HT − (coût figé sur la ligne × quantité) ;
   - stock : valeur au **prix de revient actuel** de la variante (pas un coût moyen) ; « sous le seuil » = quantité ≤ seuil minimum ;
   - créances/dettes : état à la date de la requête, soldes positifs seulement ; **pas de balance âgée** (les règlements ne sont
     pas rattachés à une facture) ;
   - achats : « payé à ce jour » inclut les paiements postérieurs à la période.
5. **Plafond de lignes** : 5 000 lignes par rapport (`truncated: true` au-delà) pour borner mémoire et temps en serverless.
6. **Export CSV** : UTF-8 avec BOM, séparateur « ; », CRLF. Les cellules texte commençant par `= + - @` (tabulation, retour
   chariot) sont préfixées d'une apostrophe : **neutralisation de l'injection de formules** tableur (nom d'article `=…`).
   Dans l'application, le CSV est **copié dans le presse-papiers** (aucune dépendance ajoutée, aucun accès fichier).
7. **Alertes (« notifications »)** : calculées à la demande (stock sous seuil, clients au-dessus de leur plafond, caisses
   ouvertes depuis plus de 24 h, opérations de synchronisation à vérifier). **Pas de table, pas de push, pas d'état lu/non lu.**
8. **Audit** : le point d'accès existant (`GET /audit-logs`, `audit.view`) est exposé dans l'application en lecture seule.
9. **Paramètres** : l'API `GET/PATCH /business` existante est exposée (nom, nom commercial, fuseau horaire). La devise de
   base reste non modifiable (ADR-004/006). Concurrence optimiste par `version`.

## Limites connues (non faites, assumées)
- **PDF et XLSX non implémentés** (le cahier des charges cite PDF, CSV, XLSX) : ils exigent de nouvelles dépendances ;
  à décider séparément (ADR). Le CSV s'ouvre dans tous les tableurs.
- Pas de rapport par employé pour les retours/achats/dépenses ; pas de rapport de mouvements de stock ni de comptage.
- Les jours (bornes de période, regroupements par jour, « aujourd'hui ») suivent le **fuseau horaire du commerce**
  (Paramètres) ; un fuseau inconnu retombe sur UTC. Les dates d'entrée `from`/`to` sont des jours locaux.
- Rapports **en ligne seulement** (pas de calcul local hors connexion).
- Pas de graphiques avancés : barres des 7 derniers jours et tableaux.
- Notifications sans historique ni envoi (e-mail/push).
- Non testé sur Neon réel ni sur appareil Android réel. Volumétrie : mesurée en local sur **20 000 ventes** (trois
  rapports + tableau de bord en environ 1 s sur PostgreSQL local) ; sans cache, donc à re-mesurer sur Neon avant une
  très forte volumétrie.

## Tests
`backend/test/db/api-phase6.db-spec.ts` (16 tests, PostgreSQL réel, RLS active) : jeu de données chiffré à la main
(ventes, crédit, annulation, retour, dépense annulée, achat partiel) ; totaux exacts par jour/employé/succursale/article/catégorie/paiement ;
**égalité des totaux entre regroupements** ; égalité avec `GET /finance/summary` (CA net, dépenses, créances, dettes, valeur du stock) ;
CSV (BOM, neutralisation) ; permissions et restriction de succursale ; validation des paramètres ; isolation entre deux entreprises ; **fuseau du commerce** ; **volumétrie 20 000 ventes**.
Flutter `test/features/phase6` (6 tests).
