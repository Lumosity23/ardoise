/** GUIDE.md : l'essentiel, puis des chapitres « <!-- CHAPITRE nom : résumé --> » que l'on ne lit qu'au besoin. */
export function guide(source) {
  const [debut, ...l] = source.split(/<!-- CHAPITRE (?=\w+ : )/), chapitres = {};
  for (const c of l) { const [, nom, quoi, texte] = /^(\w+) : (.+?) -->\n([\s\S]*)$/.exec(c); chapitres[nom] = { quoi, texte: texte.trim() }; }
  const liste = Object.entries(chapitres).map(([n, c]) => `- \`ardoise guide ${n}\` : ${c.quoi}`).join('\n');
  const court = debut.trim().replace('<!-- CHAPITRES -->', () => liste);
  return { court, liste, chapitres, tout: [court, ...Object.values(chapitres).map(c => c.texte)].join('\n\n') };
}
