# Migrations de base de données

- Toute modification passe par une migration versionnée dans `backend/prisma/migrations/`.
- Flux : modifier `schema.prisma` → `prisma migrate diff --from-config-datasource --to-schema …
  --script` (ou `migrate dev` en local) → **relire** le SQL → y ajouter à la main RLS, CHECK, triggers
  (non exprimables dans Prisma) → commit.
- Chaque nouvelle table métier **doit** : porter `tenant_id`, activer + forcer la RLS avec la
  politique `tenant_isolation`, et utiliser des clés étrangères composites `(tenant_id, id)`.
- Les tables d'historique (audit, mouvements validés) **retirent** `UPDATE/DELETE` au rôle `toppos_app`.
- La CI applique les migrations sur une base vierge, vérifie l'absence de dérive avec
  `schema.prisma`, et teste l'aller-retour `up → down → up`
  (`test/db/migration-roundtrip.db-spec.ts`).
- **Retour arrière :** Prisma n'en fournit pas. Un script `prisma/rollbacks/<migration>.down.sql`
  accompagne chaque migration lorsque c'est raisonnable. Ceux-ci sont destinés aux environnements
  **sans données de production** ; en production, on corrige par une nouvelle migration
  (« roll-forward »).
- Le rôle des migrations (propriétaire) est distinct du rôle applicatif `toppos_app`.
