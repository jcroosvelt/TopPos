# ADR-002 — Base de données : Prisma 7, driver `pg`, RLS, clés composites

- **Statut :** Acceptée
- **Date :** 2026-12-17

## Contexte
Neon PostgreSQL, serverless, multi-tenant, données financières. L'isolation entre entreprises et
l'intégrité des journaux sont des exigences critiques (master prompt §4.3, §7, §8.6).

## Options
- **ORM :** Prisma 7 (adaptateur de pilote `@prisma/adapter-pg`) · Drizzle · TypeORM.
- **Isolation :** filtre applicatif seul · RLS seule · **les deux**.
- **Intégrité inter-tenants :** convention de code · **FK composites `(tenant_id, id)`**.

## Décision
1. **Prisma 7 + `@prisma/adapter-pg`** sur l'URL **poolée** Neon ; migrations avec l'URL **directe**.
   Prisma 7 n'embarque plus de moteur de requêtes natif (pas de binaire à télécharger à l'exécution),
   ce qui convient mieux à un bundle serverless.
2. **Deux couches d'isolation** : filtre `tenantId` explicite **et** RLS `FORCE` avec contexte
   transactionnel (`set_config(..., true)`). Échec fermé : sans contexte, zéro ligne.
3. **Rôle applicatif `toppos_app`** non propriétaire, `NOBYPASSRLS`, privilèges minimaux
   (journaux en `SELECT, INSERT` seulement, aucun accès à `_prisma_migrations`).
4. **FK composites** pour toutes les relations internes à un tenant : un `INSERT` ne peut pas
   relier deux tenants, même si le code applicatif se trompe.
5. **Journaux append-only** par trigger + privilèges (défense en profondeur).
6. **SQL de durcissement écrit à la main** dans la migration (RLS, CHECK, triggers), car non
   exprimable dans `schema.prisma` ; la CI vérifie qu'il n'introduit pas de dérive Prisma.

## Conséquences
- (+) Une régression d'isolation est détectée par les tests : une mutation volontaire (RLS retirée
  d'une table) fait échouer 7 tests.
- (−) `withTenant` ouvre une transaction par appel ; coût acceptable, à mesurer en Phase 9.
- (−) Les superutilisateurs contournent la RLS : discipline de rôles documentée dans DEPLOYMENT.
- (−) Le login (avant connaissance du tenant) demandera une fonction `SECURITY DEFINER` étroite
  (point ouvert Phase 1).
- (−) Les retours arrière SQL sont fournis pour les environnements sans données uniquement.
