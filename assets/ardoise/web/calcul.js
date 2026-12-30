// La calculatrice du tableau : « 12 + 5 = » écrit à la main reçoit son résultat. Le serveur lit l'écriture (InkTeX), le calcul se fait ici.
// Elle se tait plutôt que de deviner : une ligne mal comprise n'a pas de résultat. Mêmes règles que l'app (lib/atlas/calc).

// ---------------------------------------------------------------- les unités : [taille, m, kg, s, A, K, mol]
const U = { m: [1, 1], g: [1e-3, 0, 1], s: [1, 0, 0, 1], A: [1, 0, 0, 0, 1], K: [1, 0, 0, 0, 0, 1], mol: [1, 0, 0, 0, 0, 0, 1], V: [1, 2, 1, -3, -1], 'Ω': [1, 2, 1, -3, -2], W: [1, 2, 1, -3], J: [1, 2, 1, -2], N: [1, 1, 1, -2], Pa: [1, -1, 1, -2], C: [1, 0, 0, 1, 1], F: [1, -2, -1, 4, 2], H: [1, 2, 1, -2, -2], Hz: [1, 0, 0, -1], T: [1, 0, 1, -2, -1], L: [1e-3, 3], h: [3600, 0, 0, 1], min: [60, 0, 0, 1] };
const PREFIXES = { p: 1e-12, n: 1e-9, 'µ': 1e-6, u: 1e-6, m: 1e-3, c: 1e-2, d: .1, k: 1e3, M: 1e6, G: 1e9 }, RIEN = [0, 0, 0, 0, 0, 0];
const dimension = u => RIEN.map((_, i) => u[i + 1] ?? 0), pareil = (a, b) => a.every((x, i) => Math.abs(x - b[i]) < 1e-9), fois = (a, b, k = 1) => a.map((x, i) => x + b[i] * k);
const unite = n => Object.hasOwn(U, n) ? { k: U[n][0], d: dimension(U[n]) } : n.length > 1 && PREFIXES[n[0]] && Object.hasOwn(U, n.slice(1)) && !['h', 'min'].includes(n.slice(1)) ? { k: PREFIXES[n[0]] * U[n.slice(1)][0], d: dimension(U[n.slice(1)]) } : null;
const EXPOSANTS = '⁰¹²³⁴⁵⁶⁷⁸⁹';
export function ecrireNombre(v) {
  if (v === 0) return '0'; const t = Math.abs(v);
  if (t >= 1e12 || t < 1e-6) { const [m, e] = v.toExponential(6).split('e'); return `${m.replace(/\.?0+$/, '').replace('.', ',').replace('-', '−')} × 10${+e < 0 ? '⁻' : ''}${[...String(Math.abs(e))].map(c => EXPOSANTS[c]).join('')}`; }
  const s = v.toFixed(Math.max(0, Math.min(10, 12 - (t < 1 ? 1 : t.toFixed(0).length)))); return (s.includes('.') ? s.replace(/\.?0+$/, '') : s).replace('.', ',').replace('-', '−');
}
export function ecrire({ v, d }) {
  if (pareil(d, RIEN)) return ecrireNombre(v);
  for (const n of ['V', 'A', 'Ω', 'W', 'J', 'N', 'Pa', 'C', 'F', 'H', 'Hz', 'T', 'm', 's', 'K', 'mol']) if (pareil(dimension(U[n]), d)) {
    if (n === 'K' || v === 0) return `${ecrireNombre(v)} ${n}`;
    for (const p of n === 's' ? ['', 'm', 'µ', 'n', 'p'] : ['G', 'M', 'k', '', 'm', 'µ', 'n', 'p']) { const k = p ? PREFIXES[p] : 1; if (Math.abs(v) / k >= 1 - 1e-9) return `${ecrireNombre(v / k)} ${p}${n}`; }
    return `${ecrireNombre(v)} ${n}`;
  }
  if (pareil(d, dimension(U.g))) return Math.abs(v) < 1 ? `${ecrireNombre(v * 1000)} g` : `${ecrireNombre(v)} kg`;
  const part = s => ['m', 'kg', 's', 'A', 'K', 'mol'].flatMap((n, i) => d[i] * s > 0 ? [n + (Math.abs(d[i]) === 1 ? '' : [...String(Math.abs(d[i]))].map(c => EXPOSANTS[c] ?? c).join(''))] : []), h = part(1), b = part(-1);
  return `${ecrireNombre(v)} ${h.join('·') || '1'}${b.length ? '/' + (b.length > 1 ? `(${b.join('·')})` : b[0]) : ''}`;
}

