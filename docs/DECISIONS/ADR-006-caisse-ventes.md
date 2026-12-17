# ADR-006 — Caisse et ventes (Phase 3)

Statut : accepté (Phase 3).

## Décisions
1. **Prix et taxes** : prix hors taxe ; `products.tax_rate` en % (0–100). Arrondi `roundMoney` (2 décimales, HALF_UP) ligne par ligne ; sous-total = Σ brut, total = sous-total − remise + taxe (contrainte CHECK en base).
2. **Devise** : devise de base de l'entreprise, taux 1, enregistrés sur chaque vente. Paiements multi-devises : reportés.
3. **Session de caisse obligatoire** : une session ouverte par (entreprise, succursale, caissier) (index unique partiel). La succursale d'une vente vient de la session. Fonds de caisse, mouvements manuels (dépôt, retrait, dépense — motif obligatoire, sans dépasser l'espèces attendues), clôture avec comptage, écart et audit.
4. **Paiements** : `[{methodId, amount}]`, montant encaissé ≥ total (422 `payment_insufficient`) ; la monnaie ne se rend que sur des espèces (422 `change_requires_cash`) ; 2 décimales maximum (400 `amount_precision`). Mouvement de caisse d'une vente = espèces encaissées − monnaie rendue.
5. **Stock** : un mouvement `issue` par ligne suivie (triés par variante pour éviter les interblocages) ; `receipt` référencé pour l'annulation et le retour. Stock insuffisant → 409, vente non créée.
6. **Idempotence** : `Idempotency-Key` obligatoire sur ventes et retours ; 201 à la création, 200 au rejeu ; même clé avec contenu différent → 422 `idempotency_conflict`.
7. **Numérotation** : `document_sequences`, incrément atomique par upsert : `V-<code succursale>-000001`, `R-…` pour les retours.
8. **Remises** : par ligne, montant ou %, exclusifs, permission `sales.discount` (22ᵉ permission). Prix de gros : `priceTier: 'wholesale'`.
9. **Annulation** (`sales.cancel`) : session ouverte, aucune ligne déjà retournée ; remet en stock, inverse la caisse ; la vente annulée est figée (trigger `sales_guard`).
10. **Retour** (`sales.refund`) : quantité éligible par ligne ; le dernier retour d'une ligne reçoit le reste exact (pas de dérive d'arrondi) ; total remboursé ≤ total vendu ; remboursement espèces = session ouverte du caller et espèces suffisantes.
11. **Immuabilité** : `cash_movements`, `sale_lines`, `sale_payments`, `sale_returns`, `sale_return_lines` en ajout seul (triggers + privilèges).
12. **RLS** : 9 nouvelles tables, RLS forcée, FK composites.

## Limites connues (non faites)
Ventes à crédit et clients, mise en attente/reprise, paiements multi-devises, intégration de fournisseur de paiement mobile, impression de tickets, rapports de ventes, hors ligne (Phase 4).
