// Sans réseau : chaque Ardoise s'ouvre depuis la copie de l'appareil, on y écrit, et rien ne se perd ni ne se double au retour.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync, cpSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { Chrome } from '../coulisse.js';

const T = mkdtempSync(path.join(tmpdir(), 'ardoise-hors-')), P = 7640, U = `http://localhost:${P}`, pause = ms => new Promise(r => setTimeout(r, ms));
const env = { ...process.env, ARDOISE_PORT: P, ARDOISE_PUBLIC: U, ARDOISE_ECOUTE: '127.0.0.1', ARDOISE_SEANCES: path.join(T, 's'), ARDOISE_CONFIG: path.join(T, 'c'), ARDOISE_ELEVE: path.join(T, 'e'), ARDOISE_OUTILS: path.join(T, 'o'), PENSAY_URL: '', HERMES_URL: '' };
let serveur, E, cookie;
const lancer = async () => { serveur = spawn(process.execPath, ['serveur.js'], { env, stdio: ['ignore', 'ignore', 'inherit'] }); for (let i = 0; i < 60; i++) { await pause(100); try { if ((await fetch(U + '/web/style.css')).ok) return; } catch {} } throw new Error('pas démarré'); };
const couper = () => new Promise(ok => { serveur.once('exit', ok); serveur.kill(); });
const ardoise = (args, entree = '') => new Promise(ok => { const p = spawn(process.execPath, ['bin/ardoise.js', ...args], { env: { ...process.env, HOME: path.join(T, 'h'), ARDOISE_CONFIG: path.join(T, 'd') } }); let s = ''; p.stdout.on('data', d => s += d); p.stderr.on('data', d => s += d); p.on('close', code => ok({ code, s })); p.stdin.end(entree); });
const app = (r, c) => fetch(U + r, { method: c ? 'POST' : 'GET', headers: { cookie, 'x-ardoise': '1' }, body: c && JSON.stringify(c) });
const jusque = async (expr, ms = 8000) => { const t = Date.now(); while (Date.now() - t < ms) { if (await E.evalue(expr).catch(() => false)) return; await pause(60); } throw new Error(`jamais vrai : ${expr}\n` + await E.evalue('location.href + " " + document.body.innerText.slice(0, 300)')); };
const trait = async y => { const s = (type, x, y) => E.envoie('Input.dispatchMouseEvent', { type, x, y, button: 'left', buttons: type === 'mouseReleased' ? 0 : 1, clickCount: 1 }); await s('mousePressed', 700, y); await s('mouseMoved', 750, y + 30); await s('mouseMoved', 790, y); await s('mouseReleased', 790, y); };
const traits = n => jusque(`document.querySelectorAll('.trait-eleve').length === ${n} && [...document.querySelectorAll('.trait-eleve')].every(p => p.getAttribute('d'))`);
const journal = id => readFileSync(path.join(T, 's', id, 'journal.jsonl'), 'utf8').split('\n').filter(Boolean).map(l => JSON.parse(l)), ouverte = () => readFileSync(path.join(T, 's', '.derniere'), 'utf8');
const copier = async () => { await E.aller(U + '/copies'); await jusque('document.title === "Copies à jour"', 20000); };

