// Le tableau : plan infini, encre de l'élève, liaison avec le serveur.
import { getStroke } from './vendor/perfect-freehand.mjs';
import { creerRecherche } from './recherche.js';
import { lettres, creerCraie, COULEURS } from './craie.js';
import { creerCarte } from './carte.js';
import { reconnaitre, tirer, points, etendue } from './formes.js';
import { creerLasso } from './lasso.js';
import { creerCalculatrice, poserResultat } from './calcul.js';
import { baseDe, copie, garder, oublier, rafraichir, sceaux, liste as copies } from './garde.js';

const $ = s => document.querySelector(s);
const NS = 'http://www.w3.org/2000/svg';
const params = new URLSearchParams(location.search);
const coulisse = params.has('coulisse');
const cle = params.get('cle') ?? '';
/** L'Ardoise que l'app veut ouvrir. Sans elle : celle qui est ouverte sur le serveur. */
const voulue = coulisse ? '' : params.get('a') ?? '';
const cid = Math.random().toString(36).slice(2, 10);
const zone = $('#tableau'), trame = $('#trame path'), monde = $('#monde'), contenu = $('#contenu'), encre = $('#encre'), plumeEl = $('#plume');
if (coulisse) document.body.classList.add('coulisse');
/** De combien le téléphone grossit les lettres des pages. */
const gros = (() => { const e = document.createElement('i'); e.style.cssText = 'position:absolute;font-size:100px'; document.body.append(e); const g = parseFloat(getComputedStyle(e).fontSize) / 100; e.remove(); return g > .4 && g < 4 ? g : 1; })();
document.documentElement.style.setProperty('--gros', gros);
// L'app Android laisse déjà la place de l'heure et de la barre du bas : la page ne la compte pas une deuxième fois.
if (/Android.*; wv\)/.test(navigator.userAgent)) document.documentElement.classList.add('dans-app');

// ---------------------------------------------------------------- caméra

const cam = { x: -70, y: -60, z: 1 };
let suivi = true, vol = 0, ailleurs = null, pauseSuite = false;
let cible = null, zBase = 1; // où la caméra est en train d'aller ; le zoom choisi par l'élève
let aPeindre = 0, aGarder = 0;
let attente = []; // ce qui arrive pendant que l'Ardoise s'ouvre ; null une fois ouverte
let aImager = 0;
/** Pendant l'ouverture, la séance se rejoue cachée et toujours au même zoom : ses mesures, et donc ses dessins, sont les mêmes à chaque fois. Ce qu'on voit et qu'on déplace, c'est l'image. */
let scene = null, image = null, carte = null;
const placer = (el, c) => { el.style.transform = `translate(${-c.x * c.z}px,${-c.y * c.z}px) scale(${c.z})`; const z = Math.min(c.z, .36); if (el.zVu !== z) { el.zVu = z; el.style.setProperty('--z', z); } };
/** Une seule fois par image, même si le stylo ou la molette envoie dix mouvements entre deux. */
function appliquer() { if (coulisse) return peindre(); aPeindre ||= requestAnimationFrame(peindre); clearTimeout(aGarder); aGarder = setTimeout(garderVue, 400); }
/** À faire avant de mesurer ce qui est à l'écran. */
function aJour() { if (aPeindre) { cancelAnimationFrame(aPeindre); peindre(); } }
function peindre() {
  aPeindre = 0;
  // changer --z fait recalculer le style de tout le tableau : seulement quand il sert, vu de loin
  placer(monde, scene ?? cam); if (image) placer(image, cam); zone.classList.toggle('loin', cam.z < .36);
  const pas = 32 * cam.z * (cam.z < .5 ? 4 : 1);
  // Des lignes de pointillés plutôt qu'un motif de fond : WebKit arrondit la taille d'un motif au pixel, et les points s'éloignaient de ce qui est écrit.
  const debut = v => ((-v * cam.z) % pas + pas) % pas, x = debut(cam.x) - pas; let lignes = '';
  for (let y = debut(cam.y); y < innerHeight + 2; y += pas) lignes += `M${x} ${y}H${innerWidth + 2}`;
  trame.setAttribute('d', lignes); trame.setAttribute('stroke-dasharray', `0 ${pas}`);
  placerPlume(); carte?.bouger();
}
const versMondePt = (cx, cy, c = cam) => ({ x: cx / c.z + c.x, y: cy / c.z + c.y });
const versMonde = r => { const c = scene ?? cam; return { ...versMondePt(r.left, r.top, c), w: r.width / c.z, h: r.height / c.z }; };
const vue = () => ({ x: cam.x, y: cam.y, w: innerWidth / cam.z, h: innerHeight / cam.z });
function volerVers(c, ms = 650) {
  cible = c; const de = { ...cam }, n = ++vol, t0 = performance.now(), cx = z => ({ x: innerWidth / 2 / z, y: innerHeight / 2 / z });
  const a = { x: de.x + cx(de.z).x, y: de.y + cx(de.z).y }, b = { x: c.x + cx(c.z).x, y: c.y + cx(c.z).y };
  return new Promise(ok => (function pas(t) {
    if (n !== vol) return ok();
    const k = Math.max(0, Math.min(1, (t - t0) / ms)), d = 1 - (1 - k) ** 3, z = de.z * (c.z / de.z) ** d;
    Object.assign(cam, { z, x: a.x + (b.x - a.x) * d - cx(z).x, y: a.y + (b.y - a.y) * d - cx(z).y }); appliquer();
    if (k < 1) return requestAnimationFrame(pas); cible = null; ok();
  })(t0));
}
const BAS = 90, HAUT = 48; // la barre, le bandeau
/** Amène une boîte à l'écran, sans bouger si elle y est déjà. */
function suivre(b) {
  if (coulisse) return;
  if (!suivi) { ailleurs = b; majBarre(); return; }
  const c = cible ?? cam, v = { x: c.x, y: c.y, w: innerWidth / c.z, h: innerHeight / c.z }, m = 36 / c.z, bas = BAS / c.z;
  if (b.x >= v.x + m / 2 && b.y >= v.y + m / 2 + HAUT / c.z && b.x + b.w <= v.x + v.w - m / 2 && b.y + b.h <= v.y + v.h - bas) return;
  const z = Math.min(zBase, (innerWidth - 40) / b.w, (innerHeight - HAUT - BAS - 40) / b.h), W = innerWidth / z, H = innerHeight / z;
  let x = c.x + (v.w - W) / 2, y = c.y;
  const M = Math.min(70, innerWidth * .05) / z;
  if (b.x < x + M || b.x + b.w > x + W - M) x = b.w + 2 * M > W * .7 ? b.x - (W - b.w) / 2 : b.x - M;
  if (b.y < y + (HAUT + 20) / z) y = b.y - (HAUT + 34) / z; else if (b.y + b.h > y + H - BAS / z) y = b.h > H * .5 ? b.y - (H + (HAUT - BAS) / z - b.h) / 2 : b.y - H * .4;
  volerVers({ x, y, z });
}
function viser(b, o = {}) {
  if (coulisse) return;
  if (!suivi) { ailleurs = b; majBarre(); return; }
  const m = o.marge ?? 60, z = Math.min(o.zoomMax ?? 1.25, innerWidth / (b.w + 2 * m), (innerHeight - HAUT - BAS) / (b.h + 2 * m));
  return volerVers({ z, x: b.x + b.w / 2 - innerWidth / z / 2, y: b.y + b.h / 2 - (innerHeight + HAUT - BAS) / z / 2 }, o.duree ?? 800);
}
function zoomer(f, cx, cy) {
  vol++; cible = null; suivi = false; const p = versMondePt(cx, cy);
  cam.z = zBase = Math.max(.08, Math.min(6, cam.z * f)); cam.x = p.x - cx / cam.z; cam.y = p.y - cy / cam.z; appliquer();
}
/** À la molette et au clavier : la vue glisse vers le zoom demandé, autour du même point, au lieu de sauter. Un cran : ×1,22. */
let visee = null;
function zoomerDoux(f, cx, cy) {
  const borne = z => Math.max(.08, Math.min(6, z)), enRoute = visee && visee.vol === vol;
  const v = visee = { z: borne((enRoute ? visee.z : cam.z) * f), cx, cy, t: enRoute ? visee.t : performance.now(), vol };
  if (matchMedia('(prefers-reduced-motion: reduce)').matches) { visee = null; return zoomer(v.z / cam.z, cx, cy); }
  if (!enRoute) requestAnimationFrame(pasZoom);
}
function pasZoom() {
  const v = visee; if (!v) return; if (v.vol !== vol) { visee = null; return; } // la vue est partie ailleurs entre-temps
  const t = performance.now(), reste = v.z / cam.z, fini = Math.abs(Math.log(reste)) < .003;
  zoomer(fini ? reste : reste ** (1 - Math.exp(-(t - v.t) / 70)), v.cx, v.cy); v.t = t; v.vol = vol;
  if (fini) visee = null; else requestAnimationFrame(pasZoom);
}
function glisser(dx, dy) { vol++; cible = null; suivi = false; cam.x -= dx / cam.z; cam.y -= dy / cam.z; appliquer(); }


/** L'endroit regardé, gardé sur cet appareil pour chaque Ardoise : on la rouvre là où on l'a quittée. */
const VUES = 'ardoise-vues', vues = () => { try { return JSON.parse(localStorage.getItem(VUES) ?? '{}'); } catch { return {}; } };
/** Ce que Claude a fait de dernier, pour savoir s'il a continué sans nous. */
const dernierObjet = () => [...craie.objets.values()].filter(h => h.vu && !h.retire && h.boite.w).at(-1);
function garderVue() {
  if (coulisse || !seanceId || attente) return; // pas encore ouverte
  const l = vues(), arrivee = cible ?? cam; delete l[seanceId]; // la plus récente à la fin
  l[seanceId] = { x: arrivee.x + innerWidth / arrivee.z / 2, y: arrivee.y + innerHeight / arrivee.z / 2, z: arrivee.z, zBase, suivi, dernier: dernierObjet()?.id ?? '' };
  try { localStorage.setItem(VUES, JSON.stringify(Object.fromEntries(Object.entries(l).slice(-60)))); } catch { /* stockage plein ou refusé */ }
  clearTimeout(aImager); aImager = setTimeout(garderImage, 1200);
}
/** Dès le début de l'ouverture, avant même de rejouer la séance : la vue est là où on a quitté l'Ardoise. */
function remettreVue(v = vues()[seanceId]) {
  if (!(v?.z > 0)) return null;
  vol++; cible = null; Object.assign(cam, { z: v.z, x: v.x - innerWidth / v.z / 2, y: v.y - innerHeight / v.z / 2 }); zBase = v.zBase; suivi = v.suivi; appliquer(); return v;
}
/** Claude a écrit depuis ? On y va si on le suivait, sinon le bouton du bas le propose. */
function suivreDepuis(v) { const h = dernierObjet(); if (h && h.id !== v?.dernier && !craie.occupe()) suivre(h.fig?.boite ?? h.boite); }
const partie = () => { garderVue(); garderImage(); };
addEventListener('pagehide', partie); document.addEventListener('visibilitychange', () => { if (document.hidden) partie(); });

