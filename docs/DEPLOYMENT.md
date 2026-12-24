# Déploiement

> Statut : **base Neon à jour (17 migrations, 2026-12-23)** ; API Vercel et Web **autorisées, pas encore déployées** (projets à créer par le propriétaire, §5).
> Projet Neon `toppos` (`still-math-18682079`, aws-us-east-1, PostgreSQL 16, branche `main` par défaut).
> Les 17 migrations (Phases 0 à 9) y sont appliquées et enregistrées dans `_prisma_migrations`. Si le port 5432 est fermé :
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
| `TRUST_PROXY_HOPS` | nombre de proxys de confiance devant l'API (défaut : 1 sur Vercel, 0 ailleurs). Trop élevé, un client pourrait falsifier son adresse |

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

Projet distinct, Root Directory = `mobile`. `mobile/vercel.json` fournit le build (`scripts/vercel-build.sh` : installe Flutter
3.50.3, commit vérifié, puis compile), la réécriture de toutes les routes vers `index.html` et les en-têtes de sécurité (CSP,
HSTS, anti-cadre). Une seule variable : `API_BASE_URL=https://<api>/api/v1` ; absente ou sans HTTPS, le build échoue.
Changer de version de Flutter = modifier `VERSION` et `COMMIT` dans ce script, et les workflows.

### Première mise en ligne (console Vercel, compte du propriétaire)

1. Neon → Roles → `toppos_app` → Reset password, puis copier l'URL **poolée** de ce rôle.
2. Vercel → Add New → Project → `TopPos`, nom `toppos-api`, Root Directory `backend`, variables `DATABASE_URL`, `JWT_SECRET`
   (64 caractères aléatoires), `CORS_ORIGINS` (origine du site, sans `/` final) et `SWAGGER_ENABLED=false`.
3. Même dépôt une seconde fois : nom `toppos-web`, Root Directory `mobile`, variable `API_BASE_URL`.
4. Si Vercel attribue un autre domaine, corriger `CORS_ORIGINS` et `API_BASE_URL`, puis redéployer les deux projets.

Une fois les projets liés à GitHub, **chaque envoi sur `main` met le site et l'API à jour**. Appliquer donc la migration sur Neon
avant d'envoyer un code qui en dépend. Limiter les variables à l'environnement *Production* : un aperçu ne doit jamais utiliser
la base des clients. Le plan Hobby de Vercel est réservé à un usage non commercial : passer au plan Pro avant de servir des clients.

## 6. Android

Identifiant d'application provisoire : `app.toppos.pos` (**à valider avant toute publication** : définitif une fois sur le Play Store).

**Clé de publication.** À créer une seule fois, par le propriétaire, et à conserver en deux endroits sûrs : sans elle, plus aucune
mise à jour ne peut être installée par-dessus la version en service.

```bash
keytool -genkeypair -v -keystore toppos-release.jks -alias toppos -keyalg RSA -keysize 4096 -validity 10000
```

