/*
t.fischer({ haut, droite, bas, gauche }, options) — une projection de Fischer à un carbone, avec R ou S calculé.

Le résultat de la commande te donne R ou S (le piège du groupe 4 horizontal est pris en compte).
Options : celles de placement, et
  priorites  les côtés du plus fort au plus faible, ['droite', 'haut', 'bas', 'gauche'] ; nécessaire pour R/S
  relief     true : montre tout de suite ce que la croix cache (l'horizontal vient vers toi, le vertical s'éloigne)
  taille     longueur d'une branche (78)
Rend une figure, avec en plus :
  f.config            'R' ou 'S'
  f.relief()          transforme la croix en traits pleins et hachés, plus tard dans la leçon
  f.priorites()       écrit les numéros 1 à 4 à côté des groupes
  f.tourne('orange')  la flèche 1 → 2 → 3, telle qu'on la voit sur le papier
  f.cote('gauche')    la place d'un groupe, pour t.entourer ou t.corrige

Exemple :
  const f = t.fischer({ haut: 'COOH', droite: 'H', bas: 'CH₃', gauche: 'OH' }, { priorites: ['gauche', 'haut', 'bas', 'droite'] });
  f.relief(); f.priorites(); f.tourne();
*/
export default (t, L, lib) => (groupes, o = {}) => {
  const D = { haut: [0, -1], droite: [1, 0], bas: [0, 1], gauche: [-1, 0] }, R = o.taille ?? 78, { priorites: pr, relief, ...place } = o;
  for (const c of Object.keys(D)) if (!groupes[c]) throw new Error(`t.fischer : il manque le groupe « ${c} »`);
  if (pr && (pr.length !== 4 || new Set(pr).size !== 4 || pr.some(c => !D[c]))) throw new Error("t.fischer : priorites = les 4 côtés, du plus fort au plus faible");
  const M = Object.fromEntries(Object.keys(D).map(c => [c, t.mesure(groupes[c], { taille: 25, serre: true })]));
  const mg = 40, cx = M.gauche.w + R + mg + 10, cy = M.haut.h + R + mg, w = Math.ceil(cx + R + 10 + M.droite.w + mg), h = Math.ceil(cy + R + M.bas.h + mg);
  const g = t.figure({ ...place, w, h, titre: 'Fischer' }), bout = (c, r = R) => [cx + D[c][0] * r, cy + D[c][1] * r];
  const traits = Object.keys(D).map((c, i) => [c, g.ligne(cx, cy, ...bout(c), { duree: 160, pause: 0, avec: i % 2 > 0, couleur: o.couleur })]);
  Object.keys(D).forEach(c => g.texte(groupes[c], ...bout(c), { taille: 25, couleur: o.couleur, ancre: { haut: 'h', droite: 'd', bas: 'b', gauche: 'g' }[c], ecart: 7, duree: 130, pause: 0 }));
  if (pr) {
    const an = c => Math.atan2(D[c][1], D[c][0]), [a, b, c] = pr.map(an), tour = v => (v % (2 * Math.PI) + 2 * Math.PI) % (2 * Math.PI);
    const horaire = tour(b - a) < tour(c - a), avant = D[pr[3]][1] === 0; // y vers le bas : angle croissant = sens horaire ; le 4 horizontal est devant, on inverse
    g.config = horaire !== avant ? 'R' : 'S';
    t.note(`Fischer : sur le papier 1→2→3 tourne ${horaire ? 'comme une montre' : 'à l’envers d’une montre'}, le 4 (${groupes[pr[3]]}) est ${avant ? 'horizontal donc devant : on inverse' : 'vertical donc derrière : on garde'} → ${g.config}`);
  }
  const exige = () => { if (!pr) throw new Error('t.fischer : donne priorites'); };
  g.relief = () => {
    traits.forEach(([c, l], i) => l.efface({ avec: i > 0 }));
    ['gauche', 'droite'].forEach((c, i) => { const [x, y] = bout(c); g.chemin([[cx, cy], [x, y - 8], [x, y + 8]], { ferme: true, fond: '#23262b', epais: 1.5, duree: 420, avec: i > 0 }); });
    ['haut', 'bas'].forEach(c => { for (let i = 1; i <= 8; i++) { const [x, y] = bout(c, R * i / 8.4), e = 1.4 + 6.2 * i / 8; g.ligne(x - e, y, x + e, y, { epais: 2.4, duree: 40, pause: 0, avec: i > 1 }); } });
    return g;
  };
  g.cote = c => { const [x, y] = bout(c, R + 7), m = M[c], v = g.versTableau(x + (c === 'droite' ? 0 : c === 'gauche' ? -m.w : -m.w / 2), y + (c === 'bas' ? 0 : c === 'haut' ? -m.h : -m.h / 2)); return { x: v.x, y: v.y, w: m.w, h: m.h }; };
  g.priorites = (couleur = 'rouge') => { exige(); pr.forEach((c, i) => { const [x, y] = bout(c, R + 7), dy = c === 'haut' ? -M.haut.h / 2 : c === 'bas' ? M.bas.h / 2 : -M[c].h / 2 - 12, dx = c === 'haut' || c === 'bas' ? M[c].w / 2 + 14 : D[c][0] * M[c].w / 2; g.texte(`**${i + 1}**`, x + dx, y + dy, { taille: 19, couleur, duree: 90, pause: 0 }); }); return g; };
  g.tourne = (couleur = 'orange') => {
    exige(); const a = pr.slice(0, 3).map(c => Math.atan2(D[c][1], D[c][0])), r = R * .56, tour = v => (v % (2 * Math.PI) + 2 * Math.PI) % (2 * Math.PI);
    const sens = tour(a[1] - a[0]) < tour(a[2] - a[0]) ? 1 : -1, total = sens > 0 ? tour(a[2] - a[0]) : -tour(a[0] - a[2]), n = 26, m = .28 * sens;
    const pts = Array.from({ length: n + 1 }, (_, i) => { const v = a[0] + m + (total - 2 * m) * i / n; return [cx + r * Math.cos(v), cy + r * Math.sin(v)]; });
    g.chemin(pts, { lisse: true, couleur, duree: 900 }); const [p, q] = [pts.at(-3), pts.at(-1)]; g.fleche(p[0], p[1], q[0], q[1], { couleur, pointe: 13, duree: 120 }); return g;
  };
  if (relief) g.relief();
  return g;
};
