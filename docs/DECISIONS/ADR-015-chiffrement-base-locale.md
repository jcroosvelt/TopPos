# ADR-015 — Chiffrement de la base locale (Android, bureau et Web)

**Statut** : accepté (2026-12-19). Nouvelle dépendance justifiée : `encrypt` 5.0.3 (épinglée) — AES-256-GCM (pointycastle), évite toute cryptographie maison.

## Décisions
- Codec sembast : chaque enregistrement est chiffré en **AES-256-GCM**, IV aléatoire de 12 octets, `base64(iv ‖ chiffré+tag)` ; le tag authentifie les données (altération détectée).
- **Clé de 256 bits** générée au premier lancement (`Random.secure`) et gardée dans `flutter_secure_storage` (Keystore Android). Jamais dans le fichier ni dans le dépôt.
- **Migration** : une base créée avant ce changement (en clair) est exportée puis recréée chiffrée, une seule fois, sans perte (outbox comprise).
- **Mauvaise clé** (Keystore réinitialisé) : ouverture refusée ; l'application bascule sur la base en mémoire déjà prévue (`persistent == false`) au lieu d'effacer silencieusement des opérations non synchronisées.

## Limites
- **Web** (2026-12-22) : même codec sur IndexedDB, clé gardée par `flutter_secure_storage` (WebCrypto). Protège contre la lecture brute du stockage, **pas contre un script exécuté dans la page (XSS)** : protection plus faible qu'Android. Chemin de migration web écrit mais **non testé dans un navigateur** (les tests couvrent le chemin fichier).
- La clé et les données sont sur le même appareil : le chiffrement protège contre la lecture du fichier hors de l'application (sauvegarde, appareil rooté sans accès Keystore), pas contre un appareil déverrouillé compromis.