// ---------------------------------------------------------------- le calcul, directement depuis le LaTeX du lecteur
const FONCTIONS = { sin: Math.sin, cos: Math.cos, tan: Math.tan, arcsin: Math.asin, arccos: Math.acos, arctan: Math.atan, ln: Math.log, log: Math.log10, exp: Math.exp };
const GRECS = { Omega: 'Ω', mu: 'µ', alpha: 'α', beta: 'β', gamma: 'γ', delta: 'δ', Delta: 'Δ', epsilon: 'ε', varepsilon: 'ε', eta: 'η', theta: 'θ', lambda: 'λ', rho: 'ρ', sigma: 'σ', tau: 'τ', phi: 'φ', varphi: 'φ', omega: 'ω' };
const non = () => { throw new Error('pas un calcul'); };
/** Découpe : nombres, mots (lettres et indices), commandes, signes. */
function morceaux(s) {
  const l = []; let i = 0;
  while (i < s.length) {
    let m; const r = s.slice(i);
    if (/^\s/.test(r)) { i++; continue; }
    if ((m = /^\d+(?:[.,]\d+)?/.exec(r))) { l.push({ n: +m[0].replace(',', '.') }); i += m[0].length; continue; }
    let mot = ''; while ((m = /^([a-zA-Z])|^\\([a-zA-Z]+)/.exec(s.slice(i))) && (m[1] || GRECS[m[2]])) { mot += m[1] ?? GRECS[m[2]]; i += m[0].length; if ((m = /^_(?:\{([\p{L}\d]+)\}|([\p{L}\d]))/u.exec(s.slice(i)))) { mot += '_' + (m[1] ?? m[2]); i += m[0].length; } }
    if (mot) { l.push({ mot }); continue; }
    if ((m = /^\\([a-zA-Z]+|.)/.exec(r))) { l.push({ c: m[1] }); i += m[0].length; continue; }
    l.push({ c: s[i++] });
  }
  return l;
}
function calculer(l, vars) {
  let i = 0, fond = 0, exposant = false; const est = (...c) => l[i] && c.includes(l[i].c), prend = (...c) => est(...c) && !!l[i++], seul = v => ({ v, d: RIEN });
  const fini = x => { if (!Number.isFinite(x.v)) non(); return x; }, puissance = (a, e) => { if (!pareil(e.d, RIEN) || (a.v === 0 && e.v <= 0)) non(); return fini({ v: a.v ** e.v, d: a.d.map(x => x * e.v) }); };
  function groupe() { if (prend('{')) { const x = somme(); if (!prend('}')) non(); return x; } if (l[i]?.n !== undefined && l[i].n > 9) non(); return atome(); }
  function somme() {
    if (++fond > 60) non(); let a = produit();
    while (est('+', '-')) { const s = l[i++].c, b = produit(); if (!pareil(a.d, b.d)) non(); a = { v: s === '+' ? a.v + b.v : a.v - b.v, d: a.d }; }
    fond--; return a;
  }
  function produit() {
    let a = signe();
    for (;;) {
      if (prend('times', 'cdot', 'ast', '*')) { const b = signe(); a = { v: a.v * b.v, d: fois(a.d, b.d) }; }
      else if (prend('/', 'div', ':')) { const b = signe(); if (!b.v) non(); a = { v: a.v / b.v, d: fois(a.d, b.d, -1) }; }
      else if (l[i] && (l[i].mot || est('(', 'lbrack', '[', 'pi', 'sqrt', 'frac') || FONCTIONS[l[i].c])) { if (est('frac') && l[i - 1]?.n !== undefined) non(); const b = signe(); a = { v: a.v * b.v, d: fois(a.d, b.d) }; }
      else if (l[i]?.n !== undefined) non(); // « 3 4 » : un chiffre mal lu
      else return fini(a);
    }
  }
  function signe() {
    if (prend('-')) { const x = signe(); return { v: -x.v, d: x.d }; } if (prend('+')) return signe();
    const x = eleve(); return !exposant && l[i]?.mot && !connu(l[i].mot) && unite(l[i].mot) ? mesure(x) : x;
  }
  const connu = m => Object.hasOwn(vars, m) || [...m].every(c => Object.hasOwn(vars, c));
  function mesure(x) {
    if (!pareil(x.d, RIEN) || l[i - 1].mot) non(); let { v } = x, d = RIEN, s = 1;
    for (;;) {
      const u = unite(l[i].mot); i++; let p = s; if (prend('^')) { const e = groupe(); if (!pareil(e.d, RIEN)) non(); p *= e.v; } v *= u.k ** p; d = fois(d, u.d, p);
      const n = l[i + 1]?.mot; if (est('/', 'cdot', 'times') && n && !connu(n) && unite(n)) { s = l[i++].c === '/' ? -1 : 1; continue; } return { v, d };
    }
  }
  function eleve() {
    let a = atome();
    while (est('^')) {
      i++; if (est('circ') || (est('{') && l[i + 1]?.c === 'circ' && l[i + 2]?.c === '}')) { i += est('circ') ? 1 : 3; a = { v: a.v * Math.PI / 180, d: a.d }; continue; }
      const avant = exposant; exposant = true; const e = groupe(); exposant = avant; a = puissance(a, e);
    }
    if (prend('%')) a = { v: a.v / 100, d: a.d }; return a;
  }
  function atome() {
    const t = l[i++]; if (!t) non();
    if (t.n !== undefined) return seul(t.n);
    if (t.mot) {
      if (Object.hasOwn(vars, t.mot)) return vars[t.mot]; if (t.mot === 'e') return seul(Math.E);
      if ([...t.mot].every(c => Object.hasOwn(vars, c))) return [...t.mot].map(c => vars[c]).reduce((a, b) => ({ v: a.v * b.v, d: fois(a.d, b.d) })); non();
    }
    if (t.c === 'pi') return seul(Math.PI);
    if (t.c === 'frac') { const a = groupe(), b = groupe(); if (!b.v) non(); return { v: a.v / b.v, d: fois(a.d, b.d, -1) }; }
    if (t.c === 'sqrt') { let n = 2; if (prend('[')) { const x = somme(); if (!prend(']')) non(); n = x.v; } const x = groupe(); if (x.v < 0) non(); return puissance(x, seul(1 / n)); }
    if (FONCTIONS[t.c]) { const x = eleve(); if (!pareil(x.d, RIEN)) non(); return fini(seul(FONCTIONS[t.c](x.v))); }
    const f = { '(': ')', '[': ']', lbrack: 'rbrack', '{': '}' }[t.c]; if (!f) non(); const x = somme(); if (!prend(f)) non(); return x;
  }
  const x = somme(); if (i < l.length) non(); return x;
}
/** Les lignes de haut en bas : une ligne peut définir une variable, les suivantes s'en servent. Rend un texte par ligne, ou null. */
export function evaluer(lignes) {
  const vars = {};
  return lignes.map(s => {
    try {
      let p = s.split('=').map(x => x.trim()); const demande = p.length > 1 && !p.at(-1); if (demande) p.pop(); if (demande && p.length > 2) p = [p.at(-1)];
      if (p.length > 2 || !p.length) return null; let nom = null; if (p.length === 2) { const m = morceaux(p[0]); if (m.length !== 1 || !m[0].mot) return null; nom = m[0].mot; delete vars[nom]; }
      const x = calculer(morceaux(p.at(-1)), vars); if (nom) vars[nom] = x; return demande ? ecrire(x) : null;
    } catch { return null; }
  });
}

