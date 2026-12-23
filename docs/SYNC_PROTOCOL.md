# Protocole de synchronisation (Phase 4)

Deux routes, authentifiées, permission `sales.create`. Le `tenantId` vient toujours du jeton, jamais du corps.
L'appareil est celui du jeton (`deviceId`) : un jeton sans appareil reçoit 400 `device_required` sur le push.

## `POST /sync/push`
Corps : `{ "operations": [ ... ] }` — 1 à 50 opérations (sinon 400).

| Champ | Règle |
| --- | --- |
| `id` | `[A-Za-z0-9._:-]{8,64}` — **clé d'idempotence**, créée à la validation de la vente |
| `type` | `sale.create` (seul type pris en charge) |
| `schemaVersion` | `1` |
| `createdAt` | ISO 8601 UTC, instant de la vente sur l'appareil |
| `branchId` | optionnel |
| `originalUserId` | optionnel : auteur de la vente quand un responsable (`sales.cancel`) l'envoie à sa place. La vente est rattachée à la caisse du responsable, l'auteur est gardé dans `sync_operations.original_user_id` et l'audit |
| `payload` | exactement un `CreateSaleDto` : `lines[{variantId, quantity, priceTier?}]`, `payments[{methodId, amount}]` (champs inconnus refusés) |

Réponse : **toujours HTTP 200** pour un lot bien formé ; un résultat par opération :
`{ id, status, saleId?, number?, total?, code?, message?, replayed? }`.

| `status` | Sens | Côté appareil |
| --- | --- | --- |
| `synced` | vente enregistrée (ou déjà enregistrée : `replayed: true`) | opération confirmée, numéro officiel conservé |
| `needs_review` | refus métier récupérable (stock insuffisant, caisse fermée, article inconnu, `operation_too_old`…) | conservée, visible, rejouable par l'utilisateur |
| `failed` | opération invalide (`invalid_payload`) ou identifiant pris par un autre appareil (`operation_owned_by_other_device`) | conservée, visible |
| `retry` | erreur serveur transitoire, ou `time_budget` : lot interrompu après 10 s | reste `pending` ; `time_budget` repart dans le même cycle, le reste au suivant |

Règles serveur :
- Chaque opération est traitée dans **sa propre transaction** : l'échec de l'une n'annule pas les autres.
- Rejeu d'une opération `synced` : même résultat mémorisé, `replayed: true`, **aucun** second effet (vente, paiement, mouvement de stock).
  L'unicité `(tenant_id, idempotency_key)` est garantie par la base ; deux envois simultanés ne créent qu'une vente.
- Un identifiant déjà utilisé par un **autre appareil** n'est pas rejoué : `failed` / `operation_owned_by_other_device`, sauf reprise par un responsable.
- Reprise sans le droit `sales.cancel` : `permission_denied` ; auteur inconnu dans l'entreprise : `unknown_author`.
- Serveur saturé : HTTP 503 `server_busy` et `Retry-After` ; le lot entier reste en attente.
- `occurredAt` de la vente = min(`createdAt`, maintenant) ; au-delà de 30 jours : `needs_review` / `operation_too_old`.
- Aucune opération n'est supprimée côté serveur ; `sync_operations` garde statut, tentatives, dernier code et résultat.
- Erreurs globales : 400 (lot invalide, `device_required`), 401 (jeton), 403 (permission / appareil révoqué).

## `GET /sync/pull?cursor=&limit=&branchId=&lastOp=`
`branchId` absent : succursale de l'utilisateur, sinon celle de sa caisse ouverte, sinon l'unique active, sinon `null` (pas de soldes).
`sectors` : réglages des extensions actives, jeu complet à chaque fois ; `null` sans extension.

- `cursor` : ISO 8601 renvoyé par l'appel précédent (absent = tout). `limit` 1–500 (défaut 200).
- `branchId` : succursale des soldes ; un utilisateur rattaché à une succursale ne peut pas en demander une autre (403 `branch_forbidden`).
- Réponse : `products` (modifiés depuis le curseur, avec variantes et codes-barres, **sans prix d'achat**), `categories`,
  `paymentMethods` (complets), `balances` (soldes complets de la succursale, ou `null` sans succursale),
  `business {name, currency}`, `branch {id, name}`, `branchId`, `cursor`, `hasMore`, `serverTime`,
  `dataEpoch` (identifiant des données, change après une restauration) et `lostOperations` (vrai si `lastOp`, dernière vente confirmée connue de l'appareil, est inconnue du serveur).
- Tri `updated_at, id` ; `hasMore` si la page est pleine. Les modifications de variantes/codes-barres font avancer `updated_at` du produit.
- Le client n'avance son curseur **qu'après** l'écriture complète de la page ; une réponse illisible laisse le curseur intact.

## Comportement du client
1. À la connexion, au démarrage, toutes les 20 s et après chaque vente : cycle **push puis pull**, un seul à la fois.
2. Opérations `in_progress` trouvées au démarrage (anciennes versions) : remises en `pending` ; le rejeu est sans risque grâce à l'idempotence.
3. Lots de 50 ; une opération n'est envoyée qu'avec l'identité (entreprise + utilisateur) qui l'a créée, ou du responsable qui l'a explicitement reprise.
4. Erreur réseau : tout reste `pending` (`lastCode: offline`). Refus global (403…) : idem, avec le code conservé et affiché.
5. Les opérations `synced` ne sont purgées qu'après 14 jours ; jamais les autres.
6. Soldes : après chaque pull, les ventes non confirmées sont retirées de nouveau des soldes affichés.
7. `dataEpoch` différent de celui mémorisé, ou `lostOperations` : le serveur a été restauré. En une transaction, l'appareil efface le
   curseur et le catalogue et remet en file **toutes** ses ventes `synced` encore gardées, puis pousse et relit dans le même cycle.
   Les ventes déjà présentes reviennent `replayed`. Un message l'indique sur l'écran Synchronisation.