/** L'endroit regardé et ce qui l'entoure, gardés tels quels sur l'appareil : à l'ouverture ils s'affichent tout de suite, et la séance se rejoue derrière. */
const images = baseDe('ardoise-images', { vues: 'id' }), SOMBRE = matchMedia('(prefers-color-scheme: dark)').matches;
function garderImage() {
  clearTimeout(aImager); if (coulisse || !seanceId || attente) return;
  aJour(); const v = vue(), pres = b => b.x < v.x + v.w * 1.5 && b.x + b.w > v.x - v.w * .5 && b.y < v.y + v.h * 1.5 && b.y + b.h > v.y - v.h * .5;
  const garder = l => l.filter(e => !e.matches('.rejouer, .trouve, .cache, [contenteditable]') && pres(versMonde(e.getBoundingClientRect()))).map(e => e.outerHTML).join('');
  const texte = garder([...contenu.children].flatMap(e => e.classList.contains('couche') ? [...e.children] : [e]));
  const traits = garder([...encre.children].filter(e => !e.matches('.trait-eleve, .lasso'))) + [...eleve.values()].filter(o => o.t === 'trait' && pres(o.boite)).map(o => o.el.outerHTML).join('');
  if (texte.length + traits.length > 3e6) return;
  return images(t => { const m = t('vues'); m.put({ id: seanceId, texte, traits, sombre: SOMBRE, quand: Date.now() }); m.getAll().onsuccess = e => e.target.result.sort((a, b) => b.quand - a.quand).slice(12).forEach(x => m.delete(x.id)); });
}
async function ouvrirImage() {
  scene = { x: -70, y: -60, z: 1 }; image = document.createElement('div'); image.id = 'image'; image.inert = true; const s = document.createElementNS(NS, 'svg'); s.setAttribute('width', 1); s.setAttribute('height', 1); image.append(s);
  zone.classList.add('ouvre'); monde.before(image); peindre();
  const [i] = await Promise.all([images(t => t('vues').get(seanceId)), policesPretes]); if (!image || i?.sombre !== SOMBRE) return;
  image.insertAdjacentHTML('afterbegin', i.texte); s.insertAdjacentHTML('afterbegin', i.traits);
}
function oterImage() { scene = null; peindre(); zone.classList.remove('ouvre'); image?.remove(); image = null; }
/** Où l'on voit ce qu'on écrit : sur l'image tant que l'Ardoise s'ouvre. */
const toile = () => image?.lastChild ?? encre;

// ---------------------------------------------------------------- la plume de Claude

const pl = { x: 0, y: 0, vue: false }; let reposT;
function placerPlume() { if (pl.vue) plumeEl.style.transform = `translate(${(pl.x - cam.x) * cam.z - 3}px,${(pl.y - cam.y) * cam.z - 27}px)`; }
function plume(x, y, couleur) {
  if (coulisse) return;
  Object.assign(pl, { x, y, vue: true }); plumeEl.removeAttribute('hidden'); plumeEl.classList.remove('repos', 'lit');
  $('#mine').setAttribute('fill', couleur || COULEURS.noir); placerPlume();
  clearTimeout(reposT); reposT = setTimeout(() => plumeEl.classList.add('repos'), 1400);
}

// ---------------------------------------------------------------- ce que l'élève pose

const resultats = []; // en coulisse : ce que la calculatrice montre à l'élève
const eleve = new Map(); // id -> {t:'trait'|'texte', el, boite, ...}
const LARGEUR = 3.4;
/** `net` : une forme reconnue garde ses coins. */
function dTrait(pts, e, fini, net) {
  const c = getStroke(pts, { size: e * 1.5, thinning: .55, smoothing: net ? 0 : .5, streamline: net ? 0 : .4, simulatePressure: pts[0]?.[2] == null, last: fini });
  if (!c.length) return '';
  let d = `M${c[0][0].toFixed(1)} ${c[0][1].toFixed(1)}Q`;
  for (let i = 0; i < c.length; i++) { const [a, b] = [c[i], c[(i + 1) % c.length]]; d += `${a[0].toFixed(1)} ${a[1].toFixed(1)} ${((a[0] + b[0]) / 2).toFixed(1)} ${((a[1] + b[1]) / 2).toFixed(1)} `; }
  return d + 'Z';
}
let aDessiner = null; // à l'ouverture, les traits sont posés d'abord, dessinés ensuite
/** Ce qui est à l'écran tout de suite, le reste par petits morceaux : on peut déjà écrire. */
function dessinerTraits() {
  if (!aDessiner) return; const l = aDessiner, dessine = ([p, e]) => { if (p.isConnected) p.setAttribute('d', dTrait(e.pts, e.e, true, e.net)); }; aDessiner = null; encre.style.display = '';
  if (coulisse) return l.forEach(dessine);
  const vu = ([, e]) => { const b = eleve.get(e.id)?.boite, g = innerWidth / cam.z, h = innerHeight / cam.z; return b && b.x + b.w > cam.x - g / 4 && b.x < cam.x + g * 1.25 && b.y + b.h > cam.y - h / 4 && b.y < cam.y + h * 1.25; };
  l.filter(vu).forEach(dessine); let reste = l.filter(x => !vu(x)), ou = ''; // les plus récents d'abord, mais ceux où on vient d'aller avant tout
  (function suite() {
    const t = performance.now(), ici = `${cam.x} ${cam.y} ${cam.z}`; if (ici !== ou) { ou = ici; reste = [...reste.filter(x => !vu(x)), ...reste.filter(vu)]; }
    while (reste.length && performance.now() - t < 7) dessine(reste.pop()); if (reste.length) setTimeout(suite);
  })();
}
function poserTrait(e) {
  const p = document.createElementNS(NS, 'path'); p.setAttribute('class', e.s ? 'trait-eleve surligne' : 'trait-eleve'); if (aDessiner) aDessiner.push([p, e]); else p.setAttribute('d', dTrait(e.pts, e.e, true, e.net)); encre.append(p);
  const xs = e.pts.map(q => q[0]), ys = e.pts.map(q => q[1]), x = Math.min(...xs), y = Math.min(...ys);
  eleve.set(e.id, { ...e, el: p, boite: { x: x - 2, y: y - 2, w: Math.max(...xs) - x + 4, h: Math.max(...ys) - y + 4 } });
}
function poserTexte(e) {
  let o = eleve.get(e.id);
  if (!o) { const el = document.createElement('div'); el.className = 'eleve'; el.dataset.id = e.id; contenu.append(el); o = { el }; Object.defineProperty(o, 'boite', { get: () => (aJour(), versMonde)(o.el.getBoundingClientRect()) }); eleve.set(e.id, o); }
  Object.assign(o, e); o.el.style.left = e.x + 'px'; o.el.style.top = e.y + 'px'; if (e.z) o.el.style.fontSize = lettres(24 / e.z); if (o.el !== edite?.el) o.el.textContent = e.txt;
}
function retirer(id) { const o = eleve.get(id); if (!o) return; o.el.remove(); eleve.delete(id); }
function appliquerEleve(e) {
  if (e.t === 'trait') poserTrait(e); else if (e.t === 'texte') poserTexte(e); else if (e.t === 'gomme') e.ids.forEach(retirer);
  if (calculatrice?.actif && e.t !== 'texte') calculatrice.change(e.t === 'trait' ? [e.id] : []);
}

/** La calculatrice : un outil qu'on allume, à côté du stylo. Éteinte, elle ne coûte rien. */
let calculatrice = null;
if (!coulisse) {
  calculatrice = creerCalculatrice({
    couche: contenu, traits: () => [...eleve.values()].flatMap(o => o.t === 'trait' && !o.s ? [{ id: o.id, pts: o.pts, b: { x: o.boite.x + 2, y: o.boite.y + 2, w: o.boite.w - 4, h: o.boite.h - 4 } }] : []),
    async lire(traits) { try { const r = await fetch(`/calcul?cle=${cle}`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ traits }) }); if (!r.ok) return undefined; const d = await r.json(); return d.confiance > .85 && d.pire > .45 ? d.latex : ''; } catch { return undefined; } },
    async publier(d) { try { return (await fetch(`/calculs?cle=${cle}`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ seance: seanceId, ...d }) })).ok; } catch { return false; } },
  });
  const b = $('#calculer'), allumer = oui => { b.setAttribute('aria-pressed', oui); calculatrice.activer(oui); try { localStorage.setItem('ardoise-calculatrice', oui ? '1' : ''); } catch { /* stockage refusé */ } };
  b.addEventListener('click', () => { allumer(!calculatrice.actif); b.blur(); }); let avant = ''; try { avant = localStorage.getItem('ardoise-calculatrice'); } catch { /* stockage refusé */ } if (avant) allumer(true);
}

// ---------------------------------------------------------------- liaison

let seanceId = ''; // l'identifiant de l'Ardoise affichée : le serveur peut en avoir ouvert une autre entre-temps
let sortie = [], envoiEnCours = null, neuf = false;
function noter(...es) {
  if (coulisse) return Promise.resolve();
  sortie.push(...es);
  if (es.some(e => ['trait', 'texte', 'gomme'].includes(e.t))) neuf = true;
  if (es.some(e => e.t === 'envoi')) neuf = false;
  if (es.some(e => e.t === 'envoi' || e.t === 'signal')) { etat = 'regarde'; phrase = ''; suivi = true; }
  majBarre(); return envoiEnCours ??= vider();
}
async function vider() {
  await new Promise(r => setTimeout(r, 30));
  while (sortie.length) {
    const lot = sortie; sortie = [];
    try { const r = await fetch(`/eleve?cle=${cle}`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ cid, seance: seanceId, entrees: lot }) }); if (!r.ok) throw new Error(r.status); hors = false; }
    catch { sortie = [...lot, ...sortie]; hors = true; majBarre(); mettreDeCote(); await new Promise(r => setTimeout(r, 1500)); }
  }
  envoiEnCours = null; mettreDeCote(); majBarre();
}
/** Hors réseau, ce qui n'est pas parti reste sur l'appareil : fermer l'app ne perd rien. */
const COTE = 'ardoise-a-envoyer', deCote = () => { try { return JSON.parse(localStorage.getItem(COTE) ?? '[]'); } catch { return []; } };
function mettreDeCote() { try { const l = deCote().filter(x => x.cid !== cid); if (sortie.length) l.push({ cid, seance: seanceId, entrees: sortie }); l.length ? localStorage.setItem(COTE, JSON.stringify(l)) : localStorage.removeItem(COTE); } catch { /* stockage plein ou refusé */ } }
async function renvoyer() {
  for (const x of deCote()) {
    if (x.cid === cid) continue; // ce qu'on écrit en ce moment part tout seul
    try { const r = await fetch(`/eleve?cle=${cle}`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(x) }); if (!r.ok) return; } catch { return; }
    try { const l = deCote().filter(y => y.cid !== x.cid); l.length ? localStorage.setItem(COTE, JSON.stringify(l)) : localStorage.removeItem(COTE); } catch { return; }
  }
}
const avance = (id, n, fini = false) => { if (!coulisse) fetch(`/avance?cle=${cle}`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ seance: seanceId, id, n, fini }) }).catch(() => {}); };
const erreur = (id, e) => { console.error(id, e); noter({ t: 'erreur', de: id, message: String(e?.message ?? e) }); };

