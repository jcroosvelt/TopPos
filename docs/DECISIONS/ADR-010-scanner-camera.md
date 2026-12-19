# ADR-010 — Lecteur de code-barres par caméra

**Statut** : accepté (2026-12-19)

## Contexte
Le POS acceptait la saisie manuelle ou un lecteur USB/Bluetooth en mode clavier, mais pas la caméra du téléphone (écart Phase 3).

## Décision
Ajout de la dépendance **`mobile_scanner` 6.0.10 (version épinglée)**, utilisée uniquement dans `barcode_scanner_dialog.dart`.
Le code lu suit le même chemin que la saisie : recherche exacte code-barres/SKU, ajout direct si une seule variante correspond.
Permission Android `CAMERA` (matériel facultatif). Aucune image ni code n'est envoyé ailleurs qu'à la recherche catalogue.
Refus ou absence de caméra : message, la saisie manuelle reste disponible.

## Correction associée
Le manifeste Android **principal** n'avait pas la permission `INTERNET` (présente seulement en debug/profile) : un APK release
n'aurait pas pu joindre l'API. Ajoutée.

## Limites
Non testé sur appareil réel (pas de caméra en CI). Le build web inclut le plugin ; le scan web dépend du navigateur.