// ---------------------------------------------------------------- trouver les lignes qui ont un « = »
const barre = b => b.w > 6 && b.h < Math.max(5, b.w * .38);
/** `traits` : [{ id, b: {x, y, w, h} }]. Rend [{ ids, b, h, cle }], de haut en bas. */
export function trouver(traits) {
  const barres = traits.filter(t => barre(t.b)).sort((a, b) => a.b.x - b.b.x), pris = new Set(), lignes = [];
  barres.forEach((a, i) => {
    if (pris.has(a)) return; let mieux = null, ecart = Infinity;
    for (let j = i + 1; j < barres.length && barres[j].b.x < a.b.x + a.b.w; j++) {
      const c = barres[j], [p, g] = [Math.min(a.b.w, c.b.w), Math.max(a.b.w, c.b.w)], e = Math.abs(a.b.y + a.b.h / 2 - c.b.y - c.b.h / 2); if (pris.has(c) || g > p * 2 || Math.min(a.b.x + a.b.w, c.b.x + c.b.w) - c.b.x < p * .6 || e < g * .15 || e > g * 1.1 || e >= ecart) continue; mieux = c; ecart = e;
    }
    if (!mieux) return; const u = (p, q) => { const x = Math.min(p.x, q.x), y = Math.min(p.y, q.y); return { x, y, w: Math.max(p.x + p.w, q.x + q.w) - x, h: Math.max(p.y + p.h, q.y + q.h) - y }; }, egal = u(a.b, mieux.b), axe = egal.y + egal.h / 2;
    const coupe = traits.some(t => t !== a && t !== mieux && t.b.x < egal.x + egal.w * .9 && t.b.x + t.b.w > egal.x + egal.w * .1 && t.b.y < egal.y + egal.h && t.b.y + t.b.h > egal.y); if (coupe) return;
    const rang = new Set([a, mieux]); let b = egal, taille = Math.max(egal.w, egal.h * 1.5);
    for (let encore = true; encore;) {
      encore = false;
      for (const t of traits) {
        if (rang.has(t) || t.b.h > taille * 6 || t.b.w > taille * 12) continue; if (Math.max(b.x - t.b.x - t.b.w, t.b.x - b.x - b.w) > taille * 1.6) continue; const cy = t.b.y + t.b.h / 2, cx = t.b.x + t.b.w / 2;
        if (!(t.b.y < axe + taille * .75 && t.b.y + t.b.h > axe - taille * .75) && ![...rang].some(o => o !== a && o !== mieux && barre(o.b) && cx > o.b.x && cx < o.b.x + o.b.w && Math.abs(cy - o.b.y) < taille * 1.8)) continue;
        rang.add(t); b = u(b, t.b); taille = Math.max(taille, Math.min(t.b.h, taille * 1.5)); encore = true;
      }
    }
    pris.add(a); pris.add(mieux); if (rang.size < 3 || rang.size > 80) return; const hauts = [...rang].filter(t => t.b.h > t.b.w * .6).map(t => t.b.h).sort((x, y) => x - y), ids = [...rang].map(t => t.id).sort();
    if (lignes.some(l => l.ids.some(x => ids.includes(x)))) return; lignes.push({ ids, b, h: hauts[hauts.length >> 1] ?? b.h, cle: ids.join(' ') });
  });
  return lignes.sort((x, y) => x.b.y - y.b.y);
}