const craie = creerCraie({
  contenu, encre, coulisse, gros, aJour, versMonde, versMondePt, suivre, viser, plume, noter, avance, erreur,
  decale: (id, i, dy) => { if (!coulisse) fetch(`/avance?cle=${cle}`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ seance: seanceId, id, places: { [i]: dy } }) }).catch(() => {}); },
  hud: coin => document.querySelector(`.hud-zone[data-coin="${coin}"]`) ?? (() => { throw new Error(`t.hud : coin inconnu « ${coin} »`); })(),
  pause: v => { pauseSuite = v; majBarre(); }, change: () => majBarre(),
  fichier: n => `/fichiers/${encodeURIComponent(n)}?cle=${cle}&seance=${seanceId}`,
  eleveObjet: id => eleve.get(id), eleveObjets: () => [...eleve.values()], resultats: () => resultats,
});

// ---------------------------------------------------------------- la barre

let relie = false; // le serveur a répondu depuis que la page est ouverte
let etat = 'absent', phrase = '', hors = false, outil = 'stylo';
/** Sur un téléphone on vient lire : un doigt déplace la page, et le crayon de la barre sert à écrire quand on le veut. Le stylet, lui, écrit toujours. */
const PETIT = !coulisse && matchMedia('(pointer: coarse)').matches && Math.min(screen.width, screen.height) < 600;
let qui = 'Claude'; // le prof de l'app n'est pas toujours lui
const TEXTES = { absent: 'n’est pas là', attend: 'est prêt', regarde: 'lit ce que tu as écrit', prepare: 'réfléchit' }, dire = e => TEXTES[e] ? `${qui} ${TEXTES[e]}` : '';
let appelable = false; // sur le serveur, la pastille mène à la page où on le lance
function majBarre() {
  if (coulisse) return;
  const e = $('#etat'), va = ailleurs && !suivi, occupe = craie.occupe() && !pauseSuite, recul = craie.auPasse();
  e.classList.toggle('va', !!va); e.tabIndex = va ? 0 : -1;
  const txt = hors ? (relie ? 'Connexion perdue, ton travail est gardé' : 'Sans réseau : tu peux lire et écrire') : attente && image?.children.length < 2 ? (performance.now() > 700 ? 'J’ouvre l’Ardoise' : '') : va ? `Voir où ${qui === 'Claude' ? qui : qui.toLowerCase()} écrit` : craie.rejoue() ? 'Je te le remontre' : recul ? 'Retour en arrière : → pour avancer' : occupe ? `${qui} écrit` : phrase || (pauseSuite ? '' : dire(etat));
  const seul = etat === 'absent' && txt === dire('absent') && appelable, dit = seul && qui === 'Claude' ? txt + ' · L’appeler' : txt; // dans l'app, la pastille ouvre sa page : c'est « Envoyer » qui l'appelle
  if (e.textContent !== dit) e.textContent = dit; e.classList.toggle('appel', appelable && !va); if (appelable) e.tabIndex = 0;
  e.dataset.etat = hors ? 'hors' : etat;
  e.hidden = !txt; e.classList.toggle('travaille', !hors && !va && !recul && (occupe || !!phrase || (!pauseSuite && (etat === 'regarde' || etat === 'prepare'))));
  $('#suite').hidden = !pauseSuite && !(recul && !craie.rejoue()); $('#barre').classList.toggle('attend', !$('#suite').hidden); $('#envoyer').classList.toggle('pret', neuf);
  // sur un téléphone, rien d'écrit et le prof attend une réponse : un appui suffit pour qu'il continue
  { const b = $('#envoyer'), libre = PETIT && !neuf && !occupe && !pauseSuite && !recul && !hors && !attente && (etat === 'attend' || etat === 'absent'), mot = libre && craie.objets.size ? 'Continuer' : 'Envoyer'; b.classList.toggle('libre', libre); if (b.textContent !== mot) b.textContent = mot; }
  $('#annuler').disabled = !fait.length; $('#refaire').disabled = !defait.length;
  if ((etat === 'regarde' || etat === 'prepare') && !occupe && !pauseSuite && pl.vue) { clearTimeout(reposT); plumeEl.classList.remove('repos'); plumeEl.classList.add('lit'); } else plumeEl.classList.remove('lit');
}
setInterval(majBarre, 400);
function choisir(o) { outil = o; document.body.classList.toggle('lecture', o === 'lire'); document.querySelectorAll('.outil[data-outil]').forEach(b => b.setAttribute('aria-pressed', b.dataset.outil === o)); zone.classList.toggle('texte', o === 'texte'); zone.classList.toggle('gomme', o === 'gomme'); if (o !== 'lasso') lasso.oublier(); if (o !== 'texte') finTexte(); }
document.querySelectorAll('.outil[data-outil]').forEach(b => b.addEventListener('click', () => { choisir(PETIT && outil === b.dataset.outil ? 'lire' : b.dataset.outil); b.blur(); }));
if (PETIT) queueMicrotask(() => choisir('lire')); // une fois toute la page en place
$('#etat').addEventListener('click', e => { if (e.currentTarget.classList.contains('appel')) partir('/claude'); else if (ailleurs) { suivi = true; const b = ailleurs; ailleurs = null; suivre(b); majBarre(); } });
const suite = () => {
  suivi = true; ailleurs = null; if (craie.auPasse()) { craie.avancer().then(majBarre); majBarre(); return; }
  const o = craie.ou(); craie.continuer(); majBarre();
  if (o) fetch(`/avance?cle=${cle}`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ seance: seanceId, ...o, cid, suite: true }) }).catch(() => {}); // les autres écrans tournent la page aussi
};
$('#suite').addEventListener('click', e => { suite(); e.currentTarget.blur(); });
function envoyer() {
  finTexte();
  const nouveaux = depuisEnvoi.filter(id => eleve.has(id)); depuisEnvoi = [];
  if (nouveaux.length) { const b = eleve.get(nouveaux.at(-1)).boite; Object.assign(pl, { x: b.x + b.w + 14, y: b.y + b.h, vue: true }); plumeEl.removeAttribute('hidden'); placerPlume(); }
  // un « = » écrit juste avant : son résultat part avec
  const e = { t: 'envoi', vue: vue(), pause: craie.enPause() }, calcul = calculatrice?.finir(); if (!calcul) return noter(e);
  Promise.race([calcul, new Promise(ok => setTimeout(ok, 2500))]).then(() => noter(e));
}
$('#envoyer').addEventListener('click', e => { envoyer(); if (PETIT) choisir('lire'); e.currentTarget.blur(); });
let depuisEnvoi = [];

// ---------------------------------------------------------------- annuler

const fait = [], defait = [];
const retenir = inverse => { fait.push(inverse); defait.length = 0; };
const lasso = creerLasso({ calque: encre, eleve, zoom: () => cam.z, changer(ids, autre) {
  const avant = ids.map(id => nu(eleve.get(id))), neufs = autre ? avant.map(o => ({ ...autre(o), id: 'e' + Date.now().toString(36) + Math.random().toString(36).slice(2, 5) })) : [];
  for (const e of [{ t: 'gomme', ids }, ...neufs]) { appliquerEleve(e); noter(e); } depuisEnvoi.push(...neufs.map(o => o.id));
  retenir([...neufs.length ? [{ t: 'gomme', ids: neufs.map(o => o.id) }] : [], ...avant]); return neufs.map(o => o.id);
} });
function agir(e, inverse) { appliquerEleve(e); if (aDessiner && e.t === 'trait') eleve.get(e.id).el.setAttribute('d', dTrait(e.pts, e.e, true, e.net)); /* écrit pendant l'ouverture */ if (image && e.t === 'trait') toile().append(eleve.get(e.id).el.cloneNode()); noter(e); retenir(inverse); if (e.t !== 'gomme') depuisEnvoi.push(e.id); }
const nu = o => o.t === 'trait' ? { t: 'trait', id: o.id, pts: o.pts, e: o.e, ...o.net && { net: 1 }, ...o.s && { s: 1 } } : { t: 'texte', id: o.id, x: o.x, y: o.y, z: o.z, txt: o.txt };
/** Rejoue le dernier inverse de `de`, et garde dans `vers` de quoi revenir. */
function revenir(de, vers) {
  const l = de.pop(); if (!l) return; const retour = [];
  for (const e of l) {
    if (e.t === 'gomme') retour.push(...e.ids.filter(id => eleve.has(id)).map(id => nu(eleve.get(id))));
    else retour.push(eleve.has(e.id) ? nu(eleve.get(e.id)) : { t: 'gomme', ids: [e.id] });
    appliquerEleve(e); noter(e);
  }
  vers.push(retour);
}
const annuler = () => { lasso.oublier(); revenir(fait, defait); majBarre(); }, refaire = () => { lasso.oublier(); revenir(defait, fait); majBarre(); };
$('#annuler').addEventListener('click', e => { annuler(); e.currentTarget.blur(); }); $('#refaire').addEventListener('click', e => { refaire(); e.currentTarget.blur(); });
let avantAutre = 'stylo';
/** L'app appelle ceci au double tap du stylet, avec l'action choisie dans ses réglages. */
window.ardoiseBoutons = null; // { b1, b2, bout } : 'gomme', 'glisse', 'lasso', 'surligneur' ou 'rien', dit par l'app
window.ardoiseTenu = '';      // un bouton que cette page ne voit pas : l'app dit ce qu'il fait tant qu'il est tenu
/** Ce que fait le bouton du stylet qu'on tient, ou rien si c'est à la page de décider. */
const boutonTenu = e => {
  if (e.pointerType !== 'pen') return null;
  if (window.ardoiseTenu) return window.ardoiseTenu;
  const b = window.ardoiseBoutons;
  return !b ? null : e.button === 5 || e.buttons & 32 ? b.bout : e.buttons & 2 ? b.b1 : e.buttons & 4 ? b.b2 : null;
};
window.ardoiseStylet = action => {
  if (action === 'annuler') annuler(); else if (action === 'refaire') refaire();
  else if (['gomme', 'lasso', 'surligneur'].includes(action)) { if (outil === action) choisir(avantAutre); else { if (!['gomme', 'lasso', 'surligneur'].includes(outil)) avantAutre = outil; choisir(action); } }
};

// ---------------------------------------------------------------- écrire au clavier

