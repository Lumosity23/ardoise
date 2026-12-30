/*
t.polarimetre(options) — un polarimètre : lampe, filtre, tube, et le plan de la lumière qui tourne à la sortie (vu de face).

Options : celles de placement, et
  angle  l'angle de sortie au départ, en degrés (0) ; positif = vers la droite, (+)
  tube   ce qui est écrit sous le tube ('molécule chirale')
Rend la figure, avec p.angle(a) : change l'angle tout de suite, à appeler dans t.anime ou t.curseur.

Exemple :
  const p = t.polarimetre({ tube: 'saccharose' });
  t.anime(1500, k => p.angle(40 * k));
*/
export default (t, L, lib) => (o = {}) => {
  const { angle = 0, tube = 'molécule chirale', ...place } = o, g = t.figure({ ...place, w: 660, h: 236 }), y = 96, X2 = 562, R = 62, or = '#e0a100';
  const fl = (cx, r, a) => { const v = a * Math.PI / 180, dx = r * Math.sin(v), dy = r * Math.cos(v); return { x1: cx - dx, y1: y + dy, x2: cx + dx, y2: y - dy }; };
  const dire = a => { const v = Math.round(a * 10) / 10; return `$\\alpha$ = ${v > 0 ? '+' : v < 0 ? '−' : ''}${String(Math.abs(v)).replace('.', ',')}°`; };
  const arc = a => { const n = 24, r = 34; return Array.from({ length: n + 1 }, (_, i) => { const v = a * i / n * Math.PI / 180; return [X2 + r * Math.sin(v), y - r * Math.cos(v)]; }); };
  g.cercle(34, y, 17, { couleur: or, fond: or, duree: 200, pause: 0 });
  g.ligne(56, y, 500, y, { couleur: or, epais: 5, opacite: .55, duree: 500 });
  g.cercle(150, y, 44, { fond: '#fdfdfc', epais: 2.4, duree: 260, pause: 0 }); const s = fl(150, 32, 0); g.fleche(s.x1, s.y1, s.x2, s.y2, { double: true, couleur: 'orange', epais: 3.4, duree: 200 });
  g.texte('filtre', 150, 168, { taille: 20, couleur: 'gris', pause: 0 });
  g.rect(236, y - 28, 208, 56, { arrondi: 16, couleur: 'bleu', fond: 'bleu', duree: 320, pause: 0 }); g.texte(tube, 340, 168, { taille: 20, couleur: 'bleu', pause: 0 });
  g.cercle(X2, y, R, { fond: '#fdfdfc', epais: 2.4, duree: 300, pause: 0 }); g.ligne(X2, y + R - 8, X2, y - R + 8, { couleur: 'gris', tirets: true, epais: 1.8, pause: 0 });
  const a0 = fl(X2, R - 12, angle), f = g.fleche(a0.x1, a0.y1, a0.x2, a0.y2, { double: true, couleur: 'orange', epais: 3.8, duree: 220 }), c = g.chemin(arc(angle), { couleur: 'violet', epais: 3, avec: true }), l = g.texte(dire(angle), X2, 184, { taille: 23, couleur: 'violet' });
  g.angle = a => { f.maj(fl(X2, R - 12, a)); c.maj({ pts: arc(a) }); l.maj({ txt: dire(a) }); return g; };
  return g;
};
