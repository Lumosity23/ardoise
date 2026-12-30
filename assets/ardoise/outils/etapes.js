/*
await t.etapes([[texte, dessine], …], options) — explique pas à pas : écrit une étape, joue son dessin, attend « Suite », puis l'étape suivante.

Chaque étape : une phrase courte, et si possible une fonction qui montre la même chose sur le dessin. N'oublie pas le « await ».
Options : placement de la première étape, et
  numeros  false : ne pas numéroter
  fin      true : attendre aussi « Suite » après la dernière

Exemple :
  const g = t.figure({ w: 420, h: 150 });
  await t.etapes([
    ['On part d’un {bleu|carré}.', () => g.rect(20, 20, 100, 100, { couleur: 'bleu' })],
    ['On y met un {rouge|cercle}.', () => g.cercle(70, 70, 50, { couleur: 'rouge' })],
  ]);
*/
export default (t, L, lib) => async (liste, o = {}) => {
  const { numeros, fin, ...place } = o;
  for (const [i, e] of liste.entries()) {
    const [texte, fn] = Array.isArray(e) ? e : [e];
    t.ecrire(numeros === false ? texte : `**${i + 1}.** ${texte}`, i ? {} : place);
    await fn?.();
    if (i < liste.length - 1 || fin) await t.suite();
  }
};
