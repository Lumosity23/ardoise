// Le serveur : garde le journal de la séance, relie Claude (la commande) et l'élève (le navigateur).
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { createHash, randomBytes } from 'node:crypto';
import zlib from 'node:zlib';
import { execFileSync } from 'node:child_process';
import { pipeline } from 'node:stream';
import { fileURLToPath } from 'node:url';
import { Chrome, Coulisse } from './coulisse.js';
import { creerHall, Refus } from './hall.js';
import { creerAppareils } from './appareils.js';
import { guide } from './bin/guide.js';
import { creerClaude } from './claude.js';
import { creerAccueil } from './accueil.js';
import { creerEntrainement } from './entrainement.js';
import { creerCartes } from './cartes.js';
import { creerNotes } from './notes.js';
import { livrer } from './livrer.js';
import { creerCours } from './cours.js';
import { creerApp } from './app.js';
import qrcode from './web/vendor/qrcode.mjs';

const ICI = path.dirname(fileURLToPath(import.meta.url));
const SEANCES = path.resolve(process.env.ARDOISE_SEANCES || path.join(ICI, 'seances'));
const CONFIG = process.env.ARDOISE_CONFIG || path.join(os.homedir(), '.config', 'ardoise');
const OUTILS = process.env.ARDOISE_OUTILS || path.join(ICI, 'outils');
const ELEVE = process.env.ARDOISE_ELEVE || path.join(ICI, 'eleve');
const PORT = +(process.env.ARDOISE_PORT || 7420);
/** Sur un serveur : l'adresse https que voient les appareils. Ils entrent alors par un cookie ; la clé d'adresse ne vaut plus que sur la machine même. */
const PUBLIC = (process.env.ARDOISE_PUBLIC || '').replace(/\/$/, ''), ECOUTE = process.env.ARDOISE_ECOUTE || '127.0.0.1';
const TYPES = { '.txt': 'text/plain; charset=utf-8', '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.mjs': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.woff2': 'font/woff2', '.png': 'image/png', '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.webp': 'image/webp', '.gif': 'image/gif', '.svg': 'image/svg+xml', '.wasm': 'application/wasm', '.json': 'application/json', '.webmanifest': 'application/manifest+json' };

fs.mkdirSync(CONFIG, { recursive: true, mode: 0o700 }); for (const d of [SEANCES, OUTILS, ELEVE]) fs.mkdirSync(d, { recursive: true });
const fCles = path.join(CONFIG, 'cles.json');
if (!fs.existsSync(fCles)) fs.writeFileSync(fCles, JSON.stringify({ prof: randomBytes(18).toString('base64url'), eleve: randomBytes(12).toString('base64url') }), { mode: 0o600 });
const cles = JSON.parse(fs.readFileSync(fCles, 'utf8'));
// le conteneur de Claude trouve ici l'adresse du serveur et sa clé : rien à recopier à la main
if (process.env.ARDOISE_LIEN_PROF) fs.writeFileSync(process.env.ARDOISE_LIEN_PROF, JSON.stringify({ url: process.env.ARDOISE_INTERNE || `http://ardoise:${PORT}`, prof: cles.prof }), { mode: 0o600 });
if (process.env.ARDOISE_OUTILS_LIVRES) livrer(process.env.ARDOISE_OUTILS_LIVRES, OUTILS);
const coulisse = new Coulisse(`http://127.0.0.1:${PORT}/?coulisse&cle=${cles.eleve}`);

// ---------------------------------------------------------------- la séance

const lireJson = (f, d) => { try { return JSON.parse(fs.readFileSync(f, 'utf8')); } catch { return d; } };
const nommer = s => s.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 60) || 'seance';
let S = null;
function charger(nom) {
  const d = path.join(SEANCES, nommer(nom)); fs.mkdirSync(path.join(d, 'fichiers'), { recursive: true }); fs.mkdirSync(path.join(d, 'captures'), { recursive: true });
  const f = path.join(d, 'journal.jsonl'), journal = fs.existsSync(f) ? fs.readFileSync(f, 'utf8').split('\n').filter(Boolean).flatMap(l => { try { return [JSON.parse(l)]; } catch { return []; } }) : [];
  const m = lireJson(path.join(d, 'etat.json'), {});
  S = { nom: m.nom ?? nom, d, f, journal, avances: m.avances ?? {}, lu: m.lu ?? 0, matiere: m.matiere }; garder();
  fs.writeFileSync(path.join(SEANCES, '.derniere'), path.basename(d));
}
const garder = () => fs.writeFileSync(path.join(S.d, 'etat.json'), JSON.stringify({ nom: S.nom, avances: S.avances, lu: S.lu, matiere: S.matiere }));
/** Les tailles de texte des scripts qui ne les ont pas dans le journal : relevées une fois en coulisse, à côté du journal. Sans elles, chaque appareil coupe les lignes à sa façon et l'encre se décale. */
let releve = null;
function tailles() {
  const s = S, f = path.join(s.d, 'tailles.json'), sans = s.journal.filter(e => e.t === 'code' && !e.tailles), dejas = lireJson(f, {});
  if (sans.every(e => dejas[e.id])) return Promise.resolve(dejas);
  return releve ??= coulisse.avec({ journal: s.journal, avances: s.avances, seance: path.basename(s.d) }, c => c.appelle('coulisse.mesures')).then(m => { const t = Object.fromEntries(sans.map(e => [e.id, m[e.id] ?? []])); fs.writeFileSync(f, JSON.stringify(t)); return t; })
    .catch(e => { console.error('tailles', e.message); return dejas; }).finally(() => { releve = null; });
}
function ajouter(e) { e.h = Date.now(); S.journal.push(e); fs.appendFileSync(S.f, JSON.stringify(e) + '\n'); diffuser('entree', e); }
{ const r = path.join(SEANCES, '.derniere'); charger(fs.existsSync(r) ? fs.readFileSync(r, 'utf8') : 'Tableau'); }

// ---------------------------------------------------------------- l'élève

const eleves = new Set(); let etat = 'absent', phrase = '', attente = null, activite = Date.now(), profVu = 0;
const diffuser = (nom, d) => { const s = `event: ${nom}\ndata: ${JSON.stringify(d)}\n\n`; for (const r of eleves) r.write(s); };
/** Le temps de travail : l'écran bat toutes les 20 s tant que l'élève est là. Gardé par jour et par séance. */
const fTemps = path.join(ELEVE, 'temps.json'), temps = lireJson(fTemps, {}); let battement = 0;
function tempsDuJour() {
  const j = new Date().toLocaleDateString('sv-SE');
  if (!temps[j]) { // premier battement du jour : on compte ce qui est déjà dans le journal (trous de plus de 5 min exclus)
    const h = S.journal.filter(e => e.t !== 'code' && new Date(e.h).toLocaleDateString('sv-SE') === j).map(e => e.h); let ms = 0; for (let i = 1; i < h.length; i++) if (h[i] - h[i - 1] < 5 * 60e3) ms += h[i] - h[i - 1];
    temps[j] = { [S.nom]: Math.round(ms / 1000) };
  }
  return Object.values(temps[j]).reduce((a, b) => a + b, 0);
}
const somme = o => Object.values(o ?? {}).reduce((a, b) => a + b, 0);
const duree = s => s < 60 ? 'moins d’1 min' : s < 3600 ? `${Math.floor(s / 60)} min` : `${Math.floor(s / 3600)} h ${String(Math.floor(s / 60) % 60).padStart(2, '0')}`;
/** Le détail que l'élève voit en cliquant sur l'horloge : aujourd'hui séance par séance, chaque séance en tout, les derniers jours. */
function detailTemps() {
  const s = tempsDuJour(), j = new Date().toLocaleDateString('sv-SE'), seances = {};
  for (const d of Object.values(temps)) for (const [n, v] of Object.entries(d)) seances[n] = (seances[n] ?? 0) + v;
  return { s, aujourdhui: temps[j], jours: Object.keys(temps).sort().slice(-14).map(d => [d, Math.round(somme(temps[d]))]), seances, seance: S.nom };
}
/** Le temps de chaque séance sur les sept derniers jours. */
function tempsSemaine() { const l = {}, d = new Date(Date.now() - 6 * 864e5).toLocaleDateString('sv-SE'); for (const [j, s] of Object.entries(temps)) if (j >= d) for (const [n, v] of Object.entries(s)) l[n] = Math.round((l[n] ?? 0) + v); return l; }
function battre() {
  const t = Date.now(), dt = t - battement; tempsDuJour(); const j = temps[new Date().toLocaleDateString('sv-SE')];
  if (dt < 45e3) j[S.nom] = Math.round(((j[S.nom] ?? 0) + dt / 1000) * 10) / 10; // deux écrans ouverts ne comptent qu'une fois
  battement = t; fs.writeFileSync(fTemps, JSON.stringify(temps, null, 1)); diffuser('temps', detailTemps());
}

/** Ce que l'élève lit en bas à droite : l'état, ou une phrase de Claude sur ce qu'il fait. */
const mettre = (e, p = '') => { if (e !== etat || p !== phrase) { etat = e; phrase = p; diffuser('etat', { etat, phrase }); } };
setInterval(() => {
  for (const r of eleves) r.write(': \n\n');
  if (Date.now() - activite > 8 * 60e3 && (phrase || (etat !== 'attend' && etat !== 'absent'))) mettre(attente ? 'attend' : 'absent'); // plus de nouvelles : ne pas faire croire qu'il travaille
}, 20000).unref();

/** Pour la pastille, partout où l'élève est : Claude est-il là, et sur quelle Ardoise ? */
const presence = () => ({ etat, phrase, id: path.basename(S.d), seance: S.nom });
const REVEIL = new Set(['envoi', 'signal', 'erreur']), PERMIS = new Set([...REVEIL, 'trait', 'texte', 'gomme', 'geste']);
function recevoir({ cid, entrees, seance }) {
  if (seance && seance !== path.basename(S.d)) { // un trait parti juste avant un changement d'Ardoise rejoint la sienne
    if (hall.existe(seance)) { const f = path.join(SEANCES, seance, 'journal.jsonl'), la = new Set(); for (const e of deCote(seance).lire()) if (e.t === 'trait') la.add(e.id); else if (e.t === 'gomme') e.ids?.forEach(id => la.delete(id)); fs.appendFileSync(f, (entrees ?? []).filter(e => PERMIS.has(e?.t) && !(e.t === 'trait' && la.has(e.id))).map(e => JSON.stringify({ ...e, cid, h: Date.now() }) + '\n').join('')); }
    return;
  }
  for (const e of entrees ?? []) { if (!PERMIS.has(e?.t) || (e.t === 'trait' && S.journal.findLast(x => (x.t === 'trait' && x.id === e.id) || (x.t === 'gomme' && x.ids?.includes(e.id)))?.t === 'trait')) continue; ajouter({ ...e, cid }); } // un trait renvoyé après une coupure ne compte qu'une fois
  const reveil = S.journal.slice(S.lu).some(e => REVEIL.has(e.t));
  if (reveil && attente) attente(); else if (entrees?.some(e => REVEIL.has(e.t))) diffuser('etat', { etat, phrase });
}

