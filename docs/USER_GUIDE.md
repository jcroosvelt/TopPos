# Guide d'utilisation de TopPos

Pour le propriétaire, le responsable et le caissier. Les noms en *italique* sont ceux affichés à l'écran.
Un menu absent signifie que votre rôle n'y donne pas droit, ou que la fonction n'est pas dans votre contrat.

## 1. Première connexion
1. L'éditeur vous remet un **code entreprise**, votre e-mail et un mot de passe provisoire.
2. Ouvrez TopPos, remplissez *Code entreprise*, *E-mail*, *Mot de passe*, puis *Se connecter*.
3. Choisissez votre mot de passe définitif. Ne le partagez pas : chaque vente porte le nom de la personne connectée.

Cinq mots de passe faux de suite bloquent le compte 15 minutes. Mot de passe oublié : demandez à votre responsable d'en créer un nouveau (§2).

## 2. Propriétaire : préparer le commerce

**Dans l'ordre**
1. *Paramètres* : nom du commerce, fuseau horaire. La devise de base ne se modifie pas.
2. *Équipe → Succursales* : une par point de vente.
3. *Produits → Nouveau produit* : nom, unité, prix de vente, code-barres.
4. *Stock* : saisissez le stock initial de chaque article, succursale par succursale.
5. *Équipe → Employés → Nouvel employé*.

**Ajouter un employé.** Indiquez son nom, son e-mail, son rôle et sa succursale. Le mot de passe provisoire s'affiche **une seule fois** :
copiez-le et remettez-le en main propre. L'employé le changera à sa première connexion.

| Rôle fourni | Pour |
| --- | --- |
| Propriétaire | tout, sans exception ; ne se modifie pas |
| Administrateur | tout, sauf créer ou modifier les rôles |
| Manager | ventes, annulations, remises, stock, achats, rapports, appareils |
| Caissier | vendre, voir les ventes, tenir sa caisse |
| Magasinier | produits, stock, achats |
| Comptable | consulter ventes et rapports, gérer dépenses et achats |
| Serveur | commandes de restaurant et cuisine |

*Équipe → Rôles* permet d'en créer d'autres et d'ajuster les droits. Le changement vaut pour tous les employés du rôle.

**Un employé s'en va.** *Équipe → Employés → Actions → Suspendre* : accès coupé tout de suite, historique conservé.
**Téléphone perdu ou volé.** *Équipe → Appareils → Révoquer*. Faites-le sans attendre.

## 3. Caissier : la journée

1. **Ouvrir** : *Caisse → Ouvrir la caisse*, avec le montant des espèces de départ. Internet est nécessaire à ce moment.
2. **Vendre** : *Vente*. Touchez les articles, cherchez par nom, ou scannez. Vérifiez le total, encaissez, puis imprimez le reçu.
   Le client peut payer de plusieurs façons ; la monnaie est calculée. *Mettre en attente* garde un panier pour servir quelqu'un d'autre.
3. **Entrée ou sortie d'espèces** : *Caisse → Mouvement de caisse*, toujours avec un motif.
4. **Fermer** : *Clôturer la caisse*. Comptez les espèces ; l'écart avec le montant attendu est enregistré.

**Reprendre un reçu, rembourser, annuler** : *Ventes*, ouvrez la vente, puis *Imprimer le reçu*, *Retour / remboursement* ou *Annuler la
vente*. Un motif est demandé et votre nom est conservé. Ces deux dernières actions sont réservées aux responsables.

**Vente à crédit** (selon vos droits) : choisissez le client. Elle est refusée au-delà de sa limite de crédit. Il règle ensuite depuis *Clients*, sur sa
fiche : *Encaisser un règlement* (responsables).

## 4. Quand Internet est coupé

Continuez à vendre normalement. L'indicateur en haut de l'écran vous renseigne :

| Il affiche | Cela veut dire |
| --- | --- |
| À jour | tout est enregistré sur le serveur |
| Hors ligne · 3 en attente | trois ventes gardées sur l'appareil ; elles partiront seules |
| 1 à vérifier | une vente a été refusée, le plus souvent faute de stock. Un responsable doit regarder |

- Le reçu porte un numéro provisoire `LOCAL-…`, remplacé par le numéro officiel au retour du réseau.
- **Ne désinstallez pas l'application, n'effacez pas ses données et, sur ordinateur, ne videz pas le navigateur** tant qu'il reste des ventes en attente.
- Sur ordinateur (navigateur), **laissez l'onglet ouvert** : sans réseau, une page fermée ne peut pas se rouvrir. L'application Android, elle, redémarre normalement.
- Sans réseau, on ne peut pas ouvrir ni clôturer la caisse, rembourser, annuler, choisir un client ou prendre une commande de restaurant.
- Reconnectez l'appareil au moins une fois par jour. Après 3 jours sans contact (réglage habituel), l'encaissement est suspendu.

**Une vente « à vérifier ».** Touchez l'indicateur : le motif est affiché. Corrigez la cause (recevoir le stock, ouvrir la caisse), puis *Réessayer*.
**Une vente faite par un collègue absent.** Un responsable se connecte sur le même appareil, ouvre *Synchronisation*, puis *Reprendre*.
**« Le serveur a été rétabli à partir d'une sauvegarde ».** Rien à faire : les ventes gardées sur l'appareil ont été renvoyées.

## 5. Responsable : suivre le commerce

- **Stock** : *Soldes*, *Alertes* (stock bas), *Inventaire* (comptage réel), *Historique*. Chaque correction garde son auteur et son motif.
- **Achats** : *Nouvel achat* fait entrer le stock et la dette du fournisseur ; *Bons de commande* prépare une commande ; *Transferts* déplace la marchandise entre succursales.
- **Finances** : comptes (espèces, banque, mobile money), dépenses, virements. Le mobile money est **noté**, pas débité : TopPos n'est relié à aucun opérateur.
- **Rapports** : ventes, bénéfices, meilleurs articles, dettes, à la période voulue.
- **Audit** : qui a fait quoi, et quand.

## 6. Fonctions par métier (selon contrat)

| Métier | Où |
| --- | --- |
| Restaurant | *Restaurant* : ouvrir une table, *Ajouter des articles*, *Envoyer en cuisine*, *Encaisser tout* ou *Partager l'addition*. *Cuisine* : bons à préparer |
| Pharmacie | *Lots* : numéro et date de péremption, demandés à chaque entrée. Un lot périmé ou bloqué ne se vend pas ; *Traçabilité* retrouve les clients servis |
| Supermarché | *Rayons* : rayons et étiquettes de balance |
| Boutique | fiche produit : grille tailles et couleurs |
| Quincaillerie, grossiste | fiche produit : conditionnements, vente à la mesure, paliers de prix. Tarif de gros sur la fiche client |

## 7. En cas de problème

| Message | Solution |
| --- | --- |
| *Stock insuffisant* | vérifiez le stock de la succursale, enregistrez l'arrivage |
| *Ouvrez d'abord votre caisse* | *Caisse → Ouvrir la caisse* |
| *Cet appareil a été révoqué* | un responsable le réactive dans *Équipe → Appareils* |
| *Limite de votre contrat atteinte* | trop d'employés, d'appareils ou de succursales pour votre licence : contactez votre revendeur |
| *Serveur momentanément surchargé* | attendez quelques secondes ; rien n'est perdu |
| Impression impossible | vérifiez l'imprimante ; le reçu reste disponible dans *Ventes* |