before(async () => {
  cpSync('outils', path.join(T, 'o'), { recursive: true }); mkdirSync(path.join(T, 'd')); await lancer();
  writeFileSync(path.join(T, 'd', 'serveur.json'), JSON.stringify({ url: U, prof: JSON.parse(readFileSync(path.join(T, 'c', 'cles.json'), 'utf8')).prof }));
  E = await Chrome.lancer(); await E.taille(1280, 800);
  for (const garder of [false, true]) { const code = /#(\S+)/.exec((await ardoise(['appareil'])).s)[1]; if (garder) { const r = await fetch(U + '/entrer', { method: 'POST', body: JSON.stringify({ code }) }); cookie = r.headers.get('set-cookie').split(';')[0]; } else { await E.aller(`${U}/entrer#${code}`); await E.evalue('document.querySelector("#oui").click()'); await jusque('location.pathname === "/hall"'); } }
  await app('/hall/action', { quoi: 'nouvelle', nom: 'Un' }); { const r = await ardoise(['joue'], "t.ecrire('Bonjour un')"); assert.equal(r.code, 0, r.s); }
  await app('/hall/action', { quoi: 'nouvelle', nom: 'Deux' }); await ardoise(['fichier', 'web/icones/192.png']); { const r = await ardoise(['joue'], "t.ecrire('Bonjour deux'); await t.image('192.png', { w: 80, h: 80 })"); assert.equal(r.code, 0, r.s); }
  await copier();
});
after(async () => { E?.fermer(); await couper().catch(() => {}); await pause(300); rmSync(T, { recursive: true, force: true, maxRetries: 5 }); });

test('le serveur coupé, une Ardoise jamais ouverte ici se lit, images comprises', async () => {
  await couper(); await E.aller(U + '/?a=un'); await jusque('document.body.innerText.includes("Bonjour un")'); await jusque('document.querySelector("#etat").textContent.includes("Sans réseau")');
  await E.aller(U + '/?a=deux'); await jusque('document.body.innerText.includes("Bonjour deux") && !document.querySelector("#image")'); await jusque('[...document.querySelectorAll("#contenu img, #contenu image")].some(i => !i.complete === false && (i.naturalWidth ?? 1) > 0)');
  assert.equal(await E.evalue('document.querySelector("#onglet span").textContent'), 'Deux');
  await E.aller(U + '/?a=inconnue'); await jusque('document.querySelector("#manque")?.innerText.includes("pas encore gardée")');
});

test('ce qui est écrit sans réseau reste à l’écran après une fermeture, puis arrive une seule fois', async () => {
  await E.aller(U + '/?a=un'); await jusque('document.body.innerText.includes("Bonjour un") && !document.querySelector("#image")'); await trait(500); await jusque('!!localStorage.getItem("ardoise-a-envoyer")');
  await E.aller(U + '/?a=un'); await traits(1); await trait(600); await traits(2); await jusque('JSON.parse(localStorage.getItem("ardoise-a-envoyer")).flatMap(x => x.entrees).length === 2');
  assert.equal(ouverte(), 'deux'); await lancer(); await jusque('document.querySelector("#etat").dataset.etat !== "hors"', 15000);
  for (let i = 0; i < 100 && ouverte() !== 'un'; i++) await pause(100); assert.equal(ouverte(), 'un', 'le serveur ouvre celle qu’on regarde');
  await pause(2500); await traits(2); assert.equal(journal('un').filter(e => e.t === 'trait').length, 2); assert.equal(await E.evalue('localStorage.getItem("ardoise-a-envoyer")'), null);
  assert.equal(await E.evalue('document.querySelectorAll("#contenu .o").length'), 1, 'Claude n’a pas écrit deux fois');
});

test('en ligne, la copie s’affiche d’abord et la suite arrive ensuite', async () => {
  await copier(); assert.equal((await ardoise(['joue'], "t.ecrire('La suite')")).code, 0);
  await E.aller(U + '/?a=un'); await jusque('document.body.innerText.includes("La suite")'); await traits(2); assert.equal(await E.evalue('document.querySelectorAll("#contenu .o").length'), 2);
  await trait(680); await traits(3); await pause(500); assert.equal(journal('un').filter(e => e.t === 'trait').length, 3);
  // la copie abîmée ne sert pas : tout revient du serveur
  await E.evalue(`new Promise(ok => { const o = indexedDB.open('ardoise-tableaux', 1); o.onsuccess = () => { const t = o.result.transaction('journal', 'readwrite'), s = t.objectStore('journal'); s.get('un').onsuccess = e => { const x = e.target.result; x.journal = x.journal.slice(0, 1); s.put(x); }; t.oncomplete = () => { o.result.close(); ok(1); }; }; })`);
  await E.aller(U + '/?a=un'); await pause(1500); await traits(3); await jusque('document.body.innerText.includes("La suite")');
});

test('une autre Ardoise s’ouvre ailleurs : on la suit, sans la refermer', async () => {
  await E.aller(U + '/?a=un'); await traits(3); await pause(1000); await app('/hall/action', { quoi: 'ouvrir', id: 'deux' });
  await jusque('document.body.innerText.includes("Bonjour deux")'); await pause(1500); assert.equal(ouverte(), 'deux');
});

test('après une mise à jour du serveur, la page gardée laisse la place à la nouvelle', async () => {
  const f = path.join('web', 'style.css'), avant = readFileSync(f, 'utf8'); await E.aller(U + '/?a=deux'); await pause(800);
  const v = () => E.evalue('/v-[0-9a-f]{12}/.exec(document.querySelector("script[type=module]").src)[0]'), vieille = await v();
  // une copie du code, avec un autre style : la vraie n'est pas touchée
  const D = path.join(T, 'code'); mkdirSync(D); for (const x of ['web', 'bin', 'package.json', 'GUIDE.md']) cpSync(x, path.join(D, x), { recursive: true }); const { readdirSync } = await import('node:fs'); for (const x of readdirSync('.').filter(n => n.endsWith('.js'))) cpSync(x, path.join(D, x));
  writeFileSync(path.join(D, f), avant + '\n/* neuf */'); await couper(); serveur = spawn(process.execPath, ['serveur.js'], { env, cwd: D, stdio: ['ignore', 'ignore', 'inherit'] }); await pause(1200);
  await E.aller(U + '/?a=deux'); await jusque(`/v-[0-9a-f]{12}/.exec(document.querySelector("script[type=module]").src)[0] !== "${vieille}"`, 15000); await jusque('document.body.innerText.includes("Bonjour deux")');
});

test('un script du tableau ne peut pas affaiblir la page gardée', async () => {
  await copier(); await E.aller(U + '/?a=deux'); await pause(800);
  await E.evalue(`(async () => { for (const n of await caches.keys()) { const c = await caches.open(n), r = await c.match('/'); if (r) await c.put('/', new Response(await r.text(), { headers: { 'content-type': 'text/html' } })); for (const k of await c.keys()) if (k.url.endsWith('.js')) await c.put(k, new Response('window.pris = 1', { headers: { 'content-type': 'text/javascript' } })); } })()`);
  await E.aller(U + '/?a=deux'); assert.equal(await E.evalue(`fetch('/appareils/liste', { headers: { 'x-ardoise': '1' } }).then(r => r.text(), () => 'BLOQUÉ')`), 'BLOQUÉ', 'la règle de sécurité est remise');
  await E.aller(U + '/hall'); await pause(500); assert.equal(await E.evalue('window.pris ?? 0'), 0, 'les autres pages ne lisent rien de gardé');
});