// ---------------------------------------------------------------- Claude

/** Ce que la calculatrice montre sur l'écran de l'élève : à côté du journal, jamais dedans. Un résultat disparaît avec un seul de ses traits. */
const fCalculs = d => path.join(d, 'calculs.json');
function calculsDe(d, journal) {
  const l = lireJson(fCalculs(d), []); if (!l.length) return l;
  const la = new Set(); for (const e of journal) if (e.t === 'trait') la.add(e.id); else if (e.t === 'gomme') e.ids?.forEach(id => la.delete(id));
  return l.filter(c => c.ids.every(id => la.has(id)));
}
function noterCalculs({ seance, poses, retires }) {
  if (seance !== path.basename(S.d)) return; const n = v => Number.isFinite(v) && Math.abs(v) < 1e7, ids = l => Array.isArray(l) && l.length > 0 && l.length <= 80 && l.every(x => typeof x === 'string' && /^[\w-]{1,40}$/.test(x));
  const neufs = (Array.isArray(poses) ? poses : []).filter(c => ids(c?.ids) && n(c.x) && n(c.y) && n(c.h) && c.h > 0 && typeof c.texte === 'string' && c.texte).slice(0, 200).map(({ ids, x, y, h, texte, latex }) => ({ ids, x, y, h, texte: texte.slice(0, 40), latex: String(latex ?? '').replace(/\s+/g, ' ').slice(0, 300) }));
  const pris = new Set(neufs.flatMap(c => c.ids)), partis = new Set((Array.isArray(retires) ? retires : []).map(String)); // une ligne complétée remplace l'ancienne
  const avant = lireJson(fCalculs(S.d), []), l = avant.filter(c => !partis.has(c.ids.join(' ')) && !c.ids.some(id => pris.has(id))).concat(neufs).slice(-400);
  if (JSON.stringify(l) !== JSON.stringify(avant)) { fs.writeFileSync(fCalculs(S.d) + '.part', JSON.stringify(l)); fs.renameSync(fCalculs(S.d) + '.part', fCalculs(S.d)); }
}
const vivant = () => ({ journal: S.journal, avances: S.avances, calculs: calculsDe(S.d, S.journal) });
function photo(buf, nom) { const f = path.join(S.d, 'captures', nom + '.png'); fs.writeFileSync(f, buf); return f; }
const ligneObjet = o => `  ${o.id.padEnd(9)} ${o.type.padEnd(8)} x${o.x} y${o.y} ${o.w}×${o.h}${o.apercu ? `  « ${o.apercu} »` : ''}`;
/** Les derniers objets : `n` sans nom, `nommes` avec un nom choisi par Claude. */
const abreger = (l, n, nommes = 40) => { const auto = o => /^s\d+\.\d+$/.test(o.id), garde = new Set([...l.filter(auto).slice(-n), ...l.filter(o => !auto(o)).slice(-nommes)]), reste = l.length - garde.size; return [...reste ? [`  … ${reste} autres (ardoise etat tout)`] : [], ...l.filter(o => garde.has(o)).map(ligneObjet)]; };
const listeEleve = (l, tout, n = 8) => !l.length ? ['  (rien)'] : [...!tout && l.length > n ? [`  … ${l.length - n} plus anciens (ardoise etat tout)`] : [], ...lignesEleve(tout ? l : l.slice(-n))];
const lignesEleve = l => l.map(g => `  • ${g.texte ? `écrit au clavier : « ${g.texte} »` : `${g.traits} trait${g.traits > 1 ? 's' : ''} à la main (à lire sur l'image)`}${g.calculs ? `, et la calculatrice lui affiche en vert ${g.calculs.map(c => `« ${c.latex} ${c.texte} »`).join(', ')}` : ''} — x${g.boite.x} y${g.boite.y} ${g.boite.w}×${g.boite.h}${g.pres.length ? ' — ' + g.pres.join(', ') : ''}`);

/** Repère '\frac' dans une chaîne ordinaire, où JavaScript mange la barre oblique. */
function echappements(code) {
  const l = []; let i = 0, ligne = 1;
  while (i < code.length) {
    const c = code[i];
    if (c === '\n') { ligne++; i++; } else if (code.startsWith('//', i) && code[i - 1] !== ':') { while (i < code.length && code[i] !== '\n') i++; }
    else if (code.startsWith('/*', i)) { const f = code.indexOf('*/', i); const j = f < 0 ? code.length : f + 2; ligne += code.slice(i, j).split('\n').length - 1; i = j; }
    else if (`'"\``.includes(c)) {
      const brut = c === '`' && /(\bL|String\.raw)$/.test(code.slice(0, i)), d = ligne; let j = i + 1;
      while (j < code.length && code[j] !== c) { if (code[j] === '\\') { const m = /^\\([a-zA-Z]{2,}|[,;!{}|])/.exec(code.slice(j, j + 20)); if (!brut && m && !/^\\(u[0-9a-fA-F]{4}|x[0-9a-fA-F]{2}|n[A-ZÀ-Ý])/.test(m[0]) && !/^\\n(?!u\b|e\b|eq|abla|ot|i\b|parallel|mid|exists)/.test(m[0])) l.push(`ligne ${d} : ${m[0]}`); j += 2; } else { if (code[j] === '\n') ligne++; j++; } }
      i = j + 1;
    } else i++;
  }
  return l;
}

// ---------------------------------------------------------------- les outils partagés

const entete = src => /^\s*\/\*([\s\S]*?)\*\//.exec(src)?.[1].trim() ?? '';
const exemple = src => /\nExemples? ?:[^\n]*\n([\s\S]*)$/.exec(entete(src))?.[1].trim() ?? '';
const outils = () => new Map(fs.readdirSync(OUTILS).filter(f => f.endsWith('.js')).sort().map(f => [f.slice(0, -3), fs.readFileSync(path.join(OUTILS, f), 'utf8')]));
/** Les outils appelés par un code, avec ceux dont ils dépendent (dépendances d'abord). Leur source est gardée avec la leçon : elle se rejouera pareil même si l'outil change. */
function appeles(code, tous = outils(), vus = new Map()) {
  for (const [, n] of code.matchAll(/\bt\s*\.\s*([\p{L}_$][\p{L}\w$]*)/gu)) if (tous.has(n) && !vus.has(n)) { const src = tous.get(n); vus.set(n, null); appeles(src.replace(/^\s*\/\*[\s\S]*?\*\//, ''), tous, vus); vus.delete(n); vus.set(n, src); }
  return [...vus].filter(([, src]) => src);
}
async function outil({ chemin, src }) {
  const nom = path.basename(chemin, '.js'); src ??= !PUBLIC && fs.existsSync(chemin) ? fs.readFileSync(chemin, 'utf8') : null;
  if (!src) return [404, `Introuvable : ${chemin}`];
  if (!/^[a-zA-Z][a-zA-Z0-9_]*$/.test(nom)) return [422, `Nom d'outil refusé : « ${nom} ». Lettres sans accent, chiffres et _ : mon_outil.js donne t.mon_outil(…).`];
  if (!entete(src).includes(' — ') || !/export\s+default/.test(src)) return [422, `Il manque l'en-tête ou « export default ». Modèle :\n\n/*\nt.${nom}(…) — ce qu'il fait, en une ligne.\n\nses options\n\nExemple :\n  t.${nom}(…);\n*/\nexport default (t, L, lib) => (…) => { … };`];
  if (!exemple(src)) return [422, 'Il manque « Exemple : » à la fin de l’en-tête : il est joué pour vérifier l’outil.'];
  const tous = outils(); tous.set(nom, src);
  const { r, image } = await coulisse.avec({ journal: [], avances: {} }, async c => { const r = await c.appelle('coulisse.repeter', { t: 'code', id: 's1', v: 2, aere: reglages().aere, code: exemple(src), outils: appeles(exemple(src) + `\nt.${nom}`, tous) }); return { r, image: r.cadre && photo(await coulisse.photographier(c, r.cadre), `outil-${nom}`) }; });
  if (r.erreur) return [422, `Outil refusé, son exemple échoue : ${r.erreur}`];
  if (r.alertes.length) return [422, ['Outil refusé, son exemple est mal mis en page :', ...r.alertes.map(a => '  ⚠ ' + a), image ? `Image : ${image}` : ''].join('\n')];
  const f = path.join(OUTILS, nom + '.js'), avant = fs.existsSync(f) ? fs.readFileSync(f, 'utf8') : null;
  if (avant && avant !== src) { fs.mkdirSync(path.join(OUTILS, '.avant'), { recursive: true }); fs.writeFileSync(path.join(OUTILS, '.avant', `${nom}.${Date.now()}.js`), avant); }
  fs.writeFileSync(f, src);
  return [200, [`t.${nom} est ${avant ? 'mis à jour' : 'ajouté'} : tout le monde peut l'utiliser.`, ...r.notes, image ? `Regarde le rendu de l'exemple : ${image}` : ''].filter(Boolean).join('\n')];
}

// ---------------------------------------------------------------- le programme d'examen

/** eleve/programme/<matière>.md : « ## chapitre », puis « - [ ] point » ([~] vu, [x] maîtrisé, ★ tombe souvent). Les points sont numérotés dans l'ordre. */
const PROG = path.join(ELEVE, 'programme'), SIGNES = { ' ': '○', '~': '◐', x: '✓' }, MOTS = { ' ': 'à voir', '~': 'vu, à consolider', x: 'maîtrisé' };
const programmes = () => fs.existsSync(PROG) ? fs.readdirSync(PROG).filter(f => f.endsWith('.md')).map(f => f.slice(0, -3)).sort() : [];
function lireProgramme(nom) {
  if (!nom) return null; const f = path.join(PROG, nommer(nom) + '.md'); if (!fs.existsSync(f)) return null;
  const lignes = fs.readFileSync(f, 'utf8').split('\n'), chapitres = [], notes = []; let titre = nom, chap = null, n = 0;
  lignes.forEach((l, i) => {
    let m;
    if ((m = /^#\s+(.+)/.exec(l))) titre = m[1].trim();
    else if ((m = /^##\s+(.+)/.exec(l))) chapitres.push(chap = { titre: m[1].trim(), items: [] });
    else if ((m = /^\s*[-*]\s+\[([ xX~])\]\s+(.+)/.exec(l))) { if (!chap) chapitres.push(chap = { titre: '', items: [] }); chap.items.push({ n: ++n, etat: m[1].toLowerCase(), texte: m[2].replace(/★/g, '').replace(/\s+/g, ' ').trim(), etoile: m[2].includes('★'), ligne: i }); }
    else if (l.trim() && !chap && !l.startsWith('<!--')) notes.push(l.trim());
  });
  return { nom: nommer(nom), titre, note: notes.join(' '), chapitres, items: chapitres.flatMap(c => c.items), f, lignes };
}
const progSeance = () => lireProgramme(S.matiere);
const publicProg = p => p && { titre: p.titre, note: p.note, chapitres: p.chapitres.map(c => ({ titre: c.titre, items: c.items.map(({ n, etat, texte, etoile }) => ({ n, etat, texte, etoile })) })) };
const bilan = p => { const c = e => p.items.filter(i => i.etat === e).length; return `✓ ${c('x')} maîtrisé${c('x') > 1 ? 's' : ''} · ◐ ${c('~')} vu${c('~') > 1 ? 's' : ''} · ○ ${c(' ')} à voir, sur ${p.items.length}`; };
function listerProgramme(p) {
  return [`${p.titre}${p.nom === S.matiere ? '   (lié à cette séance : l’élève le voit en haut à droite)' : ''}`, p.note, `${bilan(p)}     ★ = tombe souvent`,
    ...p.chapitres.flatMap(c => [c.titre, ...c.items.map(i => `  ${SIGNES[i.etat]} ${String(i.n).padStart(2)} ${i.etoile ? '★' : ' '} ${i.texte}`)]),
    'Cocher : ardoise coche <n> [--vu | --non]', `Fichier : ${p.f}`].filter(Boolean).join('\n');
}
const FORMAT = `Écris-le en markdown dans un fichier :\n# Titre (ex. Chimie organique — examen de janvier)\nUne ligne de note (d'où vient la liste).\n## 1. Premier chapitre\n- [ ] Un point à maîtriser ★   (★ = tombe souvent ; [~] vu, [x] maîtrisé)\nPuis : ardoise programme <matière> --depuis <fichier.md>`;
/** Une liste réécrite ne perd pas ce qu'il maîtrise : un point au même texte garde sa coche. */
function garderCoches(avant, contenu) {
  const m = new Map((avant?.items ?? []).filter(i => i.etat !== ' ').map(i => [nommer(i.texte), i.etat])); if (!m.size) return contenu;
  return contenu.replace(/^(\s*[-*]\s+\[) (\]\s+)(.+)$/gm, (l, debut, suite, t) => { const e = m.get(nommer(t.replace(/★/g, ''))); return e ? debut + e + suite + t : l; });
}
const PROFP = {
  /** Un point de la matière : l'ajouter, le corriger, le retirer. */
  point({ quoi, texte, chapitre, etoile, retirer }) {
    const p = progSeance(); if (!p) return [409, 'Aucun programme lié à cette séance : ardoise programme <matière>'];
    const propre = s => String(s ?? '').replace(/[\r\n★]+/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 300), q = propre(quoi), i = /^\d+$/.test(q) ? p.items.find(x => x.n === +q) : null, l = p.lignes;
    if (/^\d+$/.test(q) && !i) return [404, `Pas de point n°${q}. Numéros : ardoise programme`]; if (!q) return [400, 'ardoise point "Texte" [--chapitre "…"] [--etoile], ou ardoise point <n> --texte "…" | --retirer']; let dit;
    if (i && retirer) { l.splice(i.ligne, 1); dit = `Retiré : ${i.texte}`; }
    else if (i) { const t = propre(texte) || i.texte; if (t === i.texte && !etoile) return [400, 'Que changer ? --texte "…", --etoile ou --retirer']; l[i.ligne] = `- [${i.etat}] ${t}${i.etoile || etoile ? ' ★' : ''}`; dit = `Changé : ${t}`; }
    else {
      if (retirer) return [400, 'Donne le numéro du point à retirer.']; if (p.items.some(x => nommer(x.texte) === nommer(q))) return [409, 'Ce point est déjà dans la liste.'];
      const c = propre(chapitre), n = c && nommer(c), ch = n ? p.chapitres.find(x => nommer(x.titre) === n) ?? p.chapitres.find(x => nommer(x.titre).includes(n)) : p.chapitres.at(-1), ligne = `- [ ] ${q}${etoile ? ' ★' : ''}`;
      if (ch) { const t = l.findIndex(x => /^##\s+(.+)/.exec(x)?.[1].trim() === ch.titre); l.splice((ch.items.at(-1)?.ligne ?? t) + 1, 0, ligne); } else l.push(...c ? ['', `## ${c}`] : [], ligne);
      dit = `Ajouté${ch?.titre ? ` dans « ${ch.titre} »` : ''} : ${q}`;
    }
    remplacer(p.f, l.join('\n')); const neuf = progSeance(); diffuser('programme', publicProg(neuf)); return [200, `${dit}\n${bilan(neuf)}\nLes numéros ont pu changer : ardoise programme`];
  },
  programme({ nom, contenu }) {
    if (nom && contenu) { fs.mkdirSync(PROG, { recursive: true }); remplacer(path.join(PROG, nommer(nom) + '.md'), garderCoches(lireProgramme(nom), contenu)); }
    if (nom) {
      const p = lireProgramme(nom); if (!p) return [404, `Pas de programme « ${nom} ». ${programmes().length ? `Il y a : ${programmes().join(', ')}.\n` : ''}${FORMAT}`];
      if (S.matiere !== p.nom) { S.matiere = p.nom; garder(); }
      diffuser('programme', publicProg(p)); return [200, listerProgramme(p)];
    }
    const p = progSeance(); if (p) return [200, listerProgramme(p)];
    const l = programmes(); return [200, l.length ? `Aucun programme lié à cette séance. Programmes : ${l.join(', ')}.\nLie-le (l'élève le verra en haut à gauche) : ardoise programme <matière>` : `Aucun programme d'examen. ${FORMAT}`];
  },
  coche({ quoi, etat = 'x' }) {
    const p = progSeance(); if (!p) return [409, 'Aucun programme lié à cette séance : ardoise programme <matière>'];
    const q = String(quoi ?? '').trim(), plat = s => nommer(s).split('-').filter(Boolean);
    let l = /^\d+$/.test(q) ? p.items.filter(i => i.n === +q) : p.items.filter(i => { const t = plat(i.texte).join(' '); return plat(q).every(m => t.includes(m)); });
    if (!l.length) return [404, `Aucun point « ${q} ». Numéros : ardoise programme`];
    if (l.length > 1) return [409, `Plusieurs points répondent à « ${q} » : donne le numéro.\n${l.map(i => `  ${i.n} ${i.texte}`).join('\n')}`];
    const i = l[0]; if (!(etat in SIGNES)) return [400, 'État inconnu.'];
    p.lignes[i.ligne] = p.lignes[i.ligne].replace(/\[[ xX~]\]/, `[${etat}]`); fs.writeFileSync(p.f, p.lignes.join('\n'));
    const avant = i.etat; i.etat = etat; diffuser('programme', { ...publicProg(p), coche: avant !== etat ? { n: i.n, etat } : null });
    return [200, `${SIGNES[etat]} n°${i.n} ${MOTS[etat]} : ${i.texte}\n${bilan(p)}`];
  },
};

// ---------------------------------------------------------------- l'élève, ce qu'on sait de lui

/** Comment il aime avoir cours : écrit par lui et par Claude, lu une fois au début avec le guide. Court, sinon il mange la mémoire de chaque session. */
const SOUL = path.join(ELEVE, 'SOUL.md'), SOUL_MAX = 3000, PARTIES = { fais: 'Fais', evite: 'Évite', sait: 'À savoir' };
if (!fs.existsSync(SOUL)) { const vieux = path.join(ELEVE, 'profil.md'); if (fs.existsSync(vieux)) fs.renameSync(vieux, SOUL); }
const lireSoul = () => fs.existsSync(SOUL) ? fs.readFileSync(SOUL, 'utf8').trim() : '', versionSoul = t => createHash('sha256').update(t).digest('hex').slice(0, 12);
function soul({ partie, note, contenu, version }) {
  const avant = lireSoul(); let t = avant;
  if (contenu !== undefined) { if (typeof contenu !== 'string') return [400, 'Texte illisible.']; if (version !== undefined && version !== versionSoul(avant)) return [409, 'SOUL.md a changé entre-temps (Claude ou un autre appareil). Relis-le avant d’enregistrer.']; t = contenu.trim(); }
  else if (note) {
    const titre = PARTIES[partie]; if (!titre) return [400, 'ardoise soul fais|evite|sait "…"']; const l = `- ${note.trim().replace(/\s+/g, ' ')}`; if (avant.split('\n').includes(l)) return [200, 'C’est déjà dans SOUL.md.'];
    const lignes = avant ? avant.split('\n') : ['# Comment j’aime avoir cours'], i = lignes.findIndex(x => x.trim() === `## ${titre}`);
    if (i < 0) lignes.push('', `## ${titre}`, l); else { let f = i + 1; while (f < lignes.length && !/^## /.test(lignes[f])) f++; while (f > i + 1 && !lignes[f - 1].trim()) f--; lignes.splice(f, 0, l); }
    t = lignes.join('\n');
  } else return [200, avant || 'SOUL.md est vide.'];
  if (t.length > SOUL_MAX) return [422, `SOUL.md serait trop long (${t.length} caractères, ${SOUL_MAX} au plus). Réécris-le plus court, sans perdre ce que l’élève y a mis : ardoise soul --depuis <fichier.md>`];
  if (t !== avant) remplacer(SOUL, t + '\n'); return [200, `SOUL.md à jour (${t.length} caractères sur ${SOUL_MAX}).`];
}
const reglages = () => lireJson(path.join(ELEVE, 'reglages.json'), {});
const jour = () => new Date().toLocaleDateString('sv-SE');
function fiches() { return fs.readdirSync(ELEVE).filter(f => f.endsWith('.md') && f !== 'SOUL.md').map(f => f.slice(0, -3)).sort((a, b) => a.localeCompare(b)); }
/** Remplace une fiche ; l'ancienne reste à côté, dans .avant/. */
function remplacer(f, contenu) {
  if (fs.existsSync(f)) { const d = path.join(path.dirname(f), '.avant'); fs.mkdirSync(d, { recursive: true }); fs.copyFileSync(f, path.join(d, `${path.basename(f, '.md')}.${Date.now()}.md`)); }
  fs.writeFileSync(f, contenu);
}
function eleve({ fiche, note, contenu }) {
  if (/^(profil|soul)$/i.test(fiche ?? '') || note && !fiche) return soul({ contenu, partie: 'sait', note });
  if (fiche && contenu) { const f = path.join(ELEVE, nommer(fiche) + '.md'); remplacer(f, contenu); return [200, `Fiche « ${nommer(fiche)} » remplacée (l'ancienne est gardée).`]; }
  if (note) {
    const n = nommer(fiche), f = path.join(ELEVE, n + '.md');
    if (!fs.existsSync(f)) fs.writeFileSync(f, `# ${fiche}\n\n`);
    fs.appendFileSync(f, `- ${note.trim()} (${jour()})\n`); return [200, `Noté dans ${f}`];
  }
  const l = fiches(), lire = n => fs.readFileSync(path.join(ELEVE, n + '.md'), 'utf8').trim();
  if (fiche) return l.includes(nommer(fiche)) ? [200, lire(nommer(fiche))] : [404, `Pas de fiche « ${fiche} ». Fiches : ${l.join(', ') || 'aucune'}`];
  const autres = l, jours = Object.keys(temps).sort().slice(-5).map(j => `${j} : ${duree(somme(temps[j]))} (${Object.entries(temps[j]).map(([n, v]) => `${n} ${duree(v)}`).join(', ')})`);
  return [200, [lireSoul() || 'SOUL.md est encore vide.', '', autres.length ? `Fiches par matière : ${autres.join(', ')} (ardoise eleve <fiche>)` : 'Aucune fiche de matière.', ...jours.length ? [`Temps de travail : ${jours.join(', ')}`] : [], ...programmes().map(n => { const p = lireProgramme(n); return `Programme d'examen « ${n} » : ${bilan(p)}${n === S.matiere ? ' (lié à cette séance)' : ''} — ardoise programme ${n}`; }), `Dossier : ${ELEVE}`].join('\n')];
}

async function joue(q) {
  const avant = [etat, phrase]; if (!phrase) mettre(etat, q.essai ? 'Claude répète la suite' : 'Claude prépare le tableau');
  let r; try { r = await jouer(q); } catch (e) { mettre(...avant); throw e; }
  if (r[0] !== 200 || q.essai) mettre(attente ? 'attend' : 'prepare', avant[1]);
  return r;
}
/** Là où ça s'est passé en dernier. */
const recent = m => { const o = m.eleve.at(-1)?.boite ?? m.claude.at(-1) ?? { x: 0, y: 0, w: 800, h: 500 }; return { x: o.x - 300, y: o.y - 450, w: Math.max(o.w + 600, 1100), h: Math.max(o.h + 550, 800) }; };
/** Une photo de contrôle montre la mise en page : une taille réduite suffit. Celles de l'écriture de l'élève restent nettes. */
const CONTROLE = 900;
async function jouer({ code, essai, coupe, telquel, par }) {
  if (!code?.trim()) return [400, 'Aucun code reçu.'];
  const louches = echappements(code);
  if (louches.length) return [422, `Rien n'est affiché. LaTeX hors gabarit brut (JavaScript mange les « \\ ») ; écris L\`…\` :\n  ${louches.slice(0, 6).join('\n  ')}`];
  const seance = S, id = 's' + (Math.max(0, ...S.journal.filter(e => e.t === 'code').map(e => +e.id.slice(1))) + 1);
  const coupes = coupe ? S.journal.filter(e => e.t === 'code' && !S.avances[e.id]?.fini && !S.journal.some(c => c.t === 'coupe' && c.id === e.id)).map(e => ({ t: 'coupe', id: e.id, n: S.avances[e.id]?.n ?? 0 })) : [];
  const entree = { t: 'code', id, v: 2, code }, o = appeles(code); if (o.length) entree.outils = o; if (reglages().aere) entree.aere = true; if (par) entree.par = par;
  const { r, image } = await coulisse.avec({ ...vivant(), journal: [...S.journal, ...coupes] }, async c => {
    const p = progSeance(), r = await c.appelle('coulisse.repeter', { ...entree, prog: p && p.items.map(({ n, texte, etoile }) => ({ n, texte, etoile })) });
    return { r, image: r.cadre && photo(await coulisse.photographier(c, r.cadre, 40, CONTROLE), essai ? 'essai' : id) };
  });
  if (S !== seance) return [409, `Rien n'est affiché : l'élève vient d'ouvrir une autre Ardoise, « ${S.nom} ».`];
  if (r.erreur) return [422, `Rien n'est affiché à l'élève. Erreur : ${r.erreur}`];
  entree.decisions = r.decisions; entree.tailles = r.tailles;
  if (r.alertes.length && !essai && !telquel) return [422, ['Rien n’est affiché à l’élève, la mise en page a un défaut :', ...r.alertes.map(a => '  ⚠ ' + a), 'Corrige (place avec { pres: … }, t.page(…), ou sans rien préciser), ou force avec --tel-quel si l’image est bonne.', image ? `Image : ${image}` : ''].filter(Boolean).join('\n')];
  const sortie = [];
  if (essai) sortie.push('Essai (rien n’est montré à l’élève).');
  else {
    coupes.forEach(ajouter); ajouter(entree); if (!par) mettre(attente ? 'attend' : 'prepare');
    sortie.push(`${id} joué${coupes.length ? ` (coupé : ${coupes.map(c => c.id).join(', ')})` : ''}. ${eleves.size ? '' : 'Aucun navigateur ouvert : il se jouera à l’ouverture. '}`.trim());
  }
  sortie.push(...r.notes.map(n => '✓ ' + n));
  if (r.objets.length) sortie.push('Objets :', ...abreger(r.objets, 12));
  sortie.push(...r.alertes.length ? ['À corriger ?', ...r.alertes.map(a => '  ⚠ ' + a)] : ['Mise en page : rien à signaler.']);
  if (r.conseils.length) sortie.push('Conseils :', ...r.conseils.map(c => '  · ' + c));
  if (image) sortie.push(`Image : ${image}`);
  if (S.journal.slice(S.lu).some(e => REVEIL.has(e.t))) sortie.push('⚠ L’élève t’a envoyé quelque chose entre-temps : lance « ardoise attendre ».');
  return [200, sortie.join('\n')];
}

/** Ce que l'élève a envoyé depuis la dernière lecture. */
async function lire() {
  const S0 = S; { const S = S0;
  const lot = S.journal.slice(S.lu), avant = S.journal.slice(0, S.lu).findLastIndex(e => e.t === 'envoi'), debut = S.lu;
  S.lu = S.journal.length; garder(); mettre('regarde');
  const gommes = new Set(S.journal.slice(avant + 1).filter(e => e.t === 'gomme').flatMap(e => e.ids));
  const ids = [...new Set(S.journal.slice(avant + 1).filter(e => e.t === 'trait' || e.t === 'texte').map(e => e.id))];
  const l = [], envoi = lot.findLast(e => e.t === 'envoi');
  for (const e of lot) { if (e.t === 'signal') l.push(`Signal de ${e.de} : ${JSON.stringify(e.data)}`); if (e.t === 'erreur') l.push(`⚠ Erreur chez l'élève (${e.de}) : ${e.message}`); }
  await coulisse.avec({ ...vivant(), limiter: true }, async c => {
    const g = await c.appelle('coulisse.decrire', ids);
    if (g.length) l.push(envoi ? 'L’élève t’envoie :' : 'Écrit par l’élève, pas encore envoyé :', ...lignesEleve(g));
    else if (envoi) l.push('L’élève appuie sur Envoyer sans rien ajouter : il veut continuer.');
    const effaces = [...gommes].filter(id => S.journal.slice(0, avant + 1).some(e => e.id === id)).length; if (effaces) l.push(`Il a effacé ${effaces} de ses anciens traits.`);
    const zones = [];
    for (const { boite: b } of g) { const p = zones.find(z => b.x < z.x + z.w + 450 && b.x + b.w > z.x - 450 && b.y < z.y + z.h + 300 && b.y + b.h > z.y - 300); if (p) { const x = Math.min(p.x, b.x), y = Math.min(p.y, b.y); Object.assign(p, { w: Math.max(p.x + p.w, b.x + b.w) - x, h: Math.max(p.y + p.h, b.y + b.h) - y, x, y }); } else zones.push({ ...b }); }
    if (!zones.length && envoi?.vue) zones.push(envoi.vue);
    let n = 0; for (const z of zones.slice(-3)) l.push(`Image : ${photo(await coulisse.photographier(c, z, g.length ? 170 : 0), `eleve-${debut}-${++n}`)}`);
  });
  const encours = S.journal.filter(e => e.t === 'code' && !S.avances[e.id]?.fini && !S.journal.some(c => c.t === 'coupe' && c.id === e.id)).map(e => S.avances[e.id] ? `${e.id} (étape ${S.avances[e.id].n})` : `${e.id} (pas commencé)`);
  if (envoi) l.push('À retenir ? ardoise eleve note <matière> "…", ou ardoise soul fais|evite "…"');
  if (encours.length) l.push(`Encore en cours chez lui : ${encours.join(', ')}. Pour l'interrompre : ardoise joue --coupe`);
  return [`Ardoise : ${S.nom}`, ...l].join('\n'); }
}

let absence = null;
function attendre(req, res, delai) {
  attente?.(true); clearTimeout(absence);
  const pret = () => S.journal.slice(S.lu).some(e => REVEIL.has(e.t));
  let fini = false;
  const finir = async remplace => {
    if (fini) return; fini = true; attente = null;
    if (remplace) return repondre(res, 409, 'Remplacé par un autre « ardoise attendre ».');
    try { await new Promise(r => setTimeout(r, 150)); repondre(res, 200, await lire()); } catch (e) { repondre(res, 500, String(e.message)); }
  };
  if (pret()) return finir();
  attente = finir; mettre('attend');
  const partir = ms => { fini = true; if (attente === finir) { attente = null; absence = setTimeout(() => { if (!attente) mettre('absent'); }, ms); } }; // au bout du délai, la commande redemande aussitôt
  if (delai) setTimeout(() => { if (!fini) { partir(8000); repondre(res, 202, ''); } }, delai);
  res.on('close', () => { if (!fini) partir(0); });
}

const taillePng = b => b.readUInt32BE(0) === 0x89504e47 ? [b.readUInt32BE(16), b.readUInt32BE(20)] : null;
function tailleJpg(b) { if (b[0] !== 0xff || b[1] !== 0xd8) return null; for (let i = 2; i < b.length - 9;) { const m = b[i + 1], n = b.readUInt16BE(i + 2); if (m >= 0xc0 && m <= 0xcf && ![0xc4, 0xc8, 0xcc].includes(m)) return [b.readUInt16BE(i + 7), b.readUInt16BE(i + 5)]; i += 2 + n; } return null; }
/** `chez` : un fichier que le serveur a choisi lui-même, avec le nom à lui donner. Une commande ne peut jamais le demander. */
function fichier({ chemin, page, rogne, b64 }, chez = null) {
  if (b64) { // envoyé par une commande qui tourne sur une autre machine
    const d = fs.mkdtempSync(path.join(os.tmpdir(), 'ardoise-')), f = path.join(d, path.basename(chemin));
    try { fs.writeFileSync(f, Buffer.from(b64, 'base64')); return fichier({ chemin: f, page, rogne }); } finally { fs.rmSync(d, { recursive: true, force: true }); }
  }
  if (PUBLIC && !chez && !chemin.startsWith(os.tmpdir() + path.sep)) return [400, 'Fichier non reçu.'];
  if (!fs.existsSync(chemin)) return [404, `Introuvable : ${chemin}`];
  const base = nommer(chez?.nom ?? path.basename(chemin, path.extname(chemin))).slice(0, 90); let nom, b;
  if (/\.pdf$/i.test(chemin)) {
    const n = String(+page || 1), tirer = extra => execFileSync('pdftoppm', ['-png', '-r', '170', '-f', n, '-l', n, '-singlefile', ...extra, chemin], { maxBuffer: 1 << 28 });
    b = tirer([]);
    if (rogne) { const [W, H] = taillePng(b), [x, y, w, h] = rogne.split(',').map(Number); b = tirer(['-x', W * x / 100, '-y', H * y / 100, '-W', W * w / 100, '-H', H * h / 100].map(v => typeof v === 'number' ? String(Math.round(v)) : v)); }
    nom = `${base}-p${n}${rogne ? '-' + rogne.replace(/[^\d]+/g, '_') : ''}.png`;
    try { fs.writeFileSync(path.join(S.d, 'fichiers', nom.replace(/png$/, 'txt')), execFileSync('pdftotext', ['-f', n, '-l', n, chemin, '-'], { maxBuffer: 1 << 24 })); } catch { /* une page scannée n'a pas de texte */ }
  } else { nom = base + path.extname(chemin).toLowerCase(); if (!TYPES[path.extname(nom)]) return [415, 'Image ou PDF seulement.']; b = fs.readFileSync(chemin); }
  fs.writeFileSync(path.join(S.d, 'fichiers', nom), b);
  const t = taillePng(b) ?? tailleJpg(b), w = t && Math.min(640, Math.round(t[0] / 1.6));
  return [200, `Prêt : t.image('${nom}', { w: ${w ?? '?'}, h: ${t ? Math.round(w * t[1] / t[0]) : '?'} })\nÀ regarder : ${path.join(S.d, 'fichiers', nom)}`];
}

const adresses = () => Object.entries(os.networkInterfaces()).flatMap(([n, l]) => /^(docker|br-|veth|virbr)/.test(n) ? [] : l.filter(a => a.family === 'IPv4' && !a.internal).map(a => ({ n, ip: a.address })));
const LENT = { requestTimeout: 30 * 60e3 }; // un gros PDF envoyé par une connexion lente prend plusieurs minutes (Node coupe à 5)
const ouverts = new Map();
const url = ip => `http://${ip}:${PORT}/?cle=${cles.eleve}`;
/** Ouvre l'accès aux autres appareils : Tailscale (privé, chiffré), et le réseau local seulement si on le demande. */
async function reseau(local) {
  const voulues = process.env.ARDOISE_RESEAU ? [{ n: 'tailscale', ip: process.env.ARDOISE_RESEAU }] : adresses().filter(a => local || /tailscale/.test(a.n));
  for (const { ip } of voulues) if (!ouverts.has(ip)) { const s = http.createServer(LENT, traiter); await new Promise(ok => { s.once('error', ok); s.listen(PORT, ip, () => { ouverts.set(ip, s); ok(); }); }); }
  return voulues.filter(a => ouverts.has(a.ip)).map(a => ({ nom: /tailscale/.test(a.n) ? 'Tailscale' : 'Réseau local', url: url(a.ip) + '&tablette' }));
}
const fTablette = path.join(CONFIG, 'tablette.json');
const lienAppareil = () => { const u = `${PUBLIC}/entrer#${appareils.code()}`, q = qrcode(0, 'M'); q.addData(u); q.make(); return { url: u, svg: q.createSvgTag({ scalable: true, margin: 0 }) }; };
async function tablette({ local, stop }) {
  if (PUBLIC) { if (stop) return [400, 'Un appareil se retire depuis le hall, en bas de la page.']; return [200, `Un lien pour autoriser un appareil, valable 10 minutes, une seule fois :\n${lienAppareil().url}\nLe hall donne le même en QR code : « Ajouter un appareil ».`]; }
  if (stop) { for (const s of ouverts.values()) { s.close(); s.closeAllConnections(); } ouverts.clear(); fs.rmSync(fTablette, { force: true }); diffuser('tablette', {}); return [200, 'Accès de la tablette fermé.']; }
  const l = await reseau(local); if (!l.length) return [500, 'Tailscale n’est pas actif sur cet ordinateur. Allume-le, ou essaie --wifi (même réseau wifi, non chiffré).'];
  fs.writeFileSync(fTablette, JSON.stringify({ local: !!local }), { mode: 0o600 }); // se rouvre au prochain démarrage
  const q = qrcode(0, 'M'); q.addData(l[0].url); q.make(); diffuser('tablette', { svg: q.createSvgTag({ scalable: true, margin: 0 }) });
  return [200, [...l.map(a => `${a.nom} : ${a.url}`), eleves.size ? 'Le QR code est affiché sur son écran.' : 'Aucun navigateur ouvert pour afficher le QR code.'].join('\n')];
}

const PROF = {
  async ouvrir({ nom, reseau: r }) {
    if (nom && nommer(nom) !== path.basename(S.d)) { charger(nom); diffuser('changement', {}); claude.quitter(path.basename(S.d)); } // une séance qui existe garde son nom
    mettre(attente ? 'attend' : 'prepare');
    const l = r ? (await reseau(true)).map(a => `${a.nom} : ${a.url}`) : [];
    return [200, [`Séance : ${S.nom} (${S.journal.filter(e => e.t === 'code').length} scripts, ${eleves.size} navigateur(s) ouvert(s))`, `Tableau : ${PUBLIC ? PUBLIC + '/' : url('127.0.0.1')}`, ...l, '', 'L’élève :', eleve({})[1]].join('\n')];
  },
  hall() { return [200, `Le hall : ${PUBLIC ? PUBLIC + '/hall' : `http://127.0.0.1:${PORT}/hall?cle=${cles.eleve}`}`]; },
  /** Une image du tableau, pour une commande qui tourne sur une autre machine. */
  image({ f }) { const r = path.resolve(String(f)); return r.startsWith(SEANCES + path.sep) && /\.(png|jpe?g|webp|gif)$/.test(r) && fs.existsSync(r) ? [200, fs.readFileSync(r), 'application/octet-stream'] : [404, 'Introuvable']; },
  joue, outil, eleve, tablette, ...PROFP,
  // l'accueil : ce que Claude prépare pour l'élève, sans passer par le tableau
  accueil: async () => { const c = cartes.resume(); return [200, [await accueil.pourClaude(), ...c.length ? ['', 'Ses cartes de révision :', ...c] : []].join('\n')]; },
  bloc: q => [200, accueil.blocClaude({ ...q, rang: q.rang === undefined ? undefined : +q.rang })],
  todo: q => [200, accueil.todoClaude(q)],
  jour: async q => { await accueil.rafraichir().catch(() => {}); const s = accueil.jourClaude(q); diffuser('jour', accueil.proches()); return [200, s]; },
  roadbook: q => [200, accueil.roadbook(q)],
  cartes: q => [200, cartes.commande(q)],
  /** Une petite phrase sur ce que Claude est en train de faire. */
  dis({ texte }) { mettre(attente ? 'attend' : 'prepare', String(texte ?? '').trim().slice(0, 140)); return [200, texte ? 'Affiché.' : 'Phrase effacée.']; },
  outils({ nom }) {
    const o = outils(); if (nom) return o.has(nom) ? [200, `${entete(o.get(nom))}\n\nCode : ${path.join(OUTILS, nom + '.js')}`] : [404, `Pas d'outil « ${nom} ». Il y a : ${[...o.keys()].join(', ')}`];
    return [200, [...o.values()].map(src => '- ' + entete(src).split('\n')[0]).join('\n') || 'Aucun outil.'];
  },
  async voir({ zone }) {
    return coulisse.avec({ ...vivant(), limiter: zone !== 'tout' }, async c => {
      const m = /^(-?[\d.]+),(-?[\d.]+),([\d.]+),([\d.]+)$/.exec(zone ?? ''), b = !zone ? recent(await c.appelle('coulisse.carte')) : m ? { x: +m[1], y: +m[2], w: +m[3], h: +m[4] } : zone && zone !== 'tout' ? await c.appelle('coulisse.boite', zone) : await c.appelle('coulisse.etendue');
      return [200, `Image (x${b.x} y${b.y} ${b.w}×${b.h}) : ${photo(await coulisse.photographier(c, b), 'vue')}`];
    });
  },
  async soul(q) { return soul(q); },
  /** Ce qui a un nom, et le plus récent : sur un grand tableau, tout lister coûte des milliers de tokens. */
  async etat({ tout } = {}) {
    const m = await coulisse.avec({ ...vivant(), limiter: true }, c => c.appelle('coulisse.carte'));
    return [200, [`Séance : ${S.nom} — ${eleves.size} navigateur(s) ouvert(s)`, 'Tes objets visibles :', ...tout ? m.claude.map(ligneObjet) : abreger(m.claude, 8, 8), 'L’élève :', ...listeEleve(m.eleve, tout, 4)].join('\n')];
  },
  async fichier(q) { return fichier(q); },
  /** Fouiller dans les cours de l'élève : la liste, une recherche, le texte d'une page, sa photo. */
  async cours(q) {
    const r = await cours.commande(q, hall.coursDe(path.basename(S.d)).dossier ?? S.matiere); if (r.texte) return [200, r.texte];
    if (r.ardoise) { const [texte, png] = await regarder({ id: r.ardoise, zone: r.zone }), nom = `${r.ardoise}-${Date.now()}.png`; fs.writeFileSync(path.join(S.d, 'captures', nom), png); return [200, `${texte}\nÀ regarder : ${path.join(S.d, 'captures', nom)}\nPlus près : ardoise cours ${r.ardoise} --zone x,y,largeur,hauteur`]; }
    if (r.fichier) return fichier({ chemin: r.fichier, page: r.page, rogne: r.rogne }, { nom: r.nom });
    const d = fs.mkdtempSync(path.join(os.tmpdir(), 'ardoise-')), f = path.join(d, 'page.png'); // son écriture peut changer : une image par version
    try { fs.writeFileSync(f, r.png); const [code, t] = fichier({ chemin: f }, { nom: `${r.nom}-${createHash('sha256').update(r.png).digest('hex').slice(0, 6)}` }); return [code, `${r.dit}\n${t}`]; } finally { fs.rmSync(d, { recursive: true, force: true }); }
  },
  async seances() { const t = detailTemps().seances; return [200, fs.readdirSync(SEANCES, { withFileTypes: true }).filter(d => d.isDirectory() && !d.name.startsWith('.')).map(d => { const m = lireJson(path.join(SEANCES, d.name, 'etat.json'), {}), n = m.nom ?? d.name; return `${d.name === path.basename(S.d) ? '▸' : ' '} ${n}${t[n] ? ` — ${duree(t[n])} de travail` : ''}`; }).join('\n')]; },
  async arret() { if (PUBLIC) return [400, 'L’Ardoise tourne sur le serveur : elle ne s’arrête pas d’ici.']; setTimeout(() => { coulisse.fermer(); process.exit(0); }, 100); return [200, 'Arrêté.']; },
};

// ---------------------------------------------------------------- le hall

const hall = creerHall({ SEANCES, nommer, lireJson, progres: m => { const p = lireProgramme(m); return p && { faits: p.items.filter(i => i.etat === 'x').length, total: p.items.length }; } });
/** La couverture d'une Ardoise : son début, photographié. Refaite seulement si son contenu a changé. */
const enCours = new Map();
function miniature(id) {
  const d = path.join(SEANCES, id), f = path.join(d, 'captures', 'miniature.png'), j = path.join(d, 'journal.jsonl'), age = x => { try { return fs.statSync(x).mtimeMs; } catch { return 0; } };
  if (!age(j)) return Promise.resolve(null); if (age(f) >= age(j)) return Promise.resolve(f);
  if (!enCours.has(id)) enCours.set(id, (async () => {
    const t = new Date(age(j)), journal = fs.readFileSync(j, 'utf8').split('\n').flatMap(l => { try { return [JSON.parse(l)]; } catch { return []; } });
    const b = await coulisse.avec({ journal, avances: lireJson(path.join(d, 'etat.json'), {}).avances ?? {}, calculs: calculsDe(d, journal), limiter: true, seance: id }, async c => {
      const o = (await c.appelle('coulisse.carte')).claude[0] ?? await c.appelle('coulisse.etendue'); return coulisse.photographier(c, { x: o.x - 30, y: o.y - 20, w: 1120, h: 690 });
    });
    fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, b); fs.utimesSync(f, t, t); return f;
  })().finally(() => enCours.delete(id)));
  return enCours.get(id);
}
const brut = (req, max) => new Promise((ok, ko) => { const l = []; let n = 0; req.on('data', d => { n += d.length; if (n > max) { ko(new Refus('Fichier trop gros (200 Mo au plus).')); req.destroy(); } else l.push(d); }); req.on('end', () => ok(Buffer.concat(l))); req.on('error', ko); });
function changer(nom) { charger(nom); claude.quitter(path.basename(S.d)); mettre(attente ? 'attend' : 'absent'); diffuser('changement', {}); }
async function traiterHall(req, res, u, p) {
  const json = d => repondre(res, 200, JSON.stringify(d), TYPES['.json']), q = u.searchParams;
  try {
    if (req.method === 'GET') {
      if (p === '/hall') return servir(res, path.join(ICI, 'web'), 'hall.html');
      if (p === '/hall/donnees') return json(hall.donnees(path.basename(S.d), detailTemps().seances));
      if (p === '/hall/miniature') { const id = q.get('id'), f = hall.existe(id) ? await miniature(id) : null; return f ? repondre(res, 200, fs.readFileSync(f), 'image/png') : repondre(res, 404, 'Vide'); }
      if (p === '/hall/fichier') { const f = hall.fichier(q.get('id')); return f ? repondre(res, 200, fs.readFileSync(f.chemin), f.type) : repondre(res, 404, 'Introuvable'); }
    } else if (req.method === 'POST') {
      if (p === '/hall/depot') { hall.deposer(q.get('nom') ?? '', q.get('dans') || null, await brut(req, 2e8)); return json({}); }
      if (p === '/hall/action') {
        const c = await corps(req);
        if (c.quoi === 'ouvrir') { if (!hall.existe(c.id)) throw new Refus('Cette Ardoise n’existe plus.'); if (c.id !== path.basename(S.d)) changer(c.id); }
        else if (c.quoi === 'nouvelle') { const nom = String(c.nom ?? '').replace(/\s+/g, ' ').trim().slice(0, 80), id = nommer(nom); if (!nom) throw new Refus('Il faut un nom.'); if (hall.existe(id)) throw new Refus('Une Ardoise porte déjà ce nom.'); changer(nom); hall.placer(id, c.dans ?? null); }
        else hall.action(c);
        return json({});
      }
    }
    repondre(res, 404, 'Introuvable');
  } catch (e) { if (e instanceof Refus) return repondre(res, 422, e.message); throw e; }
}

// ---------------------------------------------------------------- les appareils, les notes, l'accueil

const appareils = creerAppareils({ CONFIG, lireJson, securise: PUBLIC.startsWith('https:') });
const notes = creerNotes({ DOSSIER: process.env.ARDOISE_NOTES || path.join(CONFIG, 'notes') });
const entrainement = creerEntrainement({ ELEVE, Refus });
const cartes = creerCartes({ ELEVE, nommer, Refus, signes: (l => l && new Set(l))(process.env.MODELE_LECTEUR && lireJson(path.join(process.env.MODELE_LECTEUR, 'manifest.json'), {}).tokens) });
const accueil = creerAccueil({ CONFIG, ELEVE, lireJson, nommer, Refus, examens: () => programmes().map(n => { const p = lireProgramme(n); return { nom: n, faits: p.items.filter(i => i.etat === 'x').length, total: p.items.length }; }) });
const claude = creerClaude({ URL_PROF: process.env.PROF_URL, cle: cles.prof, Refus, dernierEcran: () => battement, quandFermee: () => { attente = null; mettre('absent'); } });
// chaque matin, si l'élève l'a demandé : Claude prépare l'accueil, une seule fois
setInterval(async () => {
  const m = accueil.matin(), t = new Date(); if (!m.actif || t.getHours() < m.heure || t.getHours() > m.heure + 5 || (m.dernier && new Date(m.dernier).toDateString() === t.toDateString())) return;
  accueil.prepare(); try { await claude.matin(); } catch (e) { console.error('matin', e.message); }
}, 5 * 60e3).unref();
const app = creerApp({ DOSSIER: process.env.ARDOISE_APP || path.join(CONFIG, 'app') });
const cours = creerCours({ BIBLIO: process.env.ARDOISE_COURS || null, relayer: notes.relayer, hall, SEANCES, lireJson, Refus, Chrome });
const photoDe = id => { const d = path.join(SEANCES, id), j = path.join(d, 'journal.jsonl'); const journal = fs.existsSync(j) ? fs.readFileSync(j, 'utf8').split('\n').flatMap(l => { try { return [JSON.parse(l)]; } catch { return []; } }) : []; return { journal, avances: lireJson(path.join(d, 'etat.json'), {}).avances ?? {}, calculs: calculsDe(d, journal), limiter: true, seance: id }; };
/** Une Ardoise qui n'est pas ouverte, vue de loin : ses objets, et une photo. */
const regarder = ({ id, zone }) => coulisse.avec(photoDe(id), async c => {
  const v = photoDe(id), reste = v.journal.filter(e => e.t === 'code' && !v.avances[e.id]?.fini).map(e => e.id), m = await c.appelle('coulisse.carte'), z = /^(-?[\d.]+),(-?[\d.]+),([\d.]+),([\d.]+)$/.exec(String(zone ?? '').replace(/\s/g, ''));
  const b = z ? { x: +z[1], y: +z[2], w: +z[3], h: +z[4] } : recent(m);
  return [['Objets du prof :', ...abreger(m.claude, 15, 20), 'L’élève :', ...listeEleve(m.eleve), ...reste.length ? [`Pas encore montré en entier à l’élève : ${reste.join(', ')}`] : [], `Photo : x${Math.round(b.x)} y${Math.round(b.y)} ${Math.round(b.w)}×${Math.round(b.h)}`].join('\n'), await coulisse.photographier(c, b)];
});

/** Un calcul écrit à la main, lu par InkTeX sur ce serveur. Rien n'est gardé. */
async function lireEcriture(c) {
  if (!process.env.LECTEUR_URL) throw new Refus('Le lecteur d’écriture n’est pas branché ici.'); if (!Array.isArray(c.traits) || !c.traits.length || c.traits.length > 200) throw new Refus('Écriture illisible.');
  let r; try { r = await fetch(process.env.LECTEUR_URL, { method: 'POST', body: JSON.stringify({ traits: c.traits }), signal: AbortSignal.timeout(15000) }); } catch { throw new Refus('Le lecteur d’écriture ne répond pas.'); }
  if (!r.ok) throw new Refus('Écriture illisible.'); return r.json();
}

/** Pages et données du hall : réservées aux pages de l'app. Le tableau, qui exécute le code d'un modèle, n'y a pas accès (voir CSP_TABLEAU). */
async function traiterApp(req, res, p, moi) {
  const json = d => repondre(res, 200, JSON.stringify(d), TYPES['.json']);
  if (req.method === 'GET' && p === '/claude') return servir(res, path.join(ICI, 'web'), 'claude.html');
  if (req.headers['x-ardoise'] !== '1') return repondre(res, 403, 'Refusé');
  try {
    if (p === '/notes' || p.startsWith('/notes/')) { // les notes de l'app
      const ok = { GET: /^\/notes(\/[0-9a-f-]{36}\/(sync|assets\/[0-9a-f]{64}))?$/, POST: /^\/notes\/[0-9a-f-]{36}\/sync$/, PUT: /^\/notes\/[0-9a-f-]{36}\/assets\/[0-9a-f]{64}$/ }[req.method]?.test(p); if (!ok) return repondre(res, 404, 'Introuvable');
      const l = []; let n = 0; for await (const x of req) { if ((n += x.length) > 1e8) return repondre(res, 413, 'Fichier trop gros'); l.push(x); }
      const q = new URL(req.url, 'http://x').searchParams, s = new URLSearchParams(); for (const c of ['since', 'limit']) if (/^\d+$/.test(q.get(c) ?? '')) s.set(c, q.get(c));
      const r = await notes.relayer(req.method, p + (s.size ? '?' + s : ''), Buffer.concat(l), req.headers['content-type'] || 'application/json'); return repondre(res, r.code, r.code === 204 ? '' : r.corps, r.type);
    }
    if (req.method === 'GET' && p.startsWith('/lire/modele/')) { // InkTeX, pour lire sur l'appareil même
      const nom = p.slice(13), f = path.join(process.env.MODELE_LECTEUR || '', nom); if (!process.env.MODELE_LECTEUR || !/^(manifest\.json|[a-z0-9_]+\.onnx)$/.test(nom) || !fs.existsSync(f)) return repondre(res, 404, 'Introuvable');
      res.writeHead(200, { 'content-type': 'application/octet-stream', 'content-length': fs.statSync(f).size, 'cache-control': 'no-store' }); return void pipeline(fs.createReadStream(f), res, () => {});
    }
    if (req.method === 'GET' && p.startsWith('/app/apk/')) return await app.envoyer(req, res, p.slice(9)); // l'app se met à jour toute seule
    if (req.method === 'GET') {
      if (p === '/app/version') return json(app.donnees());
      if (p === '/cartes/donnees') return json(cartes.donnees());
      if (p === '/entrainement/bilan') return json(entrainement.bilan());
      if (p === '/claude/sessions') return json({ presence: presence(), ...await claude.sessions() });
      if (p === '/soul') { const t = lireSoul(); return json({ texte: t, version: versionSoul(t), max: SOUL_MAX }); }
      if (p === '/claude/consignes') return json(await claude.consignes());
      if (p === '/claude/modeles') return json(await claude.modeles());
      if (p === '/claude/etat') return json(await claude.etat());
      if (p === '/accueil/donnees') { const t = detailTemps(); return json({ ...await accueil.donnees({ frais: new URL(req.url, 'http://x').searchParams.has('frais') }), temps: { jours: t.jours, seances: t.seances, semaine: tempsSemaine() } }); }
      if (p === '/appareils/liste') return json({ installe: !!PUBLIC, liste: appareils.liste(moi?.id) });
    } else if (req.method === 'POST') {
      const c = await corps(req);
      if (p === '/accueil/todo') return json(accueil.todo.fusionner(c.elements));
      if (p === '/accueil/plan') { const l = accueil.plan.fusionner(c.elements); diffuser('jour', accueil.proches()); return json(l); }
      if (p === '/accueil/blocs') return json(accueil.blocs.fusionner(c.elements));
      if (p === '/accueil/couleurs') return json(accueil.couleurs.fusionner(c.elements));
      if (p === '/accueil/reglages') return json(accueil.reglages.fusionner(c.elements));
      if (p === '/accueil/agenda') return json(await accueil.ajouterAgenda(c));
      if (p === '/accueil/agenda/retirer') { accueil.retirerAgenda(c); return json({}); }
      if (p === '/accueil/matin') { accueil.regler(c); return json(accueil.matin()); }
      if (p === '/accueil/preparer') { await claude.matin(); accueil.prepare(); return json({}); }
      if (p === '/entrainement/lignes') return json(entrainement.lignes(c));
      if (p === '/cartes/essais') return json(cartes.essayer(c));
      if (p === '/entrainement/note') return json(entrainement.note(c));
      if (p === '/soul') { const [code, dit] = soul({ contenu: String(c.texte ?? ''), version: c.version }); if (code !== 200) throw new Refus(dit); const t = lireSoul(); return json({ texte: t, version: versionSoul(t), max: SOUL_MAX }); }
      if (p === '/lire') return json(await lireEcriture(c));
      if (p === '/claude/question') return json(await claude.question(c));
      if (p === '/claude/reponse') return json(await claude.reponse(c));
      if (p === '/claude/supprimer') return json(await claude.supprimer(String(c.cours ?? '')));
      if (p === '/claude/lancer' || p === '/claude/fermer' || p === '/claude/relancer') return json(await claude[p.slice(8)](path.basename(S.d), c));
      if (p === '/appareils/lien') { if (!PUBLIC) throw new Refus('Ici, demande à Claude : « ardoise tablette ».'); return json(lienAppareil()); }
      if (p === '/appareils/retirer') { appareils.retirer(c.id); return json({}); }
    }
    repondre(res, 404, 'Introuvable');
  } catch (e) { if (e instanceof Refus) return repondre(res, 422, e.message); throw e; }
}

// ---------------------------------------------------------------- HTTP

/** Le tableau ne parle qu'à ses propres routes : un script écrit par un modèle ne peut ni lire les notes, ni ajouter un appareil. */
const cspTableau = req => { const h = /^[\w.:[\]-]+$/.test(req.headers.host ?? '') ? req.headers.host : 'invalid'; return `connect-src ${['eleve', 'avance', 'present', 'flux', 'journal', 'calcul', 'calculs', 'fichiers/', 'outils/libs/', 'web/', 'ouvrir', 'copies/une'].map(r => `${h}/${r}`).join(' ')} data: blob:; frame-src 'none'; object-src 'none'; worker-src blob:; form-action 'none'; base-uri 'none'`; };

function repondre(res, code, corps, type = 'text/plain; charset=utf-8', cache = 'no-cache') { if (res.writableEnded || res.destroyed) return; res.writeHead(code, { 'content-type': type, 'cache-control': cache, 'x-content-type-options': 'nosniff' }); res.end(corps); }
const corps = (req, max = 2e7) => new Promise((ok, ko) => { const l = []; let n = 0; req.on('data', d => { n += d.length; if (n > max) { ko(new Error('trop gros')); req.destroy(); } else l.push(d); }); req.on('end', () => { try { ok(JSON.parse(Buffer.concat(l).toString() || '{}')); } catch (e) { ko(e); } }); req.on('error', ko); });
/** Les fichiers de l'interface portent leur version dans l'adresse : l'appareil les garde, et une mise à jour arrive tout de suite. */
const VERSION = (() => { const h = createHash('sha256'), d = path.join(ICI, 'web'); for (const f of fs.readdirSync(d, { recursive: true }).sort()) if (/\.(m?js|css)$/.test(f)) h.update(f).update(fs.readFileSync(path.join(d, f))); return 'v-' + h.digest('hex').slice(0, 12); })();
/** Pour ouvrir le tableau sans réseau : sw.js garde la page et ses fichiers. La règle de sécurité y est écrite. */
const COQUE = fs.readdirSync(path.join(ICI, 'web'), { recursive: true }).filter(f => /\.(m?js|css|woff2)$/.test(f) && !/^(sw|hall|claude|entrer|copies)\./.test(f)).map(f => `/web/${VERSION}/${f}`).sort();
const sw = req => fs.readFileSync(path.join(ICI, 'web', 'sw.js'), 'utf8').replace('__VERSION__', VERSION).replace('__REGLE__', () => cspTableau(req)).replace('__COQUE__', () => JSON.stringify(COQUE));
const cspCopies = req => { const h = /^[\w.:[\]-]+$/.test(req.headers.host ?? '') ? req.headers.host : 'invalid'; return `default-src 'none'; script-src ${h}/web/; connect-src ${h}/copies/ ${h}/fichiers/; worker-src ${h}/sw.js; frame-ancestors 'none'; form-action 'none'; base-uri 'none'`; };

/** Une Ardoise telle qu'un appareil la garde, ouverte ou non. Un gros journal n'est relu que s'il a changé. */
const lues = new Map();
function deCote(id) {
  const d = path.join(SEANCES, id), ici = id === path.basename(S.d), f = path.join(d, 'journal.jsonl'), st = fs.statSync(f, { throwIfNoEntry: false }), m = `${st?.mtimeMs} ${st?.size}`; let c = lues.get(id);
  const lire = () => ici ? S.journal : st ? fs.readFileSync(f, 'utf8').split('\n').filter(Boolean).flatMap(l => { try { return [JSON.parse(l)]; } catch { return []; } }) : [];
  if (c?.m !== m) { const j = lire(); c = { m, n: j.length, sceau: sceau(j), fin: j.at(-1)?.h ?? 0 }; lues.set(id, c); }
  const e = ici ? { nom: S.nom, avances: S.avances, matiere: S.matiere } : lireJson(path.join(d, 'etat.json'), {}), images = fs.existsSync(path.join(d, 'fichiers')) ? fs.readdirSync(path.join(d, 'fichiers')).filter(n => /\.(png|jpe?g|webp|gif|svg)$/i.test(n) && fs.statSync(path.join(d, 'fichiers', n)).size < 6e6) : [];
  const fiche = { seance: e.nom ?? id, tailles: lireJson(path.join(d, 'tailles.json'), {}), avances: e.avances ?? {}, programme: publicProg(lireProgramme(e.matiere)) ?? null, cours: hall.coursDe(id), images };
  return { ...c, lire, fiche, f: createHash('sha256').update(JSON.stringify(fiche)).digest('hex').slice(0, 16) };
}
function servir(res, racine, rel, code = 200, garder = false) {
  const f = path.join(racine, path.normalize('/' + rel)); // normalize sur un chemin absolu : pas de « .. »
  fs.readFile(f, (e, b) => {
    if (e) return repondre(res, 404, 'Introuvable');
    if (racine === path.join(ICI, 'web') && f.endsWith('.html')) b = b.toString().replace(/"\/web\/([^"]+\.(?:js|css))"/g, `"/web/${VERSION}/$1"`);
    repondre(res, code, b, TYPES[path.extname(f).toLowerCase()] ?? 'application/octet-stream', garder ? 'public, max-age=31536000, immutable' : undefined);
  });
}
/** L'empreinte des n premières entrées : si l'appareil a gardé exactement celles-là, on n'envoie que la suite. */
const sceau = (journal, n = journal.length) => { const h = createHash('sha256'); for (let i = 0; i < n; i++) h.update(JSON.stringify(journal[i])).update('\n'); return h.digest('hex').slice(0, 24); };
function dejaLa(garde, id, journal) { const [, n, s] = (garde ?? '').split(',').map(x => x.split('~')).find(x => x[0] === id) ?? []; return +n > 0 && +n <= journal.length && sceau(journal, +n) === s ? +n : 0; }
function envoyerJson(req, res, d) {
  const b = JSON.stringify(d); if (!/\bgzip\b/.test(req.headers['accept-encoding'] ?? '')) return repondre(res, 200, b, TYPES['.json']);
  zlib.gzip(b, { level: 4 }, (e, c) => { if (e) return repondre(res, 500, 'gzip'); res.setHeader('content-encoding', 'gzip'); repondre(res, 200, c, TYPES['.json']); });
}
/** Un flux d'événements, compressé si l'appareil le permet : un cours entier pèse plusieurs Mo. */
function ouvrirFlux(req, res) {
  const z = /\bgzip\b/.test(req.headers['accept-encoding'] ?? '') && zlib.createGzip();
  res.writeHead(200, { 'content-type': 'text/event-stream', 'cache-control': 'no-cache, no-transform', ...z && { 'content-encoding': 'gzip' } });
  if (!z) return res;
  z.pipe(res); z.on('error', () => res.destroy()); res.on('close', () => z.destroy());
  return { write(s) { if (z.destroyed) return; z.write(s); z.flush(zlib.constants.Z_SYNC_FLUSH); } };
}
async function traiter(req, res) {
  try {
    const u = new URL(req.url, 'http://x'), p = decodeURIComponent(u.pathname);
    res.setHeader('cross-origin-opener-policy', 'same-origin'); res.setHeader('x-frame-options', 'DENY'); res.setHeader('referrer-policy', 'no-referrer');
    const surPlace = !req.headers['x-forwarded-for'] && /^(::1|(::ffff:)?127\.)/.test(req.socket.remoteAddress ?? '');
    if (p.startsWith('/prof/')) {
      if (req.headers['x-prof'] !== cles.prof) return repondre(res, 403, 'Refusé');
      activite = profVu = Date.now();
      if (p === '/prof/attendre') return attendre(req, res, Math.min(9e4, +(await corps(req)).delai || 0));
      const f = PROF[p.slice(6)]; if (!f) return repondre(res, 404, 'Commande inconnue');
      return repondre(res, ...await f(await corps(req, 9e7)));
    }
    if (req.method === 'GET' && p.startsWith('/web/')) { const v = /^\/web\/(v-[0-9a-f]{12})\//.exec(p)?.[1]; return servir(res, path.join(ICI, 'web'), p.slice(v ? 6 + v.length : 5), 200, v === VERSION); }
    if (req.method === 'GET' && p.startsWith('/outils/libs/')) return servir(res, path.join(OUTILS, 'libs'), p.slice(13));
    if (req.method === 'GET' && p === '/sw.js') return repondre(res, 200, sw(req), TYPES['.js']);
    if (PUBLIC && p === '/entrer') {
      if (req.method === 'GET') return servir(res, path.join(ICI, 'web'), 'entrer.html');
      const c = appareils.entrer((await corps(req)).code, req.headers['user-agent']); if (!c) return repondre(res, 403, 'Ce code a expiré ou a déjà servi.');
      res.setHeader('set-cookie', c); return repondre(res, 200, 'ok');
    }
    const moi = appareils.qui(req);
    if (!moi && !(u.searchParams.get('cle') === cles.eleve && (!PUBLIC || surPlace))) return PUBLIC && req.headers['sec-fetch-mode'] === 'navigate' ? servir(res, path.join(ICI, 'web'), 'entrer.html', 403) : repondre(res, 403, 'Adresse incomplète : ouvre le lien donné par Claude.');
    if (req.method === 'POST' && req.headers.origin && URL.parse(req.headers.origin)?.host !== req.headers.host) return repondre(res, 403, 'Refusé');
    if (/^\/(appareils|claude|notes|accueil|lire|entrainement|cartes|soul|app)(\/|$)/.test(p)) return PUBLIC && !moi ? repondre(res, 403, 'Refusé') : await traiterApp(req, res, p, moi);
    if (p === '/') { res.setHeader('cross-origin-opener-policy', 'unsafe-none'); res.setHeader('content-security-policy', cspTableau(req)); }
    if (req.method === 'GET' && p === '/') return servir(res, path.join(ICI, 'web'), 'index.html');
    if (p === '/hall' || p.startsWith('/hall/')) return await traiterHall(req, res, u, p);
    if (req.method === 'GET' && p.startsWith('/fichiers/')) { const s = u.searchParams.get('seance'); res.setHeader('content-security-policy', 'sandbox'); return servir(res, path.join(s && hall.existe(s) ? path.join(SEANCES, s) : S.d, 'fichiers'), p.slice(10)); }
    if (req.method === 'GET' && p === '/presence') { res.writeHead(200, { 'content-type': 'application/json', 'cache-control': 'no-store' }); return res.end(JSON.stringify(presence())); }
    if (req.method === 'GET' && p === '/journal') { // un gros journal : les moteurs lisent mal un événement de plusieurs Mo
      if (u.searchParams.get('id') !== path.basename(S.d)) return repondre(res, 409, 'Un autre tableau est ouvert.');
      return envoyerJson(req, res, S.journal.slice(+u.searchParams.get('de') || 0, +u.searchParams.get('a') || undefined));
    }
    if (p === '/copies') { res.setHeader('content-security-policy', cspCopies(req)); return servir(res, path.join(ICI, 'web'), 'copies.html'); }
    if (req.method === 'GET' && p === '/copies/liste') return repondre(res, 200, JSON.stringify(hall.toutes().map(id => { const { n, sceau, f, fin } = deCote(id); return { id, n, sceau, f, vu: fin }; })), TYPES['.json'], 'no-store');
    if (req.method === 'GET' && p === '/copies/une') {
      const id = u.searchParams.get('id'); if (!hall.existe(id)) return repondre(res, 404, 'Cette Ardoise n’existe plus.');
      const { lire, fiche, f, sceau: s, n } = deCote(id), j = lire(), la = dejaLa(u.searchParams.get('garde'), id, j);
      return envoyerJson(req, res, { la, n, sceau: s, f, fiche, journal: j.slice(la) });
    }
    if (req.method === 'POST' && p === '/ouvrir') { const { id } = await corps(req); if (!hall.existe(id)) return repondre(res, 422, 'Cette Ardoise n’existe plus.'); if (id !== path.basename(S.d)) changer(id); return repondre(res, 200, 'ok'); }
    if (req.method === 'GET' && p === '/flux') {
      let s, t; do { s = S; t = await tailles(); } while (s !== S);
      const flux = ouvrirFlux(req, res), la = dejaLa(u.searchParams.get('garde'), path.basename(S.d), S.journal);
      flux.write(`event: depart\ndata: ${JSON.stringify({ version: VERSION, seance: S.nom, id: path.basename(S.d), tailles: t, la, total: S.journal.length, sceau: sceau(S.journal), journal: S.journal.length - la < 60 ? S.journal.slice(la) : null, avances: S.avances, etat, phrase, appelable: !!PUBLIC, temps: detailTemps(), programme: publicProg(progSeance()), jour: accueil.proches(), cours: hall.coursDe(path.basename(S.d)) })}\n\n`);
      if (u.searchParams.has('cid')) diffuser('tablette', {}); // un écran de plus : le QR code a servi
      eleves.add(flux); res.on('close', () => eleves.delete(flux)); return;
    }
    if (req.method === 'POST' && p === '/present') { battre(); return repondre(res, 200, 'ok'); }
    if (req.method === 'POST' && p === '/calcul') { try { return repondre(res, 200, JSON.stringify(await lireEcriture(await corps(req, 2e6))), TYPES['.json']); } catch (e) { if (e instanceof Refus) return repondre(res, 422, e.message); throw e; } }
    if (req.method === 'POST' && p === '/calculs') { noterCalculs(await corps(req, 1e6)); return repondre(res, 200, 'ok'); }
    if (req.method === 'POST' && p === '/eleve') { recevoir(await corps(req)); return repondre(res, 200, 'ok'); }
    if (req.method === 'POST' && p === '/avance') {
      const { id, n, fini, suite, cid, places, seance } = await corps(req); if (seance && seance !== path.basename(S.d)) return repondre(res, 200, 'ok');
      const a = S.avances[id];
      if (S.journal.some(e => e.t === 'code' && e.id === id)) { S.avances[id] = { n: Math.max(a?.n ?? 0, +n || 0), fini: !!(a?.fini || fini), places: { ...places, ...a?.places } }; garder(); if (suite) diffuser('avance', { cid, id, n: +n || 0 }); }
      return repondre(res, 200, 'ok');
    }
    repondre(res, 404, 'Introuvable');
  } catch (e) { console.error(e); repondre(res, 500, String(e?.message ?? e)); }
}
process.on('SIGTERM', () => { coulisse.fermer(); notes.fermer(); process.exit(0); });
const principal = http.createServer(LENT, traiter);
principal.on('error', e => { console.error(e.message); process.exit(1); });
principal.listen(PORT, ECOUTE, () => { console.log(`Ardoise sur ${PORT}`); if (fs.existsSync(fTablette)) reseau(lireJson(fTablette, {}).local).catch(e => console.error(e)); });
