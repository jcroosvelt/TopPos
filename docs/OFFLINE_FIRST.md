# Mode hors ligne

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

## Ventes bloquées sur un appareil
| Situation | Que faire |
| --- | --- |
| Appareil révoqué avec des ventes non envoyées | *Équipe → Appareils → Réactiver*, reconnecter l'appareil, attendre « À jour », puis révoquer de nouveau |
| Employé suspendu ou parti | un responsable (droit d'annuler des ventes) se connecte **sur cet appareil** : *Synchronisation → Reprendre*. L'auteur d'origine reste enregistré |
| Serveur restauré d'une sauvegarde | rien : l'appareil le détecte et renvoie ses ventes des 14 derniers jours, sans doublon |
| Appareil détruit ou perdu | les ventes non envoyées sont perdues : d'où l'intérêt de se reconnecter chaque jour |

## Limites connues (honnêtes)
- Endurance vérifiée : 3 caisses, 7 jours, 3 000 ventes en base chiffrée, avec redémarrages quotidiens. La tolérance de la licence
  (72 h par défaut) suspend l'encaissement bien avant.
- Une vente de plus de 30 jours est refusée automatiquement (`operation_too_old`, à vérifier).
- **Non testé sur un appareil Android réel, ni à travers une API déployée.** Tests : Flutter (sembast mémoire/fichier, faux serveur),
  backend sur PostgreSQL local réel. Le build Web release compile.
- Stock affiché hors ligne : **indicatif** (ventes d'autres appareils invisibles jusqu'à la prochaine synchronisation).
- Base locale chiffrée (AES-256-GCM) sur Android/bureau (ADR-015) ; chiffrée aussi sur le Web mais avec une clé accessible à la page (ADR-015). Impression du reçu hors ligne : disponible (PDF local).
- Vente à crédit (Phase 5) : le **choix du client exige le réseau** (liste en ligne) ; la vente peut ensuite être mise en file. Le serveur revalide la limite à la synchronisation (dépassement → `needs_review`). Règlements, achats et dépenses : en ligne seulement. Seule `sale.create` est synchronisée.
- Horloge d'appareil fausse : l'heure de vente est bornée à « maintenant » côté serveur, mais une horloge très en retard
  date la vente trop tôt (au-delà de 30 jours : à vérifier).
- Pull : pagination par horodatage ; plus de 500 produits au **même** `updated_at` bloqueraient (non reproductible en pratique).
- Rapports, tableau de bord, journal d'audit, paramètres (Phase 6) : **en ligne seulement** ; aucune donnée de rapport n'est conservée localement.
