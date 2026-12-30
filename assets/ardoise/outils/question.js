/*
t.question(texte, options) — pose une question et réserve la place où l'élève répond (plus rien ne s'écrira dessus).

Options : celles de placement, et
  w, h      taille de la place (760 × 260) ; compte large, il écrit à la main
  a_droite  true : la place est à droite du texte au lieu d'être dessous
Rend la place ({ boite, id }). Donne un id : « ardoise attendre » dira « sur rep-ph », tu sauras à quoi il répond.

Exemple :
  t.question('Le pH de l’eau pure ?', { id: 'rep-ph', h: 100 });
  t.question('Et avec un **acide**, il monte ou il descend ?', { id: 'rep-acide', h: 100 });
*/
export default (t, L, lib) => (texte, o = {}) => {
  const { w = 760, h = 260, a_droite, id, ...reste } = o;
  const q = t.ecrire(texte, { ...reste, largeur: o.largeur ?? (a_droite ? 380 : Math.max(w, 420)), id: id && id + '-texte' });
  return t.place(w, h, a_droite ? { droite: q, ecart: 28, id } : { sous: q, ecart: 12, id });
};
