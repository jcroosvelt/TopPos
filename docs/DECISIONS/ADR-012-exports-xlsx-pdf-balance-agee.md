# ADR-012 — Exports XLSX/PDF et balance âgée

**Statut** : accepté (2026-12-19). Aucune migration.

## Décisions
- Tous les rapports acceptent `format=json|csv|xlsx|pdf` (même permission `reports.view`, mêmes filtres, mêmes chiffres : un seul `ReportTable`).
- **XLSX** : classeur OOXML minimal (une feuille) généré côté serveur ; seule dépendance ajoutée : **`fflate` 0.8.2 (version épinglée)**, pour l'archive ZIP
  (≈ 30 Ko, sans dépendance, compatible serverless). Montants écrits comme nombres depuis la chaîne décimale exacte (aucun calcul flottant) ; texte en
  « inline string » (jamais évalué comme formule).
- **PDF** : générateur maison, **sans dépendance** (A4 paysage, Helvetica standard, texte Latin-1, cellules tronquées avec « … », pagination, notes en pied). Choix volontaire :
  pas de polices à embarquer dans la fonction serverless. Limite : caractères hors Latin-1 remplacés par « ? ».
- **Balance âgée** `GET /reports/aged-debts?kind=customers|suppliers&asOf=` : tranches 0–30 / 31–60 / 61–90 / > 90 jours. Le grand livre ne rattache pas un règlement à une
  facture : les règlements sont imputés sur les écritures positives les plus anciennes (**FIFO**), documenté dans les notes du rapport. Jour = jour du commerce (fuseau de l'entreprise).

## Limites
Pas de mise en forme avancée (couleurs, largeurs XLSX) ; volumétrie bornée par `MAX_ROWS` (5 000 lignes) comme le CSV.
