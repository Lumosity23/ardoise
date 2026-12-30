/*
t.corrige(ref, texte, options) — annote l'écriture de l'élève : entoure l'endroit exact et écrit à côté, dans la place libre la plus proche.

ref : le rectangle donné par « ardoise attendre » ({ x, y, w, h }), un id, un objet, m.atome(2)…
Options :
  juste   true : coche verte au lieu du cercle orange
  largeur largeur du texte (340)
  couleur 'orange' par défaut
Il s'est trompé ? N'écris pas la réponse : pose la question qui la lui fait voir.
Rend le texte posé.

Exemple :
  const f = t.math(L`2 + 2 = 5`, { id: 'faux' });
  t.corrige(f, 'Compte **sur tes doigts** : combien ?');
  t.corrige(t.math(L`3 + 3 = 6`, { ecart: 90 }), 'Oui.', { juste: true });
*/
export default (t, L, lib) => (ref, texte, o = {}) => {
  const b = t.boite(ref), c = o.couleur ?? (o.juste ? 'vert' : 'orange');
  let pres = b;
  if (o.juste) {
    const [x, y] = [b.x + b.w + 12, b.y + b.h / 2]; t.chemin([[x, y], [x + 8, y + 10], [x + 25, y - 14]], { couleur: 'vert', epais: 4.5, duree: 220 });
    pres = { x: b.x, y: b.y, w: b.w + 40, h: b.h };
  } else t.entourer(b, { couleur: c, marge: Math.min(12, 6 + b.h * .05) });
  if (!texte) return null;
  const e = t.ecrire(texte, { largeur: 340, taille: 24, ...o, couleur: c, pres });
  const a = e.boite, dx = Math.max(0, a.x - pres.x - pres.w, pres.x - a.x - a.w), dy = Math.max(0, a.y - pres.y - pres.h, pres.y - a.y - a.h);
  if (Math.hypot(dx, dy) > 110) t.relie(e, pres, { couleur: c, epais: 2.4 }); // trop loin : une flèche montre de quoi on parle
  return e;
};
