/*
t.molecule(smiles, options) — dessine une molécule juste (géométrie, doubles liaisons, traits pleins et hachés) depuis son SMILES.

Le résultat de la commande te donne la formule brute, le numéro de chaque atome, les centres R/S et les E/Z : c'est calculé, tu peux t'y fier.
Options : celles de placement, et
  taille     longueur d'une liaison en px (62)
  carbones   true : un point rouge sur chaque carbone caché
  numeros    { 0: '1', 2: '2' } : écrit un numéro près de l'atome (numéros d'atomes donnés par la commande)
  couleur    couleur des traits
  tourne     degrés
Rend une figure, avec en plus :
  m.formule                       'C3H6O3'
  m.atome(3)  m.atome([1, 2])     la place d'un ou plusieurs atomes, pour t.entourer, t.corrige, t.relie…
  m.surligne([0, 1, 2], 'bleu')   colorie un bout de la molécule (une chaîne, une fonction)
  m.numerote({ 0: '1' }, 'rouge') comme numeros, plus tard dans la leçon

Exemple :
  const m = t.molecule('C[C@H](O)C(=O)O', { carbones: true });
  m.surligne([0, 1, 3], 'bleu');
  t.entourer(m.atome([3, 4, 5]), { couleur: 'violet' });
*/
export default async (t, L, lib) => {
  const rd = t.rejoue ? null : await (await lib('RDKit_minimal.js')).initRDKitModule({ locateFile: f => '/outils/libs/' + f });
  const indice = n => n > 1 ? String(n).replace(/\d/g, d => '₀₁₂₃₄₅₆₇₈₉'[d]) : '';
  const SYMB = { 1: 'H', 5: 'B', 6: 'C', 7: 'N', 8: 'O', 9: 'F', 11: 'Na', 12: 'Mg', 14: 'Si', 15: 'P', 16: 'S', 17: 'Cl', 19: 'K', 35: 'Br', 53: 'I' };

  function analyser(smiles) {
    if (!rd) throw new Error('t.molecule ne marche pas dans un geste : dessine-la avant, avec { plusTard: true }');
    let m = null; try { m = rd.get_mol(smiles); } catch {}
    if (!m || !m.is_valid?.() && m.is_valid) throw new Error(`SMILES illisible : « ${smiles} »`);
    const j = JSON.parse(m.get_json()), jm = j.molecules[0], da = j.defaults?.atom ?? {};
    const l = m.get_molblock().split('\n'), na = +l[3].slice(0, 3), nb = +l[3].slice(3, 6);
    const at = Array.from({ length: na }, (_, i) => { const s = l[4 + i], a = { ...da, ...jm.atoms[i] }; return { x: +s.slice(0, 10), y: -s.slice(10, 20), e: SYMB[a.z] ?? s.slice(31, 34).trim(), h: a.impHs ?? 0, c: a.chg ?? 0 }; });
    const li = Array.from({ length: nb }, (_, i) => { const s = l[4 + na + i]; return [+s.slice(0, 3) - 1, +s.slice(3, 6) - 1, +s.slice(6, 9), +s.slice(9, 12)]; });
    const st = JSON.parse(m.get_stereo_tags()); m.delete();
    const n = {}; for (const a of at) { n[a.e] = (n[a.e] ?? 0) + 1; if (a.h) n.H = (n.H ?? 0) + a.h; }
    const charge = at.reduce((s, a) => s + a.c, 0), ordre = Object.keys(n).sort((a, b) => (n.C ? (b === 'C') - (a === 'C') || (b === 'H') - (a === 'H') : 0) || a.localeCompare(b));
    return { at, li, formule: ordre.map(e => e + (n[e] > 1 ? n[e] : '')).join('') + (charge ? (Math.abs(charge) > 1 ? Math.abs(charge) : '') + (charge > 0 ? '+' : '-') : ''), centres: st.CIP_atoms, doubles: st.CIP_bonds };
  }

  return (smiles, o = {}) => {
    const d = t.retenir(() => analyser(smiles)), k = (o.taille ?? 62) / 1.5, an = (o.tourne ?? 0) * Math.PI / 180;
    const T = d.at.map(a => [k * (a.x * Math.cos(an) - a.y * Math.sin(an)), k * (a.x * Math.sin(an) + a.y * Math.cos(an))]);
    const vois = d.at.map((_, i) => d.li.filter(b => b[0] === i || b[1] === i).map(b => b[0] === i ? b[1] : b[0]));
    // l'étiquette s'écrit du côté libre : « OH » à droite, « HO » à gauche
    const etiq = d.at.map((a, i) => {
      if (a.e === 'C' && !a.c && vois[i].length) return null;
      const dx = vois[i].reduce((s, v) => s + T[v][0] - T[i][0], 0), g = dx > 5 && a.h > 0, ch = a.c ? (Math.abs(a.c) > 1 ? Math.abs(a.c) : '') + (a.c > 0 ? '⁺' : '⁻') : '', H = a.h ? 'H' + indice(a.h) : '';
      return { txt: g ? H + a.e + ch : a.e + H + ch, g };
    });
    const mg = 44, larg = etiq.map(e => e ? t.mesure(e.txt, { taille: 25, serre: true }).w : 0);
    const x0 = Math.min(...T.map((p, i) => p[0] - (etiq[i]?.g ? larg[i] : 0))) - mg, y0 = Math.min(...T.map(p => p[1])) - mg;
    const w = Math.ceil(Math.max(...T.map((p, i) => p[0] + (etiq[i] && !etiq[i].g ? larg[i] : 0))) + mg - x0), h = Math.ceil(Math.max(...T.map(p => p[1])) + mg - y0);
    const P = T.map(p => [p[0] - x0, p[1] - y0]), g = t.figure({ ...o, x: typeof o.x === 'number' ? o.x : undefined, y: typeof o.y === 'number' ? o.y : undefined, w, h, titre: smiles }), c = o.couleur;
    const bout = (a, b, s = 0) => { const L = Math.hypot(P[b][0] - P[a][0], P[b][1] - P[a][1]), m = etiq[a] ? 17 : s; return [P[a][0] + (P[b][0] - P[a][0]) / L * m, P[a][1] + (P[b][1] - P[a][1]) / L * m]; };
    const st = { couleur: c, duree: 130, pause: 0 };
    d.li.forEach(([a, b, n, coin]) => {
      const p = bout(a, b), q = bout(b, a), L = Math.hypot(q[0] - p[0], q[1] - p[1]), ux = (q[0] - p[0]) / L, uy = (q[1] - p[1]) / L, nx = -uy, ny = ux;
      const tr = (e, r, avec) => g.ligne(p[0] + nx * e + ux * r, p[1] + ny * e + uy * r, q[0] + nx * e - ux * r, q[1] + ny * e - uy * r, { ...st, avec });
      if (coin === 1) g.chemin([p, [q[0] + nx * 7, q[1] + ny * 7], [q[0] - nx * 7, q[1] - ny * 7]], { ...st, ferme: true, fond: c ?? '#23262b', epais: 1.5 });
      else if (coin === 6) for (let i = 1; i <= 7; i++) { const f = i / 7, e = 1.2 + 6 * f; g.ligne(p[0] + ux * L * f + nx * e, p[1] + uy * L * f + ny * e, p[0] + ux * L * f - nx * e, p[1] + uy * L * f - ny * e, { ...st, epais: 2.4, duree: 40, avec: i > 1 }); }
      else if (n === 2) {
        const cote = v => vois[v].filter(u => u !== a && u !== b).reduce((s, u) => s + Math.sign((P[u][0] - p[0]) * nx + (P[u][1] - p[1]) * ny), 0), s = cote(a) + cote(b);
        if (vois[a].length === 1 && etiq[a] || vois[b].length === 1 && etiq[b]) { tr(-3.6, 0); tr(3.6, 0, true); } else { tr(0, 0); tr((s < 0 ? -1 : 1) * 8, 7, true); }
      } else if (n === 3) { tr(0, 0); tr(-7, 3, true); tr(7, 3, true); } else tr(0, 0);
    });
    etiq.forEach((e, i) => { if (e) { const l = t.mesure(d.at[i].e, { taille: 25, serre: true }).w; g.texte(e.txt, P[i][0], P[i][1], { taille: 25, couleur: c, ancre: e.g ? 'g' : 'd', ecart: -l / 2, duree: 110, pause: 0 }); } });
    if (o.carbones) d.at.forEach((a, i) => { if (!etiq[i]) g.point(P[i][0], P[i][1], { couleur: 'rouge', r: 5.5, pause: 0 }); });
    // un numéro va à l'opposé des liaisons
    g.numerote = (n, couleur = 'rouge') => { Object.entries(n).forEach(([i, s]) => {
      if (!P[i]) throw new Error(`pas d'atome ${i} (il y en a ${P.length}, de 0 à ${P.length - 1})`);
      const v = vois[i].map(u => Math.atan2(P[u][1] - P[i][1], P[u][0] - P[i][0])).sort((a, b) => a - b); let best = [0, -Math.PI / 2];
      v.forEach((a, j) => { const f = (j + 1 < v.length ? v[j + 1] : v[0] + 2 * Math.PI) - a; if (f > best[0]) best = [f, a + f / 2]; });
      const r = etiq[i] ? 26 : 19; g.texte(String(s), P[i][0] + r * Math.cos(best[1]), P[i][1] + r * Math.sin(best[1]), { taille: 19, couleur, duree: 90, pause: 0 });
    }); return g; };
    if (o.numeros) g.numerote(o.numeros);
    g.atome = l => { const A = [l].flat().map(i => { if (!P[i]) throw new Error(`pas d'atome ${i} (de 0 à ${P.length - 1})`); const v = g.versTableau(...P[i]), e = etiq[i]; return e ? { x: v.x - (e.g ? larg[i] - 8 : 10), y: v.y - 14, w: larg[i] + 4, h: 28 } : { x: v.x - 9, y: v.y - 9, w: 18, h: 18 }; }); return t.boite(A); };
    g.surligne = (l, couleur = 'bleu', opt = {}) => { const s = new Set(l), b = d.li.filter(([a, c]) => s.has(a) && s.has(c)); if (!b.length) return g.point(...P[l[0]], { r: 15, couleur, opacite: .25, ...opt }); return g.chemin(b.map(([a, c]) => `M${P[a].map(v => v.toFixed(1)).join(' ')}L${P[c].map(v => v.toFixed(1)).join(' ')}`).join(''), { couleur, epais: 21, opacite: .22, duree: 700, ...opt }); };
    g.formule = d.formule; g.atomes = d.at.map((a, i) => ({ element: a.e, h: a.h, x: P[i][0], y: P[i][1], voisins: vois[i] }));
    t.note(`${smiles} : ${d.formule} | atomes ${d.at.map((a, i) => `${i}=${a.e}${a.h ? 'H' + (a.h > 1 ? a.h : '') : ''}`).join(' ')}${d.centres.length ? ' | centres ' + d.centres.map(([i, s]) => `${i} ${s}`).join(', ') : ''}${d.doubles.length ? ' | doubles ' + d.doubles.map(([a, b, s]) => `${a}=${b} ${s}`).join(', ') : ''}`);
    return g;
  };
};
