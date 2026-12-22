# ADR-014 — Paiements clients multi-devises

**Statut** : accepté (2026-12-19, étendu 2026-12-22). Migrations `20261228000000_multi_currency` (taux + paiements de vente) et `20261229000000_multi_currency_purchases_expenses` (règlements fournisseurs et dépenses), chacune avec retour arrière refusant s'il existe des données en devise.

## Décisions
- **Taux de change en ajout seul** (`exchange_rates`) : unités de devise de base pour 1 unité de devise étrangère (8 décimales). Le dernier taux enregistré fait foi ; l'historique est conservé.
  `POST /exchange-rates` (`settings.manage`), `GET /exchange-rates` (derniers taux, `sales.create`), `GET /exchange-rates/history` (`settings.manage`). La devise de base n'a pas de taux.
- **Paiement en devise étrangère** : `payments[].currency` optionnel (ISO 4217). Le montant saisi est alors exprimé dans cette devise ; le serveur convertit
  (`arrondi(montant × taux)`, 4 décimales) et enregistre sur `sale_payments` : montant en devise de base, `currency`, `foreign_amount`, `exchange_rate`.
  Sans taux : erreur `rate_missing` (422). Tous les calculs (total payé, monnaie, crédit, points fidélité, caisse) utilisent l'équivalent en devise de base.
- **Rejeu idempotent** : un paiement en devise est comparé à l'équivalent déjà enregistré (le taux a pu changer entre-temps).
- **Extension aux décaissements** : `currency` optionnel sur `POST /purchases` (`payments[]`), `POST /purchases/:id/payments`, `POST /purchase-orders/:id/receive` (`payments[]`) et `POST /expenses`. Même conversion (`ExchangeRatesService.convert`), même figeage devise/montant/taux ; le rejeu compare le montant saisi.
- La comptabilité reste en devise de base : l'espèce étrangère est comptée à son équivalent au taux de la vente.

## Limites
**Comptes financiers** : un compte reste tenu en devise de base (pas de compte multi-devises) ; un règlement en devise est débité à sa contre-valeur. **Monnaie rendue** : toujours en devise de base (choix assumé, évite un second arrondi). Flutter : taux (Paramètres) et choix de devise pour achats, règlements fournisseurs et dépenses (en ligne). **Pas de devise au POS** : une vente hors ligne serait convertie au taux de la synchronisation et non à celui vu par le caissier ; il faudrait figer le taux dans l'opération mise en file (changement du protocole de synchro, à décider).
