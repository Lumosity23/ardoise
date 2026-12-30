#!/usr/bin/env node
// La main de Claude : une commande courte pour piloter le tableau depuis la discussion.
import http from 'node:http';
import https from 'node:https';
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { guide } from './guide.js';

const RACINE = path.dirname(path.dirname(fs.realpathSync(fileURLToPath(import.meta.url))));
const CONFIG = process.env.ARDOISE_CONFIG || path.join(os.homedir(), '.config', 'ardoise');
const PORT = +(process.env.ARDOISE_PORT || 7420);
const AIDE = `ardoise — un tableau vivant, piloté par du code

  Faire cours
  ardoise guide [chapitre | tout]                        l'essentiel pour faire cours (à lire en premier), ou un chapitre
  ardoise ouvrir ["Titre"] [--sans-fenetre]              ouvre (ou reprend) une séance
  ardoise hall                                           ouvre le hall : ses dossiers, ses Ardoises, ses fichiers
  ardoise joue [fichier.js] [--essai] [--coupe] [--tel-quel]   joue du code (lu sur l'entrée standard)
  ardoise dis "Je prépare un exercice"                   phrase affichée à l'élève pendant que tu travailles
  ardoise attendre                                       attend que l'élève envoie quelque chose
  ardoise voir [tout | id | x,y,w,h]                     photographie le tableau
  ardoise etat [tout]                                    ce qu'il y a de récent sur le tableau, ou tout
  ardoise fichier <image|pdf> [--page N] [--rogne x,y,w,h en %]

  L'accueil de l'élève (à préparer sans le tableau)
  ardoise accueil                                        agenda, choses à faire, blocs
  ardoise bloc <id> --titre "…" --texte "…" [--rang N]   écrit un bloc (ou --depuis fichier.md) ; --retirer
  ardoise todo "…" [--pour 2027-01-28] [--etoile]        ajoute une chose à faire
  ardoise jour [demain | 2027-01-28]                     sa journée : ses cours, ce que tu as prévu, les trous
  ardoise jour "Chimie : isomères" --de 14:00 --a 15:30 [--le demain] [--note "…"]   pose une séance dans sa journée
  ardoise jour <id> [--de … --a … --le … --titre …] | --retirer   change ou retire une séance que tu as posée
  ardoise roadbook ["Cours"] [--depuis fichier.md]       où en est un cours, ce qui vient, ce qui est prêt
  ardoise cartes ["Cours"] [--depuis -] [--retirer id]    ses cartes de révision : voir, ajouter, corriger, retirer

  Grandir
  ardoise outils [nom]                                   les outils partagés, ou le mode d'emploi de l'un d'eux
  ardoise outil <mon_outil.js> [-]                       vérifie et partage un outil : t.mon_outil(…)
  ardoise eleve [fiche]                                  ce qu'on sait de l'élève
  ardoise eleve note <matière> "…"                       retient quelque chose sur lui dans une matière
  ardoise soul [fais|evite|sait "…"] [--depuis f.md]     comment il aime avoir cours (SOUL.md)
  ardoise programme [matière]                            son programme d'examen (et le lie à la séance)
  ardoise coche <n|mots> [--vu | --non]                  coche un point qu'il maîtrise : il le voit se cocher

  ardoise point "…" [--chapitre "…"] [--etoile]          ajoute un point à maîtriser ; <n> --texte "…" le corrige, <n> --retirer l'enlève
  ardoise cours ["Chimie"]                               ses cours : son dossier dans l'app (PDF, notes, Ardoises), syllabus, slides, exercices, anciens examens
  ardoise cours --cherche "aldose cétose"                les pages qui en parlent (dans le cours du tableau ; ou : ardoise cours "Chimie" --cherche …)
  ardoise cours <id> [--pages 34-36]                     le sommaire d'un document, ou le texte de ses pages
  ardoise cours <id> --image 34 [--zone x,y,l,h]         la photo d'une page (schémas, écriture à la main), prête pour t.image ; zone en % sur un PDF
  ardoise eleve <fiche> --depuis <fichier.md>            remplace une fiche (l'ancienne est gardée)
  ardoise programme <matière> --depuis <fichier.md>      écrit ou remplace un programme d'examen

  ardoise tablette [--wifi] [--arret]                    ouvre le même tableau sur sa tablette (QR code)
  ardoise appareil [--ici]                               autorise un appareil (Ardoise sur le serveur) ; --ici : cet ordinateur
  ardoise seances | arret
`;

