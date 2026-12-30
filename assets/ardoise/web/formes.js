// Dessiner, garder le stylet immobile, et le trait devient une forme nette. Les mêmes règles que dans les notes :
// lib/atlas/shapes/shape_recognizer.dart, lui-même tiré de rnote-egui (https://github.com/anyhowfeel/rnote-egui, GPL-3.0-or-later).
const { PI, abs, atan2, ceil, cos, floor, hypot, max, min, round, sign, sin } = Math;
const N = 192, COIN = 5, AXE = 6 * PI / 180, TOUR = 4 * PI / 180;

const plus = (a, b) => [a[0] + b[0], a[1] + b[1]], moins = (a, b) => [a[0] - b[0], a[1] - b[1]], fois = (a, k) => [a[0] * k, a[1] * k];
const dot = (a, b) => a[0] * b[0] + a[1] * b[1], croix = (a, b) => a[0] * b[1] - a[1] * b[0], perp = a => [-a[1], a[0]];
const norme = a => hypot(a[0], a[1]), dist = (a, b) => hypot(a[0] - b[0], a[1] - b[1]), sens = a => atan2(a[1], a[0]);
const vers = (angle, d = 1) => [cos(angle) * d, sin(angle) * d], angle = (a, b) => atan2(croix(a, b), dot(a, b));
const entre = (a, b, t) => [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t], moyenne = l => l.reduce((a, b) => a + b) / l.length;
const milieu = l => fois(l.reduce(plus), 1 / l.length), borne = (x, a, b) => max(a, min(b, x));
const longueur = l => { let s = 0; for (let i = 1; i < l.length; i++) s += dist(l[i], l[i - 1]); return s; };
/** La diagonale du rectangle qui contient tout. */
export const etendue = l => { if (!l.length) return 0; const x = l.map(p => p[0]), y = l.map(p => p[1]); return hypot(max(...x) - min(...x), max(...y) - min(...y)); };
const auSegment = (p, a, b) => { const ab = moins(b, a), c = dot(ab, ab); return c ? dist(p, plus(a, fois(ab, borne(dot(moins(p, a), ab) / c, 0, 1)))) : dist(p, a); };
const ecartMoyen = (points, l, ferme) => moyenne(points.map(p => { let m = Infinity; for (let i = 0; i < (ferme ? l.length : l.length - 1); i++) m = min(m, auSegment(p, l[i], l[(i + 1) % l.length])); return m; }));
const croisement = ([a, u], [b, v]) => { const d = croix(u, v); return abs(d) < 1e-6 ? null : plus(a, fois(u, croix(moins(b, a), v) / d)); };
function auxAxes(a, b) { const d = moins(b, a), q = round(sens(d) / (PI / 2)) * PI / 2; return abs(sens(d) - q) < AXE * .75 ? plus(a, vers(q, norme(d))) : b; }
/** La droite la plus proche des points : un de ses points, et son sens. */
function droite(l) { const c = milieu(l); let xx = 0, xy = 0, yy = 0; for (const p of l) { const [x, y] = moins(p, c); xx += x * x; xy += x * y; yy += y * y; } return [c, vers(atan2(2 * xy, xx - yy) / 2)]; }
/** N points à distances égales. */
function regulier(l) {
  const pas = longueur(l) / (N - 1), r = [l[0]]; let fait = 0;
  for (let i = 1; i < l.length; i++) { const d = dist(l[i], l[i - 1]); while (r.length < N - 1 && r.length * pas <= fait + d) r.push(entre(l[i - 1], l[i], d ? (r.length * pas - fait) / d : 0)); fait += d; }
  r.push(l.at(-1)); return r;
}