Sur un poste : `mobile/android/key.properties` (ignoré par git) avec `storeFile` (chemin absolu), `storePassword`, `keyAlias`,
`keyPassword`. En CI : les variables `ANDROID_KEYSTORE_PATH`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`.
Sans clé, `flutter build apk --release` **échoue volontairement** : une version signée avec la clé de développement ne pourrait
jamais être mise à jour. Pour un essai rapide : `flutter build apk --debug`.

```bash
flutter build apk --release --dart-define=API_BASE_URL=https://<api>/api/v1        # installation directe
flutter build appbundle --release --dart-define=API_BASE_URL=https://<api>/api/v1  # Play Store
```

La sauvegarde automatique Android est désactivée : la base locale est chiffrée avec une clé propre au téléphone.

## 7. CI et publication

| Workflow | Contenu |
| --- | --- |
| `backend-ci.yml` | `prisma validate`, lint, format, types, build, tests unitaires/e2e, **tests PostgreSQL réels** (dont sauvegarde/restauration), smoke test, audit |
| `mobile-ci.yml` | format, analyse (`--fatal-infos`), tests, build Web ; job Android distinct (APK debug) |
| `release.yml` | sur un tag `vX.Y.Z` : APK et AAB signés avec sommes SHA-256, et build Web, **archivés** 90 jours (deux jobs indépendants) |

`release.yml` ne déploie rien : la mise en ligne du Web (Vercel) et l'envoi au Play Store restent deux gestes distincts.
À configurer dans GitHub → Settings → Secrets and variables → Actions : secrets `ANDROID_KEYSTORE_BASE64`,
`ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` ; variable `API_BASE_URL`.

**Publier une version** : mettre à jour `version:` dans `mobile/pubspec.yaml` (le nombre après `+` doit toujours augmenter) et
`backend/package.json`, compléter le CHANGELOG, vérifier les CI, puis `git tag v1.0.0 && git push origin v1.0.0`.

**Revenir en arrière** : API et Web, promouvoir le déploiement Vercel précédent. Android n'accepte pas de version inférieure :
republier l'ancien code avec un numéro supérieur. Base : corriger par une nouvelle migration (voir DATABASE_MIGRATIONS).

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

## 9. Sauvegarde et restauration

Outils : `age` et `pg_dump`/`pg_restore` **de la version du serveur (16), pas plus récents** : le script les cherche seul (`PG_BIN` pour un autre dossier). Une fois : `age-keygen -o cle-sauvegarde.txt`, à garder **hors ligne et hors du
dépôt**. Seule la clé publique (`age1…`) sert à sauvegarder ; sans la clé privée, les fichiers sont perdus.

```bash
cd backend
# Sauvegarder (lecture seule sur la base) : produit <date>.dump.age et son .sha256
BACKUP_DATABASE_URL='<url directe, rôle propriétaire>' BACKUP_RECIPIENT='age1…' npm run -s db:backup -- /chemin/sauvegardes
# Restaurer dans une base VIDE, où le rôle toppos_app existe déjà
RESTORE_DATABASE_URL='<url propriétaire de la base vide>' AGE_IDENTITY_FILE=/chemin/cle-sauvegarde.txt \
  npm run -s db:restore -- /chemin/sauvegardes/<fichier>.dump.age
```

La restauration refuse un fichier altéré, une mauvaise clé et une base non vide ; elle s'exécute en une seule transaction, vérifie
la RLS, puis change l'« époque » des données. **Procédure après incident :**

1. Couper l'API (retirer le déploiement ou `DATABASE_URL`) : aucune vente ne doit arriver pendant l'opération.
2. Restaurer dans une base neuve ; garder l'ancienne intacte.
3. Pointer `DATABASE_URL` vers la nouvelle base, rouvrir l'API, contrôler `/health/ready`.
4. Chaque caisse le détecte à sa prochaine synchronisation, recharge le catalogue et **renvoie seule** ses ventes des 14 derniers
   jours ; le serveur ignore celles qu'il a déjà.
5. À ressaisir à la main : ce qui n'existe qu'au serveur et date d'après la sauvegarde (achats, dépenses, règlements, mouvements de
   stock, ouvertures de caisse, commandes de restaurant). Une vente renvoyée sans caisse ouverte passe « à vérifier » : ouvrir la
   caisse, puis *Réessayer*.

Si la base est ramenée en arrière par Neon (*Restore* à un instant donné), exécuter ensuite `scripts/after-restore.sql` avec le rôle
propriétaire : c'est ce qui prévient les caisses.

Rythme conseillé : une sauvegarde par jour, conservée hors de Neon, et un essai de restauration par trimestre. Rien n'est planifié
automatiquement aujourd'hui.

## 10. Test de charge

`TEST_DATABASE_ADMIN_URL=… npm run test:load -- --tenants 4 --tills 10 --seconds 25 --instances 3` (base jetable, jamais la production).
Le script échoue si une vente manque, si un numéro est en double, si le stock ou la caisse ne tombent pas juste, ou si les délais dépassent les seuils.