/** serveur.json = { url, prof } : l'Ardoise tourne sur un serveur. Sans ce fichier, elle tourne ici. */
const SERVEUR = (() => { try { return JSON.parse(fs.readFileSync(path.join(CONFIG, 'serveur.json'), 'utf8')); } catch { return null; } })();
const BASE = SERVEUR?.url.replace(/\/$/, '') ?? `http://127.0.0.1:${PORT}`, porteur = BASE.startsWith('https:') ? https : http;
const brute = (route, corps) => new Promise((ok, ko) => {
  const cle = SERVEUR?.prof ?? JSON.parse(fs.readFileSync(path.join(CONFIG, 'cles.json'), 'utf8')).prof;
  const r = porteur.request(`${BASE}/prof/${route}`, { method: 'POST', headers: { 'x-prof': cle, 'content-type': 'application/json' } }, s => { const l = []; s.on('data', d => l.push(d)); s.on('end', () => ok({ code: s.statusCode, b: Buffer.concat(l) })); s.on('error', ko); });
  r.on('error', ko); r.end(JSON.stringify(corps ?? {}));
});
async function demande(route, corps) {
  const { code, b } = await brute(route, corps); let texte = b.toString(); if (!SERVEUR) return { code, texte };
  for (const f of new Set(texte.match(/\/\S+\/(?:captures|fichiers)\/[^\s/]+\.(?:png|jpe?g|webp|gif)/g) ?? [])) { // les images sont là-bas : on en rapporte une copie
    const i = await brute('image', { f }); if (i.code !== 200) continue;
    const d = path.join(os.homedir(), '.cache', 'ardoise', path.basename(path.dirname(path.dirname(f)))), ici = path.join(d, path.basename(f)); fs.mkdirSync(d, { recursive: true, mode: 0o700 }); fs.writeFileSync(ici, i.b); texte = texte.replaceAll(f, ici);
  }
  return { code, texte };
}
/** Attend l'élève ; par tranches de 75 s, parce qu'un tunnel coupe une demande trop longue. */
async function attendre() {
  for (let rates = 0; ;) {
    let r; try { r = await demande('attendre', { delai: 75e3 }); if (r.code >= 502) throw new Error(`le serveur répond ${r.code}`); rates = 0; } catch (e) { if (!SERVEUR || ++rates > 40) throw e; await new Promise(f => setTimeout(f, 3000)); continue; }
    if (r.code !== 202) return r;
  }
}
const debout = () => new Promise(ok => { const r = porteur.get(`${BASE}/web/style.css`, s => { s.resume(); ok(s.statusCode === 200); }); r.on('error', () => ok(false)); });
async function demarrer() {
  if (await debout()) return; if (SERVEUR) throw new Error(`${BASE} ne répond pas. Vérifie le réseau, puis le conteneur « ardoise » sur le serveur.`);
  fs.mkdirSync(CONFIG, { recursive: true, mode: 0o700 });
  const log = fs.openSync(path.join(CONFIG, 'serveur.log'), 'w', 0o600);
  spawn(process.execPath, [path.join(RACINE, 'serveur.js')], { detached: true, stdio: ['ignore', log, log], env: process.env }).unref();
  for (let i = 0; i < 60; i++) { await new Promise(r => setTimeout(r, 100)); if (await debout()) return; }
  throw new Error('le serveur ne démarre pas : ' + fs.readFileSync(path.join(CONFIG, 'serveur.log'), 'utf8').slice(-400));
}

