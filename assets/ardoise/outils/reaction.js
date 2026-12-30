/*
t.reaction(texte, options) — une équation chimique bien écrite : indices, charges et flèche tout seuls.

texte : 'C3H8 + 5 O2 -> 3 CO2 + 4 H2O'. Charge : 'SO4^2-', 'H3O^+'. Équilibre : '<->'. Coefficient à trouver : '? O2'. État : 'H2O(l)'.
Options : celles de placement, et
  couleurs  par coefficient, dans l'ordre d'écriture : ['noir', 'violet', 'rouge', 'bleu'] ; sans : gras
  taille    30
Elle ne vérifie pas l'équilibre mais prévient (t.note) si le compte des atomes est faux.

Exemple :
  t.reaction('C3H8 + ? O2 -> ? CO2 + ? H2O');
  t.reaction('C3H8 + 5 O2 -> 3 CO2 + 4 H2O', { couleurs: ['noir', 'violet', 'rouge', 'bleu'] });
  t.reaction('NH3 + H2O <-> NH4^+ + OH^-');
*/
export default (t, L, lib) => (texte, o = {}) => {
  const { couleurs, ...reste } = o, BAS = '₀₁₂₃₄₅₆₇₈₉', HAUT = { '+': '⁺', '-': '⁻', 0: '⁰', 1: '¹', 2: '²', 3: '³', 4: '⁴', 5: '⁵', 6: '⁶', 7: '⁷', 8: '⁸', 9: '⁹' };
  const m = /^(.+?)\s*(<->|<=>|->)\s*(.+)$/.exec(texte.trim()); if (!m) throw new Error("t.reaction('A + B -> C') : il manque la flèche ->");
  let n = 0, inconnu = false;
  const atomes = f => { // compte les atomes, parenthèses comprises
    const pile = [{}]; for (const [, el, k, ouvre, ferme, kf] of f.matchAll(/([A-Z][a-z]?)(\d*)|(\()|(\))(\d*)/g)) {
      if (ouvre) pile.push({}); else if (ferme) { const d = pile.pop(); for (const e in d) pile.at(-1)[e] = (pile.at(-1)[e] ?? 0) + d[e] * (+kf || 1); } else pile.at(-1)[el] = (pile.at(-1)[el] ?? 0) + (+k || 1);
    } return pile[0];
  };
  const cote = s => {
    const total = {}, mots = s.split(/\s+\+\s+/).map(x => {
      const [, k, corps] = /^(\?|\d+(?:[.,/]\d+)?)?\s*(.+)$/.exec(x.trim()), [f, etat = ''] = corps.split(/(?=\((?:s|l|g|aq)\)$)/), [nu, charge = ''] = f.split('^'), c = couleurs?.[n++];
      if (k === '?') inconnu = true; const [a, b] = (k ?? '1').replace(',', '.').split('/'), q = a / (b ?? 1); const d = atomes(nu); for (const e in d) total[e] = (total[e] ?? 0) + d[e] * q;
      const joli = nu.replace(/\d/g, x => BAS[x]) + charge.replace(/[+\-\d]/g, x => HAUT[x]) + (etat && ` {gris|${etat}}`);
      return !k ? joli : `${k === '?' ? '{gris|**?**}' : c && c !== 'noir' ? `{${c}|**${k}**}` : `**${k}**`} ${joli}`;
    }); return [mots.join('  +  '), total];
  };
  const [g, A] = cote(m[1]), [d, B] = cote(m[3]);
  const faux = inconnu ? [] : [...new Set([...Object.keys(A), ...Object.keys(B)])].filter(e => Math.abs((A[e] ?? 0) - (B[e] ?? 0)) > 1e-9);
  if (faux.length) t.note(`réaction pas équilibrée : ${faux.map(e => `${e} ${A[e] ?? 0} ≠ ${B[e] ?? 0}`).join(', ')}`);
  return t.ecrire(`${g}  ${m[2] === '->' ? '→' : '⇌'}  ${d}`, { taille: 30, largeur: 900, ...reste });
};
