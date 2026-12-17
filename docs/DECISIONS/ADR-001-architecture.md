# ADR-001 — Architecture générale, versions et organisation du dépôt

- **Statut :** Acceptée. Monorepo **confirmé par le propriétaire** le 2026-12-17 (à rouvrir si accès différenciés, cycles de versions indépendants ou équipes distinctes).
- **Date :** 2026-12-17

## Contexte
Le master prompt impose Flutter (Web + Android), NestJS sur Vercel serverless, Neon PostgreSQL,
GitHub Actions. Il suggère trois dépôts (`toppos-mobile`, `toppos-backend`, `toppos-docs`) et
précise que le backend doit être validé par un prototype avant d'être retenu sur Vercel.

## Décisions

1. **Backend : NestJS 11 (CommonJS), pas NestJS 12.** NestJS 12 est publié en ESM uniquement
   (`"type": "module"`), ce qui impose une chaîne de build/test différente (Jest ESM, extensions
   d'import) et réduit l'écosystème éprouvé. NestJS 11 est stable, bien documenté et compatible
   avec Prisma 7 et le runtime Vercel. Migration vers 12 : à évaluer plus tard (ADR dédiée).
2. **Monorepo (`backend/`, `mobile/`, `docs/`) au lieu de trois dépôts.** Raisons : l'accès de
   travail est limité à ce dépôt ; un dépôt unique permet des PR atomiques qui modifient contrat API
   et client ; la CI est filtrée par chemin. Les trois dossiers sont indépendants (aucun import
   croisé), donc **séparables en trois dépôts sans réécriture** si le propriétaire le souhaite.
3. **TypeScript 5.9, pas 7.** TypeScript 7 (compilateur natif) n'est pas supporté par `ts-jest`
   (`typescript < 7`) ni par l'ensemble de l'outillage Nest. Versions **épinglées exactement**
   (`package.json` sans `^`) pour des builds reproductibles ; mises à jour via PR.
4. **Flutter 3.50.3 / Dart 3.14** (version stable courante), épinglée dans la CI.
5. **Prototype Vercel :** validé localement (voir ARCHITECTURE §3.1) ; déploiement réel en attente
   des projets Vercel/Neon du propriétaire.
6. **Backend = fonction unique `api/index.js`** qui charge le build `tsc`, afin que Vercel exécute
   le code testé et que les décorateurs/métadonnées Nest ne dépendent pas d'une recompilation.

## Écarts et incohérences du master prompt (hypothèses retenues)

| # | Constat | Décision |
| --- | --- | --- |
| 1 | §6.1 liste « Inscription et création d'entreprise », ce qui contredit §3 (aucune inscription publique) | **§3 prévaut.** Les entreprises sont créées par l'éditeur (Phase 7) ; la « création d'entreprise » de §6.1 est interne |
| 2 | §13 : dépôt `toppos-mobile` « Flutter Android » alors que §4.1 impose Web + Android | `mobile/` cible **Web et Android** |
| 3 | §10 : « concevoir d'abord pour Android » alors que le Web est une cible de première classe | Interface responsive ; priorité d'usage Android conservée |
| 4 | §17 cite `MASTERPROMPT.md`, le fichier s'appelle `MASTERPROMPT_TOPPOS.md` | Le nom réel fait foi ; `CLAUDE.md` le référence |
| 5 | §12 impose des JWT et un rate limiting « sur les endpoints exposés » ; en serverless les compteurs mémoire sont par instance | Rate limiting indicatif en Phase 0 + WAF Vercel ; compteur partagé à étudier en Phase 1 |
| 6 | Identifiant d'application Android non précisé | `app.toppos.pos` **provisoire**, à valider avant publication |
| 7 | Identité visuelle : « ne pas inventer de logo » ; le logo fourni est un rendu avec fond et halo, pas un actif vectoriel | Couleurs de marque extraites ; logo conservé comme référence dans `docs/brand/` ; **icône d'application non générée** en attendant un fichier source propre (SVG/PNG transparent) |

## Conséquences
Voir ADR-002 (base de données) et ADR-003 (synchronisation).
