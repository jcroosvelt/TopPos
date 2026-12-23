# ADR-018 — Stabilisation : charge, restauration, reprise (Phase 9)

- Statut : proposé (en attente de validation de la Phase 9)
- Date : 2026-12-23

## Contexte
Les tests de charge et de restauration de la Phase 9 ont montré des défauts invisibles avec un seul utilisateur, et deux questions
laissées ouvertes en Phase 4 : que deviennent les ventes après une restauration, ou quand l'appareil ou l'employé n'a plus accès ?

## Décisions
1. **Limite de débit par session**, et non par adresse : toutes les caisses d'une boutique sortent par la même adresse. L'adresse ne
   sert qu'avant connexion. `TRUST_PROXY_HOPS` fixe les proxys de confiance (1 sur Vercel) pour qu'elle ne soit pas falsifiable.
2. **Surcharge = 503 réessayable**, jamais 500. Une requête attend une connexion jusqu'à 10 s. Un lot de synchronisation s'arrête après
   10 s et rend le reste (`time_budget`), car l'application abandonne une requête après 15 s.
3. **Époque des données** (`system_state.data_epoch`). Une restauration la change ; chaque appareil la compare. En complément, il
   annonce sa dernière vente confirmée : si le serveur l'ignore, il a été restauré, même sans changement d'époque. Remplace la
   détection par recul d'horloge, qui ne se produit pas en réalité.
4. **L'appareil est la source de récupération** : il garde ses ventes confirmées 14 jours et les renvoie toutes. L'idempotence rend
   l'opération sûre. Alternative écartée : ne renvoyer que « depuis la date de sauvegarde », moins fiable (horloges).
5. **Reprise par un responsable** (`sales.cancel`), explicite et vente par vente, jamais automatique. La vente entre dans la caisse du
   responsable ; l'auteur d'origine est conservé et audité.
6. **Réactivation d'un appareil** plutôt qu'un canal d'envoi spécial pour appareils révoqués, qui aurait affaibli la révocation.
7. **Sauvegardes : `pg_dump` + `age`** (chiffrement asymétrique). La machine qui sauvegarde ne peut pas relire. Alternative écartée :
   se reposer seulement sur l'historique Neon, lié au même compte que la base.
8. **Aucune version Android signée avec la clé de développement** : le build échoue sans clé de publication.

## Conséquences et limites
- Après une restauration, ce qui n'existe qu'au serveur (achats, dépenses, règlements) est à ressaisir depuis la sauvegarde.
- Sur une tablette partagée, les ventes renvoyées d'un collègue attendent sa connexion ou une reprise.
- Les compteurs de débit restent en mémoire de chaque instance ; pare-feu Vercel conseillé en complément.
- La planification des sauvegardes n'est pas automatisée : elle suppose un lieu de stockage choisi par le propriétaire.
