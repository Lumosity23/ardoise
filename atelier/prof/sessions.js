// Lance et ferme la session de Claude (une seule à la fois), à la demande de l'Ardoise. Joignable du réseau Docker seulement.
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { execFile, spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';

const H = process.env.HOME, ICI = path.dirname(new URL(import.meta.url).pathname), COURS = path.join(H, 'cours'), NOM = 'prof', PORT = +(process.env.PROF_PORT || 7430), CLAUDE = process.env.PROF_CLAUDE || 'claude';
const lire = (f, d) => { try { return JSON.parse(fs.readFileSync(f, 'utf8')); } catch { return d; } };
const cle = () => lire(path.join(process.env.ARDOISE_CONFIG || path.join(H, '.config', 'ardoise'), 'serveur.json'), {}).prof;
const faire = (cmd, args, timeout = 20000) => new Promise(ok => execFile(cmd, args, { timeout }, (e, out) => ok({ ok: !e, out: String(out ?? '') })));

/** Les réglages viennent de l'image : une session ne peut pas élargir ses droits pour la suivante. */
function preparer(d0 = COURS) {
  for (const d of [COURS, d0, path.join(H, '.claude')]) fs.mkdirSync(d, { recursive: true });
  fs.copyFileSync(path.join(ICI, 'reglages.json'), path.join(H, '.claude', 'settings.json'));
  const f = path.join(H, '.claude.json'), c = lire(f, {}); c.hasCompletedOnboarding = true; c.projects ??= {}; for (const d of [COURS, d0]) c.projects[d] = { ...c.projects[d], hasTrustDialogAccepted: true, hasCompletedProjectOnboarding: true };
  fs.writeFileSync(f, JSON.stringify(c), { mode: 0o600 });
}
/** Une conversation par cours : les idées d'un cours ne remplissent pas la mémoire d'un autre. */
const FILS = path.join(COURS, 'fils.json'); let ouvert = null;
/** Le modèle se choisit quand une conversation commence, et ne change plus. Une ancienne conversation (un simple identifiant) garde celui du compte. */
const MODELES = { haiku: 'Haiku', sonnet: 'Sonnet', opus: 'Opus' };
/** Rien que ce qui sert à faire cours : les connecteurs et les skills du compte prenaient des milliers de tokens à chaque session. */
const LEGER = outils => ['--strict-mcp-config', '--disable-slash-commands', '--tools', outils];
/** La liste de « /model », donnée par Claude Code lui-même, sans appeler de modèle. Un nom court (« opus ») suit la dernière version. */
const LISTE = path.join(H, '.cache', 'prof', 'modeles.json'), SECOURS = Object.entries(MODELES).map(([valeur, nom]) => ({ valeur, vrai: valeur, nom, detail: '', ancien: false }));
let liste = lire(LISTE, null), listeVue = 0, demandeListe = null;
function lireListe() {
  return new Promise(ok => {
    let s = '', fini = false; const p = spawn(CLAUDE, ['-p', '--input-format', 'stream-json', '--output-format', 'stream-json', '--verbose', '--setting-sources', 'project', '--no-session-persistence', ...LEGER('')], { cwd: H, stdio: ['pipe', 'pipe', 'ignore'] });
    const rendre = l => { if (fini) return; fini = true; clearTimeout(garde); p.kill(); ok(l); }, garde = setTimeout(() => rendre(null), 20e3);
    p.on('error', () => rendre(null)); p.on('close', () => rendre(null)); p.stdin.on('error', () => {});
    p.stdout.on('data', d => { s += d; for (const l of s.split('\n').slice(0, -1)) { try { const m = JSON.parse(l).response?.response?.models; if (Array.isArray(m)) return rendre(m); } catch { /* une autre ligne */ } } s = s.slice(s.lastIndexOf('\n') + 1); });
    p.stdin.write(JSON.stringify({ type: 'control_request', request_id: '1', request: { subtype: 'initialize' } }) + '\n');
  });
}
async function modeles() {
  if (liste && Date.now() - listeVue < 3600e3) return liste; if (!(await connecte())) return liste ?? SECOURS;
  const l = await (demandeListe ??= lireListe().finally(() => { demandeListe = null; }));
  const bons = (l ?? []).filter(m => m.value !== 'default' && MODELE.test(m.value)).map(m => ({ valeur: m.value, vrai: MODELE.test(m.resolvedModel ?? '') ? m.resolvedModel : m.value, nom: String(m.displayName ?? m.value), detail: String(m.description ?? ''), ancien: !!m.overflow }));
  if (bons.length) { liste = bons; listeVue = Date.now(); fs.mkdirSync(path.dirname(LISTE), { recursive: true }); fs.writeFileSync(LISTE, JSON.stringify(liste)); }
  return liste ?? SECOURS;
}
const MODELE = /^[a-z0-9][a-z0-9.\-[\]]{0,60}$/, trouver = (l, m) => l.find(x => x.valeur === m || x.vrai === m);
const lireFils = () => Object.fromEntries(Object.entries(lire(FILS, {})).map(([c, f]) => [c, typeof f === 'string' ? { id: f } : f]));
const garderFils = f => { fs.writeFileSync(FILS + '.part', JSON.stringify(f)); fs.renameSync(FILS + '.part', FILS); };
let compte = { t: 0, ok: false };
/** Son compte Claude est-il relié ? Une réponse « oui » est gardée un moment. */
async function connecte() {
  if (Date.now() - compte.t < (compte.ok ? 300e3 : 3e3)) return compte.ok;
  const r = await faire(CLAUDE, ['auth', 'status']); let ok = false; try { ok = JSON.parse(r.out).loggedIn === true; } catch { /* pas relié */ }
  compte = { t: Date.now(), ok }; return ok;
}
async function etat() { const r = await faire('tmux', ['display-message', '-p', '-t', `=${NOM}:`, '#{session_created}']), t = +r.out.trim(); return { connecte: await connecte(), marche: r.ok && t > 0, cours: r.ok && t > 0 ? ouvert : null, fils: Object.keys(lireFils()), modeles: Object.fromEntries(Object.entries(lireFils()).map(([c, f]) => [c, nomModele(f)])), depuis: r.ok && t > 0 ? t * 1000 : null }; }
/** Où Claude Code range la conversation d'un cours : le chemin du dossier, avec des tirets. */
const dossierFil = cours => path.join(H, '.claude', 'projects', path.join(COURS, cours).replace(/[^a-zA-Z0-9]/g, '-'));
/** Le contexte utilisé, lu dans la dernière réponse de la conversation. */
function contexte(cours, id) {
  const f = path.join(dossierFil(cours), id + '.jsonl'); let utilise = null, vu = null;
  try {
    vu = fs.statSync(f).mtimeMs; const n = fs.statSync(f).size, k = Math.min(n, 4e5), b = Buffer.alloc(k), h = fs.openSync(f, 'r'); fs.readSync(h, b, 0, k, n - k); fs.closeSync(h);
    for (const l of b.toString().split('\n').reverse()) { let e; try { e = JSON.parse(l); } catch { continue; } const u = !e.isSidechain && e.message?.usage; if (u) { utilise = (u.input_tokens ?? 0) + (u.cache_creation_input_tokens ?? 0) + (u.cache_read_input_tokens ?? 0) + (u.output_tokens ?? 0); break; } }
  } catch { /* pas encore de conversation */ }
  return { utilise, vu, taille: lire(path.join(H, '.cache', 'prof', id + '.json'), {}).taille ?? null };
}
/** Le nom exact, dès que la session l'a dit ; avant, celui qui a été choisi. */
const nomModele = ({ id, modele }) => lire(path.join(H, '.cache', 'prof', id + '.json'), {}).modele || (modele && trouver(liste ?? [], modele)?.nom) || MODELES[modele] || null;
async function sessions() { const e = await etat(); return { ...e, sessions: Object.entries(lireFils()).map(([cours, f]) => ({ cours, marche: e.cours === cours, depuis: e.cours === cours ? e.depuis : null, ...contexte(cours, f.id), modele: nomModele(f) })) }; }
async function supprimer({ cours }) {
  const fils = lireFils(), id = fils[cours]?.id; if (!id) return [404, 'Cette session n’existe plus.'];
  if ((await etat()).cours === cours) await fermer({});
  delete fils[cours]; garderFils(fils);
  for (const f of [path.join(dossierFil(cours), id + '.jsonl'), path.join(dossierFil(cours), id), path.join(H, '.cache', 'prof', id + '.json')]) fs.rmSync(f, { recursive: true, force: true });
  return [200, ''];
}
/** Les consignes de Claude sont les nôtres, à la place de celles de Claude Code, faites pour programmer. Elles contiennent déjà le guide et SOUL.md. */
const OUTILS_PROF = 'Bash,Read,WebSearch', ligne = async (...args) => { const r = await faire('ardoise', args, 6000); /* l'app attend dix secondes au plus */ return r.ok ? r.out.trim() : ''; };
async function consignes() { const g = await ligne('guide'); return [fs.readFileSync(path.join(ICI, 'consigne.md'), 'utf8').trim(), g || 'Le guide n’a pas pu être lu : lance « ardoise guide » et lis tout avant de commencer.'].join('\n\n'); }
const ATTENDS = 'Sans rien jouer, lance « ardoise attendre » en arrière-plan et arrête-toi : il t’écrira quand il voudra. Tu regarderas le tableau (« ardoise voir ») seulement à ce moment-là, si tu en as besoin.';
const debut = async () => { const e = await ligne('etat'); return `${e ? `Voici où en est le tableau :\n\n${e}` : 'Regarde où en est l’élève avec « ardoise etat ».'}\n\n${ATTENDS}`; };
const REPRISE = `Tu reprends ce cours là où vous en étiez. Regarde ce qui a changé avec « ardoise etat ». ${ATTENDS}`;
async function lancer({ cours, neuf, modele } = {}) {
  if (!/^[\p{L}\p{N}_-]{1,120}$/u.test(cours ?? '')) return [400, 'Cours inconnu.']; const choisi = modele == null ? null : trouver(await modeles(), modele); if (modele != null && !choisi) return [400, 'Ce modèle n’est pas proposé.'];
  const e = await etat(); if (!e.connecte) return [409, 'Le compte Claude n’est pas encore relié au serveur.']; if (e.marche) { if (e.cours === cours && !neuf) return [200, '']; await fermer({}); }
  const d = path.join(COURS, cours), fils = lireFils(), suite = !neuf && fils[cours], fil = suite || { id: randomUUID(), ...choisi && { modele: choisi.vrai } }; preparer(d);
  const [regles, premier] = await Promise.all([consignes(), suite ? REPRISE : debut()]);
  const r = await faire('tmux', ['new-session', '-d', '-s', NOM, '-x', '180', '-y', '50', '-c', d, '-e', 'CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1', CLAUDE, suite ? '--resume' : '--session-id', fil.id, ...fil.modele ? ['--model', fil.modele] : [], '--permission-mode', 'dontAsk', ...LEGER(OUTILS_PROF), '--system-prompt', regles, premier]);
  if (r.ok) { ouvert = cours; fils[cours] = fil; garderFils(fils); }
  return r.ok ? [200, ''] : [500, 'La session n’a pas démarré.'];
}
const fermer = async ({ sauf } = {}) => { if (sauf && (await etat()).cours === sauf) return [200, '']; await faire('tmux', ['kill-session', '-t', `=${NOM}`]); return [200, '']; };

/** Le matin : Claude prépare l'accueil sans tableau ni conversation, avec quelques commandes seulement. */
let matinEnCours = false;
async function matin() {
  if (!(await etat()).connecte) return [409, 'Le compte Claude n’est pas encore relié au serveur.']; if (matinEnCours) return [200, ''];
  const d = path.join(COURS, 'accueil'); preparer(d); matinEnCours = true;
  execFile(CLAUDE, ['-p', 'Prépare l’accueil de l’élève pour aujourd’hui.', '--system-prompt', fs.readFileSync(path.join(ICI, 'matin.md'), 'utf8'), '--setting-sources', 'project', '--settings', path.join(ICI, 'reglages-matin.json'), '--permission-mode', 'dontAsk', ...LEGER('Bash'), '--max-turns', '40'], { cwd: d, timeout: 12 * 60e3, maxBuffer: 1e7 }, (e, out) => { matinEnCours = false; try { fs.writeFileSync(path.join(d, 'dernier.txt'), `${new Date().toISOString()} ${e ? 'ÉCHEC ' + (e.killed ? 'trop long' : e.code) : 'fait'}\n${String(out ?? '').slice(-4000)}`); } catch { /* le disque est plein */ } }).stdin?.end();
  return [200, ''];
}

/** Une question posée dans une note, avec l'image de l'endroit. Une à la fois ; la réponse reste sur le disque. */
const QUESTIONS = path.join(COURS, 'questions'), ID = /^[\w-]{1,64}$/; let file = Promise.resolve();
const noter = (id, r) => { const f = path.join(QUESTIONS, id + '.json'); fs.writeFileSync(f + '.part', JSON.stringify(r)); fs.renameSync(f + '.part', f); };
async function question({ id, texte = '', image, note = '', modele = 'haiku' }) { // court et rapide, sauf si l'app en choisit un autre
  if (!ID.test(id ?? '')) return [400, 'Question illisible.']; if (!Object.hasOwn(MODELES, modele) && !trouver(await modeles(), modele)) return [400, 'Ce modèle n’est pas proposé.']; if (!(await etat()).connecte) return [409, 'Le compte Claude n’est pas encore relié au serveur.'];
  preparer(QUESTIONS); noter(id, { etat: 'attend' }); enCours.add(id);
  // Sans outil ni mode d'emploi de Claude Code, et l'image dans le message : une question entière tient sous 1000 tokens.
  const message = { type: 'user', message: { role: 'user', content: [...image ? [{ type: 'image', source: { type: 'base64', media_type: 'image/png', data: image } }] : [], { type: 'text', text: `Note : « ${note} »\nQuestion : ${texte || '(dans l’image)'}` }] } };
  file = file.then(() => new Promise(fini => {
    const p = execFile(CLAUDE, ['-p', '--input-format', 'stream-json', '--output-format', 'stream-json', '--verbose', '--model', modele, '--effort', 'low', '--system-prompt', fs.readFileSync(path.join(ICI, 'question.md'), 'utf8').trim(), '--setting-sources', 'project', '--settings', path.join(ICI, 'reglages-question.json'), '--permission-mode', 'dontAsk', '--no-session-persistence', ...LEGER('')], { cwd: QUESTIONS, timeout: 4 * 60e3, maxBuffer: 1e7 }, (e, out) => {
      let t = '', rate = !!e; for (const l of String(out ?? '').split('\n')) try { const j = JSON.parse(l); if (j.type === 'result') { t = String(j.result ?? '').trim(); rate = !!j.is_error; } } catch { /* une autre ligne */ }
      noter(id, rate || !t ? { etat: 'echec', texte: e?.killed ? 'Claude a mis trop longtemps.' : 'Claude n’a pas pu répondre.' } : { etat: 'pret', texte: t.slice(0, 20000), h: Date.now() }); enCours.delete(id); fini();
    });
    p.stdin?.on('error', () => {}); p.stdin?.end(JSON.stringify(message) + '\n');
  }));
  return [200, ''];
}
/** Une question restée en attente sans personne pour y répondre (redémarrage) se repose. */
const enCours = new Set();
const reponse = ({ id }) => { if (!ID.test(id ?? '')) return [400, 'Question illisible.']; const r = lire(path.join(QUESTIONS, id + '.json'), { etat: 'absent' }); return [200, r.etat === 'attend' && !enCours.has(id) ? { etat: 'absent' } : r]; };

let tour = Promise.resolve(); // une demande à la fois : deux appareils qui appuient ensemble ne font pas deux sessions
http.createServer((req, res) => {
  const dire = (code, corps) => { res.writeHead(code, { 'content-type': 'application/json; charset=utf-8' }); res.end(typeof corps === 'string' ? corps : JSON.stringify(corps)); };
  if (req.url === '/sante') return dire(200, {});
  if (!cle() || req.headers['x-prof'] !== cle()) return dire(403, 'Refusé');
  if (req.method === 'GET' && req.url === '/consignes') return consignes().then(prof => dire(200, [{ nom: 'Le prof', quand: 'Au début de chaque nouvelle session.', texte: prof }, { nom: 'Le « ? » dans tes notes', quand: 'À chaque question.', texte: fs.readFileSync(path.join(ICI, 'question.md'), 'utf8').trim() }]), e => dire(500, String(e.message)));
  if (req.method === 'GET' && req.url === '/modeles') return modeles().then(l => dire(200, l), e => dire(500, String(e.message)));
  tour = tour.then(async () => {
    if (req.method === 'GET' && req.url === '/sessions') return dire(200, await sessions());
    if (req.method === 'GET' && req.url === '/etat') return dire(200, await etat());
    const f = req.method === 'POST' && { '/lancer': lancer, '/fermer': fermer, '/supprimer': supprimer, '/matin': matin, '/question': question, '/reponse': reponse }[req.url]; if (!f) return dire(404, 'Introuvable');
    let c = ''; for await (const x of req) if ((c += x).length > (req.url === '/question' ? 1e7 : 1e4)) return dire(413, 'Trop long'); try { c = JSON.parse(c || '{}'); } catch { return dire(400, 'Illisible'); }
    const [code, souci] = await f(c); dire(code, code !== 200 ? souci : souci || await etat());
  }).catch(e => dire(500, String(e.message)));
}).listen(PORT, () => { preparer(); modeles().catch(() => {}); console.log(`Sessions sur ${PORT}`); });
process.on('SIGTERM', () => process.exit(0));
