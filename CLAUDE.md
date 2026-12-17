# TopPos — consignes pour les sessions Claude Code

1. **Lire d'abord** `MASTERPROMPT_TOPPOS.md` (spécification de référence) puis `docs/ARCHITECTURE.md`
   et `docs/DECISIONS/` (écarts et hypothèses déjà tranchés).
2. Travailler **par phases** (plan §14) ; ne pas commencer la phase suivante avant validation.
   Phase actuelle : **0 et 1 validées ; 2 (catalogue et stocks) terminée (backend + interface Flutter de base), en attente de validation** → prochaine : Phase 3 (caisse et ventes).
3. Rendre compte au format du §17 ; ne jamais présenter un test non exécuté comme réussi.

## Commandes

```bash
# Backend (backend/)
npm ci && npm run build
npm run lint && npm run format:check && npm run typecheck
npm test                                  # unitaires + e2e, sans base de données
TEST_DATABASE_ADMIN_URL=postgresql://<superuser>@localhost:5432/postgres npm run test:db   # PostgreSQL réel
npm run smoke:dist                        # handler serverless compilé

# Flutter (mobile/) — SDK épinglé : 3.50.3
flutter pub get && dart format lib test && flutter analyze && flutter test
flutter build web --release --dart-define=API_BASE_URL=https://<api>/api/v1
```

## Règles du dépôt (rappel des plus critiques)

- Aucun secret versionné. Aucun identifiant Neon dans Flutter.
- Toute modification de base = migration versionnée (`docs/DATABASE_MIGRATIONS.md`). Toute nouvelle
  table métier : `tenant_id`, RLS forcée, FK composites, test d'isolation.
- Le `tenantId` vient de l'identité authentifiée, **jamais** d'un champ client.
- Argent : `numeric`, jamais de flottants ; devise et taux enregistrés sur chaque transaction.
- Versions de dépendances épinglées ; justifier tout changement de stack (ADR).
- Ne pas déployer ni créer de ressources Vercel/Neon sans demande explicite du propriétaire.
