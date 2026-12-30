// La craie de Claude : exécute son code sur le tableau.
//
// Un script s'exécute d'un trait : chaque appel met l'objet en page tout de suite (caché), puis
// range son apparition dans une file. La file se joue devant l'élève à vitesse d'écriture, ou
// d'un coup quand on reconstruit le tableau (rechargement, répétition en coulisse).
import katex from './vendor/katex/katex.mjs';

const NS = 'http://www.w3.org/2000/svg';
const FnAsync = (async () => {}).constructor;
const SOMBRE = matchMedia('(prefers-color-scheme: dark)').matches; // relu à l'ouverture
export const COULEURS = SOMBRE ? { noir: '#e8eaed', rouge: '#ff7a73', bleu: '#5cc3ea', vert: '#5cc47a', orange: '#f5a34d', violet: '#bb8df0', gris: '#9aa1ab', rose: '#f285b8', blanc: '#15171b' }
  : { noir: '#23262b', rouge: '#d1332e', bleu: '#0b7fa8', vert: '#2b8a45', orange: '#dd7a0c', violet: '#8046c4', gris: '#868c94', rose: '#d6478f', blanc: '#fdfdfc' };
/** Le noir et le blanc écrits en CSS dans une leçon s'échangent le soir, sinon l'encre disparaît. */
const INVERSES = SOMBRE ? { '#23262b': COULEURS.noir, '#000': COULEURS.noir, '#000000': COULEURS.noir, black: COULEURS.noir, '#fdfdfc': COULEURS.blanc, '#fff': COULEURS.blanc, '#ffffff': COULEURS.blanc, white: COULEURS.blanc } : {};
const css = c => INVERSES[typeof c === 'string' ? c.toLowerCase() : c] ?? c;
const coul = (c, d = 'noir') => COULEURS[c ?? d] ?? css(c);
const fondDe = c => c && (COULEURS[c] ? `color-mix(in srgb, ${COULEURS[c]} 15%, transparent)` : css(c));
const svg = (nom, attrs = {}) => { const e = document.createElementNS(NS, nom); for (const k in attrs) if (attrs[k] != null) e.setAttribute(k, attrs[k]); return e; };
/** Android peut grossir toutes les lettres d'une page (réglage du téléphone). Sur le tableau chaque chose a sa place : les lettres y gardent leur taille, et c'est le zoom qui sert à lire plus gros. --gros est mesuré au départ par tableau.js. */
export const lettres = v => `calc(${typeof v === 'number' ? v + 'px' : v} / var(--gros, 1))`;
const div = (cls, parent) => { const e = document.createElement('div'); e.className = cls; parent?.append(e); return e; };
const borne = (v, a, b) => Math.max(a, Math.min(b, v));
const doux = k => k < .5 ? 2 * k * k : 1 - (2 - 2 * k) ** 2 / 2;
const f1 = v => Math.round(v * 100) / 100;

function hasard(graine) {
  let h = 2166136261; for (const c of String(graine)) h = Math.imul(h ^ c.charCodeAt(0), 16777619);
  return () => { h = Math.imul(h ^ h >>> 15, 2246822507); h = Math.imul(h ^ h >>> 13, 3266489909); return ((h ^= h >>> 16) >>> 0) / 4294967296; };
}
/** Courbe lisse passant près des points (px). */
function lisse(p) {
  if (p.length < 3) return p.map((q, i) => (i ? 'L' : 'M') + f1(q[0]) + ' ' + f1(q[1])).join('');
  let d = `M${f1(p[0][0])} ${f1(p[0][1])}`;
  for (let i = 0; i < p.length - 1; i++) {
    const a = p[i - 1] ?? p[i], b = p[i], c = p[i + 1], e = p[i + 2] ?? c;
    d += `C${f1(b[0] + (c[0] - a[0]) / 6)} ${f1(b[1] + (c[1] - a[1]) / 6)} ${f1(c[0] - (e[0] - b[0]) / 6)} ${f1(c[1] - (e[1] - b[1]) / 6)} ${f1(c[0])} ${f1(c[1])}`;
  }
  return d;
}
const brise = p => p.map((q, i) => (i ? 'L' : 'M') + f1(q[0]) + ' ' + f1(q[1])).join('');

// ---------------------------------------------------------------- texte et formules

const MACROS = () => ({ '\\part': '\\htmlClass{p-#1}{#2}', '\\R': '\\mathbb{R}', '\\d': '\\mathrm{d}' });
function latex(src, el, bloc) {
  const mauvais = /[\t\f\v\r\x08]/.exec(src);
  if (mauvais) throw new Error('LaTeX abîmé par les échappements JS : écris L`\\frac{a}{b}` (gabarit brut), pas "\\frac{a}{b}"');
  katex.render(src, el, { displayMode: !!bloc, output: 'html', trust: true, strict: false, throwOnError: true, macros: MACROS() });
}
const typo = s => s.replace(/ ([:;?!»%])/g, '\u00a0$1').replace(/« /g, '«\u00a0');

