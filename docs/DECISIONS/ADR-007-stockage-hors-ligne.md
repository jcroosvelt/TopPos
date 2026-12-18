# ADR-007 — Stockage local hors ligne (Phase 4)

Statut : accepté (Phase 4). Complète et finalise l'ADR-003.

## Contexte
Le cahier des charges demande SQLite (Drift) sur Android et un équivalent persistant sur le Web.
Drift sur le Web exige des ressources WebAssembly (sqlite3.wasm, worker) servies avec des en-têtes
précis, plus de la génération de code ; cela alourdit le déploiement Vercel et la chaîne de build épinglée.

## Décisions
1. **Moteur : `sembast`** (Dart pur, base de documents JSON). Une seule base de code pour les deux cibles :
   fichier dans le dossier privé de l'application sur Android (`sembast_io` + `path_provider`),
   **IndexedDB** sur le Web (`sembast_web`), mémoire dans les tests (`sembast_memory`, livré avec `sembast`).
   Versions : `sembast ^3.10.3+1`, `sembast_web ^2.4.7`, `path_provider ^2.1.7` (résolues et figées dans `pubspec.lock`).
   **Écart assumé** par rapport à « SQLite/Drift » : pas de SQL local ; les besoins de Phase 4
   (file d'envoi, cache de catalogue, soldes) sont des accès par clé et de petits filtres.
   Si des rapports locaux lourds deviennent nécessaires, ce choix sera réexaminé (migration de stockage à prévoir).
2. **Stockage non persistant** : si l'ouverture échoue (navigation privée, quota), l'application bascule sur une
   base mémoire **et l'affiche** (« stockage non persistant ») ; elle ne plante pas et ne prétend pas être durable.
3. **Un reçu local est écrit d'un bloc** (opération + reçu + stock indicatif) dans une seule transaction locale,
   avant tout appel réseau : un arrêt brutal ne laisse ni vente sans opération, ni opération sans reçu.
4. **Identifiant d'opération = clé d'idempotence**, créé à la validation de la vente (pas à chaque essai).
5. **Conflits de stock entre appareils déconnectés : jamais résolus en silence.** Le serveur applique les ventes
   dans l'ordre d'arrivée ; une vente qui ne passe plus (stock insuffisant, caisse fermée…) devient `needs_review`,
   reste visible, et ne se rejoue que sur action explicite (« Réessayer ») après correction (ex. réapprovisionnement).
   Pas de stock négatif forcé.
6. **Horloge** : la vente garde l'instant saisi sur l'appareil (`occurred_at`), borné par le serveur à « maintenant »
   (appareil en avance) ; une opération de plus de 30 jours est envoyée en `needs_review` (`operation_too_old`).
   `created_at` reste l'instant de réception, `occurred_at` sert aux rapports et à la session de caisse.
7. **Curseur** : horodatage ISO du dernier produit modifié (`updated_at`, tri `updated_at, id`), page de 200 (max 500).
   Les modifications de variantes et de codes-barres « touchent » le produit pour entrer dans le curseur.
   Limite connue : plus de `limit` lignes avec exactement le même `updated_at` bloqueraient la pagination
   (le client plafonne à 20 pages par cycle ; aucune écriture ne produit ce cas aujourd'hui).
8. **Restauration d'une sauvegarde serveur** : si `serverTime` recule de plus d'une minute par rapport à la
   synchronisation précédente, le client abandonne son curseur et recharge tout le catalogue.
9. **Confidentialité** : le prix d'achat n'est **jamais** envoyé aux appareils de vente (`/sync/pull` ne l'inclut pas).
   Aucun jeton ni mot de passe dans la base locale (les jetons restent dans le stockage sécurisé).
10. **Chiffrement au repos : non fait en Phase 4.** La base locale (ventes, catalogue sans coûts, profil non secret)
    n'est pas chiffrée ; elle est protégée par le bac à sable de l'application (Android) ou du navigateur (Web).
    Risque accepté et documenté pour un appareil perdu/partagé ; chiffrement (codec sembast + clé dans
    le stockage sécurisé) prévu avec le durcissement (Phase 9). Le cache d'une entreprise est purgé quand une autre se connecte.
11. **Licence hors ligne** : le module de licences n'existe pas encore ; aucune échéance hors ligne n'est appliquée.
    La tolérance sera définie avec ce module. Seule limite actuelle : 30 jours pour une opération en file.
12. **Session de l'utilisateur hors ligne** : au redémarrage sans réseau, la session reprend avec le **dernier profil
    connu** si le jeton de rafraîchissement est encore présent (le serveur reste l'autorité dès qu'il est joignable ;
    un refus serveur déconnecte). Sans profil en cache, retour à la connexion.

## Conséquences
- Seule `sale.create` est synchronisée. Annulation, retour, mouvements de stock, ouverture/clôture de caisse
  restent **en ligne uniquement**.
- Le stock affiché hors ligne est **indicatif** (dernier solde connu − ventes locales non confirmées).
