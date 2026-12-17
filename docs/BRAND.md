# Identité visuelle

Le nom s'écrit toujours **TopPos**. Le logo est celui fourni par le propriétaire ; il a été
**vectorisé** à partir de `logo-source.png` (rendu avec fond gris et halos lumineux).

## Fichiers (`docs/brand/`)

| Fichier | Usage |
| --- | --- |
| `logo.svg` | logo complet, fond transparent, pour fonds clairs |
| `logo-on-dark.svg` | même logo, « POS » et pictogramme en blanc, pour fonds sombres |
| `app-icon.svg` | icône d'application carrée (« Top » orange sur bleu de marque) |
| `app-icon-rounded.svg` | variante à coins arrondis (aperçu, favicon) |
| `app-icon-foreground.svg` | premier plan de l'icône adaptative Android (zone sûre 66 %) |
| `app-icon-maskable.svg` | icône PWA « maskable » (zone sûre 80 %) |
| `logo-source.png` | original fourni, conservé comme référence |

L'icône d'application n'introduit aucun élément nouveau : elle recadre le « Top » du logo.
Les PNG Android (`mipmap-*`) et Web (`web/icons`, `favicon.png`) sont **générés** à partir de ces SVG.

## Méthode de vectorisation (reproductible)
1. Le bleu « POS » est une teinte plate `(0,53,127)` cernée d'un contour plus sombre ; le halo
   lumineux, lui, est un dégradé → seules les **régions fermées de couleur plate** sont conservées.
2. Le « Top » orange est délimité par un contour plus saturé que son remplissage ; ce contour est
   extrait puis rempli.
3. Le pictogramme (poste de caisse) est cerné d'un liseré clair, utilisé comme barrière contre le
   halo ; les pointes effilées sont prolongées par croissance contrôlée.
4. Masques suréchantillonnés ×4, lissés puis tracés avec Potrace (courbes de Bézier), 2 tracés
   remplis : `#00347C` et `#FC6414`.

Limite : c'est un tracé automatique d'une image de 1024 px ; les bords sont lisses mais certains
détails fins (liseré intérieur du clavier) sont simplifiés. Un logo dessiné à la main par un
graphiste restera préférable pour l'impression grand format.

## Couleurs (mesurées sur le logo)

| Rôle | Valeur |
| --- | --- |
| Bleu de marque (« POS », pictogramme) | `#00347C` |
| Orange de marque (« Top ») | `#FC6414` |
| Bleu nuit (texte sur orange, dérivé pour l'accessibilité) | `#001F4D` |

## Règles d'accessibilité (testées dans `mobile/test/app/brand_colors_test.dart`)
- Blanc sur bleu de marque : conforme AA.
- Blanc sur orange : **interdit** (~3,0:1). Bleu de marque sur orange : **interdit** (~3,9:1).
- Texte sur orange : bleu nuit `#001F4D` uniquement.
- Le logo bleu n'est pas lisible sur fond sombre : utiliser `logo-on-dark.svg`.