let edite = null, dernier = { x: 60, y: 60 };
function ouvrirTexte(x, y, id) {
  finTexte();
  if (!id) { id = 'e' + Date.now().toString(36); poserTexte({ t: 'texte', id, x, y, z: cam.z, txt: '' }); }
  const o = eleve.get(id); edite = { id, el: o.el, avant: o.txt ? nu(o) : null };
  o.el.contentEditable = 'plaintext-only'; o.el.focus({ preventScroll: true });
  const s = getSelection(); s.selectAllChildren(o.el); s.collapseToEnd();
}
function finTexte() {
  if (!edite) return; const { id, el, avant } = edite; edite = null;
  el.removeAttribute('contenteditable'); const txt = el.innerText.replace(/\n$/, '').trimEnd(), o = eleve.get(id);
  if (txt === (avant?.txt ?? '')) { if (!txt) retirer(id); return; }
  if (!txt) { retirer(id); noter({ t: 'gomme', ids: [id] }); retenir([avant]); return; }
  const e = { ...nu(o), txt }; agir(e, [avant ?? { t: 'gomme', ids: [id] }]);
}
/** Le texte tapé sort de l'écran ? C'est la caméra qui suit le curseur, jamais la page qui défile. */
contenu.addEventListener('input', () => {
  if (!edite) return; const s = getSelection(); if (!s.rangeCount) return;
  aJour(); const g = s.getRangeAt(0).cloneRange(); g.collapse(false); let r = g.getClientRects()[0];
  if (!r) { const b = edite.el.getBoundingClientRect(); r = { left: b.left, right: b.left, top: b.bottom - 34 * cam.z, bottom: b.bottom }; } // ligne vide
  const dx = r.right > innerWidth - 40 ? innerWidth * .6 - r.right : r.left < 20 ? innerWidth * .3 - r.left : 0;
  const dy = r.bottom > innerHeight - BAS ? innerHeight * .6 - r.bottom : r.top < HAUT + 12 ? innerHeight * .3 - r.top : 0;
  if (dx || dy) glisser(dx, dy);
});
contenu.addEventListener('focusout', e => { if (edite && e.target === edite.el) finTexte(); });

// ---------------------------------------------------------------- souris, doigts, stylet

const doigts = new Map(); let geste = null, espace = false, espaceServi = false;
let penVu = localStorage.getItem('ardoise-stylet') === '1';
const vif = e => e.target.closest?.('.vif, .poignee') || (edite && edite.el.contains(e.target));

zone.addEventListener('pointerdown', e => {
  if (e.pointerType === 'pen' && !penVu) { penVu = true; localStorage.setItem('ardoise-stylet', '1'); }
  if (vif(e)) return;
  if (document.activeElement?.closest?.('.vif')) document.activeElement.blur();
  if (e.pointerType === 'touch') {
    doigts.set(e.pointerId, { x: e.clientX, y: e.clientY }); zone.setPointerCapture(e.pointerId);
    if (doigts.size > 1 || penVu || outil === 'lire') { abandonner(); geste = { t: 'glisse', pince: null }; return; }
  }
  e.preventDefault(); zone.setPointerCapture(e.pointerId); vol++; cible = null;
  const tenu = boutonTenu(e);
  if (tenu ? tenu === 'glisse' : e.button === 1 || e.button === 2 || espace) { geste = { t: 'glisse', id: e.pointerId, x: e.clientX, y: e.clientY }; espaceServi = espace; zone.classList.add('glisse'); return; }
  const p = versMondePt(e.clientX, e.clientY), o = tenu === 'gomme' || !tenu && (window.ardoiseGomme || e.button === 5 || (e.buttons & 32)) ? 'gomme' : tenu === 'lasso' || tenu === 'surligneur' ? tenu : outil === 'lire' ? 'stylo' : outil; // le côté gomme du stylet, ou son 2e bouton
  if (o === 'texte') { const t = e.target.closest?.('.eleve'); if (edite && !t) { finTexte(); return; } geste = null; setTimeout(() => t ? ouvrirTexte(0, 0, t.dataset.id) : ouvrirTexte(p.x, p.y - 17 / cam.z)); return; }
  finTexte();
  if (lasso.contient(p)) { geste = { t: 'deplace', id: e.pointerId, x: p.x, y: p.y, dx: 0, dy: 0 }; return; }
  lasso.oublier(); if (o === 'lasso') { geste = { t: 'lasso', id: e.pointerId }; lasso.entourer(p); return; }
  if (o === 'gomme') { geste = { t: 'gomme', id: e.pointerId, ids: [], restes: [] }; gommer(p); return; }
  const el = document.createElementNS(NS, 'path'); el.setAttribute('class', o === 'surligneur' ? 'trait-eleve surligne' : 'trait-eleve'); toile().append(el);
  carte?.ecrit(true); geste = { t: 'trait', id: e.pointerId, el, pts: [], e: LARGEUR * (o === 'surligneur' ? 5 : 1) / cam.z, stylet: e.pointerType === 'pen', ...o === 'surligneur' && { s: 1 } };
  if (stylo && !stylo.pris) { stylo.pris = geste.natif = geste.stylet = true; geste.pts = stylo.pts; }
  ajouter(e);
});
/** L'app PC (WebKit) voit tout stylet comme une souris : elle envoie elle-même chaque point, avec sa pression. */
let stylo = null; const point = (x, y, f) => { const p = versMondePt(x, y); return [Math.round(p.x * 10) / 10, Math.round(p.y * 10) / 10, Math.round(f * 100) / 100]; };
/** Le stylet se croit parfois encore posé une fois levé : il bouge, mais sa pression ne varie plus du tout. Une main ne fait jamais ça. Rend combien de points sont de trop. */
const enLair = ({ pts, fige, f }) => f <= 0 || f >= 1 ? 0 : fige + 1 >= pts.length ? (pts.length >= 4 ? pts.length : 0) : fige >= 8 ? fige : 0;
/** Le stylet qui frôle entre deux lettres touche moins de 30 ms ; le point le plus vif fait à la main, 37 (mesuré sur 270 traits). */
const FROLE = 30, poses = pts => pts.frole ? [] : pts.enlair ? pts.slice(0, -pts.enlair) : pts;
window.ardoisePoints = (pose, l, duree = -1) => {
  if (pose) stylo = { pts: [], pris: false, fige: 0, f: null }; if (!stylo) return;
  for (let i = 0; i + 2 < l.length; i += 3) { const q = point(l[i], l[i + 1], l[i + 2]), d = stylo.pts.at(-1); if (!d || d[0] !== q[0] || d[1] !== q[1]) { stylo.pts.push(q); stylo.fige = l[i + 2] === stylo.f ? stylo.fige + 1 : 0; stylo.f = l[i + 2]; stylo.pts.enlair = enLair(stylo); } }
  if (duree > 0) stylo.pts.frole = duree < FROLE; // 0 : durée inconnue, on garde
  if (geste?.t === 'trait' && geste.pts === stylo.pts) { if (l.length > 2) suivreMain(geste, l.at(-3), l.at(-2)); redessiner(); }
};
/** Le surligneur a partout la même largeur. */
const surligne = (g, l) => g.s ? l.map(([x, y]) => [x, y, .5]) : l;
function redessiner() { geste.image ??= requestAnimationFrame(() => { if (geste?.t === 'trait') { geste.image = null; if (geste.net) return geste.el.setAttribute('d', dTrait(geste.net, geste.e, true, true)); const l = poses(geste.pts); if (l.length) geste.el.setAttribute('d', dTrait(surligne(geste, l), geste.e, false)); else geste.el.removeAttribute('d'); } }); }
// Garder le stylet immobile : le trait devient une forme nette ; bouger encore l'agrandit et la tourne. Comme dans les notes (hold_to_shape.dart).
window.ardoiseFormes = { tenir: true, droites: true }; // ce que l'app a dans ses réglages
const TENU = 550, REPOS = 6, PETITE = 32; // en ms, puis en pixels de l'écran
/** La pression du milieu, la même partout : une forme a un trait égal. */
const egale = (g, l) => { const p = g.pts.map(q => q[2]).filter(q => q != null).sort((a, b) => a - b), f = p.length ? p[p.length >> 1] : .35; return l.map(q => [Math.round(q[0] * 10) / 10, Math.round(q[1] * 10) / 10, f]); };
function montrerForme(g, f) { g.montree = f; g.net = egale(g, points(f, Math.max(1.5, g.e))); redessiner(); }
function suivreMain(g, x, y) {
  g.main = [x, y]; const loin = ([a, b]) => Math.hypot(x - a, y - b);
  if (g.forme) { const m = versMondePt(x, y), d = versMondePt(...g.prise); montrerForme(g, loin(g.prise) <= REPOS ? g.forme : tirer(g.forme, [d.x, d.y], [m.x, m.y])); return; }
  if (!window.ardoiseFormes.tenir || g.repos && loin(g.repos) <= REPOS) return;
  g.repos = [x, y]; clearTimeout(g.minuteur); g.minuteur = setTimeout(() => former(g), TENU);
}
function former(g) {
  if (geste !== g || g.forme) return; const l = poses(g.pts), fin = l.at(-1); if (l.length < 3) return;
  let n = l.length; while (n > 1 && Math.hypot(l[n - 1][0] - fin[0], l[n - 1][1] - fin[1]) * cam.z <= REPOS) n--; // sans le tremblement du stylet posé
  const trait = [...l.slice(0, n), fin]; if (etendue(trait) * cam.z < PETITE) return;
  const f = reconnaitre(trait); if (!f) return; g.forme = f; g.prise = g.main; montrerForme(g, f);
}
/** Une longue ligne tracée presque droite devient droite. */
function redresser(g) { const l = g.pts; if (!window.ardoiseFormes.droites || l.length < 3 || Math.hypot(l[0][0] - l.at(-1)[0], l[0][1] - l.at(-1)[1]) < 5 * g.e * 1.5) return; const f = reconnaitre(l); if (f?.genre === 'ligne') g.net = egale(g, points(f, 24)); }
function ajouter(e) {
  suivreMain(geste, e.clientX, e.clientY); if (geste.forme) return;
  if (geste.natif) return redessiner();
  for (const c of e.getCoalescedEvents?.().length ? e.getCoalescedEvents() : [e]) { const p = versMondePt(c.clientX, c.clientY), q = [Math.round(p.x * 10) / 10, Math.round(p.y * 10) / 10]; if (geste.stylet) q.push(Math.round(c.pressure * 100) / 100); const d = geste.pts.at(-1); if (!d || d[0] !== q[0] || d[1] !== q[1]) geste.pts.push(q); }
  redessiner();
}
function gommer(p) {
  const r = 11 / cam.z;
  for (const [id, o] of eleve) {
    const b = o.boite; if (p.x < b.x - r || p.y < b.y - r || p.x > b.x + b.w + r || p.y > b.y + b.h + r) continue;
    if (o.t === 'texte' || o.pts.some((q, i) => { const a = o.pts[i - 1] ?? q, dx = q[0] - a[0], dy = q[1] - a[1], k = Math.max(0, Math.min(1, ((p.x - a[0]) * dx + (p.y - a[1]) * dy) / (dx * dx + dy * dy || 1))); return Math.hypot(a[0] + dx * k - p.x, a[1] + dy * k - p.y) < r; })) { geste.ids.push(id); geste.restes.push(nu(o)); retirer(id); }
  }
}
function abandonner() { if (geste?.t === 'lasso' || geste?.t === 'deplace') lasso.abandonner(); if (geste?.t === 'trait') { clearTimeout(geste.minuteur); geste.el.remove(); carte?.ecrit(false); } geste = null; }
zone.addEventListener('pointermove', e => {
  if (e.pointerType !== 'touch') dernier = { x: e.clientX, y: e.clientY };
  if (e.pointerType === 'touch' && doigts.has(e.pointerId) && geste?.t === 'glisse') {
    const avant = [...doigts.values()].slice(0, 2).map(d => ({ ...d })); Object.assign(doigts.get(e.pointerId), { x: e.clientX, y: e.clientY });
    const apres = [...doigts.values()].slice(0, 2), c = l => ({ x: l.reduce((s, d) => s + d.x, 0) / l.length, y: l.reduce((s, d) => s + d.y, 0) / l.length }), a = c(avant), b = c(apres);
    glisser(b.x - a.x, b.y - a.y);
    if (apres.length === 2) { const l = ([u, v]) => Math.hypot(u.x - v.x, u.y - v.y); zoomer(l(apres) / (l(avant) || 1), b.x, b.y); }
    return;
  }
  if (!geste || geste.id !== e.pointerId) return;
  if (e.pointerType !== 'touch' && !e.buttons) return lever(e); // levé sans que la page l'ait su : on ne dessine pas en l'air
  if (geste.t === 'glisse') { glisser(e.clientX - geste.x, e.clientY - geste.y); geste.x = e.clientX; geste.y = e.clientY; }
  else if (geste.t === 'trait') ajouter(e);
  else if (geste.t === 'gomme') gommer(versMondePt(e.clientX, e.clientY));
  else if (geste.t === 'lasso') lasso.entourer(versMondePt(e.clientX, e.clientY));
  else if (geste.t === 'deplace') { const p = versMondePt(e.clientX, e.clientY); lasso.deplacer(geste.dx = p.x - geste.x, geste.dy = p.y - geste.y); }
});
function lever(e) {
  doigts.delete(e.pointerId);
  if (geste?.t === 'glisse' && !doigts.size) { geste = null; zone.classList.remove('glisse'); return; }
  if (!geste || geste.id !== e.pointerId) return;
  const g = geste; geste = null; carte?.ecrit(false);
  if (g.t === 'lasso') lasso.fermer();
  if (g.t === 'deplace') { if (Math.hypot(g.dx, g.dy) * cam.z > 3) lasso.poser(g.dx, g.dy); else lasso.oublier(); }
  if (g.t === 'trait') { clearTimeout(g.minuteur); g.el.remove(); g.pts = poses(g.pts); if (g.pts.length) {
    const nom = () => 'e' + Date.now().toString(36) + Math.random().toString(36).slice(2, 4), id = nom(), e = Math.round(g.e * 100) / 100, dessin = { t: 'trait', id: nom(), pts: surligne(g, g.pts), e, ...g.s && { s: 1 } }; if (!g.net) redresser(g);
    if (g.forme) { retenir([{ t: 'gomme', ids: [dessin.id] }]); } // annuler une fois rend ce qui a été dessiné
    const inverse = [{ t: 'gomme', ids: [id] }, ...g.forme ? [dessin] : []]; agir({ t: 'trait', id, pts: g.net ?? dessin.pts, e, ...g.net && { net: 1 }, ...g.s && { s: 1 } }, inverse); } }
  if (g.t === 'gomme' && g.ids.length) { noter({ t: 'gomme', ids: g.ids }); retenir(g.restes); }
}
zone.addEventListener('pointerup', lever); zone.addEventListener('pointercancel', lever);
// Taper à deux doigts annule, à trois doigts rétablit. Un doigt qui bouge, qui traîne, ou la main posée en écrivant ne comptent pas.
let tape = null; const stylets = new Set();
zone.addEventListener('pointerdown', e => {
  if (e.pointerType !== 'touch') { stylets.add(e.pointerId); if (tape) tape.rate = true; return; }
  if (!tape?.poses.size) tape = { t: e.timeStamp, poses: new Map(), n: 0, leve: false, rate: false };
  if (tape.leve || stylets.size || vif(e)) tape.rate = true;
  tape.poses.set(e.pointerId, [e.clientX, e.clientY]); tape.n = Math.max(tape.n, tape.poses.size);
}, true);
zone.addEventListener('pointermove', e => { const p = tape?.poses.get(e.pointerId); if (p && Math.hypot(e.clientX - p[0], e.clientY - p[1]) > 18) tape.rate = true; }, true);
for (const type of ['pointerup', 'pointercancel']) zone.addEventListener(type, e => {
  stylets.delete(e.pointerId); if (!tape?.poses.delete(e.pointerId)) return;
  tape.leve = true; if (type === 'pointercancel') tape.rate = true;
  if (!tape.poses.size && !tape.rate && e.timeStamp - tape.t < 250) { if (outil === 'lire') { /* on lit : rien à annuler par mégarde */ } else if (tape.n === 2) annuler(); else if (tape.n === 3) refaire(); }
});
zone.addEventListener('contextmenu', e => e.preventDefault());
zone.addEventListener('wheel', e => {
  e.preventDefault(); const u = e.deltaMode === 1 ? 24 : 1;
  if (e.ctrlKey || e.metaKey) zoomerDoux(Math.exp(-Math.max(-25, Math.min(25, e.deltaY * u)) * .008), e.clientX, e.clientY);
  else e.shiftKey && !e.deltaX ? glisser(-e.deltaY * u, 0) : glisser(-e.deltaX * u, -e.deltaY * u);
}, { passive: false });

