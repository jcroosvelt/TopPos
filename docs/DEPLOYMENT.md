# Déploiement

> Statut : **base Neon à jour (16 migrations, 2026-12-23)** ; API Vercel et Web **non déployées**.
> Projet Neon `toppos` (`still-math-18682079`, aws-us-east-1, PostgreSQL 16, branche `main` par défaut).
> Les 16 migrations (Phases 0 à 8) y sont appliquées et enregistrées dans `_prisma_migrations`. Si le port 5432 est fermé :
> `DIRECT_URL='<url propriétaire>' npm run migrate:neon-https` (HTTPS), compatible avec `prisma migrate deploy`. Rôle `toppos_app` créé **sans mot de passe** (connexion impossible
> tant qu'il n'est pas défini) : le définir dans la console Neon (Roles → Reset password), puis construire
> `DATABASE_URL` avec l'hôte pooler. Aucun secret n'est versionné ni consigné ici. Aucune entreprise
> provisionnée pour l'instant.

## 1. Environnements

| Environnement | Base Neon | Usage |
| --- | --- | --- |
| Development | branche Neon `dev` (ou PostgreSQL local) | développement quotidien |
| Preview/Staging | branche Neon par PR ou `staging` | recette, jamais de données de production |
| Production | projet/branche `production` | clients réels, une installation par entreprise (master prompt §3) |

Aucune donnée de production dans les tests ordinaires.

## 2. Variables d'environnement (backend)

Voir `backend/.env.example`. **Aucune valeur n'est versionnée.** Les valeurs sont saisies dans
Vercel (Project → Settings → Environment Variables), une valeur distincte par environnement.

| Variable | Rôle |
| --- | --- |
| `DATABASE_URL` | URL **poolée** Neon (`-pooler`), rôle `toppos_app` — runtime de l'API |
| `DIRECT_URL` | URL **directe** Neon, rôle propriétaire — migrations uniquement (CI/manuel, pas exposée à l'API) |
| `CORS_ORIGINS` | origines autorisées (jamais `*` en production : refusé au démarrage) |
| `SWAGGER_ENABLED` | `false` recommandé en production tant que l'API n'est pas publique |
| `JWT_SECRET` | **secret** de signature des jetons d'accès (≥ 32 caractères aléatoires, distinct par environnement) |
| `ACCESS_TOKEN_TTL_SECONDS`, `REFRESH_TOKEN_TTL_DAYS`, `LOGIN_MAX_FAILURES`, `LOGIN_LOCK_MINUTES`, `PASSWORD_SCRYPT_LOG_N` | durées et coûts d'authentification (défauts : 900 s, 30 j, 5, 15 min, 17) |
| `PLATFORM_TOKEN_TTL_SECONDS` | durée du jeton de l'éditeur (défaut 1800 s) |
| `DB_POOL_MAX`, `THROTTLE_*`, `LOG_LEVEL` | réglages |

L'application Flutter ne reçoit **jamais** d'identifiants Neon : uniquement `API_BASE_URL`.

## 3. Mise en place de la base Neon (une fois par environnement)

1. Créer le projet/la branche Neon.
2. **Créer d'abord le rôle applicatif** (non propriétaire, sans contournement de la RLS) :
   `psql "$DIRECT_URL" -v app_password="$MOT_DE_PASSE_GENERE" -f backend/scripts/create-app-role.sql`
   (la migration accorde les privilèges à `toppos_app` si le rôle existe déjà ; s'il est créé
   après, les `GRANT` de la section 4 de la migration doivent être rejoués manuellement).
3. Appliquer les migrations avec le rôle propriétaire :
   `cd backend && DIRECT_URL='<url directe>' npx prisma migrate deploy`
4. Construire `DATABASE_URL` avec le rôle `toppos_app` et l'hôte **pooler**.
5. Vérifier : `SELECT rolsuper, rolbypassrls FROM pg_roles WHERE rolname='toppos_app'` → `f | f`.

> Sur Neon, le rôle créé par défaut a des droits étendus : ne pas l'utiliser comme rôle applicatif.

### 3 bis. Créer une entreprise cliente (éditeur uniquement)
Pas d'inscription publique. Avec `DATABASE_URL` (rôle `toppos_app`) et `JWT_SECRET` définis :
```bash
cd backend
npm run provision:tenant -- --slug demo --name "Demo SARL" --currency HTG \
  --owner-email patron@exemple.com --owner-name "Jean Patron" \
  --sectors pharmacy,wholesale      # facultatif : extensions au contrat
```
Le mot de passe temporaire est affiché **une seule fois** : le transmettre par un canal sûr ; le
propriétaire devra le changer à la première connexion. Génération d'un secret : `openssl rand -base64 48`.

## 4. API sur Vercel

Projet Vercel pointant sur le dossier **`backend/`** (Root Directory = `backend`). `vercel.json`
fournit : build `npm run build` (génère le client Prisma puis compile), réécriture `/api/*` →
fonction `api/index.js`, durée max 30 s.

Vérification post-déploiement :

```bash
curl -fsS https://<domaine>/api/v1/health          # 200, {"status":"ok",...}
curl -fsS https://<domaine>/api/v1/health/ready    # 200 si la base répond, 503 sinon
```

Prérequis à valider au premier déploiement (non testables hors Vercel) :

- le client Prisma généré est bien inclus dans le bundle de la fonction ;
- latence à froid (cold start) acceptable ; sinon réduire les dépendances ou régler la région
  Vercel au plus près de la région Neon.

## 5. Application Web sur Vercel

Projet distinct, Root Directory = `mobile/`. Le build Flutter se fait en CI (Vercel n'a pas Flutter) ;
les fichiers `build/web` sont déployés. Ajouter dans le déploiement un `vercel.json` réécrivant
toutes les routes vers `index.html` (nécessaire pour `usePathUrlStrategy`) :

```json
{ "rewrites": [{ "source": "/(.*)", "destination": "/index.html" }] }
```

## 6. Android

Les APK/AAB sont construits par GitHub Actions, jamais hébergés sur Vercel. La signature de
release utilise **uniquement** des secrets GitHub (keystore encodé, mots de passe) ; aucun
keystore dans le dépôt. Le workflow de publication (distinct du Web) sera ajouté avec la
première version distribuable. Identifiant d'application provisoire : `app.toppos.pos`
(**à valider avant toute publication** : il est définitif une fois sur le Play Store).

## 7. CI GitHub Actions

| Workflow | Contenu |
| --- | --- |
| `backend-ci.yml` | `prisma validate`, lint, format, types, build, tests unitaires/e2e, **tests PostgreSQL réels**, smoke test du build, audit |
| `mobile-ci.yml` | format, analyse (`--fatal-infos`), tests, build Web ; job Android distinct (APK debug) |

Les workflows n'ont pas encore tourné sur GitHub : leurs commandes ont été exécutées localement
une à une (voir CHANGELOG). Les déploiements automatiques (Web, API, Android) sont volontairement
absents : étapes distinctes à ajouter quand les projets Vercel/Neon et les secrets existent.

## 8. Reproduire localement

```bash
# Backend
cd backend && cp .env.example .env     # puis renseigner des valeurs locales
npm ci && npm run build && npm test
TEST_DATABASE_ADMIN_URL=postgresql://<superuser>:<pwd>@localhost:5432/postgres npm run test:db

# Flutter
cd mobile && flutter pub get && flutter analyze && flutter test
flutter build web --release --no-web-resources-cdn --dart-define=API_BASE_URL=https://<api>/api/v1
```
