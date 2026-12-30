/*
t.tableau(lignes, options) — un tableau aligné tout seul, écrit ligne par ligne.

lignes : [['fonction', 'suffixe'], ['alcool', '-ol'], …] ; la première ligne est l'en-tête. La mini-notation (**gras**, {rouge|…}, $x$) marche partout.
Options : celles de placement, et
  couleurs  une couleur par colonne : ['noir', 'violet']
  taille    22
  entete    false : pas de ligne d'en-tête
Rend la figure, avec g.case(ligne, colonne) = la place d'une case, pour t.entourer ou t.relie (ligne 0 = en-tête).

Exemple :
  const g = t.tableau([['fonction', 'si elle gagne', 'si elle perd'], ['**cétone**', '…one', 'oxo…'], ['**alcool**', '…ol', 'hydroxy…']], { couleurs: ['noir', 'violet', 'rose'] });
  t.entourer(g.case(2, 1));
*/
export default (t, L, lib) => (lignes, o = {}) => {
  const taille = o.taille ?? 22, n = Math.max(...lignes.map(l => l.length)), entete = o.entete !== false, ht = i => entete && i === 0 ? taille - 4 : taille;
  const M = lignes.map((l, i) => l.map(c => t.mesure(String(c), { taille: ht(i), serre: true })));
  const W = Array.from({ length: n }, (_, j) => Math.max(...M.map(l => l[j]?.w ?? 0)) + 36), X = W.map((_, j) => 6 + W.slice(0, j).reduce((a, b) => a + b, 0));
  const H = M.map(l => Math.max(...l.map(c => c.h)) + 16), Y = H.map((_, i) => H.slice(0, i).reduce((a, b) => a + b, 0) + (entete && i ? 8 : 0));
  const w = X.at(-1) + W.at(-1), h = Y.at(-1) + H.at(-1), g = t.figure({ ...o, x: undefined, y: undefined, w, h, en: o.en ?? (typeof o.x === 'number' ? [o.x, o.y] : undefined) });
  lignes.forEach((l, i) => {
    l.forEach((c, j) => String(c) && g.texte(String(c), X[j], Y[i] + H[i] / 2, { ancre: 'd', ecart: 0, taille: ht(i), couleur: entete && i === 0 ? 'gris' : o.couleurs?.[j], avec: j > 0, pause: 0 }));
    if (entete && i === 0) g.ligne(0, H[0] + 3, w - 24, H[0] + 3, { couleur: 'gris', epais: 1.6, duree: 260 });
  });
  g.case = (i, j) => { const p = g.versTableau(X[j], Y[i] + H[i] / 2 - M[i][j].h / 2); return { x: p.x, y: p.y, w: M[i][j].w, h: M[i][j].h }; };
  return g;
};
