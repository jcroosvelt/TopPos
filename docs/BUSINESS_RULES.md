# Règles métier

Règles appliquées **par le serveur** (autorité). Le client n'en fait que des estimations pour l'affichage et le hors ligne.

## Argent
- Montants en `numeric` (jamais de flottant), transmis en **chaînes décimales**. Devise de base de l'entreprise et taux (1) enregistrés
  sur chaque transaction. Arrondi monétaire : 2 décimales, demi vers le haut. Multi-devises : non géré.
- Aucun solde n'est stocké : il se **calcule** à partir de journaux en ajout seul (clients, fournisseurs, trésorerie, stock, caisse).
  Une correction est une **nouvelle écriture de signe opposé**.

## Ventes
- Totaux : sous-total (brut) − remises + taxes ; la **taxe porte sur le net** (après remise). Remise par ligne, en montant ou en
  pourcentage (exclusifs), jamais supérieure à la ligne, droit `sales.discount`. Prix de gros : `priceTier`.
- Paiement : somme des paiements ≥ total, sauf **vente à crédit** ; la monnaie n'est rendue que sur un paiement en espèces.
- Une vente est **idempotente** (`Idempotency-Key`) : un rejeu ne crée ni doublon ni second effet.
- Annulation (`sales.cancel`) : impossible s'il existe des retours ; restitue le stock, contre-passe la créance et les mouvements de caisse.
- Retour/remboursement (`sales.refund`) : par ligne, jamais au-delà de la quantité vendue ni du total encaissé ; le dernier retour
  d'une ligne reçoit le reliquat exact (pas de dérive d'arrondi) ; le stock revient ; remboursement en espèces = sortie de caisse
  (espèces suffisantes exigées).

## Crédit client
- Limite par client (0 = aucun crédit), vérifiée sous verrou de la fiche client. Droit `sales.credit`.
- **Retour sur vente à crédit** : la valeur retournée réduit d'abord la créance restante de la vente ; le reste est remboursé.
- Règlement d'une créance ≤ solde dû ; espèces → entrée en caisse ouverte ; autre moyen → compte de trésorerie.
- Une annulation ou un règlement dépassant la dette peut rendre le solde créditeur : c'est une **avance en faveur du client**.

## Caisse
- Une session ouverte par caissier et succursale ; ventes et remboursements en espèces y sont rattachés ; clôture : attendu − compté = écart,
  conservé. Pas de vente sans session ouverte.

## Stock
- Mouvements en ajout seul ; le solde est dérivé ; pas de stock négatif sur un article suivi (`insufficient_stock`) ; entrées d'achat et
  retours = mouvement `receipt`. Articles à quantité entière ou décimale selon l'unité.

## Achats, dépenses
- Un achat crée l'entrée de stock, la dette fournisseur et les paiements ; reste dû = total − paiements ; règlement ≤ reste dû.
- Une dépense débite un compte de trésorerie ; annulation une seule fois (écriture inverse).

## Rapports
- Lecture seule, calculés à la demande ; définitions dans [ADR-009](DECISIONS/ADR-009-rapports-administration.md) ; jours dans le fuseau du commerce.

## Hors ligne
- Seule la vente (`sale.create`) est synchronisée ; le serveur revalide (limite de crédit, stock) et peut placer l'opération en
  « à vérifier » sans jamais la perdre. Voir [OFFLINE_FIRST.md](OFFLINE_FIRST.md) et [SYNC_PROTOCOL.md](SYNC_PROTOCOL.md).
