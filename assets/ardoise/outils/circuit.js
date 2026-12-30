/*
t.circuit(composants, options) — un schéma électronique : chaque composant va d'un point à un autre sur une grille.

Chaque composant : [type, nom, [x1, y1], [x2, y2], { cote, couleur }]. La grille : x vers la droite, y vers le bas.
Types à deux bouts : R, C, L, D (diode, la flèche va de 1 vers 2), Z (Zener), LED, PD (photodiode), AC, DC (le + du côté 1), I, inter, fil.
  Un fil peut avoir plusieurs points : ['fil', [0, 0], [3, 0], [3, 2]].
Autres : ['masse', [x, y]], ['noeud', [x, y]] (un point noir), ['borne', 'Vout', [x, y], { cote }] (un rond vide et son nom),
  ['aop', 'nom', [x, y], { inverse: true }] : la sortie est en [x, y], les entrées en [x-2, y-0.5] et [x-2, y+0.5] ; le − en haut, ou en bas avec inverse: false,
  ['nmos', 'M1', [x, y]] : la grille est en [x, y], le drain en [x+1, y-1], la source en [x+1, y+1].
cote : où va le nom, 'haut' | 'bas' | 'gauche' | 'droite' (haut pour un composant couché, droite pour un composant debout).
Options : celles de placement, et pas (taille d'une case, 66).
Rend la figure, avec c.zone('R1') : la place d'un composant, pour t.entourer ou t.corrige ; c.a(x, y) : les pixels d'un point de la grille.

Exemple :
  t.circuit([
    ['AC', 'U1', [0, 0], [0, 2], { cote: 'gauche' }], ['D', 'D1', [0, 0], [2, 0]], ['fil', [2, 0], [4, 0]], ['borne', 'Vout', [4, 0]],
    ['C', 'C1', [2, 0], [2, 2]], ['R', 'R1', [4, 0], [4, 2]], ['fil', [0, 2], [4, 2]], ['noeud', [2, 0]], ['noeud', [2, 2]], ['masse', [2, 2]],
  ]);
*/
export default (t, L, lib) => (comps, o = {}) => {
  const { pas: P = 66, ...place } = o, SEUL = ['masse', 'noeud', 'borne', 'aop', 'nmos'], DEUX = ['R', 'C', 'L', 'D', 'Z', 'LED', 'PD', 'AC', 'DC', 'I', 'inter'];
  const S = comps.map(c => {
    const type = c[0], opt = (c.at(-1) && typeof c.at(-1) === 'object' && !Array.isArray(c.at(-1))) ? c.at(-1) : {}, pts = c.filter(Array.isArray), nom = typeof c[1] === 'string' ? c[1] : '';
    if (type !== 'fil' && !SEUL.includes(type) && !DEUX.includes(type)) throw new Error(`t.circuit : type inconnu « ${type} »`);
    if (!pts.length || ((type === 'fil' || DEUX.includes(type)) && pts.length < 2)) throw new Error(`t.circuit : il manque un point à « ${type} ${nom} »`);
    return { type, nom, pts, opt };
  });
  const T = 22, M = n => n ? t.mesure(n, { taille: T, serre: true }) : { w: 0, h: 0 };
  // place : les points, plus les noms sur les bords
  let x0 = 1e9, y0 = 1e9, x1 = -1e9, y1 = -1e9; const voit = (x, y) => { x0 = Math.min(x0, x); y0 = Math.min(y0, y); x1 = Math.max(x1, x); y1 = Math.max(y1, y); };
  const noms = [];
  for (const s of S) {
    s.pts.forEach(([x, y]) => voit(x * P, y * P)); const m = M(s.nom), [a, b] = s.pts; let cx, cy, r, cote;
    if (DEUX.includes(s.type)) { cx = (a[0] + b[0]) / 2 * P; cy = (a[1] + b[1]) / 2 * P; cote = s.opt.cote ?? (a[1] === b[1] ? 'haut' : 'droite'); r = ['AC', 'DC', 'I'].includes(s.type) ? 30 : ['LED', 'PD'].includes(s.type) ? 34 : 22; }
    else if (s.type === 'borne') { cx = a[0] * P; cy = a[1] * P; cote = s.opt.cote ?? 'droite'; r = 12; }
    else if (s.type === 'aop') { cx = (a[0] - .95) * P; cy = a[1] * P; cote = s.opt.cote ?? 'bas'; r = P + 4; voit(cx, cy - P); voit(cx - P, cy + P); }
    else if (s.type === 'nmos') { cx = (a[0] + 1) * P; cy = a[1] * P; cote = s.opt.cote ?? 'droite'; r = 14; voit(cx, cy - P); voit(cx, cy + P); }
    else if (s.type === 'masse') voit(a[0] * P, a[1] * P + 40);
    s.c = [cx, cy];
    if (s.nom) {
      const d = { haut: [0, -1], bas: [0, 1], gauche: [-1, 0], droite: [1, 0] }[cote]; if (!d) throw new Error(`t.circuit : cote inconnu « ${cote} »`);
      const bx = cx + d[0] * r, by = cy + d[1] * r; noms.push([s, bx, by, { haut: 'h', bas: 'b', gauche: 'g', droite: 'd' }[cote]]);
      voit(bx + (d[0] ? d[0] * (m.w + 8) : -m.w / 2), by + (d[1] ? d[1] * (m.h + 6) : -m.h / 2)); voit(bx + (d[0] ? 0 : m.w / 2), by + (d[1] ? 0 : m.h / 2));
    }
  }
  const mg = 34, w = Math.ceil(x1 - x0 + 2 * mg), h = Math.ceil(y1 - y0 + 2 * mg), g = t.figure({ ...place, w, h, titre: 'circuit' });
  const X = x => x - x0 + mg, Y = y => y - y0 + mg, st = { duree: 70, pause: 0, epais: 2.4 };
  for (const s of S) {
    const col = s.opt.couleur, e = { ...st, couleur: col }, [a, b] = s.pts, ax = X(a[0] * P), ay = Y(a[1] * P);
    if (s.type === 'fil') { g.chemin(s.pts.map(([x, y]) => [X(x * P), Y(y * P)]), e); continue; }
    if (s.type === 'noeud') { g.cercle(ax, ay, 4.5, { ...e, fond: col ?? '#23262b' }); continue; }
    if (s.type === 'borne') { g.cercle(ax, ay, 6, { ...e, fond: '#fdfdfc' }); continue; }
    if (s.type === 'masse') { g.ligne(ax, ay, ax, ay + 16, e); [16, 10, 4].forEach((r, i) => g.ligne(ax - r, ay + 16 + 7 * i, ax + r, ay + 16 + 7 * i, e)); continue; }
    if (s.type === 'aop') {
      const l = ax - 1.6 * P, r = ax - .3 * P; g.chemin([[l, ay - .95 * P], [r, ay], [l, ay + .95 * P]], { ...e, ferme: true });
      g.ligne(r, ay, ax, ay, e); for (const k of [-1, 1]) { g.ligne(ax - 2 * P, ay + k * P / 2, l, ay + k * P / 2, e); g.texte((k < 0) === (s.opt.inverse ?? true) ? '−' : '+', l + 15, ay + k * P / 2, { taille: 24, ancre: 'c', couleur: col, pause: 0, duree: 60 }); } continue;
    }
    if (s.type === 'nmos') {
      const d = ax + P, u = P * .42, gx = d - 30, cx = d - 20; g.ligne(ax, ay, gx, ay, e); g.ligne(gx, ay - u, gx, ay + u, e);
      for (const k of [-1, 0, 1]) g.ligne(cx, ay + k * u - 8, cx, ay + k * u + 8, e);
      g.chemin([[cx, ay - u], [d, ay - u], [d, ay - P]], e); g.chemin([[cx, ay + u], [d, ay + u], [d, ay + P]], e); g.ligne(d, ay, d, ay + u, e); g.fleche(d, ay, cx + 2, ay, { ...e, pointe: 9 }); continue;
    }
    // deux bouts : repère local, u le long du composant, v à sa droite
    const bx = X(b[0] * P), by = Y(b[1] * P), len = Math.hypot(bx - ax, by - ay), ux = (bx - ax) / len, uy = (by - ay) / len, mx = (ax + bx) / 2, my = (ay + by) / 2;
    const q = (u, v) => [mx + ux * u - uy * v, my + uy * u + ux * v], lig = (u1, v1, u2, v2) => g.ligne(...q(u1, v1), ...q(u2, v2), e), pat = r => { lig(-len / 2, 0, -r, 0); lig(r, 0, len / 2, 0); };
    if (s.type === 'R') { pat(26); g.chemin([[-26, 0], [-22, -9], [-13, 9], [-4, -9], [4, 9], [13, -9], [22, 9], [26, 0]].map(([u, v]) => q(u, v)), e); }
    else if (s.type === 'C') { pat(6); lig(-6, -18, -6, 18); lig(6, -18, 6, 18); }
    else if (s.type === 'L') { pat(30); g.chemin(Array.from({ length: 41 }, (_, i) => { const k = i / 40; return q(-30 + 60 * k, 13 * Math.abs(Math.sin(4 * Math.PI * k)) * (uy ? 1 : -1)); }), e); }
    else if (['D', 'Z', 'LED', 'PD'].includes(s.type)) {
      pat(12); g.chemin([q(-12, -13), q(12, 0), q(-12, 13)], { ...e, ferme: true, fond: s.type === 'D' ? (col ?? '#23262b') : undefined }); lig(12, -14, 12, 14);
      if (s.type === 'Z') { lig(12, -14, 5, -14); lig(12, 14, 19, 14); }
      if (s.type === 'LED' || s.type === 'PD') for (const k of [-5, 7]) { const p1 = q(k, -18), p2 = q(k + 8, -33); g.fleche(...(s.type === 'LED' ? p1 : p2), ...(s.type === 'LED' ? p2 : p1), { ...e, epais: 1.8, pointe: 7 }); }
    }
    else if (s.type === 'inter') { pat(20); lig(-20, 0, 16, -18); }
    else {
      pat(24); g.cercle(mx, my, 24, e);
      if (s.type === 'AC') g.chemin(Array.from({ length: 25 }, (_, i) => [mx - 13 + 26 * i / 24, my - 8 * Math.sin(2 * Math.PI * i / 24)]), e);
      if (s.type === 'DC') { g.texte('+', ...q(-12, 0), { taille: 20, ancre: 'c', pause: 0, duree: 60 }); g.texte('−', ...q(12, 0), { taille: 20, ancre: 'c', pause: 0, duree: 60 }); }
      if (s.type === 'I') g.fleche(...q(-13, 0), ...q(13, 0), { ...e, pointe: 9 });
    }
  }
  for (const [s, bx, by, an] of noms) g.texte(s.nom, X(bx), Y(by), { taille: T, ancre: an, ecart: 5, couleur: s.opt.couleur, pause: 0, duree: 90 });
  g.a = (x, y) => [X(x * P), Y(y * P)];
  g.zone = nom => { const s = S.find(z => z.nom === nom && z.c); if (!s) throw new Error(`t.circuit : pas de composant « ${nom} »`); const r = s.type === 'aop' ? P : 34, v = g.versTableau(X(s.c[0]) - r, Y(s.c[1]) - r); return { x: v.x, y: v.y, w: 2 * r, h: 2 * r }; };
  return g;
};
