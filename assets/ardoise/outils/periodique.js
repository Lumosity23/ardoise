/*
t.periodique(options) — un mini tableau de Mendeleïev : seulement les atomes de la chimie organique, avec leur numéro atomique.

Options : celles de placement, et
  surligne  ['C', 'N', 'O'] : met ces cases en couleur
  couleur   'orange' par défaut
Rend la figure, avec g.element('N') = la place d'une case, pour t.entourer ou t.relie.

Exemple :
  const g = t.periodique({ surligne: ['C', 'N'] });
  t.entourer(g.element('O'));
*/
export default (t, L, lib) => (o = {}) => {
  const E = [['H', 1, 0, 0], ['C', 6, 1, 1], ['N', 7, 2, 1], ['O', 8, 3, 1], ['F', 9, 4, 1], ['P', 15, 2, 2], ['S', 16, 3, 2], ['Cl', 17, 4, 2], ['Br', 35, 4, 3], ['I', 53, 4, 4]];
  const { surligne = [], couleur = 'orange', ...place } = o, W = 74, H = 66, g = t.figure({ ...place, x: undefined, y: undefined, en: o.en ?? (typeof o.x === 'number' ? [o.x, o.y] : undefined), w: 5 * W + 8, h: 5 * H + 8 }), cases = {};
  for (const s of surligne) if (!E.some(e => e[0] === s)) throw new Error(`t.periodique : pas d'élément « ${s} » (il y a ${E.map(e => e[0]).join(', ')})`);
  E.forEach(([s, z, c, l], i) => {
    const x = 4 + c * W, y = 4 + l * H, fort = surligne.includes(s); cases[s] = [x, y];
    g.rect(x + 3, y + 3, W - 6, H - 6, { arrondi: 10, epais: fort ? 3.5 : 1.8, couleur: fort ? couleur : 'gris', fond: fort ? couleur : undefined, duree: 120, pause: 0, avec: i > 0 });
    g.texte(`**${s}**`, x + W / 2 + 5, y + H / 2 + 5, { taille: 25, avec: true, duree: 120, pause: 0 });
    g.texte(String(z), x + 9, y + 15, { taille: 15, couleur: fort ? 'noir' : 'gris', ancre: 'd', ecart: 0, avec: true, duree: 90, pause: 0 });
  });
  g.element = s => { if (!cases[s]) throw new Error(`pas d'élément « ${s} »`); const p = g.versTableau(...cases[s]); return { x: p.x + 3, y: p.y + 3, w: W - 6, h: H - 6 }; };
  return g;
};
