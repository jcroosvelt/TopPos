# ADR-017 — Extensions sectorielles (Phase 8)

- Statut : proposé (en attente de validation de la Phase 8)
- Date : 2026-12-23

## Contexte
Le master prompt (§6.13) demande six extensions (boutique, supermarché, restaurant, pharmacie, quincaillerie, grossiste)
activables séparément, « sans alourdir la caisse standard ». L'hôtel est prévu plus tard.

## Décisions
1. **Une extension = un module de licence** (`boutique`, `supermarket`, `restaurant`, `pharmacy`, `hardware`, `wholesale`).
   Le serveur refuse toute route d'une extension hors contrat (403 `module_disabled`) ; Flutter masque les écrans.
   Sans extension, `sync/pull` renvoie `sectors: null` et la caisse est inchangée.
2. **Un seul moteur de vente.** Les conditionnements, découpes, paliers et poids se ramènent à une quantité en unité de base :
   stock, taxes, marges et rapports ne connaissent pas les secteurs.
3. **Prix calculés deux fois, à l'identique** : le serveur fait foi (`sectors/pricing/pricing.ts`), la caisse en a une copie en
   arithmétique entière (`sector_pricing.dart`) pour vendre hors ligne. Les deux suites de tests partagent les mêmes cas.
   Le meilleur prix gagne : prix courant ou promotion, tarif de gros du client, palier (sur le cumul de l'article dans le panier).
4. **Lots (pharmacie)** : journal en ajout seul, la somme des lots égale toujours le stock. Entrée : lot et date obligatoires.
   Sortie : premier périmé, premier sorti ; un lot périmé ou bloqué ne se vend pas. L'activation reprend le stock existant dans un lot
   `STOCK-INITIAL` sans date.
5. **Restaurant** : une commande n'est pas une vente. Stock, caisse et rapports bougent à l'addition seulement. Les articles non envoyés
   partent en cuisine quand la commande est réglée. Annuler la vente d'une addition ne rouvre pas la commande. Annuler un article déjà
   envoyé exige `sales.cancel`. **En ligne uniquement** : serveurs et cuisine partagent le même état.
6. **Balance** : étiquettes EAN-13 `PP AAAAA QQQQQ C` (préfixe 20 à 29, code article, poids, clé). Pas de pilote matériel :
   la balance imprime, la caisse scanne.
7. **Succursale de synchronisation** : un utilisateur sans succursale attitrée reçoit les données de celle de sa caisse ouverte,
   sinon de l'unique succursale active (auparavant : ni soldes ni rayons).

## Corrections faites au passage
- Les requêtes de rapports et de synthèse qui joignent ventes, lignes et retours imposent une recherche par clé (`common/sql.ts`).
  Avec des statistiques périmées, PostgreSQL pouvait comparer chaque ligne à chaque vente : plus de 90 s pour 20 000 ventes.
- `provision:tenant`, `platform:create-admin` et `start:dev` passaient par `tsx`, qui n'émet pas les métadonnées de décorateurs
  dont Nest a besoin : ils échouaient au démarrage. Ils exécutent désormais le code compilé, et `smoke:dist` contrôle les deux premiers.

## Limites
- Étiquettes de balance au poids seulement, pas au prix.
- Le choix du client à la caisse demande une connexion.
- Pas d'impression automatique des bons de cuisine : l'écran se relit toutes les 10 s.
- Aucun essai sur matériel réel (balance, lecteur, tablette de cuisine).
