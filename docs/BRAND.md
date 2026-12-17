# Identité visuelle

Le nom s'écrit toujours **TopPos**. Le logo fourni par le propriétaire (`docs/brand/logo-source.png`)
est un rendu sur fond gris avec halos lumineux : il sert de **référence**, pas d'actif de production.

## Couleurs (mesurées sur le logo)

| Rôle | Valeur | Origine |
| --- | --- | --- |
| Bleu de marque | `#00347C` | lettrage « POS » |
| Orange de marque | `#FC6414` | lettrage « Top » |
| Bleu nuit (texte sur orange) | `#001F4D` | dérivé pour l'accessibilité |

## Règles d'accessibilité (testées dans `mobile/test/app/brand_colors_test.dart`)
- Blanc sur bleu de marque : conforme AA.
- Blanc sur orange : **interdit** (~3,0:1). Bleu de marque sur orange : **interdit** (~3,9:1).
- Texte sur orange : bleu nuit `#001F4D` uniquement.

## À fournir par le propriétaire
Logo en SVG ou PNG à fond transparent (et, idéalement, version carrée pour l'icône d'application).
Tant qu'il manque, l'icône par défaut de Flutter reste en place et aucune icône n'est inventée.
