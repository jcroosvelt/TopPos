# ADR-014 — Paiements clients multi-devises

**Statut** : accepté (2026-12-19). Migration `20261228000000_multi_currency` (+ retour arrière : refuse si des taux ou des paiements en devise existent).

## Décisions
- **Taux de change en ajout seul** (`exchange_rates`) : unités de devise de base pour 1 unité de devise étrangère (8 décimales). Le dernier taux enregistré fait foi ; l'historique est conservé.
  `POST /exchange-rates` (`settings.manage`), `GET /exchange-rates` (derniers taux, `sales.create`), `GET /exchange-rates/history` (`settings.manage`). La devise de base n'a pas de taux.
- **Paiement en devise étrangère** : `payments[].currency` optionnel (ISO 4217). Le montant saisi est alors exprimé dans cette devise ; le serveur convertit
  (`arrondi(montant × taux)`, 4 décimales) et enregistre sur `sale_payments` : montant en devise de base, `currency`, `foreign_amount`, `exchange_rate`.
  Sans taux : erreur `rate_missing` (422). Tous les calculs (total payé, monnaie, crédit, points fidélité, caisse) utilisent l'équivalent en devise de base.
- **Rejeu idempotent** : un paiement en devise est comparé à l'équivalent déjà enregistré (le taux a pu changer entre-temps).
- La comptabilité reste en devise de base : l'espèce étrangère est comptée à son équivalent au taux de la vente.

## Limites
Ventes uniquement (achats, dépenses, comptes financiers restent en devise de base) ; pas de rendu de monnaie en devise étrangère (la monnaie est rendue en devise de base) ; pas d'écran Flutter dédié.
