# ADR-015 — Chiffrement de la base locale (Android / bureau)

**Statut** : accepté (2026-12-19). Nouvelle dépendance justifiée : `encrypt` 5.0.3 (épinglée) — AES-256-GCM (pointycastle), évite toute cryptographie maison.

## Décisions
- Codec sembast : chaque enregistrement est chiffré en **AES-256-GCM**, IV aléatoire de 12 octets, `base64(iv ‖ chiffré+tag)` ; le tag authentifie les données (altération détectée).
- **Clé de 256 bits** générée au premier lancement (`Random.secure`) et gardée dans `flutter_secure_storage` (Keystore Android). Jamais dans le fichier ni dans le dépôt.
- **Migration** : une base créée avant ce changement (en clair) est exportée puis recréée chiffrée, une seule fois, sans perte (outbox comprise).
- **Mauvaise clé** (Keystore réinitialisé) : ouverture refusée ; l'application bascule sur la base en mémoire déjà prévue (`persistent == false`) au lieu d'effacer silencieusement des opérations non synchronisées.

## Limites
- **Web** : IndexedDB reste en clair (aucun coffre de clé fiable côté navigateur) — protection plus faible, voir `docs/SECURITY.md`.
- La clé et les données sont sur le même appareil : le chiffrement protège contre la lecture du fichier hors de l'application (sauvegarde, appareil rooté sans accès Keystore), pas contre un appareil déverrouillé compromis.
