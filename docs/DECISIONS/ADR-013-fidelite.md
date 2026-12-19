# ADR-013 — Programme de fidélité

**Statut** : accepté (2026-12-19). Migration `20261227000000_loyalty` (+ retour arrière : refuse si des points ou un programme existent).

## Décisions
- **Un programme par entreprise** (`loyalty_programs`) : `spend_per_point` (montant dépensé pour 1 point), `point_value` (valeur en monnaie d'1 point à l'utilisation), `enabled`.
  Gestion : `PUT /loyalty/program` (`settings.manage`), lecture `customers.view`. Aucune nouvelle permission.
- **Journal de points en ajout seul** (`loyalty_entries`, points entiers signés) : `earn`, `redeem`, `earn_void`, `redeem_void`, `earn_return`, `redeem_refund`, `adjustment`.
  Une seule écriture `earn`/`redeem`/`earn_void`/`redeem_void` par vente (index unique partiel). Solde = somme du journal.
- **Gain** : à la création d'une vente avec client, `floor((total − payé en points) / spend_per_point)`. Calcul serveur, donc identique pour les ventes hors ligne synchronisées.
- **Utilisation** : moyen de paiement `loyalty` (type `other`), créé à l'activation du programme et désactivé avec lui. Le montant payé en points doit être un multiple de `point_value`,
  le client est obligatoire, le solde doit suffire (le client est verrouillé `FOR UPDATE` : pas de double dépense en concurrence). Rejeu idempotent comme toute vente.
- **Annulation** d'une vente : gains retirés, points restitués. **Retour** : gains retirés au prorata de la valeur retournée (plafonnés à ce qui reste gagné) ; un remboursement par le moyen
  `loyalty` restitue des points. **Ajustement manuel** (`customers.manage`, motif obligatoire) : le solde ne devient jamais négatif par un ajustement.
- Les points ne sont pas des espèces : aucun mouvement de caisse. Programme désactivé : plus de gain ni d'utilisation, les soldes sont conservés.

## Limites
Pas d'expiration des points, pas de paliers/niveaux, pas d'écran Flutter dédié (le moyen « Points fidélité » apparaît dans le POS une fois le programme actif ; saisie du client requise).
