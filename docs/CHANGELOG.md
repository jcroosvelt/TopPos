# Changelog

## [Phase 0] — 2026-12-17 — Fondations

### Ajouté
- **Backend** (`backend/`) : NestJS 11, configuration validée (zod), helmet, CORS, rate limiting
  indicatif, `ValidationPipe` strict, erreurs structurées, `X-Request-Id`, OpenAPI, sondes
  `GET /api/v1/health` et `/health/ready`, handler serverless Vercel.
- **Base** : schéma multi-tenant initial (19 tables), migration `20261217000000_init_multi_tenant`
  (RLS forcée, FK composites, journaux append-only, CHECK, rôle applicatif `toppos_app`),
  script de retour arrière, script de création du rôle.
- **Flutter** (`mobile/`) : Web + Android, Riverpod, go_router, thème de marque (contrastes AA
  testés), configuration par `--dart-define` (HTTPS obligatoire en release), écran d'accueil de
  vérification de l'API.
- **CI** : `backend-ci.yml`, `mobile-ci.yml`.
- **Documentation** : ARCHITECTURE, DATABASE_SCHEMA, DATABASE_MIGRATIONS, DEPLOYMENT, SECURITY,
  BRAND, ADR-001/002/003.

### Défauts trouvés et corrigés pendant la phase
- Handler serverless : le chemin d'échec utilisait `res.status()` (inexistant sur un `ServerResponse`
  brut) → API Node native.
- Version de l'API affichée `unknown` une fois compilée → import JSON typé.
- `GRANT … ON ALL TABLES` donnait des droits sur `_prisma_migrations` → révoqués.
- Contraste bleu de marque / orange insuffisant (3,9:1) → bleu nuit `#001F4D` (5,35:1).
- Riverpod 3 relance automatiquement les providers en échec : l'erreur n'était jamais affichée →
  relance automatique désactivée sur la sonde de santé.

### Vérifications exécutées (voir compte rendu de la phase)
Backend : lint, format, types, build, 30 tests unit/e2e, 29 tests PostgreSQL réels, smoke du build.
Flutter : analyse (`--fatal-infos`), 25 tests, build Web release, **APK debug Android** (SDK Android installé dans le conteneur de travail).

### Non réalisé / reporté
Déploiement réel Vercel et Neon (action externe à autoriser), exécution réelle des workflows
GitHub, authentification (Phase 1), icône d'application (logo source non exploitable).
