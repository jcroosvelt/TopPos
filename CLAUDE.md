# TopPos — consignes pour les sessions Claude Code

1. **Lire d'abord** `MASTERPROMPT_TOPPOS.md` (spécification de référence) puis `docs/ARCHITECTURE.md`
   et `docs/DECISIONS/` (écarts et hypothèses déjà tranchés).
2. Travailler **par phases** (plan §14) ; ne pas commencer la phase suivante avant validation.
   Phase actuelle : **0 à 8 validées ; 9 (stabilisation et publication) terminée, en attente de validation** (dernière phase du plan §14).
3. Rendre compte au format du §17 ; ne jamais présenter un test non exécuté comme réussi.

## Commandes

```bash
# Backend (backend/)
npm ci && npm run build
npm run lint && npm run format:check && npm run typecheck
npm test                                  # unitaires + e2e, sans base de données
TEST_DATABASE_ADMIN_URL=postgresql://<superuser>@localhost:5432/postgres npm run test:db   # PostgreSQL réel
npm run smoke:dist                        # handler serverless compilé
TEST_DATABASE_ADMIN_URL=… npm run test:load   # charge, base jetable (≈ 1 min)
npm run -s db:backup | db:restore         # sauvegardes chiffrées (docs/DEPLOYMENT.md §9 ; exige age, pg_dump ≥ 16)

# Flutter (mobile/) — SDK épinglé : 3.50.3
flutter pub get && dart format lib test && flutter analyze && flutter test
flutter build web --release --no-web-resources-cdn --dart-define=API_BASE_URL=https://<api>/api/v1
```

## Règles du dépôt (rappel des plus critiques)

- Aucun secret versionné. Aucun identifiant Neon dans Flutter.
- Toute modification de base = migration versionnée (`docs/DATABASE_MIGRATIONS.md`). Toute nouvelle
  table métier : `tenant_id`, RLS forcée, FK composites, test d'isolation.
- Le `tenantId` vient de l'identité authentifiée, **jamais** d'un champ client.
- Argent : `numeric`, jamais de flottants ; devise et taux enregistrés sur chaque transaction.
- Versions de dépendances épinglées ; justifier tout changement de stack (ADR).
- Neon : appliquer chaque nouvelle migration sans attendre de demande (autorisation permanente du propriétaire).
  Vercel : ne rien déployer ni créer sans sa demande explicite.