/** Tout est enregistré avant de partir. */
async function partir(ou) { finTexte(); while (sortie.length || envoiEnCours) { if (hors) { if (!voulue) return; mettreDeCote(); break; } await new Promise(r => setTimeout(r, 60)); } garderVue(); await Promise.race([garderImage(), new Promise(r => setTimeout(r, 300))]); location.href = ou; }
$('#vers-hall').addEventListener('click', () => partir(`/hall?cle=${cle}${params.has('tablette') ? '&tablette' : ''}`));
// ---------------------------------------------------------------- chercher un texte

const recherche = creerRecherche({
  contenu,
  sources: () => { aJour(); return [...[...craie.objets.values()].filter(h => h.vu && !h.retire && h.el && h.type !== 'hud' && h.type !== 'figure').map(h => ({ texte: h.el.textContent, boite: versMonde(h.el.getBoundingClientRect()) })), ...[...eleve.values()].filter(o => o.t === 'texte').map(o => ({ texte: o.txt, boite: o.boite }))]; },
  fichiers: () => [...craie.objets.values()].filter(h => h.vu && !h.retire && h.el?.querySelector).flatMap(h => { const m = h.el.matches?.('img') ? h.el : h.el.querySelector('img'), n = m && /\/fichiers\/([^?]+)/.exec(m.src)?.[1]; return n ? [{ nom: decodeURIComponent(n), boite: versMonde(h.el.getBoundingClientRect()) }] : []; }),
  lireFichier: async nom => { const r = await fetch(`/fichiers/${encodeURIComponent(nom.replace(/\.\w+$/, '.txt'))}?cle=${cle}&seance=${seanceId}`); return r.ok ? r.text() : ''; },
  montrer: b => { suivi = true; ailleurs = null; viser(b, { zoomMax: 1, marge: 220 }); suivi = false; majBarre(); },
});
addEventListener('keydown', e => {
  if ((e.ctrlKey || e.metaKey) && !e.shiftKey && e.key.toLowerCase() === 'f') { e.preventDefault(); finTexte(); return recherche.ouvrir(); }
  if ((e.ctrlKey || e.metaKey) && e.key === 'Enter') { e.preventDefault(); return envoyer(); }
  if (edite) { if (e.key === 'Escape') finTexte(); return; }
  if (e.target.closest?.('input, textarea, select')) return;
  if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'z') { e.preventDefault(); return e.shiftKey ? refaire() : annuler(); }
  if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'y') { e.preventDefault(); return refaire(); }
  if ((e.ctrlKey || e.metaKey) && ['+', '=', '-', '0'].includes(e.key)) { e.preventDefault(); if (e.key === '0') visee = null; return zoomerDoux(e.key === '0' ? 1 / cam.z : e.key === '-' ? 1 / 1.2 : 1.2, innerWidth / 2, innerHeight / 2); }
  if (e.ctrlKey || e.metaKey || e.altKey) return;
  if (e.key === ' ') { if (e.target.closest?.('button')) return; e.preventDefault(); if (!e.repeat) { espace = true; espaceServi = false; } return; }
  if (lasso.choisis.length && ['Delete', 'Backspace', 'Escape'].includes(e.key)) { e.preventDefault(); return e.key === 'Escape' ? lasso.oublier() : lasso.effacer(); }
  if (e.key === 'ArrowRight') { e.preventDefault(); return continuer(); }
  if (e.key === 'ArrowLeft') { e.preventDefault(); suivi = true; ailleurs = null; craie.reculer(); majBarre(); return; }
  if (e.key === 'Enter' && !e.target.closest?.('button')) { e.preventDefault(); return envoyer(); }
  if (e.key.length === 1) { const p = versMondePt(dernier.x, dernier.y); choisir('texte'); ouvrirTexte(p.x, p.y - 17 / cam.z); } // la frappe continue dans le texte ouvert
});
addEventListener('keyup', e => { if (e.key !== ' ' || !espace) return; espace = false; if (!espaceServi) continuer(); });
const continuer = () => { if (craie.auPasse() || craie.enPause()) suite(); else if (craie.occupe()) craie.passer(); };
addEventListener('resize', appliquer);

// ---------------------------------------------------------------- le temps de travail