/** Mini-notation : **gras**, ==surligné==, {rouge|texte}, {#nom|partie}, $latex$. */
function composer(src, racine) {
  let colle = false; // deux morceaux sans espace entre eux ne se séparent pas en fin de ligne
  const joint = p => { // rend l'élément où ajouter le morceau suivant
    const d = p.lastChild; if (!colle || !d) { colle = true; return p; }
    if (d.classList?.contains('colle')) return d;
    const c = document.createElement('span'); c.className = 'colle'; d.replaceWith(c); c.append(d); return c;
  };
  (function lire(s, parent) {
    let i = 0, tampon = '';
    const vider = () => {
      for (const m of typo(tampon).split(/([ \n]+)/)) {
        if (!m) continue;
        if (/^[ \n]/.test(m)) { parent.append(m); colle = false; continue; }
        const e = document.createElement('span'); e.className = 'm'; e.textContent = m; joint(parent).append(e);
      }
      tampon = '';
    };
    const entoure = (marque, nom) => {
      const fin = s.indexOf(marque, i + 2); if (fin < 0) return false;
      vider(); const e = document.createElement(nom); joint(parent).append(e); lire(s.slice(i + 2, fin), e); i = fin + 2; return true;
    };
    while (i < s.length) {
      const c = s[i];
      if (c === '\\' && '$*={}'.includes(s[i + 1])) { tampon += s[i + 1]; i += 2; continue; }
      if (c === '$') {
        let fin = i + 1; while (fin < s.length && (s[fin] !== '$' || s[fin - 1] === '\\')) fin++;
        if (fin >= s.length) throw new Error('« $ » non refermé dans : ' + s.slice(i, i + 40));
        vider(); const e = document.createElement('span'); latex(s.slice(i + 1, fin), e); joint(parent).append(e); i = fin + 1; continue;
      }
      if (s.startsWith('**', i) && entoure('**', 'b')) continue;
      if (s.startsWith('==', i) && entoure('==', 'mark')) continue;
      const g = c === '{' && /^\{(#?[\p{L}\w-]+|#[0-9a-f]{3,6})\|/u.exec(s.slice(i, i + 40));
      if (g) {
        let n = 1, fin = i + g[0].length; for (; fin < s.length && n; fin++) n += s[fin] === '{' ? 1 : s[fin] === '}' ? -1 : 0;
        vider(); const e = document.createElement('span');
        if (g[1][0] === '#' && !/^#[0-9a-f]{3,6}$/.test(g[1])) e.className = 'p-' + g[1].slice(1); else e.style.color = coul(g[1]);
        joint(parent).append(e); lire(s.slice(i + g[0].length, fin - 1), e); i = fin; continue;
      }
      tampon += c; i++;
    }
    vider();
  })(src, racine);
}

// ---------------------------------------------------------------- le moteur

export function creerCraie(plateau) {
  const { contenu, encre, coulisse } = plateau;
  // Chaque script pose ses objets dans sa couche. À l'ouverture, elles sont isolées (style.css) : mesurer un texte ne recalcule plus tout le tableau.
  let couche = contenu;
  const objets = new Map(), gestes = new Map(), scripts = new Map(), mem = {};
  const flux = { x: 0, y: 0 }, tailles = {};
  let presse = false, enPause = null;
  // Le passé : ce qui a été joué, par sections (d'une « Suite » à l'autre), pour pouvoir y revenir.
  const passe = [], futur = [], animes = new Map(), auPresent = [];
  let rejeu = false, enAnime = null, courant = null;
  // Les repères : le plan de la séance et ses points. Chaque point a sa ligne ; un grand titre se lit de loin.
  const reperes = []; let rangee = null;
  const visible = h => !!h && !h.retire && h.vu && !!h.affichee;
  /** Le titre d'un repère garde sa vraie taille pour la mise en page, même agrandi dans la vue de loin. */
  const reperer = h => { const el = h.el; el.classList.add('repere'); Object.defineProperty(h, 'boite', { configurable: true, get: () => ({ x: el.offsetLeft, y: el.offsetTop, w: el.offsetWidth, h: el.offsetHeight }) }); return h; };
  /** Une nouvelle ligne : sous tout ce qui existe, alignée sur les autres lignes. */
  function nouvelleLigne() {
    const l = obstacles(); if (!l.length) return [0, 0];
    const r = reperes.find(r => r.x != null && !r.h.retire), x = r ? r.x : Math.min(...l.map(b => b.x));
    return [Math.round(x), Math.round(Math.max(...l.map(b => b.y + b.h)) + 300)];
  }
  /** Les étapes d'un plan : la liste du départ, ses changements (t.plan(…, { suite: true })), et tout point fait en plus. `l` : les repères à compter. */
  function etapes(plan, l) {
    const m = new Map(plan.items.map(i => [i.n, i])), apres = l.filter(r => r.rang > plan.rang);
    for (const s of apres.filter(r => r.type === 'suite')) { for (const n of [...m.keys()]) if (n > s.depuis) m.delete(n); for (const i of s.items) m.set(i.n, i); }
    for (const p of apres.filter(r => r.type === 'point')) if (!m.has(p.n)) m.set(p.n, { n: p.n, titre: p.titre, programme: p.programme, etoile: p.etoile });
    return [...m.values()].sort((a, b) => a.n - b.n);
  }
  /** Où en est la séance : le dernier plan visible, ses points, le point en cours. */
  function situation() {
    const vus = reperes.filter(r => visible(r.h)), plan = vus.findLast(r => r.type === 'plan');
    const points = vus.filter(r => r.type === 'point' && (!plan || r.rang > plan.rang)), c = points.at(-1), items = plan ? etapes(plan, vus) : [];
    const ici = r => { try { return r.boite(); } catch { return null; } };
    return {
      plan: plan && { titre: plan.titre, boite: ici(plan), items: items.map(it => { const p = points.findLast(q => q.n === it.n); return { ...it, etat: c && it.n < c.n ? 'fait' : c && it.n === c.n ? 'encours' : 'avenir', boite: p ? ici(p) : null }; }) },
      courant: c && { n: c.n, titre: c.titre, N: items.at(-1)?.n ?? null, boite: ici(c) },
      aujourdhui: [...new Set(points.flatMap(p => p.programme))],
    };
  }

  const boiteEl = el => { plateau.aJour(); return plateau.versMonde(el.getBoundingClientRect()); };
  const union = bs => { const x = Math.min(...bs.map(b => b.x)), y = Math.min(...bs.map(b => b.y)); return { x, y, w: Math.max(...bs.map(b => b.x + b.w)) - x, h: Math.max(...bs.map(b => b.y + b.h)) - y }; };
  const connu = id => { const o = objets.get(id); if (o?.voile && courant?.tour != null && o.ctx.tour !== courant.tour) throw new Error(`l'élève n'a pas encore vu « ${id} », il est dans la suite de la leçon : appuie-toi sur ce qu'il voit`); return o; };
  /** Une référence : un objet, un id, un rectangle {x,y,w,h}, ou une liste. */
  function boite(ref) {
    if (Array.isArray(ref)) return union(ref.map(boite));
    if (typeof ref === 'string') { const o = connu(ref) ?? plateau.eleveObjet(ref); if (!o) throw new Error(`« ${ref} » n'existe pas sur le tableau`); return o.boite; }
    if (ref?.boite) return ref.boite;
    if (ref && ref.x != null && ref.y != null) return { w: 0, h: 0, ...ref };
    throw new Error('référence inconnue : ' + JSON.stringify(ref));
  }

  /** Animation image par image ; se termine d'un coup si l'élève passe ou si on coupe. */
  const anim = (ctx, ms, fn) => new Promise((ok, ko) => {
    const t0 = performance.now();
    const pas = t => {
      try {
        const k = presse || (ctx.annule && !rejeu) || ms <= 0 ? 1 : borne((t - t0) / ms, 0, 1);
        fn(k); k < 1 ? requestAnimationFrame(pas) : ok();
      } catch (e) { ko(e); }
    };
    requestAnimationFrame(pas);
  });

  // Qui écrit. Une leçon en pause garde sa place : ce que l'élève n'a pas vu ne se perd pas. La réponse à ce qu'il vient d'écrire
  // (un aparté) passe devant, puis « Suite » reprend la leçon là où elle en était.
  const pile = [], attendants = [], fils = new Map(); let rouvre = false;
  const dessus = () => pile.at(-1), personne = () => pile.every(j => j.garde);
  function suspendre(j, tenu) { j.garde = { couche, courant, x: flux.x, y: flux.y, pause: enPause, tenu }; if (enPause) { enPause = null; plateau.pause(false); } }
  function reprendre(j) {
    const g = j.garde; j.garde = null; couche = g.couche; courant = g.courant; flux.x = g.x; flux.y = g.y;
    if (g.tenu) return j.ctx.lacher();
    if (!g.pause || j.ctx.annule) return; enPause = g.pause;
    j.ctx.rejoue >= j.ctx.n ? enPause() : plateau.pause(true); // un autre écran a pu avancer pendant l'aparté
  }
  function servir() {
    const i = attendants.findIndex(a => a.aparte ? personne() || enPause : !pile.length); if (i < 0) return;
    const [a] = attendants.splice(i, 1), sous = dessus(), base = { x: flux.x, y: flux.y }; if (sous && !sous.garde) suspendre(sous);
    const j = { ctx: null, garde: null, base: a.aparte && base }; pile.push(j); presse = false;
    if (a.aparte?.x != null) { flux.x = a.aparte.x; flux.y = a.aparte.y; } a.ok(j);
  }
  const prendre = aparte => new Promise(ok => { attendants.push({ aparte, ok }); servir(); });
  function rendre(j) {
    const haut = dessus() === j; pile.splice(pile.indexOf(j), 1); presse = false; if (!haut) return servir();
    if (j.base) { flux.x = j.base.x; flux.y = j.base.y; }
    if (dessus()?.garde && !(rouvre && dessus().garde.tenu)) reprendre(dessus()); servir();
  }
  /** À l'ouverture, une leçon pas finie attend que tout le reste soit remis avant de reprendre. */
  const tenir = ctx => new Promise(ok => { ctx.lacher = ok; suspendre(ctx.jeton, true); servir(); });

  class Script {
    constructor(entree, { instant = false, rejoue = 0, limite = Infinity, places = {} } = {}) {
      Object.assign(this, { id: entree.id, tour: entree.aparte?.tour, v: entree.v ?? 1, aere: entree.aere, decisions: entree.decisions, prises: [], notes: [], mots: 0, conseils: [], places, np: 0, tailles: entree.tailles ?? tailles[entree.id], mesures: [], instant, rejoue, limite, file: [], n: 0, num: 0, ng: 0, encours: [], attente: [], neufs: [] });
      this.arretP = new Promise(r => this.arreter = r);
    }
    /** Un choix de mise en page fait à la répétition est gardé dans le journal : tout le monde rejoue le même. */
    decider(fn) {
      if (this.enGeste) return fn(); // un geste arrive quand l'élève veut : il ne consomme pas les choix du script
      const v = this.decisions?.[this.prises.length] ?? JSON.parse(JSON.stringify(fn() ?? null)); this.prises.push(v); return v;
    }
    /** L'élève a pu écrire là pendant une pause : on descend sous son encre. Le décalage est gardé, tous les écrans le reprennent. */
    ajuster(x, y, w, h) {
      if (this.enGeste) return y;
      const i = this.np++; if (this.places[i] != null) return y + this.places[i];
      if (coulisse || this.instant || this.n < this.rejoue) return y;
      const encre = plateau.eleveObjets().some(o => o.pts ? o.pts.some(q => q[0] > x - 6 && q[0] < x + w + 6 && q[1] > y - 6 && q[1] < y + h + 6) : touche(x, y, w, h, [o.boite], 2));
      if (!encre) return y;
      const dy = descendre(x, y, w, h) - y; this.places[i] = dy; plateau.decale(this.id, i, dy); return y + dy;
    }
    /** Chaque moteur coupe les lignes à sa façon, et une ligne de plus décale tout sous l'encre de l'élève : on reprend la taille relevée à la répétition. */
    figer(el) {
      if (this.enGeste) return [el.offsetWidth, el.offsetHeight];
      const texte = el.classList.contains('ecrit'), s = el.style, n = el.textContent.length, ref = this.tailles?.[this.mesures.length];
      if (texte) s.width = s.height = s.letterSpacing = '';
      const vu = [el.offsetWidth, el.offsetHeight, n]; this.mesures.push(vu);
      if (!ref || ref[2] !== n || (ref[0] === vu[0] && ref[1] === vu[1])) return vu;
      this.mesures[this.mesures.length - 1] = ref; if (!texte) return ref;
      s.width = ref[0] + 'px'; const base = parseFloat(getComputedStyle(el).letterSpacing) || 0, sens = el.offsetHeight > ref[1] ? -1 : 1;
      for (let i = 1; i <= 24 && (el.offsetHeight - ref[1]) * -sens > 8; i++) s.letterSpacing = base + sens * i * .06 + 'px';
      s.height = ref[1] + 'px'; return ref;
    }
    pendant(fn) { const a = this.enGeste; this.enGeste = true; try { return fn(); } finally { this.enGeste = a; } }
    etape(e) {
      // une fonction rangée dans t.mem par un script fini : ses dessins appartiennent au script qui l'appelle
      if (this.fini && !this.enGeste && courant && courant !== this) return courant.etape(e);
      this.file.push(e); queueMicrotask(() => this.pomper()); }
    async pomper() {
      if (this.pompe) return; this.pompe = true;
      try {
        while (!this.annule) {
          // les étapes en cours peuvent en ajouter (le code reprend après t.suite)
          if (!this.file.length) { if (!this.encours.length) break; await Promise.all(this.encours.splice(0)); await null; continue; }
          if (this.n >= this.limite) { this.arreter('limite'); return; }
          const direct = this.instant || this.n < this.rejoue;
          if (!direct && rouvre && dessus() === this.jeton && !enPause) { await tenir(this); continue; }
          if (!direct && (futur.length || rejeu)) { await new Promise(r => auPresent.push(r)); continue; } // l'élève est revenu en arrière : on l'attend
          const e = this.file.shift(); if (e.suite) this.section = null; else noterEtape(this, e);
          if (!direct) { plateau.avance(this.id, this.n); if (this.rattrape) { this.rattrape = false; presse = false; } }
          this.n++;
          if (direct) { e.direct?.(); marquer(e); await null; continue; }
          if (!e.avec) await Promise.all(this.encours.splice(0));
          if (this.annule) break;
          this.encours.push(Promise.resolve(e.joue()).then(() => marquer(e)));
        }
      } catch (err) { this.erreur = err; this.arreter('erreur'); }
      finally { this.pompe = false; }
      if (this.file.length && !this.annule && !this.erreur) return this.pomper();
      if (!this.file.length) { this.attente.splice(0).forEach(f => f()); if (this.fini) presse = false; }
    }
    async vide() {
      await null;
      while (this.file.length || this.pompe) await Promise.race([new Promise(r => this.attente.push(r)), this.arretP.then(() => { throw this.erreur ?? this; })]);
    }
  }

  // -------------------------------------------------------------- revenir, rejouer

  const capter = (h, s) => { if (enAnime && !enAnime.specs.has(h)) enAnime.specs.set(h, { ...s }); };
  function noterEtape(ctx, e) { e.ctx = ctx; if (!ctx.section) passe.push(ctx.section = { etapes: [] }); ctx.section.etapes.push(e); }
  /** Un objet animé reçoit un petit bouton pour revoir son animation. */
  function marquer(e) {
    if (coulisse || e.fixe) return;
    for (const h of new Set(e.cible ? [e.cible] : [...e.specs?.keys() ?? []].map(o => o.fig ?? o))) {
      if (h.type === 'hud') continue;
      let a = animes.get(h);
      if (!a) {
        const b = document.createElement('button'); b.className = 'rejouer vif'; b.title = 'Revoir l’animation'; b.setAttribute('aria-label', 'Revoir l’animation');
        b.innerHTML = '<svg viewBox="0 0 24 24"><path d="M5 12a7 7 0 1 0 2.2-5.1M5 4.5v4h4"/></svg>';
        b.addEventListener('click', () => { b.blur(); revoir(h); }); contenu.append(b); animes.set(h, a = { b, l: [] });
      }
      if (!a.l.includes(e)) a.l.push(e);
    }
    boutons();
  }
  function boutons() {
    const defait = new Set(futur.flatMap(s => s.etapes));
    for (const [h, a] of animes) {
      a.b.hidden = !h.el?.isConnected || a.l.every(e => defait.has(e)); if (a.b.hidden) continue;
      const b = h.boite, ligne = h.type === 'texte' || h.type === 'formule' ? Math.min(b.h, 56) / 2 : 18; a.b.style.left = b.x - 38 + 'px'; a.b.style.top = b.y + ligne - 15 + 'px';
    }
  }
  const defaire1 = l => { for (const e of [...l].reverse()) e.avant?.(); };
  async function rejouer(l) {
    rejeu = true; presse = false; plateau.change(); const enCours = [];
    try { for (const e of l) { if (!e.avec) await Promise.all(enCours.splice(0)); enCours.push((e.rejoue ?? e.joue)()); } await Promise.all(enCours); }
    finally { rejeu = false; presse = false; boutons(); plateau.change(); if (!futur.length) auPresent.splice(0).forEach(f => f()); }
  }
  const libre = () => !rejeu && (!!enPause || ![...scripts.values()].some(c => c.pompe));
  function revoir(h) {
    if (!libre() && !futur.length || rejeu) return; const defait = new Set(futur.flatMap(s => s.etapes)), l = animes.get(h).l.filter(e => !defait.has(e)); if (!l.length) return;
    defaire1(l); return rejouer(l.flatMap(e => e.avec && e !== l[0] ? [e] : [{ joue: () => anim(e.ctx, 550, () => {}) }, e]));
  }
  /** Efface la dernière section jouée ; avancer() la rejoue avec ses animations. */
  function reculer() {
    if (rejeu || (!futur.length && !libre())) { presse = true; return false; }
    const l = passe.filter(s => !futur.includes(s) && s.etapes.some(e => e.avant)); if (!l.length) return false;
    const s = l.at(-1); defaire1(s.etapes); futur.push(s); boutons();
    const vus = l.at(-2)?.etapes.filter(e => e.objet?.boite.w).map(e => e.objet.boite) ?? []; if (vus.length) plateau.suivre(vus.at(-1));
    return true;
  }
  async function avancer() { if (rejeu) { presse = true; return; } const s = futur.pop(); if (s) await rejouer(s.etapes); }

  // -------------------------------------------------------------- objets

  function inscrire(ctx, o, type, champs) {
    const id = o.id ?? `${ctx.id}.${++ctx.num}`;
    const h = Object.assign(Object.create(PROTO, { boite: { get: champs.lireBoite, configurable: true } }), { id, type, ctx, vu: false, solide: true }, champs);
    delete h.lireBoite;
    if (objets.has(id) && !objets.get(id).retire) throw new Error(`l'id « ${id} » est déjà pris`);
    objets.set(id, h); ctx.neufs.push(h);
    const montrer = (ov = {}) => ctx.etape({
      avec: ov.avec ?? o.avec, objet: h, avant: () => h.cacher(),
      direct: () => { h.vu = true; h.pas = ctx.n - 1; h.apparait(true); },
      joue: async () => { h.vu = true; if (o.suivre !== false) plateau.suivre(h.boite); await h.apparait(false, ov.duree ?? o.duree); if (o.pause !== 0) await anim(ctx, o.pause ?? 90, () => {}); },
    });
    h.montre = ov => { montrer(ov); return h; };
    if (!o.plusTard) montrer();
    return h;
  }
  const PROTO = {
    cacher() { this.el?.classList.add('cache'); },
    /** Une partie nommée : \part{nom}{…} dans une formule, {#nom|…} dans un texte. */
    part(nom) {
      const els = [...(this.version ?? this.el).querySelectorAll('.p-' + CSS.escape(nom))];
      if (!els.length) throw new Error(`pas de partie « ${nom} » dans ${this.id}`);
      return { id: this.id + '#' + nom, get boite() { return union(els.map(boiteEl)); } };
    },
    efface(o = {}) {
      let parent, suivant; const h = this, fin = () => { parent = h.el?.parentNode; suivant = h.el?.nextSibling; h.retire = true; h.finale = h.boite; Object.defineProperty(h, 'boite', { value: h.finale }); h.arrete?.(); h.el?.remove(); };
      h.ctx.etape({ avec: o.avec, avant: () => { if (h.el && parent) { parent.insertBefore(h.el, suivant?.parentNode === parent ? suivant : null); h.el.style.opacity = ''; } }, direct: fin, joue: async () => { await anim(h.ctx, o.duree ?? 220, k => { if (h.el) h.el.style.opacity = 1 - k; }); fin(); } });
      return h;
    },
    /** Glisse l'objet vers une nouvelle place. */
    bouge(o, ms = 600) {
      const h = this, avant = { x: parseFloat(h.el.style.left), y: parseFloat(h.el.style.top) };
      if (Number.isNaN(avant.x)) throw new Error('bouge() : seulement les textes, formules, figures et html ; pour une forme, utilise maj()');
      const b = h.boite, a = placer(o, b.w, b.h, false, h.ctx), aller = k => { h.el.style.left = avant.x + (a.x - avant.x) * k + 'px'; h.el.style.top = avant.y + (a.y - avant.y) * k + 'px'; };
      h.ctx.etape({ avec: o.avec, cible: h, avant: () => aller(0), direct: () => aller(1), joue: () => anim(h.ctx, ms, k => aller(doux(k))) });
      return h;
    },
  };

  /** Tout ce qui occupe le tableau : mes objets, les places réservées, l'encre de l'élève. */
  const obstacles = () => [...objets.values()].filter(h => !h.retire && !h.fig && h.type !== 'hud').map(h => h.boite).concat([...plateau.eleveObjets(), ...plateau.resultats?.() ?? []].map(o => o.boite)).filter(b => b.w && b.h);
  const touche = (x, y, w, h, l, m) => l.find(b => x < b.x + b.w + m && x + w > b.x - m && y < b.y + b.h + m && y + h > b.y - m);
  function descendre(x, y, w, h) { const l = obstacles(); for (let i = 0; i < 200; i++) { const b = touche(x, y, w, h, l, 6); if (!b) return Math.round(y); y = b.y + b.h + 24; } return y; }
  /** La place libre la plus proche de b, de préférence à droite ou en dessous. */
  function trouver(w, h, b, m = 14) {
    const l = obstacles(); let mieux = null;
    const essaie = (x, y, bonus = 0) => {
      const dx = Math.max(0, x - b.x - b.w, b.x - x - w), dy = Math.max(0, y - b.y - b.h, b.y - y - h);
      const c = Math.hypot(dx, dy) + (x + w <= b.x ? 60 : 0) + (y + h <= b.y ? 40 : 0) + Math.abs(x - b.x) * .02 + Math.abs(y - b.y) * .02 - bonus;
      if ((!mieux || c < mieux.c) && !touche(x, y, w, h, l, m)) mieux = { c, x: Math.round(x), y: Math.round(y) };
    };
    essaie(b.x + b.w + 28, b.y, 25); essaie(b.x + b.w + 28, b.y + b.h / 2 - h / 2, 25); essaie(b.x, b.y + b.h + 20, 25); essaie(b.x, b.y - h - 20); essaie(b.x - w - 28, b.y);
    for (let r = 20; r < 4000 && !(mieux && mieux.c < r - 80); r += r < 400 ? 30 : 90)
      for (const y of [b.y - h - r, b.y + b.h + r]) for (let x = b.x - w - r; x <= b.x + b.w + r; x += 40) essaie(x, y);
      // les deux côtés
    if (!mieux || mieux.c > 40) for (let r = 28; r < 4000 && !(mieux && mieux.c < r - 80); r += r < 400 ? 30 : 90) for (const x of [b.x - w - r, b.x + b.w + r]) for (let y = b.y - h; y <= b.y + b.h; y += 30) essaie(x, y);
    return mieux ? [mieux.x, mieux.y] : [b.x, b.y + b.h + 4000];
  }
  function placer(o, w, h, avancer = true, ctx = null) {
    const e = o.ecart ?? 24; let x, y, cote = false, auto = false;
    const [ox, oy] = o.en ?? [o.x, o.y].map(v => typeof v === 'number' ? v : undefined); // dans une figure, x et y sont ses domaines
    const cale = (b, axe) => o.align === 'centre' ? (axe === 'x' ? b.x + (b.w - w) / 2 : b.y + (b.h - h) / 2) : o.align === 'fin' ? (axe === 'x' ? b.x + b.w - w : b.y + b.h - h) : b[axe];
    if (o.pres != null) { const b = boite(o.pres); const f = () => { const p = trouver(w, h, b); return [p[0] - b.x, p[1] - b.y]; }, p = ctx ? ctx.decider(f) : f(); x = b.x + p[0]; y = b.y + p[1]; cote = !!o.garde; }
    else if (o.sous != null) { const b = boite(o.sous); x = cale(b, 'x'); y = b.y + b.h + e; }
    else if (o.dessus != null) { const b = boite(o.dessus); x = cale(b, 'x'); y = b.y - h - e; }
    else if (o.droite != null) { const b = boite(o.droite); x = b.x + b.w + (o.ecart ?? 40); y = cale(b, 'y'); cote = true; }
    else if (o.gauche != null) { const b = boite(o.gauche); x = b.x - w - (o.ecart ?? 40); y = cale(b, 'y'); cote = true; }
    else { x = ox ?? flux.x + (o.retrait ?? 0); y = oy ?? flux.y + (o.ecart ?? 0); auto = ox == null && oy == null; }
    x += o.dx ?? 0; y += o.dy ?? 0;
    if (auto && avancer && ctx?.v >= 2) y += ctx.decider(() => descendre(x, y, w, h) - y); // la suite de l'écriture évite ce qui est déjà là
    if (avancer && ctx?.v >= 2) y = ctx.ajuster(x, y, w, h);
    if (avancer) {
      if (o.pres != null && !o.garde) return { x, y }; // une remarque ne déplace pas le fil de l'écriture
      if (cote) flux.y = Math.max(flux.y, y + h + 24);
      else { flux.x = x - (o.sous == null && ox == null ? o.retrait ?? 0 : 0); flux.y = y + h + 24; }
    }
    return { x, y };
  }
  function poser(el, o, ctx) {
    const [w, h] = ctx.figer(el), p = placer(o, w, h, true, ctx);
    el.style.left = p.x + 'px'; el.style.top = p.y + 'px';
  }

  // -------------------------------------------------------------- écrire

  async function tracer(ctx, version, taille, duree, lent) {
    const morceaux = [...version.querySelectorAll('.m, .katex-base')].map(el => ({ el, w: el.offsetWidth || 4 }));
    const total = morceaux.reduce((s, m) => s + m.w, 0) || 1;
    const ms = duree ?? Math.min(total / (taille * 24) * 1000 * (lent ? 1.7 : 1), 9000);
    const marques = [...version.querySelectorAll('mark')]; marques.forEach(m => m.style.backgroundSize = '0% 62%');
    morceaux.forEach(m => m.el.style.clipPath = 'inset(0 100% 0 0)');
    version.classList.remove('cache');
    let i = 0, avant = 0;
    await anim(ctx, ms, k => {
      const d = k * total;
      while (i < morceaux.length && d >= avant + morceaux[i].w) {
        const el = morceaux[i].el; el.style.clipPath = '';
        const m = el.closest('mark'); if (m && !m.contains(morceaux[i + 1]?.el ?? null)) surligner(ctx, m);
        avant += morceaux[i++].w;
      }
      if (i < morceaux.length) {
        const p = (d - avant) / morceaux[i].w, el = morceaux[i].el;
        el.style.clipPath = `inset(-60% ${110 - p * 120}% -60% -10%)`;
        const b = boiteEl(el); plateau.plume(b.x + b.w * p, b.y + b.h * (.62 + .16 * Math.sin(d / taille * 9)), version.style.color);
      }
    });
    morceaux.forEach(m => m.el.style.clipPath = ''); marques.forEach(m => { if (!m.enCours) m.style.backgroundSize = ''; });
  }
  function surligner(ctx, m) { m.enCours = true; anim(ctx, 320, k => m.style.backgroundSize = `${doux(k) * 100}% 62%`).then(() => { m.style.backgroundSize = ''; }); }

  function compter(ctx, src) {
    const n = src.replace(/\$[^$]*\$/g, ' x ').split(/\s+/).filter(m => /\p{L}/u.test(m)).length; ctx.mots += n;
    if (n > 34) ctx.conseils.push(`un texte de ${n} mots d'un seul bloc : coupe-le (« ${src.slice(0, 30)}… »)`);
    if (ctx.mots > 85 && !ctx.trop) { ctx.trop = true; ctx.conseils.push(`plus de ${ctx.mots} mots sans pause : mets « await t.suite() » entre deux idées`); }
  }
  function bloc(ctx, src, o, maths) {
    const taille = o.taille ?? (maths ? 27 : 26), el = div('o ecrit' + (maths ? ' maths' : ''), couche);
    el.style.fontSize = lettres(taille); if (o.gras) el.style.fontWeight = 700; if (o.align2 ?? o.texteAlign) el.style.textAlign = o.align2 ?? o.texteAlign;
    if (ctx.aere) el.classList.add('aere');
    if (!maths) { el.style.maxWidth = (o.largeur ?? (ctx.aere ? 600 : 640)) + 'px'; compter(ctx, src); }
    const version = s => { const v = div('cache', el); v.style.color = coul(o.couleur); maths ? latex(s, v, true) : composer(s, v); return v; };
    try { version(src); } catch (e) { el.remove(); throw e; }
    poser(el, o, ctx);
    const h = inscrire(ctx, o, maths ? 'formule' : 'texte', {
      el, version: el.firstChild, apercu: src.replace(/\s+/g, ' ').slice(0, 60), lireBoite: () => boiteEl(el),
      apparait: (direct, duree) => { const v = h.affichee = el.children[0]; if (direct) v.classList.remove('cache'); else return tracer(ctx, v, taille, duree, maths); },
    });
    h.cacher = () => { for (const v of el.children) v.classList.add('cache'); h.affichee = null; };
    /** Remplace le contenu ; les parties de même nom glissent de leur ancienne place à la nouvelle. */
    h.devient = (s, ov = {}) => {
      let ancien; const v = version(s); ctx.figer(el); h.version = v; h.apercu = s.slice(0, 60);
      const echanger = () => { const a = ancien = h.affichee; a?.classList.add('cache'); v.classList.remove('cache'); h.affichee = v; return a; };
      ctx.etape({ avec: ov.avec, cible: h, avant: () => { v.classList.add('cache'); ancien?.classList.remove('cache'); h.affichee = ancien; }, direct: echanger, joue: async () => {
        plateau.suivre(h.boite);
        const noms = new Set([...v.querySelectorAll('[class*="p-"]')].flatMap(e => [...e.classList].filter(c => c.startsWith('p-'))));
        const avant = new Map([...noms].map(c => [c, h.affichee?.querySelector('.' + CSS.escape(c))]).filter(([, e]) => e).map(([c, e]) => [c, boiteEl(e)]));
        echanger();
        const vols = [...avant].map(([c, a]) => { const e = v.querySelector('.' + CSS.escape(c)), b = boiteEl(e); e.style.position = 'relative'; return { e, dx: a.x - b.x, dy: a.y - b.y }; });
        const autres = [...v.querySelectorAll(maths || v.querySelector('.katex') ? '.mord,.mbin,.mrel,.mopen,.mclose,.mop,.mpunct,.m,.frac-line' : '.m')].filter(e => !vols.some(({ e: p }) => p.contains(e) || e.contains(p)));
        await anim(ctx, ov.duree ?? 900, k => {
          const d = doux(k); vols.forEach(({ e, dx, dy }) => { e.style.left = dx * (1 - d) + 'px'; e.style.top = dy * (1 - d) + 'px'; });
          autres.forEach(e => e.style.opacity = borne(k * 2 - 1, 0, 1));
        });
        vols.forEach(({ e }) => e.style.left = e.style.top = ''); autres.forEach(e => e.style.opacity = '');
      } });
      return h;
    };
    return h;
  }

  // -------------------------------------------------------------- dessiner

  /** Les méthodes de dessin, communes au tableau (pixels) et aux figures (leurs propres unités). */
  function surface(ctx, S) {
    const pt = ([x, y]) => [S.X(x), S.Y(y)];
    const vecteurs = {
      ligne: s => ({ d: brise([pt([s.x1, s.y1]), pt([s.x2, s.y2])]) }),
      fleche: s => {
        const [a, b] = [pt([s.x1, s.y1]), pt([s.x2, s.y2])], dx = b[0] - a[0], dy = b[1] - a[1], L = Math.hypot(dx, dy);
        if (L < .5) return { d: '' };
        const c = [(a[0] + b[0]) / 2 + dy * (s.courbure ?? 0), (a[1] + b[1]) / 2 - dx * (s.courbure ?? 0)];
        const pointe = (p, de) => { const an = Math.atan2(p[1] - de[1], p[0] - de[0]), t = Math.min(s.pointe ?? 9 + (s.epais ?? 3) * 1.6, L * .6); return `M${f1(p[0] - t * Math.cos(an - .45))} ${f1(p[1] - t * Math.sin(an - .45))}L${f1(p[0])} ${f1(p[1])}L${f1(p[0] - t * Math.cos(an + .45))} ${f1(p[1] - t * Math.sin(an + .45))}`; };
        return { d: `M${f1(a[0])} ${f1(a[1])}Q${f1(c[0])} ${f1(c[1])} ${f1(b[0])} ${f1(b[1])}`, tete: pointe(b, s.courbure ? c : a) + (s.double ? pointe(a, s.courbure ? c : b) : '') };
      },
      cercle: s => { const [x, y] = pt([s.x, s.y]), r = Math.max(0, s.r * S.E), ry = s.ry != null ? s.ry * S.E : r; return { d: `M${f1(x + r)} ${f1(y)}A${f1(r)} ${f1(ry)} 0 1 0 ${f1(x - r)} ${f1(y)}A${f1(r)} ${f1(ry)} 0 1 0 ${f1(x + r)} ${f1(y)}Z` }; },
      arc: s => { const [x, y] = pt([s.x, s.y]), r = s.r * S.E, n = Math.max(2, Math.ceil(Math.abs(s.a2 - s.a1) / 5)); return { d: brise(Array.from({ length: n + 1 }, (_, i) => { const a = (s.a1 + (s.a2 - s.a1) * i / n) * Math.PI / 180; return [x + r * Math.cos(a), y - r * Math.sin(a)]; })) }; },
      rect: s => { const [x1, y1] = pt([s.x, s.y]), [x2, y2] = pt([s.x + s.w, s.y + s.h]), x = Math.min(x1, x2), y = Math.min(y1, y2), w = Math.abs(x2 - x1), h = Math.abs(y2 - y1), r = Math.min(s.arrondi ?? 0, w / 2, h / 2); return { d: `M${f1(x + r)} ${f1(y)}h${f1(w - 2 * r)}q${r} 0 ${r} ${r}v${f1(h - 2 * r)}q0 ${r} ${-r} ${r}h${f1(2 * r - w)}q${-r} 0 ${-r} ${-r}v${f1(2 * r - h)}q0 ${-r} ${r} ${-r}Z` }; },
      chemin: s => ({ d: typeof s.pts === 'string' ? s.pts : (s.lisse ? lisse : brise)(s.pts.map(pt)) + (s.ferme ? 'Z' : '') }),
      courbe: s => {
        const n = s.n ?? 300, bouts = [[]], [bas, haut] = [Math.min(S.Y(S.y0), S.Y(S.y1)), Math.max(S.Y(S.y0), S.Y(S.y1))];
        for (let i = 0; i <= n; i++) {
          const u = s.a + (s.b - s.a) * i / n, r = s.f(u), p = Array.isArray(r) ? pt(r) : pt([u, r]);
          if (!Number.isFinite(p[0]) || !Number.isFinite(p[1]) || p[1] < bas - 2 || p[1] > haut + 2) { if (bouts.at(-1).length) bouts.push([]); } else bouts.at(-1).push(p);
        }
        let d = bouts.filter(b => b.length > 1).map(brise).join('');
        if (s.aire != null && bouts[0].length > 1) { const b = bouts[0], y = S.Y(s.aire === true ? 0 : s.aire); return { d, fond: brise([[b[0][0], y], ...b, [b.at(-1)[0], y]]) + 'Z' }; }
        return { d };
      },
    };
    function forme(type, s) {
      const id = s.id; const g = svg('g', { class: 'cache' }), pf = svg('path', { stroke: 'none' }), p = svg('path', { fill: 'none', 'stroke-linecap': 'round', 'stroke-linejoin': 'round' }), t = svg('path', { fill: 'none', 'stroke-linecap': 'round', 'stroke-linejoin': 'round' });
      g.append(pf, p, t); S.svg.append(g);
      const rendre = () => {
        const v = vecteurs[type](s), c = coul(s.couleur), e = s.epais ?? 3;
        p.setAttribute('d', v.d); t.setAttribute('d', v.tete ?? ''); pf.setAttribute('d', v.fond ?? v.d);
        for (const q of [p, t]) { q.setAttribute('stroke', s.contour === false ? 'none' : c); q.setAttribute('stroke-width', e); }
        s.tirets ? p.setAttribute('stroke-dasharray', s.tirets === true ? `${e * 2.6} ${e * 2.8}` : s.tirets) : p.removeAttribute('stroke-dasharray');
        pf.setAttribute('fill', fondDe(s.fond) ?? (v.fond ? fondDe(s.couleur ?? 'noir') : 'none')); pf.style.fill = pf.getAttribute('fill');
        if (s.opacite != null) g.setAttribute('opacity', s.opacite);
      };
      rendre();
      const h = inscrire(ctx, { ...s, id }, type, {
        el: g, spec: s, solide: false, fig: S.fig, apercu: '', lireBoite: () => boiteEl(g),
        apparait: async (direct, duree) => {
          g.classList.remove('cache'); if (direct) return;
          const trace = !s.tirets && s.contour !== false && p.getAttribute('d');
          if (!trace) { await anim(ctx, duree ?? 260, k => g.style.opacity = k); g.style.opacity = ''; return; }
          const L = p.getTotalLength(), [ox, oy] = S.origine(), ms = duree ?? borne(L * 1.25, 160, 1500);
          p.setAttribute('pathLength', 1); p.setAttribute('stroke-dasharray', '1 1'); t.style.opacity = pf.style.opacity = 0;
          await anim(ctx, ms, k => { const d = type === 'courbe' ? k : doux(k); p.setAttribute('stroke-dashoffset', 1 - d); const q = p.getPointAtLength(L * d); plateau.plume(q.x + ox, q.y + oy, coul(s.couleur)); });
          p.removeAttribute('pathLength'); p.removeAttribute('stroke-dashoffset'); t.style.opacity = ''; rendre();
          if (pf.getAttribute('fill') !== 'none') await anim(ctx, 180, k => pf.style.opacity = k);
          pf.style.opacity = '';
        },
      });
      /** Change la forme tout de suite : à appeler depuis t.anime, t.boucle ou un geste. */
      h.maj = n => { capter(h, s); Object.assign(s, n); rendre(); return h; };
      return h;
    }
    const api = {
      ligne: (x1, y1, x2, y2, o = {}) => forme('ligne', { ...o, x1, y1, x2, y2 }),
      fleche: (x1, y1, x2, y2, o = {}) => forme('fleche', { ...o, x1, y1, x2, y2 }),
      cercle: (x, y, r, o = {}) => forme('cercle', { ...o, x, y, r }),
      arc: (x, y, r, a1, a2, o = {}) => forme('arc', { ...o, x, y, r, a1, a2 }),
      rect: (x, y, w, h, o = {}) => forme('rect', { ...o, x, y, w, h }),
      chemin: (pts, o = {}) => forme('chemin', { ...o, pts }),
      courbe: (f, a, b, o = {}) => forme('courbe', { ...o, f, a: a ?? S.x0, b: b ?? S.x1 }),
      /** Un point (r en pixels). .glisse(fn) le rend déplaçable par l'élève. */
      point(x, y, o = {}) {
        const h = forme('cercle', { fond: coul(o.couleur), epais: 1, duree: 140, ...o, x, y, r: (o.r ?? 6) / S.E });
        h.glisse = (fn, { contraint = (a, b) => [a, b] } = {}) => {
          const prise = svg('circle', { r: 24, fill: 'transparent', class: 'poignee' }), cle = `${ctx.id}/${ctx.ng++}`;
          const suivre = () => { prise.setAttribute('cx', S.X(h.spec.x)); prise.setAttribute('cy', S.Y(h.spec.y)); };
          const aller = (a, b) => { const [u, v] = contraint(a, b); h.maj({ x: u, y: v }); suivre(); if (fn) ctx.pendant(() => fn(u, v)); };
          const maj = h.maj; h.maj = n => { maj(n); suivre(); return h; };
          h.el.append(prise); suivre();
          prise.addEventListener('pointerdown', e => {
            e.stopPropagation(); prise.setPointerCapture(e.pointerId);
            const bouge = ev => { const m = plateau.versMondePt(ev.clientX, ev.clientY), [ox, oy] = S.origine(); try { aller(S.iX(m.x - ox), S.iY(m.y - oy)); } catch (err) { plateau.erreur(ctx.id, err); } };
            const fin = () => { prise.removeEventListener('pointermove', bouge); prise.removeEventListener('pointerup', fin); prise.removeEventListener('pointercancel', fin); plateau.noter({ t: 'geste', cle, v: [h.spec.x, h.spec.y] }); };
            prise.addEventListener('pointermove', bouge); prise.addEventListener('pointerup', fin); prise.addEventListener('pointercancel', fin);
          });
          gestes.set(cle, { ctx, rejouer: v => aller(v[0], v[1]) });
          return h;
        };
        return h;
      },
      /** Une étiquette posée en (x, y). ancre : 'c' (défaut), ou 'h','b','g','d' et combinaisons = où elle va par rapport au point. */
      texte(txt, x, y, o = {}) {
        const el = div('lab ecrit cache' + (S.fig ? '' : ' o'), S.labs), s = { ...o, x, y, txt };
        const rendre = () => {
          el.style.fontSize = lettres(s.taille ?? 21); el.style.color = coul(s.couleur); el.style.fontWeight = s.gras ? 700 : '';
          if (s.fond) { el.style.background = s.fond === true ? COULEURS.blanc : css(s.fond); el.style.padding = '1px 5px'; }
          if (el.dataset.txt !== s.txt) { el.replaceChildren(); composer(String(s.txt), el); el.dataset.txt = s.txt; el.style.display = 'block'; }
          const a = s.ancre ?? 'c', e = s.ecart ?? 9, w = el.offsetWidth, h = el.offsetHeight;
          el.style.left = S.X(s.x) + (a.includes('g') ? -w - e : a.includes('d') ? e : -w / 2) + 'px';
          el.style.top = S.Y(s.y) + (a.includes('h') ? -h - e : a.includes('b') ? e : -h / 2) + 'px';
        };
        rendre();
        const h = inscrire(ctx, o, 'étiquette', { el, spec: s, fig: S.fig, apercu: String(txt).slice(0, 40), lireBoite: () => boiteEl(el),
          apparait: (direct, duree) => { if (direct) return el.classList.remove('cache'); return tracer(ctx, el, s.taille ?? 21, duree); } });
        h.maj = n => { capter(h, s); Object.assign(s, n); rendre(); return h; };
        return h;
      },
    };
    return api;
  }

  const monde = { svg: encre, get labs() { return couche; }, X: v => v, Y: v => v, iX: v => v, iY: v => v, E: 1, origine: () => [0, 0], x0: 0, x1: 600, y0: -1e9, y1: 1e9 };

  function figure(ctx, o = {}) {
    const w = o.w ?? 560, h = o.h ?? 340, el = div('o figure', couche), dessin = svg('svg', { width: w, height: h });
    el.style.width = w + 'px'; el.style.height = h + 'px'; el.append(dessin);
    poser(el, o, ctx);
    const S = { svg: dessin, labs: el, origine: () => [parseFloat(el.style.left), parseFloat(el.style.top)] };
    if (o.x || o.y) {
      let [x0, x1] = o.x ?? [0, 1], [y0, y1] = o.y ?? [0, 1];
      // avec des axes, on garde la place des nombres quand l'axe est au bord
      const nb = o.axes && o.axes.nombres !== false, pg = nb && -x0 / (x1 - x0) * w < 44 ? 46 : 0, pb = nb && -y0 / (y1 - y0) * h < 28 ? 30 : 0, pd = o.axes ? 8 : 0, W = w - pg - pd, H = h - pb - pd;
      if (o.ortho) { const e = Math.min(W / (x1 - x0), H / (y1 - y0)), cx = (x0 + x1) / 2, cy = (y0 + y1) / 2; [x0, x1, y0, y1] = [cx - W / e / 2, cx + W / e / 2, cy - H / e / 2, cy + H / e / 2]; }
      const ex = W / (x1 - x0), ey = H / (y1 - y0), bas = h - pb;
      Object.assign(S, { x0, x1, y0, y1, E: ex, X: v => pg + (v - x0) * ex, Y: v => bas - (v - y0) * ey, iX: v => (v - pg) / ex + x0, iY: v => (bas - v) / ey + y0 });
    } else Object.assign(S, { x0: 0, x1: w, y0: 0, y1: h, E: 1, X: v => v, Y: v => v, iX: v => v, iY: v => v });
    const F = inscrire(ctx, { ...o, plusTard: true }, 'figure', { el, apercu: o.titre ?? '', lireBoite: () => boiteEl(el), apparait: () => {} });
    F.vu = true; S.fig = F; Object.assign(F, surface(ctx, S), { X: S.X, Y: S.Y, iX: S.iX, iY: S.iY, domaine: S });
    /** Point (x, y) de la figure en coordonnées du tableau, pour t.fleche, t.relie… */
    F.versTableau = (x, y) => { const [a, b] = S.origine(); return { x: a + S.X(x), y: b + S.Y(y) }; };
    if (o.axes) axes(F, S, o.axes === true ? {} : o.axes);
    return F;
  }
  const pasRond = v => { const p = 10 ** Math.floor(Math.log10(v)), m = v / p; return (m < 1.5 ? 1 : m < 3.5 ? 2 : m < 7.5 ? 5 : 10) * p; };
  function axes(F, S, a) {
    const c = a.couleur ?? 'gris', y = borne(0, S.y0, S.y1), x = borne(0, S.x0, S.x1), st = { couleur: c, epais: 2, pointe: 11, duree: 320 };
    F.fleche(S.x0, y, S.x1, y, st); F.fleche(x, S.y0, x, S.y1, { ...st, avec: true });
    if (a.nomX) F.texte(a.nomX, S.x1, y, { ancre: 'hg', ecart: 5, couleur: c, taille: 20, avec: true, pause: 0 });
    if (a.nomY) F.texte(a.nomY, x, S.y1, { ancre: 'bd', ecart: 8, couleur: c, taille: 20, avec: true, pause: 0 });
    if (a.nombres === false) return;
    const ecrit = (v, pas) => String(+v.toFixed(Math.max(0, -Math.floor(Math.log10(pas))) + 1)).replace('.', ',').replace('-', '−');
    const largeur = S.X(S.x1) - S.X(S.x0), hauteur = Math.abs(S.Y(S.y1) - S.Y(S.y0));
    const pasX = a.pasX ?? pasRond((S.x1 - S.x0) / (largeur / 80)), pasY = a.pasY ?? pasRond((S.y1 - S.y0) / (hauteur / 60));
    const tick = { couleur: c, epais: 1.6, avec: true, duree: 100, pause: 0 }, num = { couleur: c, taille: 15, avec: true, duree: 160, pause: 0, ecart: 7 };
    for (let k = Math.ceil(S.x0 / pasX + .15); k * pasX < S.x1 - pasX * .3; k++) if (k) { const v = k * pasX, dy = 4 / Math.abs(S.Y(1) - S.Y(0)); F.ligne(v, y - dy, v, y + dy, tick); F.texte(a.etiquetteX ? a.etiquetteX(v) : ecrit(v, pasX), v, y, { ...num, ancre: 'b' }); }
    for (let k = Math.ceil(S.y0 / pasY + .15); k * pasY < S.y1 - pasY * .3; k++) if (k) { const v = k * pasY, dx = 4 / S.E; F.ligne(x - dx, v, x + dx, v, tick); F.texte(a.etiquetteY ? a.etiquetteY(v) : ecrit(v, pasY), x, v, { ...num, ancre: 'g' }); }
  }

  // -------------------------------------------------------------- l'API donnée au code

  function api(ctx, entree) {
    /** Rondeur du trait : aussi rond que possible, mais sans jamais mordre les coins de ce qu'on entoure. */
    const rond = (b, rx, ry) => { let n = rx > ry * 2.2 || ry > rx * 2.2 ? 3.4 : 2.3; if (ctx.v >= 2) while (n < 9 && (b.w / 2 / rx) ** n + (b.h / 2 / ry) ** n > .97) n += .3; return n; };
    const dessin = surface(ctx, monde);
    const fondu = (el, ms) => anim(ctx, ms ?? 260, k => el.style.opacity = k).then(() => { el.style.opacity = ''; });
    /** Les points du programme d'examen (donnés à la répétition, gardés ensuite avec la leçon). */
    const infoProg = l => {
      if (l == null) return null;
      if (!entree.prog) throw new Error('programme : aucun programme d’examen lié à cette séance (ardoise programme <matière>)');
      return [l].flat().map(n => { const i = entree.prog.find(p => p.n === +n); if (!i) throw new Error(`programme : pas de point n°${n} (voir ardoise programme)`); return i; });
    };
    const idLibre = id => { let i = id, k = 1; while (objets.has(i) && !objets.get(i).retire) i = `${id}-${++k}`; return i; };
    /** Le plan change en route : ces points remplacent ceux qui ne sont pas commencés. Les points déjà vus ne bougent pas. */
    function suitePlan(points, o) {
      const plan = reperes.findLast(r => r.type === 'plan'); if (!plan) throw new Error('t.plan([…], { suite: true }) : il n’y a pas encore de plan ; enlève « suite »');
      const faits = reperes.filter(r => r.type === 'point' && r.rang > plan.rang), depuis = Math.max(0, ...faits.map(r => r.n)), w = o.largeur ?? 680;
      const items = points.map((p, i) => { const q = typeof p === 'string' ? { titre: p } : p, info = ctx.decider(() => infoProg(q.programme)); return { n: depuis + i + 1, titre: q.titre, ici: q.ici, programme: info?.map(x => x.n) ?? [], etoile: !!info?.some(x => x.etoile) }; });
      const h = t.ecrire([`**${o.titre ?? 'La suite du plan'}**`, ...items.map(i => `**${i.n}.** ${i.titre}${i.etoile ? ' {orange|★}' : ''}`)].join('\n'), { taille: 24, largeur: w, id: o.id });
      reperes.push({ type: 'suite', rang: reperes.length, h, depuis, items: items.map(({ ici, ...i }) => i) });
      for (const i of items) if (i.ici != null) reperes.push({ type: 'point', rang: reperes.length, n: i.n, titre: i.titre, programme: i.programme, etoile: i.etoile, h, boite: () => boite(i.ici) });
      t.note('le plan dans l’app : ' + etapes(plan, reperes).map(i => `${i.n}. ${i.titre}${i.n <= depuis ? ' ✓' : ''}`).join(' · '));
      return h;
    }
    const t = {
      ...dessin, mem, plateau: contenu, instant: () => ctx.instant,
      ecrire: (s, o = {}) => bloc(ctx, String(s), o, false),
      titre: (s, o = {}) => bloc(ctx, String(s), { taille: 44, gras: true, largeur: 900, ...o }, false),
      math: (s, o = {}) => bloc(ctx, String(s), o, true),
      figure: o => figure(ctx, o),
      /** N'importe quoi : fn reçoit une <div> vide, déjà attachée au tableau. */
      html(o, fn) {
        const el = div('o vif cache', couche); if (o.w) el.style.width = o.w + 'px'; if (o.h) el.style.height = o.h + 'px';
        if (typeof fn === 'string') el.innerHTML = fn; else { const r = fn?.(el); if (r?.then) throw new Error('t.html : la fonction doit être synchrone (charge les modules avant, avec await import)'); }
        if (plateau.gros !== 1) for (const e of el.querySelectorAll('[style*=font]')) if (/^[\d.]+px$/.test(e.style.fontSize)) e.style.fontSize = lettres(e.style.fontSize);
        poser(el, o, ctx);
        return inscrire(ctx, o, 'html', { el, apercu: el.textContent.replace(/\s+/g, ' ').trim().slice(0, 40), lireBoite: () => boiteEl(el), apparait: (direct, d) => { el.classList.remove('cache'); if (!direct) return fondu(el, d); } });
      },
      image(nom, o = {}) {
        if (!o.w || !o.h) throw new Error('t.image : donne w et h (la commande « ardoise fichier » les affiche)');
        return t.html(o, el => { const i = new Image(o.w, o.h); i.draggable = false; i.src = /^(https?:|data:)/.test(nom) ? nom : plateau.fichier(nom); i.style.cssText = 'display:block;pointer-events:none'; el.append(i); el.classList.remove('vif'); ctx.neufs.images = [...ctx.neufs.images ?? [], i]; });
      },
      /** Un canvas redessiné à chaque image : fn(ctx2d, secondes). */
      canvas(o, fn) {
        let c; const ech = 2, h = t.html(o, el => { const cv = document.createElement('canvas'); cv.width = o.w * ech; cv.height = o.h * ech; cv.style.width = o.w + 'px'; cv.style.height = o.h + 'px'; el.append(cv); c = cv.getContext('2d'); el.classList.remove('vif'); });
        const b = t.boucle(s => { c.setTransform(ech, 0, 0, ech, 0, 0); c.clearRect(0, 0, o.w, o.h); fn(c, s); }, { avec: true }); h.arrete = b.arrete; return h;
      },

      /** Entoure à main levée un objet, une partie, ou un rectangle. */
      entourer(ref, o = {}) {
        const b = boite(ref), m = o.marge ?? 9, r = hasard(ctx.id + ctx.num), rx = b.w / 2 + m, ry = b.h / 2 + m, n = rond(b, rx, ry), cx = b.x + b.w / 2, cy = b.y + b.h / 2, pts = [];
        for (let i = 0; i <= 44; i++) { const a = -2 + (Math.PI * 2 + .28) * i / 44, c = Math.cos(a), s = Math.sin(a), g = 1 + (i / 44 - .5) * .07 + (r() - .5) * .012; pts.push([cx + g * rx * Math.sign(c) * Math.abs(c) ** (2 / n), cy + g * ry * Math.sign(s) * Math.abs(s) ** (2 / n)]); }
        return dessin.chemin(pts, { couleur: 'rouge', lisse: true, duree: 520, ...o });
      },
      souligner(ref, o = {}) {
        const b = boite(ref), r = hasard(ctx.id + ctx.num), y = b.y + b.h + (o.marge ?? 3);
        return dessin.chemin([0, .33, .66, 1].map(k => [b.x - 2 + (b.w + 4) * k, y + (r() - .5) * 3.2]), { couleur: 'rouge', lisse: true, ...o });
      },
      /** Une flèche d'un bord à l'autre de deux objets. */
      relie(a, b, o = {}) {
        const A = boite(a), B = boite(b), m = o.marge ?? 10, ca = [A.x + A.w / 2, A.y + A.h / 2], cb = [B.x + B.w / 2, B.y + B.h / 2];
        const bord = (R, c, v) => { const dx = v[0] - c[0], dy = v[1] - c[1], k = Math.min(dx ? (R.w / 2 + m) / Math.abs(dx) : 1, dy ? (R.h / 2 + m) / Math.abs(dy) : 1, 1); return [c[0] + dx * k, c[1] + dy * k]; };
        const p = bord(A, ca, cb), q = bord(B, cb, ca);
        return dessin.fleche(p[0], p[1], q[0], q[1], { couleur: 'rouge', courbure: .12, ...o });
      },

      /** Anime : fn(k) de 0 à 1 (adouci). */
      anime(ms, fn, o = {}) { 
        const e = o.lineaire ? k => k : doux, pas = k => { const a = enAnime; enAnime = etape; try { fn(k); } finally { enAnime = a; } };
        const etape = { avec: o.avec, fixe: o.rejouer === false, specs: new Map(), direct: () => pas(1), joue: () => anim(ctx, ms, k => pas(e(k))), avant: () => { try { fn(0); } catch {} for (const [h, s] of etape.specs) { for (const k in h.spec) if (!(k in s)) delete h.spec[k]; h.maj(s); } } };
        ctx.etape(etape); return t;
      },
      /** Anime sans fin : fn(secondes). Rend un objet avec arrete(). */
      boucle(fn, o = {}) {
        let vivant = true; const b = { id: o.id, arrete: () => { vivant = false; } };
        const lancer = () => { fn(0); if (coulisse) return; const t0 = performance.now(); (function tour(n) { if (!vivant || ctx.annule) return; try { fn((n - t0) / 1000); } catch (e) { vivant = false; plateau.erreur(ctx.id, e); return; } requestAnimationFrame(tour); })(t0); };
        ctx.etape({ avec: o.avec, direct: lancer, joue: async () => lancer(), rejoue: async () => {} });
        return b;
      },
      attends(ms) { ctx.etape({ direct: () => {}, joue: () => anim(ctx, ms, () => {}) }); return t; },
      /** Attend que l'élève passe à la suite (bouton ou Espace). */
      suite() {
        ctx.mots = 0; ctx.pauses = (ctx.pauses ?? 0) + 1;
        return new Promise(ok => ctx.etape({ suite: true, direct: ok, joue: () => new Promise(fin => {
          presse = false; const aller = () => { if (enPause !== aller) return; enPause = null; plateau.pause(false); ok(); fin(); };
          enPause = aller; ctx.reprendre = aller; aller.ctx = ctx; plateau.pause(true); servir();
        }) }));
      },
      camera(ref, o = {}) { const b = ref ? boite(ref) : null; ctx.etape({ avec: o.avec, direct: () => {}, joue: () => plateau.viser(b ?? union([...objets.values()].filter(h => !h.retire).map(h => h.boite)), o) }); return t; },
      efface(...refs) { refs.flat().forEach((r, i) => { const h = typeof r === 'string' ? connu(r) : r; if (!h) throw new Error(`« ${r} » n'existe pas`); h.arrete && !h.efface ? h.arrete() : h.efface({ avec: i > 0 }); }); return t; },

      /** Ouvre une page libre près d'un objet (défaut : la dernière activité), sans rien recouvrir. La suite s'écrit dedans. */
      page(titre, o = {}) {
        const w = o.largeur ?? 680, h = o.hauteur ?? 820, l = plateau.eleveObjets(), d = o.pres != null ? boite(o.pres) : l.length ? l.at(-1).boite : [...objets.values()].filter(x => !x.retire && !x.fig).at(-1)?.boite ?? { x: 0, y: 0, w: 0, h: 0 };
        const b = o.pres == null && (ctx.page || rangee?.derniere) || d;
        // une page se lit à droite de la précédente, à la même hauteur ; sinon en dessous ; jamais en remontant
        const [x, y] = ctx.decider(() => {
          if (!objets.size && !l.length) return [0, 0];
          const tout = obstacles(); let dx = 90, dy = 90;
          while (dx < 9000 && touche(b.x + b.w + dx, b.y, w, h, tout, 45)) dx += 40;
          while (dy < 9000 && touche(b.x, b.y + b.h + dy, w, h, tout, 45)) dy += 40;
          return (dx <= dy * 1.5 + 200 ? [b.x + b.w + dx, b.y] : [b.x, b.y + b.h + dy]).map(Math.round);
        });
        ctx.page = { x, y, w, h }; flux.x = x; flux.y = y; if (rangee && o.pres == null) rangee.derniere = ctx.page;
        return titre ? t.titre(titre, { taille: 38, ...o, pres: undefined, largeur: w }) : { x, y, w, h };
      },
      /** Le plan de la séance, sur sa propre ligne. Chaque élément : un titre, ou { titre, programme: n°, pourquoi, ici: ref }. { suite: true } : change ce qui reste à faire du plan en cours. */
      plan(points, o = {}) {
        if (!Array.isArray(points) || !points.length) throw new Error("t.plan([…]) : donne la liste des points de la séance");
        if (o.suite) return suitePlan(points, o);
        if (reperes.some(r => r.type === 'plan' && !r.h.retire)) t.note('un nouveau plan : l’app repart du point 1. Tu voulais changer le plan en cours ? Ne garde pas ce script : t.plan([ce qui reste à faire], { suite: true })');
        const items = points.map(p => typeof p === 'string' ? { titre: p } : { ...p }), infos = items.map(p => ctx.decider(() => infoProg(p.programme)));
        const w = o.largeur ?? 680, [x, y] = ctx.decider(nouvelleLigne), jour = ctx.decider(() => new Date().toLocaleDateString('fr-BE', { weekday: 'long', day: 'numeric', month: 'long' }));
        const h = reperer(bloc(ctx, o.titre ?? 'Plan de la séance', { taille: 52, gras: true, largeur: 900, en: [x, y], id: o.id }));
        t.ecrire(`{gris|${o.sousTitre ?? jour + (o.duree ? ' · ' + o.duree : '')}}`, { taille: 22 });
        items.forEach((p, i) => {
          t.ecrire(`**${i + 1}.** ${p.titre}${infos[i]?.some(x => x.etoile) ? ' {orange|★}' : ''}${p.ici ? ' {gris|— commencé}' : ''}`, { taille: 28, largeur: w, ecart: 10 });
          if (p.pourquoi) t.ecrire(`{gris|${p.pourquoi}}`, { taille: 22, retrait: 40, largeur: w - 40 });
        });
        if (infos.some(l => l?.some(x => x.etoile))) t.ecrire('{gris|{orange|★} tombe souvent à l’examen}', { taille: 20, ecart: 14 });
        if (o.avis !== false) { t.ecrire(o.avis ?? 'Ça te va ? Change, ajoute ou enlève ce que tu veux :', { ecart: 30, largeur: w }); t.place(w - 40, 150, { id: o.idAvis ?? idLibre('rep-plan') }); }
        ctx.neufs.forEach(x => { x.cadre = true; }); ctx.question = true;
        const r = { type: 'plan', rang: reperes.length, x, titre: o.titre ?? 'Plan de la séance', h, boite: () => ({ x, y, w, h: 400 }), items: items.map((p, i) => ({ n: i + 1, titre: p.titre, programme: infos[i]?.map(x => x.n) ?? [], etoile: !!infos[i]?.some(x => x.etoile) })) };
        reperes.push(r);
        items.forEach((p, i) => { if (p.ici != null) reperes.push({ type: 'point', rang: reperes.length, n: i + 1, titre: p.titre, programme: r.items[i].programme, h, boite: () => boite(p.ici) }); });
        return h;
      },
      /** Annonce un nouveau point de matière : une nouvelle ligne sous tout le reste, un grand titre, une présentation. La suite s'écrit dessous, t.page continue à droite. */
      point(titre, o = {}) {
        const plan = reperes.findLast(r => r.type === 'plan'), apres = reperes.filter(r => r.type === 'point' && (!plan || r.rang > plan.rang));
        const n = o.n ?? 1 + Math.max(0, ...apres.map(r => r.n)), N = plan && Math.max(n, etapes(plan, reperes).at(-1).n), info = ctx.decider(() => infoProg(o.programme));
        const w = o.largeur ?? 680, [x, y] = ctx.decider(nouvelleLigne);
        t.ecrire(`{gris|**${N ? `Point ${n} sur ${N}` : `Point ${n}`}**}`, { taille: 21, en: [x, y], id: o.id && o.id + '-n' });
        const h = reperer(bloc(ctx, titre, { taille: 52, gras: true, largeur: 900, id: o.id, ecart: 2 }));
        if (o.intro) t.ecrire(o.intro, { largeur: w });
        const ex = info?.length || o.examen;
        if (ex) t.ecrire(`{orange|**À l’examen**}${o.examen ? ` : ${o.examen}` : ''}${info?.length ? `{gris| · programme ${info.map(i => `n°${i.n}`).join(', ')}${info.some(i => i.etoile) ? ', {orange|★} tombe souvent' : ''}}` : ''}`, { taille: 22, largeur: w });
        reperes.push({ type: 'point', rang: reperes.length, x, n, titre: String(titre).replace(/\*\*|==|\{[^|}]*\||\}/g, ''), programme: info?.map(i => i.n) ?? [], etoile: !!info?.some(i => i.etoile), h, boite: () => ({ x, y, w, h: Math.max(200, flux.y - y) }) });
        rangee = { x, y, derniere: { x, y, w, h: 820 } }; ctx.page = null; ctx.neufs.forEach(x => { x.cadre = true; });
        return h;
      },
      /** Un grand titre lisible de loin, posé où on veut (par exemple au-dessus d'une ancienne zone). */
      repere(titre, o = {}) { const h = reperer(bloc(ctx, titre, { taille: 52, gras: true, largeur: 900, ...o })); reperes.push({ type: 'repere', rang: reperes.length, titre, h, boite: () => h.boite }); h.cadre = true; return h; },
      /** Réserve une place vide où l'élève répondra : plus rien ne s'écrira dessus. */
      place(w = 560, h = 150, o = {}) {
        const el = div('o place', couche); el.style.width = w + 'px'; el.style.height = h + 'px'; poser(el, o, ctx); ctx.question = true;
        const p = inscrire(ctx, { ...o, plusTard: true }, 'place', { el, apercu: '', lireBoite: () => boiteEl(el), apparait: () => {} }); p.vu = true; return p;
      },
      /** Écrit la mini-notation (**gras**, {rouge|…}, $x$) dans un élément de t.html. */
      compose(s, el) { composer(String(s), el); return el; },
      /** Mesure un texte sans le poser. */
      mesure(s, o = {}) { const el = div('o ecrit' + (ctx.aere && !o.serre ? ' aere' : ''), couche); el.style.cssText = `font-size:${lettres(o.taille ?? 26)};visibility:hidden;display:block`; if (o.largeur) el.style.maxWidth = o.largeur + 'px'; composer(String(s), el); const r = { w: Math.ceil(el.offsetWidth), h: Math.ceil(el.offsetHeight) }; el.remove(); return r; },
      /** Un petit élément fixé à l'écran (coin : 'haut-gauche', 'haut', 'haut-droite', 'gauche', 'droite'). */
      hud(coin, fn, o = {}) {
        const el = div('vif cache', plateau.hud(coin)); if (typeof fn === 'string') composer(fn, el); else fn(el); el.classList.add('hud');
        return inscrire(ctx, { ...o, suivre: false }, 'hud', { el, solide: false, apercu: el.textContent.slice(0, 40), lireBoite: () => ({ x: 0, y: 0, w: 0, h: 0 }), apparait: (direct, d) => { el.classList.remove('cache'); if (!direct) return fondu(el, d); } });
      },
      /** Un calcul fait une seule fois, à la répétition ; le résultat (JSON) est gardé avec la leçon. */
      retenir: fn => ctx.decider(fn),
      /** Vrai quand les calculs sont déjà retenus : inutile de charger une bibliothèque lourde. */
      rejoue: !!entree.decisions,
      /** Un message pour toi seul, affiché dans le résultat de la commande. */
      note(...x) { ctx.notes.push(x.map(v => typeof v === 'string' ? v : JSON.stringify(v)).join(' ')); return t; },

      /** Où écrire ensuite : t.va({x, y}), t.va({droite: ref}), t.va({sous: ref}). */
      va(o) { Object.assign(flux, placer(o, 0, 0, false, ctx)); return t; },
      /** Une nouvelle colonne à droite de tout. */
      colonne(ecart = 140) { const l = [...objets.values(), ...plateau.eleveObjets()].filter(h => !h.retire).map(h => h.boite); flux.x = l.length ? Math.max(...l.map(b => b.x + b.w)) + ecart : 0; flux.y = 0; return t; },
      $: id => connu(id) ?? (() => { throw new Error(`« ${id} » n'existe pas sur le tableau`); })(),
      boite,
      /** Réagit à un geste de l'élève sur un élément de t.html ; le geste est retenu et rejoué au rechargement. */
      quand(el, type, fn) {
        const cle = `${ctx.id}/${ctx.ng++}`, sur = e => { try { ctx.pendant(() => fn(e)); } catch (err) { plateau.erreur(ctx.id, err); } };
        const lire = () => el.type === 'checkbox' ? el.checked : el.value;
        el.addEventListener(type, e => { sur(e); if (type !== 'input') plateau.noter({ t: 'geste', cle, v: lire() }); });
        if (type === 'input') el.addEventListener('change', () => plateau.noter({ t: 'geste', cle, v: lire() }));
        gestes.set(cle, { ctx, rejouer: v => { if (v !== undefined) el.type === 'checkbox' ? el.checked = v : el.value = v; ctx.pendant(() => fn({ target: el, type })); } });
        return t;
      },
      /** Prévient Claude (et le réveille) avec des données au choix. */
      envoie(data) { if (!ctx.instant && !coulisse) plateau.noter({ t: 'signal', de: ctx.id, data }); },
    };
    return t;
  }

  // -------------------------------------------------------------- jouer, rejouer, couper

  const lib = async n => {
    const url = '/outils/libs/' + n; if (n.endsWith('.mjs')) return import(url);
    if (!document.querySelector(`script[src="${url}"]`)) await new Promise((ok, ko) => { const s = document.createElement('script'); s.src = url; s.onload = ok; s.onerror = () => ko(new Error('bibliothèque introuvable : ' + n)); document.head.append(s); });
    return window;
  };
  const fabriques = new Map();
  /** Un outil : « export default (t, L, lib) => (…) => … ». Voir outils/LISEZMOI.md. */
  function fabriquer(nom, src) {
    if (!fabriques.has(src)) fabriques.set(src, new Function('return (' + src.replace(/^\s*\/\*[\s\S]*?\*\//, m => m.replace(/[^\n]/g, '')).replace(/export\s+default\s+/, '').trimEnd().replace(/;$/, '') + `\n)\n//# sourceURL=outil-${nom}.js`)());
    return fabriques.get(src);
  }
  function situer(err, id) {
    const o = /outil-([\w-]+)\.js:(\d+)/.exec(err?.stack ?? '');
    const m = new RegExp(`ardoise-${id}\\.js:(\\d+)`).exec(err?.stack ?? '');
    return `${err?.name && err.name !== 'Error' ? err.name + ' : ' : ''}${err?.message ?? err}${o ? ` (dans l'outil ${o[1]}, ligne ${o[2] - 2})` : ''}${m ? ` (ligne ${m[1] - 2} du script)` : ''}`;
  }
  async function executer(entree, options, jeton) {
    const ctx = jeton.ctx = new Script(entree, options); ctx.jeton = jeton; scripts.set(entree.id, ctx); courant = ctx; couche = div('couche', contenu);
    if (options.limite === 0) return ctx;
    const t = api(ctx, entree);
    for (const [nom, src] of entree.outils ?? []) {
      if (nom in t) throw Object.assign(new Error(`« t.${nom} » existe déjà dans l'Ardoise : change le nom de l'outil`), { ctx });
      try { t[nom] = await fabriquer(nom, src)(t, String.raw, lib); } catch (e) { throw Object.assign(new Error(`outil ${nom} : ${e.message}`), { ctx }); }
    }
    let fn; try { fn = new FnAsync('t', 'L', `${entree.code}\n//# sourceURL=ardoise-${entree.id}.js`); } catch (e) { throw Object.assign(new Error(situer(e, entree.id)), { ctx }); }
    try {
      const p = fn(t, String.raw).then(() => ctx.vide()); p.catch(() => {});
      const r = await Promise.race([p, ctx.arretP]);
      if (r === 'erreur') throw ctx.erreur;
      ctx.fini = r !== 'limite' && r !== 'coupe';
    } catch (e) { if (e !== ctx) throw Object.assign(new Error(situer(e, entree.id)), { ctx }); }
    if (ctx.neufs.images) await Promise.all(ctx.neufs.images.map(i => i.decode().catch(() => { throw new Error('image introuvable : ' + i.src); })));
    return ctx;
  }
  function defaire(ctx) {
    ctx.annule = true; ctx.arreter('coupe'); if (ctx.reprendre && enPause === ctx.reprendre) { enPause = null; plateau.pause(false); }
    for (const h of ctx.neufs) if (!h.vu) { h.el?.remove(); objets.delete(h.id); }
  }

  return {
    objets, scripts, boite, union,
    /** Les tailles de référence des scripts d'avant, relevées par le serveur. */
    tailles: t => Object.assign(tailles, t), mesures: () => Object.fromEntries([...scripts].map(([id, c]) => [id, c.mesures])),
    /** Joue une entrée de code à la suite des autres. */
    jouer(entree, options = {}) {
      const cle = entree.aparte?.tour ?? null; // un aparté suit les scripts de sa réponse, les autres se suivent tous
      const tour = (fils.get(cle) ?? Promise.resolve()).then(async () => {
        const jeton = await prendre(entree.aparte);
        try { const ctx = await executer(entree, options, jeton); ctx.instant = false; if (ctx.fini && !options.instant) plateau.avance(entree.id, ctx.n, true); return ctx; }
        catch (e) { if (!options.silence) plateau.erreur(entree.id, e); if (options.lever) throw e; return e.ctx; }
        finally { rendre(jeton); }
      });
      fils.set(cle, tour.catch(() => {})); return tour;
    },
    /** Pendant qu'on remet le tableau, rien ne s'anime ; après, la leçon reprend. */
    rouvrir(v) { rouvre = v; if (!v && dessus()?.garde?.tenu) { reprendre(dessus()); servir(); } },
    /** À la répétition : ce que l'élève n'a pas encore vu prend sa place, mais on ne s'appuie pas dessus. */
    voiler(avances) { for (const [id, c] of scripts) { const a = avances?.[id]; if (!a?.fini && !c.annule) for (const h of c.neufs) h.voile = h.pas > (a?.n ?? -1); } },
    depart: () => ({ x: Math.round(flux.x), y: Math.round(flux.y) }),
    async geste(e) { const g = gestes.get(e.cle); if (!g) return; const avant = g.ctx.instant; g.ctx.instant = true; try { g.rejouer(e.v); await g.ctx.vide(); } catch (err) { console.warn(err); } g.ctx.instant = avant; },
    couper(id) { const c = scripts.get(id); if (c && !c.fini) defaire(c); },
    /** Un autre écran a avancé jusqu'à l'étape n : on le rejoint. */
    rattraper(id, n) { const c = scripts.get(id); if (!c) return; c.rejoue = Math.max(c.rejoue, n); if (enPause?.ctx === c && c.n <= n) { c.rattrape = c.n < n; enPause(); } else if (c.n < n) { c.rattrape = true; presse = true; } },
    ou: () => enPause && { id: enPause.ctx.id, n: enPause.ctx.n },
    continuer: () => { if (enPause) { enPause(); return true; } return false; },
    passer: () => { presse = true; },
    reculer, avancer, auPasse: () => futur.length > 0 || rejeu, rejoue: () => rejeu, situation,
    enPause: () => !!enPause,
    occupe: () => !futur.length && !rejeu && [...scripts.values()].some(c => c.pompe),
  };
}
