# Authentification et permissions

Référence de synthèse. Les décisions détaillées sont dans [ADR-004](DECISIONS/ADR-004-authentification.md) ; le
catalogue exécutable est `backend/src/access/catalog.ts` (vérifié contre la base par un test).

## Identité
- Connexion : **code entreprise (slug) + e-mail + mot de passe**. Un compte appartient à **une seule entreprise** ;
  une même personne dans deux entreprises a deux comptes indépendants.
- Le `tenantId` provient **uniquement de l'identité authentifiée** (jamais d'un champ ou d'un en-tête client).
- Jeton d'accès JWT court (15 min) sans permissions ; jeton de rafraîchissement opaque, haché, à rotation ; réutilisation
  d'un ancien jeton après 30 s = révocation de la famille. Verrouillage après échecs répétés, réponse identique pour
  entreprise/e-mail inconnus.
- Mot de passe temporaire à la création/réinitialisation (affiché une fois, changement obligatoire). Pas de
  « mot de passe oublié » par e-mail, ni MFA/SSO (limites connues, voir `SECURITY.md`).

## Autorisation
- Gardes globales **fermées par défaut** ; chaque route déclare `@RequirePermissions(...)` (**toutes** requises) ou `@Public()`.
- Les permissions sont relues en base à chaque requête : une révocation est immédiate.
- Anti-escalade : on ne peut accorder que des permissions qu'on possède ; on ne modifie ni ne suspend son propre compte ;
  le dernier propriétaire est protégé ; le rôle Propriétaire est immuable.
- Restriction de **succursale** : un utilisateur rattaché à une succursale n'accède qu'à celle-ci (`branch_forbidden`).

## Permissions (24)
| Domaine | Permissions |
|---|---|
| Ventes | `sales.view`, `sales.create`, `sales.refund`, `sales.cancel`, `sales.discount`, `sales.credit` |
| Catalogue | `products.view`, `products.create`, `products.edit`, `products.edit_price` |
| Stock | `inventory.view`, `inventory.adjust` |
| Achats et finances | `purchases.manage`, `expenses.manage`, `reports.view` |
| Clients | `customers.view`, `customers.manage` |
| Caisse | `cash.manage` |
| Administration | `users.manage`, `roles.manage`, `branches.manage`, `devices.manage`, `settings.manage`, `audit.view` |

## Rôles système par entreprise
| Rôle | Contenu |
|---|---|
| Propriétaire | toutes les permissions (immuable) |
| Administrateur | tout sauf `roles.manage` |
| Manager | ventes (dont remises, annulations, crédit), catalogue, stock, achats, dépenses, clients, caisse, rapports, appareils |
| Caissier | `sales.view`, `sales.create`, `products.view`, `customers.view`, `cash.manage` |
| Magasinier | catalogue (sans prix), stock, achats |
| Comptable | `sales.view`, `reports.view`, `expenses.manage`, `purchases.manage`, `customers.view` |
| Serveur | `sales.view`, `sales.create`, `products.view` |

Le **crédit** (`sales.credit`) et les **remises** (`sales.discount`) ne sont pas donnés au caissier. Les rôles sont modifiables
par l'entreprise (sauf Propriétaire) ; l'interface masque les entrées de menu sans permission, mais **le serveur reste l'autorité**.

## Super administrateur éditeur
Réservé à l'éditeur, jamais attribuable dans une entreprise. **Non implémenté** (Phase 7) : la création d'entreprise passe
par `npm run provision:tenant`.