let present = Date.now();
if (!coulisse) {
  for (const t of ['pointerdown', 'pointermove', 'keydown', 'wheel']) addEventListener(t, () => { present = Date.now(); }, { passive: true, capture: true });
  const battre = () => { if (craie.occupe()) present = Date.now(); if (document.visibilityState === 'visible' && Date.now() - present < 4 * 60e3) fetch(`/present?cle=${cle}`, { method: 'POST' }).catch(() => {}); };
  setInterval(battre, 20000); setTimeout(battre, 1500);
}
const el = (tag, cls, txt, parent) => { const e = document.createElement(tag); if (cls) e.className = cls; if (txt != null) e.textContent = txt; parent?.append(e); return e; };
let detailT = null;
const duree = s => s < 60 ? 'moins d’1 min' : s < 3600 ? `${Math.floor(s / 60)} min` : `${Math.floor(s / 3600)} h ${String(Math.floor(s / 60) % 60).padStart(2, '0')}`;
function remplirTemps() {
  const d = detailT, P = $('#detail-temps'); if (!d) return; P.replaceChildren();
  const t0 = Date.now(), midi = new Date().toDateString(), rdv = jour.filter(e => new Date(e.debut).toDateString() === midi || (e.debut < t0 && e.fin > t0));
  if (rdv.length) {
    const h = t => new Date(t).toLocaleTimeString('fr-BE', { hour: '2-digit', minute: '2-digit' }); el('div', 'rubrique', 'Ta journée', P); 
    for (const e of rdv) { const r = el('div', `rdv${e.jour ? '' : e.fin <= t0 ? ' passe' : e.debut <= t0 ? ' la' : ''}`, null, P); el('span', 'h', e.jour ? '' : h(e.debut), r); const x = el('span', 'txt', e.titre, r); const dit = [e.jour ? 'toute la journée' : `jusqu’à ${h(e.fin)}`, e.lieu, e.notes].filter(Boolean).join(' · '); el('small', null, dit, x); }
  }
  const ici = $('#onglet span').textContent, ligne = (nom, val, cls = '') => { const r = el('div', 'ligne ' + cls, null, P); el('span', 'nom', nom, r); el('span', 'val', val, r); return r; };
  const r = el('div', 'rubrique', null, P); el('span', null, 'Travaillé aujourd’hui', r);
  el('div', 'gros', duree(d.s), P);
  Object.entries(d.aujourdhui ?? {}).sort((a, b) => b[1] - a[1]).forEach(([n, s]) => n === d.seance ? ligne(ici, duree(s), 'ici') : ligne(n, duree(s)));
  const t = d.seances?.[d.seance]; if (t != null && t - (d.aujourdhui?.[d.seance] ?? 0) > 30) { el('div', 'rubrique', 'Cette séance, en tout', P); ligne(ici, duree(t), 'ici'); }
  const jours = (d.jours ?? []).slice(-7); if (jours.length > 1) {
    el('div', 'rubrique', 'Les derniers jours', P); const max = Math.max(...jours.map(j => j[1]), 1);
    for (const [j, s] of jours.reverse()) { const l = ligne(new Date(j + 'T12:00').toLocaleDateString('fr-BE', { weekday: 'short', day: 'numeric', month: 'short' }), duree(s)); const b = el('span', 'barre', null); b.append(Object.assign(document.createElement('i'), { style: `width:${s / max * 100}%` })); l.insertBefore(b, l.lastChild); }
  }
}
const volets = () => document.body.classList.toggle('volet-ouvert', !$('#panneau').hidden || !$('#detail-temps').hidden); // une classe, pas « :has » : il serait recalculé à chaque trait
const fermerTemps = () => { $('#detail-temps').hidden = true; $('#temps').setAttribute('aria-expanded', 'false'); volets(); };
$('#temps').addEventListener('click', () => { if ($('#detail-temps').hidden) { fermerPanneau(); remplirTemps(); $('#detail-temps').hidden = false; $('#temps').setAttribute('aria-expanded', 'true'); volets(); } else fermerTemps(); });
addEventListener('keydown', e => { if (e.key === 'Escape') fermerTemps(); });
zone.addEventListener('pointerdown', fermerTemps);
function montrerTemps(x) {
  if (typeof x === 'object' && x) { detailT = x; if (!$('#detail-temps').hidden) remplirTemps(); }
  const s = typeof x === 'number' ? x : x?.s ?? 0, m = Math.floor(s / 60), h = Math.floor(m / 60); $('#temps').hidden = false;
  $('#temps span').textContent = h ? `${h} h ${String(m % 60).padStart(2, '0')}` : `${m} min`;
  $('#temps .min').setAttribute('transform', `rotate(${m % 60 * 6} 12 12)`); $('#temps .h').setAttribute('transform', `rotate(${m / 2 % 360} 12 12)`);
}

// ---------------------------------------------------------------- où on en est : le plan de la séance, le programme d'examen

let programme = null, jour = [], vuSituer = '';
const pointsProg = () => programme ? programme.chapitres.flatMap(c => c.items) : [];
const OU = 'ardoise-ou'; // l'étape où il en était : écrite dans le bandeau dès l'ouverture, avant que la séance soit rejouée
function rappelerOu() {
  try { const o = JSON.parse(localStorage.getItem(OU) ?? '{}'); if (o.id === seanceId) $('#ou .ou').textContent = o.texte; } catch { /* stockage refusé */ }
  const l = pointsProg(); $('#ou .compte').textContent = programme ? `✓ ${l.filter(i => i.etat === 'x').length}/${l.length}` : '';
}
function majSituer(force = false) {
  if (!carte && !force) return; // la séance se rejoue encore : les étapes défileraient
  const s = craie.situation(), cle = JSON.stringify([s.plan?.titre, s.plan?.items.map(i => i.etat + i.n + i.titre + !!i.boite), s.courant?.n, s.courant?.titre, programme]);
  if (cle === vuSituer && !force) return; vuSituer = cle;
  const l = pointsProg(), faits = l.filter(i => i.etat === 'x').length;
  $('#ou .ou').textContent = s.courant ? `${s.courant.N ? `${s.courant.n}/${s.courant.N} · ` : ''}${s.courant.titre}` : s.plan ? s.plan.titre : programme ? 'Ton programme' : '';
  $('#ou .compte').textContent = programme ? `✓ ${faits}/${l.length}` : '';
  try { localStorage.setItem(OU, JSON.stringify({ id: seanceId, texte: $('#ou .ou').textContent })); } catch { /* stockage refusé */ }
  if (!$('#panneau').hidden) remplirPanneau();
}
function aller(b) { fermerPanneau(); if (!b) return; suivi = true; viser({ x: b.x - 40, y: b.y - 30, w: Math.max(b.w, 700) + 80, h: Math.min(b.h, 700) + 60 }, { zoomMax: 1 }); }
function remplirPanneau(neuf) {
  const s = craie.situation(), P = $('#panneau'), haut = P.scrollTop; P.replaceChildren();
  { const b = el('button', 'etape etroit', null, P); b.type = 'button'; el('span', 'signe', null, b).append($('#chercher svg').cloneNode(true)); el('span', 'txt', 'Chercher sur ce tableau', b); b.addEventListener('click', () => { fermerPanneau(); recherche.ouvrir(); }); }
  if (s.plan) {
    const t = el('button', 'etape rubrique', 'Le plan d’aujourd’hui', P); t.type = 'button'; t.title = 'Aller au plan'; t.addEventListener('click', () => aller(s.plan.boite));
    const ul = el('div', 'bloc etapes', null, P);
    for (const it of s.plan.items) {
      const b = el('button', 'etape ' + it.etat, null, ul); b.type = 'button';
      el('span', 'signe', it.etat === 'fait' ? '✓' : it.etat === 'encours' ? '●' : String(it.n), b); el('span', 'txt', it.titre, b); if (it.etoile) el('span', 'etoile', '★', b);
      if (it.boite) { b.title = 'Y aller'; b.addEventListener('click', () => aller(it.boite)); } else b.disabled = true;
    }
  } else if (s.courant) { const b = el('button', 'etape encours', null, P); b.type = 'button'; el('span', 'signe', '●', b); el('span', 'txt', s.courant.titre, b); b.addEventListener('click', () => aller(s.courant.boite)); }
  if (programme) {
    const l = pointsProg(), faits = l.filter(i => i.etat === 'x').length, vus = l.filter(i => i.etat === '~').length, ajd = new Set(s.aujourdhui);
    el('div', 'rubrique', 'Les points à maîtriser', P);
    const D = el('div', 'bloc', null, P), d = el('div', 'prog', null, D); el('div', 'prog-titre', programme.titre, d);
    el('div', 'jauge', null, d).append(Object.assign(document.createElement('i'), { style: `width:${l.length ? faits / l.length * 100 : 0}%` }));
    el('div', 'legende', `✓ ${faits} maîtrisé${faits > 1 ? 's' : ''} · ◐ ${vus} vu${vus > 1 ? 's' : ''} · sur ${l.length}${l.some(i => i.etoile) ? ' · ★ tombe souvent' : ''}`, d);
    for (const c of programme.chapitres) {
      const det = el('details', null, null, D), f = c.items.filter(i => i.etat === 'x').length;
      det.open = c.items.some(i => ajd.has(i.n) || i.n === neuf) || (!ajd.size && c === programme.chapitres.find(k => k.items.some(i => i.etat !== 'x')));
      const sm = el('summary', null, null, det); el('span', null, c.titre, sm); el('small', null, `${f}/${c.items.length}`, sm);
      for (const i of c.items) {
        const r = el('div', `pt ${i.etat === 'x' ? 'x' : i.etat === '~' ? 'vu' : 'av'}${ajd.has(i.n) ? ' ajd' : ''}${i.n === neuf ? ' neuf' : ''}`, null, det);
        el('span', 'signe', i.etat === 'x' ? '✓' : i.etat === '~' ? '◐' : '○', r); el('span', 'txt', i.texte, r); if (i.etoile) el('span', 'etoile', '★', r);
      }
    }
  }
  P.scrollTop = haut; const n = P.querySelector('.neuf'); if (n) n.scrollIntoView({ block: 'nearest' });
}
function ouvrirPanneau() { fermerTemps(); remplirPanneau(); $('#panneau').hidden = false; $('#ou').setAttribute('aria-expanded', 'true'); volets(); }
function fermerPanneau() { $('#panneau').hidden = true; $('#ou').setAttribute('aria-expanded', 'false'); volets(); }
$('#ou').addEventListener('click', () => $('#panneau').hidden ? ouvrirPanneau() : fermerPanneau());
addEventListener('keydown', e => { if (e.key === 'Escape' && !$('#panneau').hidden) fermerPanneau(); });
zone.addEventListener('pointerdown', () => { if (!$('#panneau').hidden) fermerPanneau(); fermerTemps(); });
$('#chercher').addEventListener('click', e => { fermerPanneau(); fermerTemps(); recherche.ouvrir(); e.currentTarget.blur(); });
/** Un point du programme vient d'être coché : il le voit. */
function feter({ n, etat: e }) {
  const i = pointsProg().find(x => x.n === n); if (!i) return;
  const b = $('#bravo'); b.className = e === 'x' ? '' : e === '~' ? 'vu' : 'non'; b.textContent = `${e === 'x' ? '✓ Maîtrisé' : e === '~' ? '◐ Vu, à consolider' : '○ À revoir'} : ${i.texte}`; b.hidden = false;
  b.getAnimations().forEach(a => a.cancel()); b.animate([{ opacity: 0, transform: 'translateY(-8px) scale(.97)' }, { opacity: 1, transform: 'none' }], { duration: 320, easing: 'cubic-bezier(.2,.9,.3,1.2)' });
  const c = $('#ou .compte'); c.animate([{ transform: 'scale(1)' }, { transform: 'scale(1.35)' }, { transform: 'scale(1)' }], { duration: 600, easing: 'ease-out' });
  if (!$('#panneau').hidden) remplirPanneau(n);
  clearTimeout(feter.t); feter.t = setTimeout(() => b.animate([{ opacity: 1 }, { opacity: 0 }], { duration: 450 }).finished.then(() => { b.hidden = true; }), 6000);
}
if (!coulisse) setInterval(() => majSituer(), 500);

