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

## Tests obligatoires à venir (master prompt §5.7)
Vente hors ligne, crash après vente, redémarrage, requête répétée, réponse perdue, synchronisation
partielle, mise à jour avec opérations en attente, deux appareils vendant le même article,
révocation d'appareil, restauration de sauvegarde. Prévus en Phases 3-4 et 9.