// ---------------------------------------------------------------- sur le tableau
/** Un résultat à sa place : { x, y, h, texte }. Le même sur l'écran de l'élève et sur la photo que voit Claude. */
export function poserResultat(couche, p, el) {
  if (!el) { el = document.createElement('div'); el.className = 'resultat-calcul'; couche.append(el); }
  el.textContent = p.texte; Object.assign(el.style, { left: p.x + 'px', top: p.y - p.h * .8 + 'px', fontSize: `calc(${p.h * 1.25}px / var(--gros, 1))`, lineHeight: p.h * 1.6 + 'px' }); return el;
}
/** `traits()` rend l'encre de l'élève, `lire(traits)` le LaTeX ou null, `couche` reçoit les résultats (jamais écrits dans le journal), `publier({ poses, retires })` les dit au serveur, pour que Claude voie la même chose ; rend vrai si c'est arrivé. */
export function creerCalculatrice({ traits, lire, couche, publier = async () => true }) {
  const COFFRE = 'ardoise-calculs'; let lus; try { lus = new Map(JSON.parse(localStorage.getItem(COFFRE) ?? '[]')); } catch { lus = new Map(); }
  let actif = false, attente = 0, tour = 0; const depart = new Set(), poses = new Map();
  let travail = null, voulus = new Map(), envoi = null, rappel = 0; const dits = new Map(); // ce qui est affiché, ce que le serveur en sait
  const dire = () => envoi ??= (async () => {
    for (;;) {
      const v = voulus, neufs = [...v].filter(([c, p]) => dits.get(c) !== p), retires = [...dits.keys()].filter(c => !v.has(c)); if (!neufs.length && !retires.length) return;
      if (!await publier({ poses: neufs.map(([, p]) => JSON.parse(p)), retires })) { clearTimeout(rappel); rappel = setTimeout(dire, 5000); return; }
      for (const c of retires) dits.delete(c); for (const [c, p] of neufs) dits.set(c, p);
    }
  })().finally(() => { envoi = null; });
  function montrer(lignes) {
    const r = evaluer(lignes.map(l => lus.get(l.cle) ?? '')), neufs = new Map();
    lignes.forEach((l, i) => { if (!r[i]) return; const d = v => Math.round(v * 10) / 10, p = { ids: l.ids, x: d(l.b.x + l.b.w + l.h * .4), y: d(l.b.y + l.b.h / 2), h: d(l.h), texte: r[i], latex: lus.get(l.cle) }; poses.set(l.cle, poserResultat(couche, p, poses.get(l.cle))); neufs.set(l.cle, JSON.stringify(p)); });
    for (const [cle, el] of poses) if (!neufs.has(cle)) { el.remove(); poses.delete(cle); }
    voulus = neufs; dire();
  }
  async function passer() {
    const moi = ++tour, tous = traits(), lignes = trouver(tous); montrer(lignes); const parId = new Map(tous.map(t => [t.id, t]));
    for (const l of lignes) {
      if (lus.has(l.cle) || !l.ids.some(id => depart.has(id))) continue; // seulement ce qui vient d'être écrit
      const latex = await lire(l.ids.map(id => parId.get(id).pts.flatMap(q => [q[0], q[1]]))); if (moi !== tour || !actif) return; if (latex === undefined) return; // pas de réseau : au prochain trait
      lus.set(l.cle, latex); while (lus.size > 400) lus.delete(lus.keys().next().value); try { localStorage.setItem(COFFRE, JSON.stringify([...lus])); } catch { /* stockage plein */ } montrer(lignes);
    }
  }
  const revoir = () => { clearTimeout(attente); attente = 0; if (actif) attente = setTimeout(partir, 700); };
  const partir = () => { attente = 0; const t = travail = passer().catch(e => console.error('calcul', e)).finally(() => { if (travail === t) travail = null; }); return t; };
  return { change(ids = []) { if (!actif) return; for (const id of ids) depart.add(id); revoir(); }, activer(oui) { actif = oui; if (oui) revoir(); else { clearTimeout(attente); tour++; for (const el of poses.values()) el.remove(); poses.clear(); voulus = new Map(); dire(); } },
    /** Finit le calcul en cours et le dit au serveur : avant d'envoyer à Claude. Rend null s'il n'y a rien à attendre. */
    finir() { if (attente) { clearTimeout(attente); partir(); } return travail || envoi ? (async () => { await travail; await envoi; })() : null; }, get actif() { return actif; } };
}