/** La même couleur que le dossier du cours dans l'app (lib/atlas/ui/course_color.dart). */
const COURS = { chimi: '#7a463b', electron: '#77602f', electr: '#3c556e', magnet: '#3c556e', physi: '#46604f', onde: '#46604f', optique: '#46604f', mecani: '#46604f', math: '#5a4d70', analyse: '#5a4d70', algebre: '#5a4d70', info: '#2f6163', program: '#2f6163', dessin: '#7b3f55' }, AUTRES = ['#77602f', '#7a463b', '#46604f', '#3c556e', '#5a4d70', '#7b3f55', '#2f6163'];
function nommerOnglet(cours, seance) {
  const nom = cours?.nom ?? seance, d = cours?.dossier, plat = (d ?? '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase(); let s = 7; for (const c of plat) s = (s * 31 + c.charCodeAt(0)) & 0x3fffffff;
  $('#onglet span').textContent = nom; $('#onglet').title = d ? `${d} · ${nom}` : nom; $('#onglet').hidden = !nom;
  $('#onglet i').style.setProperty('--cours', !d ? '#4f5b69' : Object.entries(COURS).find(([k]) => plat.includes(k))?.[1] ?? AUTRES[s % AUTRES.length]);
}

// ---------------------------------------------------------------- la mini-carte

function ouvrirCarte() {
  carte = creerCarte({ objets: () => craie.objets.values(), eleve: () => eleve, vue, regarder(x, y, vite) {
    suivi = false; ailleurs = null; const c = { z: cam.z, x: x - innerWidth / cam.z / 2, y: y - innerHeight / cam.z / 2 };
    if (vite || matchMedia('(prefers-reduced-motion: reduce)').matches) { vol++; cible = null; Object.assign(cam, c); appliquer(); } else volerVers(c, 280);
  } });
  majSituer(); setTimeout(() => carte.relever(), 200); setInterval(() => { if (!document.hidden && !geste) carte.verifier(); }, 1500);
}

// ---------------------------------------------------------------- charger, suivre le direct

const policesPretes = Promise.all([...document.fonts].map(f => f.load().catch(() => {})));

/** Rejoue le journal d'un coup. En direct, un script inachevé reprend où il en était. */
async function rejouer(journal, avances, { limiter = false } = {}) {
  zone.classList.add('ouvre'); aDessiner = []; if (coulisse) encre.style.display = 'none'; // sinon chaque mesure du cours recalculerait aussi l'encre
  let souffle = performance.now();
  const coupes = new Map(journal.filter(e => e.t === 'coupe').map(e => [e.id, e.n])); if (!coulisse) craie.rouvrir(true);
  for (const e of journal) {
    if (!coulisse && performance.now() - souffle > (image?.children.length > 1 ? 30 : 150)) { await new Promise(ok => setTimeout(ok)); souffle = performance.now(); } // on peut déjà bouger dans l'image
    if (e.t === 'code') {
      const a = avances[e.id], places = { ...a?.places };
      if (coupes.has(e.id)) { await craie.jouer(e, { instant: true, limite: coupes.get(e.id), silence: true, places }); craie.couper(e.id); }
      else if (a?.fini || (coulisse && !limiter)) await craie.jouer(e, { instant: true, silence: true, places });
      else if (coulisse) { await craie.jouer(e, { instant: true, limite: a?.n ?? 0, silence: true, places }); }
      else craie.jouer(e, { rejoue: a?.n ?? 0, places });
    } else if (e.t === 'geste') await craie.geste(e);
    else appliquerEleve(e);
  }
  if (coulisse) { zone.classList.remove('ouvre'); if (!limiter) craie.voiler(avances); } else craie.rouvrir(false);
}

if (coulisse) {
  const TYPES = new Set(['texte', 'formule', 'figure', 'html', 'étiquette', 'place']);
  const r = b => ({ x: Math.round(b.x), y: Math.round(b.y), w: Math.round(b.w), h: Math.round(b.h) });
  const nom = h => `${h.id} (${h.type}${h.apercu ? ` « ${h.apercu.slice(0, 32)} »` : ''})`;
  function alertes(neufs) {
    const l = [], tous = [...craie.objets.values()].filter(h => !h.retire && !h.fig?.retire && TYPES.has(h.type));
    const inter = (a, b) => { const w = Math.min(a.x + a.w, b.x + b.w) - Math.max(a.x, b.x), h = Math.min(a.y + a.h, b.y + b.h) - Math.max(a.y, b.y); return w > 3 && h > 3 ? w * h : 0; };
    const vus = new Set();
    for (const h of neufs) {
      if (h.retire || h.fig?.retire || !TYPES.has(h.type)) continue; const b = h.boite;
      if (!b.w || !b.h) { l.push(`${nom(h)} a une taille nulle`); continue; }
      if (h.fig) { const f = h.fig.boite; if (b.x < f.x - 12 || b.y < f.y - 12 || b.x + b.w > f.x + f.w + 12 || b.y + b.h > f.y + f.h + 12) l.push(`${nom(h)} déborde de sa figure ${h.fig.id}`); }
      if (h.type === 'formule' && b.w > 1000) l.push(`${nom(h)} est très large (${Math.round(b.w)} px)`);
      for (const o of tous) {
        if (o === h || vus.has(o) || o.fig !== h.fig) continue; // les étiquettes se comparent dans leur figure
        const c = o.boite, s = inter(b, c); if (s > 60 && s > .06 * Math.min(b.w * b.h, c.w * c.h)) l.push(`${nom(h)} chevauche ${nom(o)}`);
      }
      vus.add(h);
      for (const [id, o] of eleve) if (inter(b, o.boite) > 60) { l.push(`${nom(h)} recouvre l'écriture de l'élève (${id})`); break; }
      for (const c of resultats) if (inter(b, c.boite) > 60) { l.push(`${nom(h)} recouvre le résultat « ${c.texte} » de la calculatrice`); break; }
    }
    // une ligne ou une flèche ne passe jamais sur un mot : on suit son tracé réel, courbure comprise
    const mots = [...craie.objets.values()].filter(h => !h.retire && !h.fig?.retire && ['texte', 'formule', 'étiquette'].includes(h.type) && h.boite.w), nouveaux = new Set(neufs);
    for (const f of craie.objets.values()) {
      if (f.retire || f.fig?.retire || !['ligne', 'fleche'].includes(f.type)) continue;
      const cibles = mots.filter(m => nouveaux.has(f) || nouveaux.has(m)); if (!cibles.length) continue;
      aJour(); const p = f.el.querySelectorAll('path')[1], L = p.getAttribute('d') ? p.getTotalLength() : 0, M = p.getScreenCTM(); if (!L || !M) continue;
      const n = Math.max(2, Math.ceil(L / 3)), pts = Array.from({ length: n + 1 }, (_, i) => { const q = p.getPointAtLength(L * i / n).matrixTransform(M); return versMondePt(q.x, q.y, scene ?? cam); });
      for (const m of cibles) {
        const b = m.boite, mx = Math.min(6, b.w * .15), my = b.h * .22;
        const dedans = pts.filter(q => q.x > b.x + mx && q.x < b.x + b.w - mx && q.y > b.y + my && q.y < b.y + b.h - my).length * L / n;
        if (dedans > (m.type === 'étiquette' ? 7 : 24)) l.push(`${f.id} (${f.type}) passe sur ${nom(m)}`);
      }
    }
    return [...new Set(l)].slice(0, 25);
  }
  /** Les ajouts de l'élève, groupés par proximité et situés par rapport à mes objets. */
  function decrire(ids) {
    const groupes = [];
    for (const id of ids) {
      const o = eleve.get(id); if (!o) continue; const b = o.boite;
      if (o.t === 'texte') { groupes.push({ texte: o.txt, b: { ...b } }); continue; }
      const pres = groupes.filter(g => !g.texte && b.x < g.b.x + g.b.w + 70 && b.x + b.w > g.b.x - 70 && b.y < g.b.y + g.b.h + 45 && b.y + b.h > g.b.y - 45);
      const g = { ids: [id, ...pres.flatMap(q => q.ids)], traits: 1 + pres.reduce((s, q) => s + q.traits, 0), b: craie.union([b, ...pres.map(q => q.b)]) };
      pres.forEach(q => groupes.splice(groupes.indexOf(q), 1)); groupes.push(g);
    }
    // un résultat fait partie de la ligne : une coche se pose après lui, pas dessus
    for (const g of groupes) if (g.ids) { const c = resultats.filter(c => c.ids.some(id => g.ids.includes(id))); if (c.length) { g.calculs = c.map(({ latex, texte }) => ({ latex, texte })); g.b = craie.union([g.b, ...c.map(x => x.boite)]); } }
    const mes = [...craie.objets.values()].filter(h => h.vu && !h.retire && !h.fig?.retire && h.boite.w);
    return groupes.map(g => {
      const d = o => { const c = o.boite; return Math.hypot(Math.max(0, c.x - g.b.x - g.b.w, g.b.x - c.x - c.w), Math.max(0, c.y - g.b.y - g.b.h, g.b.y - c.y - c.h)); };
      const pres = mes.map(o => [d(o), o]).filter(([k]) => k < 90).sort((a, b) => a[0] - b[0] || a[1].boite.w * a[1].boite.h - b[1].boite.w * b[1].boite.h).slice(0, 4);
      return { ...(g.texte ? { texte: g.texte } : { traits: g.traits }), ...g.calculs && { calculs: g.calculs }, boite: r(g.b), pres: pres.map(([k, o]) => (k === 0 ? 'sur ' : 'près de ') + nom(o)) };
    });
  }
  window.coulisse = {
    async charger({ journal, avances, limiter, seance, tailles, calculs = [] }) { seanceId = seance ?? ''; craie.tailles(tailles ?? {}); await policesPretes; await rejouer(journal, avances, { limiter }); dessinerTraits(); for (const c of calculs) { const el = poserResultat(contenu, c); resultats.push({ ...c, boite: { x: c.x, y: c.y - c.h * .8, w: el.offsetWidth, h: c.h * 1.6 } }); } return true; },
    async repeter(entree) {
      const depart = craie.depart(); let ctx, err = null; try { ctx = await craie.jouer(entree, { instant: true, silence: true, lever: true }); } catch (e) { err = e.message; ctx = e.ctx; }
      const n = (ctx?.neufs ?? []).filter(h => !h.retire), zoneNeuve = n.map(h => h.boite).filter(b => b.w || b.h);
      if (ctx && !err) {
        const nb = n.filter(h => h.type === 'texte' && !h.cadre).length;
        if (nb > 4 && !n.some(h => h.type !== 'texte' && h.type !== 'étiquette' && h.type !== 'place')) ctx.conseils.push('que du texte : montre avec un dessin, une figure ou un outil');
        if (nb > 3 && !ctx.pauses && !ctx.question) ctx.conseils.push('ni pause ni question : coupe avec « await t.suite() » ou finis par t.question(…)');
      }
      return { depart, decisions: ctx?.prises ?? [], tailles: ctx?.mesures ?? [], notes: ctx?.notes ?? [], conseils: ctx?.conseils ?? [], erreur: err, objets: n.filter(h => !h.fig && h.type !== 'étiquette' || /\D\.|^[^s]|^s[^\d]/.test(h.id)).map(h => ({ id: h.id, type: h.type, apercu: h.apercu, ...r(h.boite) })), alertes: err ? [] : alertes(n), cadre: zoneNeuve.length ? r(craie.union(zoneNeuve)) : null };
    },
    decrire, mesures: () => craie.mesures(),
    /** Cadre une zone (coordonnées du tableau) dans la fenêtre, à l'échelle z. */
    cadrer({ x, y, z }) { Object.assign(cam, { x, y, z }); appliquer(); return new Promise(ok => { requestAnimationFrame(() => requestAnimationFrame(() => ok(true))); setTimeout(() => ok(true), 400); }); /* un écran éteint ne dessine plus : on n'attend pas */ },
    etendue() { const l = [...craie.objets.values()].filter(h => h.vu && !h.retire).concat([...eleve.values()], resultats).map(h => h.boite).filter(b => b.w || b.h); return l.length ? r(craie.union(l)) : { x: 0, y: 0, w: 800, h: 500 }; },
    carte() { return { claude: [...craie.objets.values()].filter(h => !h.fig && h.vu && !h.retire && h.type !== 'étiquette' && TYPES.has(h.type) && h.boite.w).map(h => ({ id: h.id, type: h.type, apercu: h.apercu, ...r(h.boite) })), eleve: decrire([...eleve.keys()]) }; },
    boite: ref => r(craie.boite(ref)),
  };
} else {
  const MA_VERSION = /\/(v-[0-9a-f]{12})\//.exec(import.meta.url)?.[1], enAttente = deCote(), sansCopie = sessionStorage.getItem('ardoise-sans-copie'); sessionStorage.removeItem('ardoise-sans-copie');
  const retour = JSON.parse(sessionStorage.getItem('ardoise-vue') ?? 'null'); sessionStorage.removeItem('ardoise-vue');
  let demarre = false, demandee = false, locale = null, flux = null;
  let tampon = null; // ce qui arrive en direct pendant qu'on rattrape le serveur

  /** Affiche un tableau entier, qu'il vienne du serveur ou de la copie de l'appareil. */
  async function ouvrir(d, journalComplet) {
    seanceId = d.id; if (d.temps) montrerTemps(d.temps); programme = d.programme ?? null; jour = d.jour ?? []; nommerOnglet(d.cours, d.seance); if (!carte) rappelerOu(); // le bandeau est entier avant tout le reste
    const v = retour?.seance === d.seance ? remettreVue(retour.vue) : remettreVue(); ouvrirImage();
    const journal = await journalComplet(); document.title = `${d.seance} — Ardoise`;
    craie.tailles(d.tailles ?? {}); await policesPretes;
    const envois = journal.findLastIndex(x => x.t === 'envoi');
    journal.slice(envois + 1).forEach(x => { if (x.t === 'trait' || x.t === 'texte') { depuisEnvoi.push(x.id); neuf = true; } });
    await rejouer(journal, d.avances); attente.splice(0).forEach(entrer); attente = null;
    if (retour?.seance !== d.seance) suivreDepuis(v);
    dessinerTraits(); oterImage(); majBarre(); ouvrirCarte(); aImager = setTimeout(garderImage, 1200);
  }
  /** Le tableau tel que l'appareil l'a gardé, avec ce que l'élève a écrit sans réseau. Tout de suite, sans attendre le serveur. */
  async function ouvrirCopie(id) {
    const c = id && !sansCopie && await copie(id); if (!c?.fiche || demarre || locale) return false;
    const ecrits = enAttente.filter(x => x.seance === id).flatMap(x => x.entrees.map(e => ({ ...e, cid: x.cid }))), connus = new Set(c.journal.map(e => e.id));
    locale = { id, n: c.journal.length, avances: c.fiche.avances }; $('#manque')?.remove();
    locale.prete = ouvrir({ ...c.fiche, id }, async () => c.journal.concat(ecrits.filter(e => e.t !== 'trait' || !connus.has(e.id)))); await locale.prete; return true;
  }
  /** Rien sur l'appareil et pas de réseau : on le dit, et on attend. */
  function manque() {
    if ($('#manque') || locale || demarre) return; const p = el('div', null, null, document.body); p.id = 'manque';
    el('b', null, 'Pas de réseau', p); el('span', null, 'Cette Ardoise n’est pas encore gardée sur cet appareil. Elle s’ouvrira dès que tu es connecté.', p);
  }
  async function suiteDuJournal(d) {
    while (!d.journal) {
      try { const r = await fetch(`/journal?cle=${cle}&id=${encodeURIComponent(d.id)}&de=${d.la}&a=${d.total}`); if (r.status === 409) return location.reload(); if (r.ok) d.journal = await r.json(); } catch { /* coupure : on réessaie */ }
      if (!d.journal) await new Promise(ok => setTimeout(ok, 1000));
    }
    return d.journal;
  }
  const refaire = async id => { sessionStorage.setItem('ardoise-sans-copie', '1'); await oublier(id); location.reload(); };
  let aCopier = 0; const copierBientot = (ms = 20000) => { clearTimeout(aCopier); aCopier = setTimeout(() => geste ? copierBientot() : rafraichir(seanceId, cle, Date.now()), ms); }; // un gros tableau s'écrit en 0,1 s : jamais pendant qu'on écrit
  /** La copie est déjà à l'écran : on n'ajoute que ce qui s'est passé depuis. */
  async function rattraper(d) {
    tampon = []; await locale.prete; if (d.id !== locale.id) return location.reload(); if (d.la !== locale.n) return refaire(d.id);
    const neufs = (await suiteDuJournal(d)).filter(e => e.cid !== cid && !(e.t === 'trait' && eleve.has(e.id))), scripts = new Set(neufs.filter(e => e.t === 'code').map(e => e.id));
    programme = d.programme ?? null; jour = d.jour ?? []; montrerTemps(d.temps ?? 0); nommerOnglet(d.cours, d.seance); majSituer(true); craie.tailles(d.tailles ?? {});
    if (neufs.length) {
      const dernier = dernierObjet()?.id ?? ''; await rejouer(neufs, d.avances); dessinerTraits(); zone.classList.remove('ouvre');
      for (const e of neufs) if (e.t === 'coupe' && !scripts.has(e.id)) craie.couper(e.id); if (suivi) suivreDepuis({ dernier });
    }
    for (const [id, a] of Object.entries(d.avances ?? {})) if (!scripts.has(id) && a.n > (locale.avances[id]?.n ?? 0)) craie.rattraper(id, a.n);
    const l = tampon; tampon = null; l.forEach(entrer); majBarre();
  }
  async function depart(d) {
    if (demarre) return d.id === seanceId ? recharger() : partirAilleurs(); // reconnexion : le journal fait foi. Une autre Ardoise ouverte entre-temps : on la suit, on ne la ferme pas à tout le monde
    if (voulue && d.id !== voulue) { // une autre Ardoise est ouverte sur le serveur : on demande la nôtre, une seule fois
      if (demandee) return; demandee = true;
      while (document.hidden) await new Promise(ok => document.addEventListener('visibilitychange', ok, { once: true })); // personne ne la regarde : on ne dérange pas
      try { const r = await fetch(`/ouvrir?cle=${cle}`, { method: 'POST', body: JSON.stringify({ id: voulue }) }); if (r.ok) return relier(); } catch { /* coupure */ }
      demandee = false; return;
    }
    if (d.version && MA_VERSION && d.version !== MA_VERSION && !params.has('frais')) { while (geste || sortie.length || envoiEnCours) await new Promise(r => setTimeout(r, 150)); return location.replace(`/?${new URLSearchParams([...params, ['frais', '1']])}`); } // l'appareil a gardé la page d'avant une mise à jour
    demarre = relie = true; $('#manque')?.remove(); renvoyer(); // ce qui a été écrit sans réseau, les fois d'avant
    etat = d.etat; phrase = d.phrase ?? ''; appelable = !!d.appelable; qui = d.prof ?? qui;
    if (locale) await rattraper(d);
    else await ouvrir({ ...d, temps: d.temps ?? 0 }, async () => {
      const j = await suiteDuJournal(d); if (!d.la) return j;
      const c = await copie(d.id); if (c?.sceau !== undefined && c.journal.length === d.la) return c.journal.concat(j); await refaire(d.id); return new Promise(() => {});
    });
    copierBientot(1500);
  }
  /** Recharge sans rien perdre : ni un trait en cours, ni un envoi en attente, ni l'endroit regardé. */
  async function recharger(garder = true) {
    finTexte(); while (geste || sortie.length || envoiEnCours) await new Promise(r => setTimeout(r, 150));
    if (garder) sessionStorage.setItem('ardoise-vue', JSON.stringify({ seance: document.title.replace(/ — Ardoise$/, ''), vue: { x: cam.x + innerWidth / cam.z / 2, y: cam.y + innerHeight / cam.z / 2, z: cam.z, zBase, suivi } }));
    location.reload();
  }
  const entrer = e => { copierBientot(); if (e.cid === cid || (e.t === 'trait' && eleve.has(e.id))) return;
    if (e.t === 'trait' || e.t === 'texte' || e.t === 'gomme') neuf = true; else if (e.t === 'envoi') { neuf = false; depuisEnvoi = []; } // écrit sur un autre écran
    if (e.t === 'code') craie.jouer(e); else if (e.t === 'coupe') craie.couper(e.id); else if (e.t === 'geste') craie.geste(e); else appliquerEleve(e); };
  /** Une autre Ardoise vient d'être ouverte : on la suit, sans redemander la nôtre. */
  async function partirAilleurs() { if (!voulue) return recharger(false); finTexte(); while (geste || sortie.length || envoiEnCours) await new Promise(r => setTimeout(r, 150)); location.replace(`/?cle=${cle}`); }
  let carteTablette = null;
  async function relier() {
    const garde = sansCopie ? '' : await sceaux(); flux?.close(); const f = flux = new EventSource(`/flux?cle=${cle}&cid=${cid}&garde=${encodeURIComponent(garde)}`);
    flux.addEventListener('depart', e => depart(JSON.parse(e.data)));
    flux.addEventListener('entree', e => { const d = JSON.parse(e.data); const file = tampon ?? attente; file ? file.push(d) : entrer(d); });
    flux.addEventListener('etat', e => { const d = JSON.parse(e.data); etat = d.etat; phrase = d.phrase ?? ''; majBarre(); });
    flux.addEventListener('avance', e => { const d = JSON.parse(e.data); if (d.cid !== cid) craie.rattraper(d.id, d.n); });
    flux.addEventListener('temps', e => montrerTemps(JSON.parse(e.data)));
    flux.addEventListener('programme', e => { const d = JSON.parse(e.data); programme = d && { titre: d.titre, note: d.note, chapitres: d.chapitres }; majSituer(true); if (d?.coche) feter(d.coche); });
    flux.addEventListener('jour', e => { jour = JSON.parse(e.data); if (!$('#detail-temps').hidden) remplirTemps(); });
    flux.addEventListener('changement', () => demarre ? partirAilleurs() : voulue && relier());
    flux.addEventListener('tablette', e => {
      const { svg } = JSON.parse(e.data); carteTablette?.remove(); carteTablette = null; if (!svg || params.has('tablette')) return;
      carteTablette = document.createElement('button'); carteTablette.className = 'carte-tablette'; carteTablette.innerHTML = svg; carteTablette.append('Scanne-moi avec ta tablette (Tailscale allumé). Clique ici pour fermer.');
      carteTablette.addEventListener('click', () => { carteTablette.remove(); carteTablette = null; }); document.body.append(carteTablette);
    });
    flux.onopen = () => { hors = false; };
    flux.onerror = () => { hors = true; majBarre(); if (!demarre && !locale) ouvrirDerniere(); if (f.readyState === 2) setTimeout(() => flux === f && relier(), 5000); }; // fermé pour de bon : le serveur redémarre peut-être
  }
  async function ouvrirDerniere() { if (!await ouvrirCopie(voulue || (await copies()).sort((a, b) => b.vu - a.vu)[0]?.id)) manque(); }
  // sur la tablette, le premier contact passe en plein écran
  if (params.has('tablette')) addEventListener('pointerup', () => document.documentElement.requestFullscreen?.({ navigationUI: 'hide' }).catch(() => {}), { once: true });
  if (voulue) ouvrirCopie(voulue);
  await renvoyer(); relier();
}
appliquer(); majBarre();
