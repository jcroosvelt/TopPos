# TopPos

Application de point de vente (POS) et de gestion commerciale — **Web et Android**, hors connexion
d'abord. Installation privée réalisée exclusivement par l'éditeur.

![Logo TopPos](docs/brand/logo.svg)

| Dossier | Contenu |
| --- | --- |
| [`backend/`](backend) | API NestJS (Vercel serverless) + Prisma + Neon PostgreSQL |
| [`mobile/`](mobile) | Application Flutter (Web + Android) |
| [`docs/`](docs) | Architecture, schéma, déploiement, sécurité, décisions (ADR) |

Spécification de référence : [`MASTERPROMPT_TOPPOS.md`](MASTERPROMPT_TOPPOS.md).
État d'avancement : **version 1.0.0, Phase 9** terminée, en attente de validation (voir [`docs/CHANGELOG.md`](docs/CHANGELOG.md)).
Utilisateurs : [`docs/USER_GUIDE.md`](docs/USER_GUIDE.md).

## Démarrage rapide

```bash
# API (Node ≥ 22)
cd backend && npm ci && npm run build && npm test

# Application (Flutter 3.50)
cd mobile && flutter pub get && flutter test
```

Détails, variables d'environnement et déploiement : [`docs/DEPLOYMENT.md`](docs/DEPLOYMENT.md).
