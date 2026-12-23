# Stratégie de test

| Niveau | Outil | Où | Base requise |
| --- | --- | --- | --- |
| Unitaire | Jest | `backend/src/**/*.spec.ts` | non |
| API (e2e) | Jest + supertest | `backend/test/e2e` | non (Prisma simulé) |
| Intégration PostgreSQL | Jest | `backend/test/db` | **oui, PostgreSQL réel** |
| Fumée du build | Node | `backend/scripts/smoke-dist.js` | non |
| Unitaire/Widget Flutter | flutter_test | `mobile/test` | non |

## Principes
- **L'isolation multi-tenant se teste sur un vrai PostgreSQL**, avec le rôle non propriétaire
  `toppos_app` : un test avec un superutilisateur ne prouverait rien (il contourne la RLS).
- Les tests d'intégration créent une base jetable, appliquent les **vraies migrations** puis la
  détruisent (`test/db/global-setup.ts`).
- Un test de sécurité doit pouvoir **échouer** : l'efficacité des tests d'isolation a été vérifiée
  par mutation (retrait volontaire de la RLS d'une table → 7 échecs).
- Chaque nouveau module doit fournir : cas nominal, erreurs, permissions, isolation tenant,
  comportement hors connexion documenté.

## Phase 3
`test/db/api-phase3.db-spec.ts` (24 tests, API complète sur PostgreSQL réel) : session de caisse, vente
multi-paiements, monnaie, stock insuffisant (rien n'est créé), idempotence et conflit, remises et permission,
annulation, retours partiels sans dérive d'arrondi, isolation entre entreprises, ajout seul.

## Phase 4 — scénarios du master prompt §5.7
| Scénario | Où il est vérifié |
| --- | --- |
| Vente hors ligne | `mobile/test/core/offline/offline_test.dart` (écriture locale sans réseau) ; `sales_test.dart` (parcours complet hors ligne, reçu provisoire) |
| Arrêt brutal après une vente | transaction locale unique + test de réouverture d'une base **fichier** avec opération « en cours » |
| Redémarrage de l'appareil | idem ; `offline_ui_test.dart` (reprise de session hors ligne avec profil en cache) |
| Retour du réseau | `offline_test.dart` ; `sales_test.dart` (même identifiant, numéro officiel affiché) |
| Requête répétée | `offline_test.dart` ; backend `api-phase4.db-spec.ts` (`replayed`, pas de doublon, envois simultanés) |
| Réponse perdue après acceptation | `offline_test.dart` (le serveur a accepté, un seul `salesCreated`) ; backend (rejeu) |
| Synchronisation partielle | `offline_test.dart` ; backend (lot : un `synced`, un `needs_review`, un `failed`) |
| Mise à jour avec opérations en attente | `offline_test.dart` (enregistrement d'une version antérieure, champs optionnels absents) |
| Deux appareils, même article | `offline_test.dart` ; backend (stock épuisé → `needs_review`, rejouable après réapprovisionnement) |
| Révocation / refus d'appareil | `offline_test.dart` (403 : ventes conservées) ; backend (`device_required`, identifiant d'un autre appareil) |
| Restauration de sauvegarde | `recovery_test.dart` (époque, ventes renvoyées, coupure pendant la reprise) ; backend `phase9-restore.db-spec.ts` (sauvegarde chiffrée réelle, base neuve, API rouverte) |

Non couvert : appareil Android réel, coupure réseau réelle.

## Phase 5 — clients, crédit, achats, finances
Backend `test/db/api-phase5.db-spec.ts` (19 tests, PostgreSQL réel) : permissions par route et grants des rôles existants ; clients
(version, recherche, isolation entre entreprises) ; vente à crédit (limite, droit `sales.credit`, 100 % crédit, rejeu, **concurrence 6
ventes → 3 acceptées**, annulation contre-passée, retour refusé, journal en ajout seul) ; règlements (espèces en caisse, caisse
fermée, compte, idempotence, bornes) ; comptes et dépenses (annulation unique, immuabilité) ; achats (stock, dette, paiements,
**règlements simultanés**, rejeu, conflit d'idempotence) ; RLS forcée sur les 10 tables ; synthèse chiffrée sur un tenant isolé.
Flutter `test/features/phase5` + `sales_test.dart` : formatage des montants, modèles, vente à crédit hors ligne (reçu et opération
avec `customerId`/`onCredit`), parcours clients/règlement avec clé d'idempotence, finances, menu selon les droits, POS (option
absente sans `sales.credit`, client obligatoire, envoi).

## Phase 6 — rapports et administration
Backend `test/db/api-phase6.db-spec.ts` (16 tests, PostgreSQL réel) : totaux exacts sur un jeu de données chiffré (ventes, crédit,
annulation, retour, dépense annulée, achat partiel) ; cohérence entre regroupements et avec `GET /finance/summary` ; CSV (BOM,
neutralisation de `=`) ; permissions, restriction de succursale, validation des paramètres, isolation entre entreprises.
Flutter `test/features/phase6` (6 tests) : modèles, chemins d'API, écran Rapports (alertes, tableau de bord, tableau, regroupement),
menu selon les droits, journal d'audit, paramètres (PATCH avec `version`, sans devise ni `tenantId`).
Fuseau du commerce (jour local) et volumétrie (20 000 ventes, entreprise dédiée, < 5 s). Non couvert : Neon réel, appareil réel.

## Complément Phases 2 à 6 (reprise des points non aboutis)
Backend : `api-phase5.db-spec.ts` (retour sur vente à crédit : créance réduite d'abord, reste remboursé ; annulation) et aller-retour de
la migration `20261224000000`. Flutter `test/features/phase7` : ticket PDF (génération, arithmétique des remises), onglet Inventaire et
historique des mouvements (corps des requêtes, clôture), édition de produit et ajout de variante (`version` envoyée) ; `sales_test.dart`
(parcours de retour). Mise en attente/reprise de paniers (`held_cart_test.dart`). Non couvert : impression sur appareil réel (`Printing.layoutPdf`), scanner caméra, Neon réel.

## Phase 9 — stabilisation
| Exigence | Où |
| --- | --- |
| Sécurité | `phase9-security.db-spec.ts` : toutes les routes montées (jeton, permission, falsification, autre entreprise, entrées hostiles, volume) |
| Charge | `npm run test:load` : plusieurs instances compilées, ventes et lots simultanés, puis contrôle exact des ventes, numéros, caisses et stocks |
| Hors ligne prolongé | `recovery_test.dart` : 3 000 ventes sur 7 jours, fichier chiffré, redémarrages, réponses perdues |
| Plusieurs appareils | `phase9-devices.db-spec.ts` : 6 caisses coupées 3 jours, lots envoyés en double, stock insuffisant puis rejeu, appareil révoqué, employé suspendu |
| Restauration | `phase9-restore.db-spec.ts` : exige `age` et `pg_dump` 16 ; leur absence fait échouer le test |
| Gestion d'équipe | `mobile/test/features/team` |

Non couvert : appareil Android physique, imprimante, scanner et balance réels, API déployée sur Vercel, clavier et lecteur d'écran Android.