/** Une ligne, une ligne brisée, une courbe, un polygone, un triangle, un rectangle ou une ellipse. null si le trait ne ressemble assez à aucun. */
export function reconnaitre(trait) {
  const t = etendue(trait); if (!Number.isFinite(t) || t <= 0) return null;
  const l = []; for (const p of trait) if (!l.length || dist(l.at(-1), p) >= t * .004) l.push([p[0], p[1]]); if (l.length < 2) return null;
  const p = regulier(l); if (droit(p)) return { genre: 'ligne', contour: [p[0], auxAxes(p[0], p.at(-1))], ancre: p[0] };
  const c = contourFerme(p); return c ? fermee(c) : ouverte(p);
}
/** Le trait revient à son début : son contour, sans ce qui dépasse. */
function contourFerme(p) {
  const t = etendue(p); if (longueur(p) < t * 1.9) return null; let k = floor(p.length * 3 / 4);
  for (let i = k; i < p.length; i++) if (dist(p[i], p[0]) < dist(p[k], p[0])) k = i;
  return dist(p[k], p[0]) >= t * .2 ? null : regulier(p.slice(0, k + 1));
}
function fermee(c) {
  const t = etendue(c), e = ellipse(c), ecart = e ? ecartMoyen(c, e.contour, true) / t : Infinity, coins = trouverCoins(c, true);
  if (coins) { const l = sansBouts(coins); if (l.length >= 3 && ecartMoyen(c, l, true) / t < ecart * .85) return polygone(l); }
  return ecart < .032 ? e : null;
}
function ouverte(p) {
  const t = etendue(p), coins = trouverCoins(p, false), c = courbe(p);
  if (!(c && c.ecart < t * .025) && coins?.length >= 3) { const e = ecartMoyen(p, coins, false) / t; if (!c || e < c.ecart / t * .8) return { genre: 'brisee', contour: coins, ancre: p[0] }; }
  return !c || c.ecart >= t * .04 ? null : { genre: 'courbe', contour: c.points, ancre: p[0] };
}
/** Un côté très court est un coin maladroit : ses voisins se rejoignent à sa place. */
function sansBouts(coins) {
  const r = [...coins];
  while (r.length > 3) {
    const n = r.length, a = i => r[i % n], d = i => dist(a(i + 1), a(i)); let k = 0, tour = 0; for (let i = 0; i < n; i++) { tour += d(i); if (d(i) < d(k)) k = i; }
    if (d(k) >= tour * .07) break;
    const x = croisement([a(k + n - 1), moins(a(k + n), a(k + n - 1))], [a(k + 1), moins(a(k + 2), a(k + 1))]);
    if (!x || dist(x, fois(plus(a(k), a(k + 1)), .5)) >= d(k) * 2) break; r[k] = x; r.splice((k + 1) % n, 1);
  }
  return r;
}
function polygone(l) { const r = rectangle(l); if (r) return r; const c = l.length === 3 ? triangle(l) : l; return { genre: l.length === 3 ? 'triangle' : 'polygone', contour: c, ancre: milieu(c), ferme: true }; }
function rectangle(l) {
  if (l.length !== 4) return null; const cotes = l.map((p, i) => moins(l[(i + 1) % 4], p)); let s = 0, c = 0;
  for (let i = 0; i < 4; i++) { if (abs(abs(angle(cotes[i], cotes[(i + 1) % 4])) - PI / 2) >= 20 * PI / 180) return null; s += norme(cotes[i]) * sin(4 * sens(cotes[i])); c += norme(cotes[i]) * cos(4 * sens(cotes[i])); }
  let a = atan2(s, c) / 4; if (abs(a) < AXE) a = 0; const axe = vers(a), no = perp(axe), tri = v => l.map(p => dot(p, v)).sort((x, y) => x - y), u = tri(axe), v = tri(no);
  const centre = plus(fois(axe, (u[0] + u[1] + u[2] + u[3]) / 4), fois(no, (v[0] + v[1] + v[2] + v[3]) / 4)); let du = (u[2] + u[3] - u[0] - u[1]) / 4, dv = (v[2] + v[3] - v[0] - v[1]) / 4;
  if (min(du, dv) / max(du, dv) > .9) du = dv = (du + dv) / 2;
  return { genre: 'rectangle', contour: [[-1, -1], [1, -1], [1, 1], [-1, 1]].map(([x, y]) => plus(centre, plus(fois(axe, x * du), fois(no, y * dv)))), ancre: centre, ferme: true };
}
/** Presque équilatéral, rectangle ou isocèle : il le devient. Un côté presque droit devient droit. */
function triangle(l) {
  const cote = (i, k) => moins(l[(i + k) % 3], l[i]), a = i => angle(cote(i, 1), cote(i, 2)), pareil = (x, y) => abs(x - y) <= max(x, y) * .1, trois = [0, 1, 2]; let r = [...l]; const d = trois.find(i => abs(abs(a(i)) - PI / 2) < 10 * PI / 180);
  if (trois.every(i => abs(abs(a(i)) - PI / 3) < 9 * PI / 180)) {
    const c = milieu(l), rayon = moyenne(l.map(p => dist(p, c))), pas = sign(a(0)) * 2 * PI / 3, s = l.map(p => sens(moins(p, c)));
    let un = atan2(moyenne(s.map(x => sin(3 * x))), moyenne(s.map(x => cos(3 * x)))) / 3; un += round((s[0] - un) / pas) * pas; r = trois.map(i => plus(c, vers(un + pas * i, rayon)));
  } else if (d !== undefined) {
    const x = cote(d, 1), y = cote(d, 2), k = (a(d) - sign(a(d)) * PI / 2) / 2, egaux = pareil(norme(x), norme(y)), m = (norme(x) + norme(y)) / 2;
    r[(d + 1) % 3] = plus(l[d], vers(sens(x) + k, egaux ? m : norme(x))); r[(d + 2) % 3] = plus(l[d], vers(sens(y) - k, egaux ? m : norme(y)));
  } else for (const i of trois) {
    if (!pareil(norme(cote(i, 1)), norme(cote(i, 2)))) continue;
    const g = l[(i + 1) % 3], b = l[(i + 2) % 3], m = fois(plus(g, b), .5), no = fois(perp(moins(b, g)), 1 / dist(b, g)); r[i] = plus(m, fois(no, dot(moins(l[i], m), no))); break;
  }
  let pente = Infinity; for (const i of trois) { const s = sens(moins(r[(i + 1) % 3], r[i])), e = s - round(s / (PI / 2)) * PI / 2; if (abs(e) < abs(pente)) pente = e; }
  if (abs(pente) >= AXE) return r; const c = milieu(r); return r.map(p => plus(c, vers(sens(moins(p, c)) - pente, dist(p, c))));
}
function ellipse(l) {
  const cadre = axe => { const no = perp(axe), u = l.map(p => dot(p, axe)), v = l.map(p => dot(p, no)); return [min(...u), min(...v), max(...u), max(...v)]; };
  let axe = droite(l)[1], [g, h, d, b] = cadre(axe); if (min(d - g, b - h) <= 0) return null;
  const rond = min(d - g, b - h) / max(d - g, b - h) > .85; let a = sens(axe); const q = round(a / (PI / 2)) * PI / 2; if (rond) a = 0; else if (abs(a - q) < AXE * 1.5) a = q;
  axe = vers(a); [g, h, d, b] = cadre(axe); const no = perp(axe), centre = plus(fois(axe, (g + d) / 2), fois(no, (h + b) / 2)), m = (d - g + b - h) / 4, rx = rond ? m : (d - g) / 2, ry = rond ? m : (b - h) / 2;
  return { genre: 'ellipse', contour: Array.from({ length: N }, (_, i) => plus(centre, plus(fois(axe, rx * cos(2 * PI * i / N)), fois(no, ry * sin(2 * PI * i / N))))), ancre: centre, ferme: true };
}
/** Les coins d'un trait fait de côtés droits. */
function trouverCoins(p, ferme) {
  const t = etendue(p), n = p.length, v = virages(p, ferme), ou = ferme ? v : [0, ...v, n - 1], k = ou.length; if (k > 20 || k < (ferme ? 3 : 2)) return null; const lignes = [];
  for (let i = 0; i < (ferme ? k : k - 1); i++) {
    const de = ou[i]; let a = ou[(i + 1) % k]; if (a <= de) a += n; const cote = []; for (let j = de; j <= a; j++) cote.push(p[j % n]);
    const permis = max(dist(cote.at(-1), cote[0]) * .135, t * .02); if (cote.some(q => auSegment(q, cote[0], cote.at(-1)) > permis)) return null;
    const r = floor(cote.length / 8); lignes.push(droite(cote.slice(r, cote.length - r)));
  }
  // là où les côtés se croisent est plus juste que les coins, que la main arrondit
  return sansTremblement(ou.map((o, i) => { const d = p[o]; if (!ferme && (i === 0 || i === k - 1)) return d; const x = croisement(lignes[(i + lignes.length - 1) % lignes.length], lignes[i]); return x && dist(x, d) < t * .04 ? x : d; }), t, ferme);
}
function sansTremblement(coins, t, ferme) {
  const r = [...coins];
  for (let i = 0; !ferme && i < r.length - 1 && r.length > 2;) { if (dist(r[i + 1], r[i]) >= t * .06) i++; else if (i === 0) r.splice(1, 1); else if (i === r.length - 2) r.splice(i, 1); else { r[i] = fois(plus(r[i], r[i + 1]), .5); r.splice(i + 1, 1); } }
  const bas = ferme ? 0 : 1;
  for (let i = bas; i < r.length - bas;) { if (r.length <= 3) break; const n = r.length, a = r[(i + n - 1) % n], b = r[(i + 1) % n]; if (abs(angle(moins(r[i], a), moins(b, r[i]))) < 15 * PI / 180) r.splice(i, 1); else i++; }
  return r;
}
/** Là où le sens change beaucoup en peu de place. */
function virages(p, ferme) {
  const n = p.length; if (n <= 2 * COIN) return []; const l = [];
  for (let i = ferme ? 0 : COIN; i < (ferme ? n : n - COIN); i++) { const a = abs(angle(moins(p[i], p[(i + n - COIN) % n]), moins(p[(i + COIN) % n], p[i]))); if (a >= 26 * PI / 180) l.push([i, a]); }
  l.sort((a, b) => b[1] - a[1]); const r = []; for (const [i] of l) if (r.every(o => { const e = abs(i - o); return (ferme ? min(e, n - e) : e) > COIN; })) r.push(i);
  return r.sort((a, b) => a - b);
}
function droit(p) {
  const a = p[0], b = p.at(-1), c = dist(a, b); if (c <= 0 || longueur(p) >= c * 1.15) return false; let loin = 0, g = 0, d = 0;
  for (const q of p) { const s = croix(moins(b, a), moins(q, a)) / (c * c); loin = max(loin, auSegment(q, a, b) / c); g = max(g, s); d = max(d, -s); }
  return loin <= (g > .015 && d > .015 ? .1 : .065); // une ligne qui tremble va des deux côtés, pas une courbe
}
function courbe(p) { const t = etendue(p), q = bezier(p, false); return q && q.ecart < t * .018 ? q : bezier(p, true) ?? q; }
function bezier(p, cube) {
  const a = p[0], b = p.at(-1), total = longueur(p); if (total <= 0) return null; let fait = 0, r = null; const ou = p.map((q, i) => (fait += i ? dist(q, p[i - 1]) : 0) / total), PAS = 96;
  for (let tour = 0; tour < 12; tour++) {
    let a11 = 0, a12 = 0, a22 = 0, b1 = [0, 0], b2 = [0, 0];
    p.forEach((q, i) => { const t = ou[i], s = 1 - t, w1 = cube ? 3 * s * s * t : 2 * s * t, w2 = cube ? 3 * s * t * t : 0, bouts = cube ? plus(fois(a, s ** 3), fois(b, t ** 3)) : plus(fois(a, s * s), fois(b, t * t)), e = moins(q, bouts); a11 += w1 * w1; a12 += w1 * w2; a22 += w2 * w2; b1 = plus(b1, fois(e, w1)); b2 = plus(b2, fois(e, w2)); });
    const det = cube ? a11 * a22 - a12 * a12 : a11; if (abs(det) < 1e-12) return null;
    const c1 = cube ? fois(moins(fois(b1, a22), fois(b2, a12)), 1 / det) : fois(b1, 1 / a11), c2 = cube ? fois(moins(fois(b2, a11), fois(b1, a12)), 1 / det) : [0, 0];
    const c = Array.from({ length: PAS + 1 }, (_, i) => { const t = i / PAS, s = 1 - t; return cube ? plus(plus(fois(a, s ** 3), fois(c1, 3 * s * s * t)), plus(fois(c2, 3 * s * t * t), fois(b, t ** 3))) : plus(plus(fois(a, s * s), fois(c1, 2 * s * t)), fois(b, t * t)); });
    let ecart = 0; p.forEach((q, i) => { let k = 0; for (let j = 1; j <= PAS; j++) if (dist(c[j], q) < dist(c[k], q)) k = j; ou[i] = k / PAS; ecart = max(ecart, dist(c[k], q)); }); r = { points: c, ecart };
  }
  return r;
}

/** La forme agrandie et tournée : ce qui était en `de` suit `a`. */
export function tirer(f, de, a) {
  if (f.genre === 'ligne') { const d = f.contour[0]; return { ...f, contour: [d, auxAxes(d, plus(f.contour[1], moins(a, de)))] }; }
  const u = moins(de, f.ancre), v = moins(a, f.ancre); if (norme(u) < 1e-6 || norme(v) < 1e-6) return f;
  let t = angle(u, v); if (abs(t) < TOUR) t = 0; const [x, y] = vers(t, borne(norme(v) / norme(u), .05, 50));
  return { ...f, contour: f.contour.map(p => { const [dx, dy] = moins(p, f.ancre); return [f.ancre[0] + dx * x - dy * y, f.ancre[1] + dx * y + dy * x]; }) };
}
/** Le contour en points assez serrés pour qu'un trait garde ses coins. */
export function points(f, pas) {
  const c = f.ferme ? [...f.contour, f.contour[0]] : f.contour, r = [c[0]];
  for (let i = 1; i < c.length; i++) for (let j = 1, n = max(1, ceil(dist(c[i], c[i - 1]) / pas)); j <= n; j++) r.push(entre(c[i - 1], c[i], j / n));
  return r;
}
