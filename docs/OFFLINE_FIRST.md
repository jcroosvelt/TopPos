# Mode hors ligne (Phase 4)

## Ce qui fonctionne sans réseau
- **Vente** : panier, paiement (multi-paiements, monnaie), reçu provisoire. La vente est écrite localement **avant** tout
  appel réseau (opération + reçu + stock indicatif, une seule transaction), puis envoyée dès que possible.
- **Catalogue** : lecture depuis le cache (recherche par nom, SKU, code-barres ; catégories ; stock indicatif).
- Reprise après fermeture/redémarrage de l'appareil (file conservée, session reprise avec le dernier profil connu).

## Ce qui exige le réseau
Ouverture et clôture de caisse, mouvements de caisse, annulation de vente, retours, mouvements de stock,
création/modification de produit, connexion initiale, historique complet des ventes du serveur.
La **caisse doit avoir été ouverte en ligne** et visitée au moins une fois (la caisse ouverte est mise en cache).

## Ce que voit le caissier
- Indicateur permanent (barre supérieure) : *Hors ligne*, *Synchronisation…*, *n en attente*, *n à vérifier*, *n en échec*, *À jour*.
  Le réseau et la synchronisation sont deux notions distinctes (réseau déduit des réponses de l'API, sans plugin de connectivité).
- Reçu provisoire (numéro `LOCAL-XXXXXX`, bandeau « En attente de synchronisation ») ; le numéro officiel `V-…` remplace le provisoire une fois confirmé.
- Écran **Synchronisation** : toutes les opérations non confirmées, motif du refus, bouton *Réessayer*, *Synchroniser maintenant*.
- Alerte si le stockage local n'est pas persistant.

## Conflits
Deux appareils déconnectés peuvent vendre le même dernier article : le premier arrivé passe, le second reçoit `needs_review`
(`insufficient_stock`). La vente reste sur l'appareil, **n'est jamais supprimée ni modifiée en silence** ; après réapprovisionnement
ou décision du responsable, elle est rejouée explicitement. Aucun stock négatif n'est créé.

## Limites connues (honnêtes)
- **Non testé sur un appareil Android réel, ni contre la base Neon réelle.** Tests : Flutter (sembast mémoire/fichier, faux serveur),
  backend sur PostgreSQL local réel. Le build Web release compile.
- Stock affiché hors ligne : **indicatif** (ventes d'autres appareils invisibles jusqu'à la prochaine synchronisation).
- Base locale chiffrée (AES-256-GCM) sur Android/bureau (ADR-015) ; chiffrée aussi sur le Web mais avec une clé accessible à la page (ADR-015). Impression du reçu hors ligne : disponible (PDF local).
- Vente à crédit (Phase 5) : le **choix du client exige le réseau** (liste en ligne) ; la vente peut ensuite être mise en file. Le serveur revalide la limite à la synchronisation (dépassement → `needs_review`). Règlements, achats et dépenses : en ligne seulement. Seule `sale.create` est synchronisée.
- Horloge d'appareil fausse : l'heure de vente est bornée à « maintenant » côté serveur, mais une horloge très en retard
  date la vente trop tôt (au-delà de 30 jours : à vérifier).
- Pull : pagination par horodatage ; plus de 500 produits au **même** `updated_at` bloqueraient (non reproductible en pratique).
- Révocation d'appareil : le serveur refuse le push (403) ; les ventes déjà faites restent en file, visibles, non perdues,
  mais ne sont envoyées qu'avec une identité autorisée (procédure de récupération à définir en Phase 9).
- Restauration de sauvegarde du serveur : détectée côté client par le recul de `serverTime` (rechargement du catalogue) ;
  la procédure de restauration elle-même est testée en Phase 9.
- Rapports, tableau de bord, journal d'audit, paramètres (Phase 6) : **en ligne seulement** ; aucune donnée de rapport n'est conservée localement.
