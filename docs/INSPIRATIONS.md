# Inspirations

## Rnote et rnote-egui

- [flxzt/rnote](https://github.com/flxzt/rnote) : le modèle de départ de l'Ardoise. Stylet, canevas infini, outils de formes.
- [anyhowfeel/rnote-egui](https://github.com/anyhowfeel/rnote-egui) : fork très récent (décembre 2026), aux idées qui plaisent beaucoup.

Les deux sont en Rust, sous GPL-3.0 comme Saber : on peut réécrire leurs idées ici en les citant.

| Idée | Où regarder dans rnote-egui | État chez nous |
|---|---|---|
| Tenir le trait pour obtenir une forme nette | `rnote-compose/src/recognition`, `rnote-engine/src/pens/brushgestures.rs` | fait : `lib/atlas/shapes` |
| Dessiner à plusieurs (« draw together ») : pair à pair, chiffré, curseurs en direct, accord de l'hôte | `rnote-collab`, `server/SECURITY.md` | à faire ; nos traits ont déjà des identifiants uniques et une synchro, c'est la bonne base |
| Schémas dont les flèches suivent les blocs | `rnote-engine/src/diagram` | à faire |
| Formule LaTeX tapée, avec aperçu | mode texte | à faire |
| Repères d'alignement | `rnote-engine/src/diagram/snap.rs` | à faire |
| PDF : ajouter, dupliquer, retirer des pages | | en partie dans Saber |
| Traits pointillés, surligneur qui ne se superpose pas | | à faire |

## InkTeX

[Wosca/inktex](https://github.com/Wosca/inktex) (MIT) : écriture vers LaTeX sur l'appareil. Très bon sur les calculs et les valeurs, unités comprises. Mauvais sur les mots français, qu'il faut écarter avant.
