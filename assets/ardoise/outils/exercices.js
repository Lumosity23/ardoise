/*
t.exercices(liste, options) — une page « À toi » : des exercices numérotés, chacun avec sa place pour répondre.

liste : des énoncés, ou { texte, id, h } ; sans id, la place s'appelle rep-1, rep-2… de cette page (donne `id` dans les options pour les distinguer).
Options :
  titre  'À toi' ; false : écrire sous ce qui précède, sans nouvelle page
  id     début du nom des places : 'comb' donne comb-1, comb-2
  h      hauteur des places (260)
Rend la liste des places.

Exemple :
  t.exercices(['Le **propane** brûle : équation ?', { texte: 'Dessine **2 isomères** de C₄H₁₀.', h: 200 }], { id: 'demo' });
*/
export default (t, L, lib) => (liste, o = {}) => {
  const { titre = 'À toi', id = 'rep', h } = o;
  if (titre) t.page(titre);
  return liste.map((e, i) => {
    const { texte, ...x } = typeof e === 'string' ? { texte: e } : e;
    return t.question(`**${i + 1}.** ${texte}`, { id: `${id}-${i + 1}`, ...h && { h }, ...x });
  });
};