const [cmd, ...reste] = process.argv.slice(2);
const drap = n => { const i = reste.indexOf('--' + n); if (i < 0) return false; reste.splice(i, 1); return true; };
/** Un texte long : dans un fichier, ou sur l'entrée standard avec « - ». */
const texteDe = f => fs.readFileSync(f === '-' ? 0 : f, 'utf8');
const valeur = n => { const i = reste.indexOf('--' + n); return i < 0 ? undefined : reste.splice(i, 2)[1]; };
try {
  if (!cmd || cmd === 'aide' || cmd === '--help') { console.log(AIDE); process.exit(0); }
  if (cmd !== 'arret') await demarrer(); else if (!await debout()) { console.log('Déjà arrêté.'); process.exit(0); }
  let r;
  if (cmd === 'ouvrir') {
    const reseau = drap('reseau'), sans = drap('sans-fenetre');
    r = await demande('ouvrir', { nom: reste.join(' ').trim(), reseau: reseau && !SERVEUR });
    if (r.code === 200 && !sans && / 0 navigateur/.test(r.texte)) { const u = /Tableau : (\S+)/.exec(r.texte)[1]; spawn('xdg-open', [u], { detached: true, stdio: 'ignore' }).on('error', () => {}).unref(); }
  } else if (cmd === 'hall') {
    const sans = drap('sans-fenetre'); r = await demande('hall'); if (r.code === 200 && !sans) spawn('xdg-open', [/(https?:\S+)/.exec(r.texte)[1]], { detached: true, stdio: 'ignore' }).on('error', () => {}).unref();
  } else if (cmd === 'joue') {
    const essai = drap('essai'), coupe = drap('coupe'), telquel = drap('tel-quel');
    r = await demande('joue', { code: fs.readFileSync(reste[0] ?? 0, 'utf8'), essai, coupe, telquel });
  } else if (cmd === 'voir') r = await demande('voir', { zone: reste[0] });
  else if (cmd === 'fichier') { const page = valeur('page'), rogne = valeur('rogne'); const chemin = path.resolve(reste[0] ?? ''); r = await demande('fichier', { chemin, page, rogne, ...SERVEUR && { b64: fs.readFileSync(chemin).toString('base64') } }); }
  else if (cmd === 'dis') r = await demande('dis', { texte: reste.join(' ') });
  else if (cmd === 'outils') r = await demande('outils', { nom: reste[0]?.replace(/^t\./, '') });
  else if (cmd === 'outil') { // « ardoise outil balance.js - <<'JS' » : sans passer par un fichier
    if (!reste[0]) throw new Error('donne le fichier de l’outil : ardoise outil mon_outil.js');
    const chemin = path.resolve(reste[0]), src = reste[1] === '-' ? texteDe('-') : SERVEUR ? texteDe(chemin) : undefined; r = await demande('outil', { chemin, src });
  }
  else if (cmd === 'eleve' && reste.includes('--depuis')) { const f = valeur('depuis'); if (!reste.length || !f) throw new Error('ardoise eleve <fiche> --depuis <fichier.md>'); r = await demande('eleve', { fiche: reste.join(' '), contenu: texteDe(f) }); }
  else if (cmd === 'eleve') r = await demande('eleve', reste[0] === 'note' ? (reste.length > 2 ? { fiche: reste[1], note: reste.slice(2).join(' ') } : (() => { throw new Error('ardoise eleve note <matière> "…"'); })()) : { fiche: reste.join(' ') });
  else if (cmd === 'soul') { const f = valeur('depuis'); r = await demande('soul', f ? { contenu: texteDe(f) } : reste.length ? { partie: reste[0], note: reste.slice(1).join(' ') } : {}); }
  else if (cmd === 'programme') { const f = valeur('depuis'); r = await demande('programme', { nom: reste.join(' ').trim(), ...f && { contenu: texteDe(f) } }); }
  else if (cmd === 'coche') { const etat = drap('vu') ? '~' : drap('non') ? ' ' : 'x'; r = await demande('coche', { quoi: reste.join(' '), etat }); }
  else if (cmd === 'appareil' || (cmd === 'tablette' && SERVEUR)) { const ici = drap('ici'); r = await demande('tablette'); if (ici && r.code === 200) { spawn('xdg-open', [/(https?:\S+)/.exec(r.texte)[1]], { detached: true, stdio: 'ignore' }).on('error', () => {}).unref(); r.texte = 'Le navigateur s’ouvre : clique sur « Autoriser cet appareil ».'; } }
  else if (cmd === 'tablette') r = await demande('tablette', { local: drap('wifi'), stop: drap('arret') });
  else if (cmd === 'guide') {
    const g = guide(fs.readFileSync(path.join(RACINE, 'GUIDE.md'), 'utf8')), n = reste[0]?.toLowerCase();
    if (n && n !== 'tout') r = Object.hasOwn(g.chapitres, n) ? { code: 200, texte: g.chapitres[n].texte } : { code: 404, texte: `Chapitres :\n${g.liste}` };
    else { const [o, e] = [await demande('outils'), await demande('eleve')]; r = { code: 200, texte: (n ? g.tout : g.court).replace('<!-- OUTILS -->', () => o.texte).replace('<!-- ELEVE -->', () => e.texte) }; }
  }
  else if (cmd === 'accueil') r = await demande('accueil');
  else if (cmd === 'bloc') { const f = valeur('depuis'), q = { titre: valeur('titre'), texte: valeur('texte') ?? (f && texteDe(f)), rang: valeur('rang'), retirer: drap('retirer') }; r = await demande('bloc', { ...q, id: reste.join(' ') }); }
  else if (cmd === 'cours') { const q = { cherche: valeur('cherche'), pages: valeur('pages') ?? valeur('page'), image: valeur('image'), zone: valeur('zone') ?? valeur('rogne') }; r = await demande('cours', { ...q, quoi: reste.join(' ') }); }
  else if (cmd === 'jour') { const q = { de: valeur('de'), a: valeur('a'), le: valeur('le'), note: valeur('note'), titre: valeur('titre'), retirer: drap('retirer') }; r = await demande('jour', { ...q, quoi: reste.join(' ') }); }
  else if (cmd === 'point') { const q = { texte: valeur('texte'), chapitre: valeur('chapitre'), etoile: drap('etoile'), retirer: drap('retirer') }; r = await demande('point', { ...q, quoi: reste.join(' ') }); }
  else if (cmd === 'todo') { const q = { pour: valeur('pour'), etoile: drap('etoile') }; r = await demande('todo', { ...q, texte: reste.join(' ') }); }
  else if (cmd === 'roadbook') { const f = valeur('depuis'); r = await demande('roadbook', { cours: reste.join(' ').trim(), ...f && { contenu: texteDe(f) } }); }
  else if (cmd === 'cartes') { const f = valeur('depuis'), retirer = valeur('retirer'); r = await demande('cartes', { cours: reste.join(' ').trim(), retirer, ...f && { contenu: texteDe(f) } }); }
  else if (cmd === 'attendre') r = await attendre();
  else if (cmd === 'etat') r = await demande('etat', { tout: reste[0] === 'tout' });
  else if (['seances', 'arret'].includes(cmd)) r = await demande(cmd);
  else { console.error(`Commande inconnue : ${cmd}\n\n${AIDE}`); process.exit(2); }
  (r.code === 200 ? console.log : console.error)(r.texte); process.exitCode = r.code === 200 ? 0 : 1;
} catch (e) { console.error('ardoise : ' + e.message); process.exit(1); }
