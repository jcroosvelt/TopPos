# Vue d'ensemble du produit

TopPos est une application de **point de vente et de gestion commerciale** pour petits et moyens commerces
(Web + Android, une seule base de code Flutter), avec une API NestJS et PostgreSQL. Chaque entreprise cliente
dispose d'une installation privée créée par l'éditeur ; il n'y a pas d'inscription publique.

Spécification de référence : [`MASTERPROMPT_TOPPOS.md`](../MASTERPROMPT_TOPPOS.md).

## Ce que le produit fait aujourd'hui (Phases 0 à 9)
| Domaine | Fonctions |
|---|---|
| Entreprises et accès | isolation multi-entreprises (RLS), employés, rôles et permissions, appareils, journal d'audit |
| Catalogue et stock | produits, catégories, variantes, codes-barres, mouvements, ajustements, inventaire, fournisseurs |
| Caisse et ventes | sessions de caisse, panier, taxes, remises, paiements multiples, reçus (impression PDF), retours, annulations |
| Hors ligne | ventes enregistrées localement, file d'opérations, synchronisation idempotente, reprise après coupure |
| Clients et finances | clients, vente à crédit, règlements, achats, dettes fournisseurs, dépenses, comptes de trésorerie |
| Extensions (selon contrat) | boutique, supermarché, restaurant, pharmacie, quincaillerie, grossiste |
| Administration éditeur | clients, installations, licences, modules, support (`/admin`) |
| Rapports | tableau de bord, rapports détaillés, export CSV, alertes, paramètres |

## Ce qui n'existe pas encore
Paiement mobile réel (nécessite un prestataire et ses identifiants), saisie en devise étrangère à la caisse, extension hôtel. Commandes de restaurant hors ligne et choix d'un client hors ligne non plus. Voir les limites de chaque ADR et `CHANGELOG.md`.

## Où lire quoi
[Guide d'utilisation](USER_GUIDE.md) · [ARCHITECTURE](ARCHITECTURE.md) · [AUTH_AND_PERMISSIONS](AUTH_AND_PERMISSIONS.md) · [BUSINESS_RULES](BUSINESS_RULES.md) ·
[DATABASE_SCHEMA](DATABASE_SCHEMA.md) · [API_REFERENCE](API_REFERENCE.md) · [OFFLINE_FIRST](OFFLINE_FIRST.md) ·
[SYNC_PROTOCOL](SYNC_PROTOCOL.md) · [TEST_STRATEGY](TEST_STRATEGY.md) · [SECURITY](SECURITY.md) · [DEPLOYMENT](DEPLOYMENT.md).
