// L'Ardoise sur un serveur : appareils autorisés, notes, et ce que le tableau n'a pas le droit de lire.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync, cpSync, mkdirSync, writeFileSync, readFileSync, existsSync, readdirSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { Chrome } from '../coulisse.js';

const T = mkdtempSync(path.join(tmpdir(), 'ardoise-serveur-')), P = 7620, U = `http://localhost:${P}`, pause = ms => new Promise(r => setTimeout(r, ms));
const lire = f => JSON.parse(readFileSync(path.join(T, 'c', f), 'utf8'));
const env = { ...process.env, ARDOISE_PORT: P, ARDOISE_PUBLIC: U, ARDOISE_ECOUTE: '0.0.0.0', MODELE_LECTEUR: path.join(T, 'modele'), ARDOISE_SEANCES: path.join(T, 's'), ARDOISE_CONFIG: path.join(T, 'c'), ARDOISE_ELEVE: path.join(T, 'e'), ARDOISE_OUTILS: path.join(T, 'o') };
let serveur, E, cookie;
const lancer = async () => { serveur = spawn(process.execPath, ['serveur.js'], { env, stdio: ['ignore', 'ignore', 'inherit'] }); for (let i = 0; i < 60; i++) { await pause(100); try { if ((await fetch(U + '/web/style.css')).ok) return; } catch {} } throw new Error('pas démarré'); };
const arreter = () => new Promise(ok => { serveur.once('exit', ok); serveur.kill(); });
// la commande, depuis une « autre machine » : elle n'a que l'adresse et la clé
const ardoise = (args, entree = '') => new Promise(ok => { const p = spawn(process.execPath, ['bin/ardoise.js', ...args], { env: { ...process.env, HOME: path.join(T, 'h'), ARDOISE_CONFIG: path.join(T, 'd') } }); let s = ''; p.stdout.on('data', d => s += d); p.stderr.on('data', d => s += d); p.on('close', code => ok({ code, s })); p.stdin.end(entree); });
const app = (r, c, h = {}) => fetch(U + r, { method: c ? 'POST' : 'GET', headers: { cookie, 'x-ardoise': '1', ...h }, body: c && JSON.stringify(c) });
const jusque = async (expr, ms = 6000) => { const t = Date.now(); while (Date.now() - t < ms) { if (await E.evalue(expr)) return; await pause(60); } throw new Error('jamais vrai : ' + expr); };

before(async () => {
  cpSync('outils', path.join(T, 'o'), { recursive: true }); mkdirSync(path.join(T, 'd')); await lancer();
  writeFileSync(path.join(T, 'd', 'serveur.json'), JSON.stringify({ url: U, prof: lire('cles.json').prof })); E = await Chrome.lancer(); await E.taille(420, 860);
});
after(async () => { E?.fermer(); await arreter(); await pause(300); rmSync(T, { recursive: true, force: true, maxRetries: 5 }); });

test('un appareil entre avec un code, une seule fois ; sans cookie, rien', async () => {
  const lien = /(http\S+)/.exec((await ardoise(['appareil'])).s)[1], code = lien.split('#')[1];
  for (const r of ['/hall', '/', '/flux', '/notes', '/hall/donnees']) assert.equal((await fetch(U + r)).status, 403, r);
  await E.aller(lien); await E.evalue('document.querySelector("#oui").click()'); await jusque('location.pathname === "/hall" && !document.querySelector("#appareils").hidden');
  assert.equal((await fetch(U + '/entrer', { method: 'POST', body: JSON.stringify({ code }) })).status, 403, 'le code a déjà servi');
  const c2 = /#(\S+)/.exec((await ardoise(['appareil'])).s)[1], r = await fetch(U + '/entrer', { method: 'POST', body: JSON.stringify({ code: c2 }) }); assert.match(r.headers.get('set-cookie'), /HttpOnly; SameSite=Lax/); cookie = r.headers.get('set-cookie').split(';')[0];
  assert.equal((await app('/hall')).status, 200); assert.doesNotMatch(readFileSync(path.join(T, 'c', 'appareils.json'), 'utf8'), new RegExp(cookie.split('=')[1]), 'seule l’empreinte est gardée');
});
test('le modèle de lecture se télécharge, pour un appareil autorisé seulement', async () => {
  mkdirSync(path.join(T, 'modele'), { recursive: true }); writeFileSync(path.join(T, 'modele', 'manifest.json'), '{"a":1}'); writeFileSync(path.join(T, 'modele', 'x_v2.onnx'), Buffer.alloc(3e6, 7)); writeFileSync(path.join(T, 'secret.json'), 'non');
  assert.equal((await fetch(U + '/lire/modele/manifest.json')).status, 403);
  assert.deepEqual(await (await app('/lire/modele/manifest.json')).json(), { a: 1 });
  const r = await app('/lire/modele/x_v2.onnx'); assert.equal(r.headers.get('content-length'), '3000000'); assert.equal((await r.arrayBuffer()).byteLength, 3e6);
  for (const n of ['rien.onnx', '..%2fsecret.json', '../secret.json', 'x_v2.onnx.bak']) assert.equal((await app('/lire/modele/' + n)).status, 404, n);
});

test('l’app se met à jour d’ici : annoncée une fois arrivée entière, reprise après une coupure, jamais sans autorisation', async () => {
  const D = path.join(T, 'c', 'app'), { createHash } = await import('node:crypto');
  const publier = (n, corps, textes, sha = createHash('sha256').update(corps).digest('hex')) => new Promise(ok => { const p = spawn(process.execPath, ['app.js', 'publier', String(n), sha, Buffer.from(JSON.stringify(textes)).toString('base64')], { env: { ...process.env, ARDOISE_APP: D } }); p.stdin.on('error', () => {}); let s = ''; p.stdout.on('data', d => s += d); p.stderr.on('data', d => s += d); p.on('close', code => ok({ code, s })); p.stdin.end(corps); });
  const v = async () => (await app('/app/version')).json(), un = Buffer.alloc(3e6, 'abcdefg'), deux = Buffer.alloc(2e6, 'xyz');
  assert.deepEqual(await v(), {});
  assert.equal((await publier(12, un, ['Zoom'], 'faux')).code, 1, 'abîmé en route'); assert.deepEqual(await v(), {}); assert.deepEqual(readdirSync(D), [], 'rien ne traîne');
  assert.equal((await publier(12, un, [])).code, 1, 'il faut dire ce qui change');
  assert.equal((await publier(12, un, ['Zoom au doigt', ' Dossiers '])).code, 0); let d = await v(); assert.deepEqual([d.numero, d.taille, d.nouveautes[0].textes], [12, 3e6, ['Zoom au doigt', 'Dossiers']]);
  let r = await app('/app/apk/12'); assert.equal(r.status, 200); assert.equal(r.headers.get('cache-control'), 'no-store', 'Cloudflare ne garde rien'); assert.ok(Buffer.from(await r.arrayBuffer()).equals(un));
  r = await app('/app/apk/12', null, { range: 'bytes=2999990-' }); assert.equal(r.status, 206); assert.equal(r.headers.get('content-range'), 'bytes 2999990-2999999/3000000'); assert.ok(Buffer.from(await r.arrayBuffer()).equals(un.subarray(2999990)));
  assert.equal((await app('/app/apk/12', null, { range: 'bytes=3000000-' })).status, 416);
  for (const n of ['13', '..%2fversions.json', 'x', '']) assert.equal((await app('/app/apk/' + n)).status, 404, n);
  for (const x of ['/app/version', '/app/apk/12']) assert.equal((await fetch(U + x)).status, 403, x);
  assert.equal((await publier(12, deux, ['Encore'])).code, 1, 'un numéro ne sert qu’une fois'); assert.equal((await publier(13, deux, ['Rappels'])).code, 0); assert.equal((await publier(14, deux, ['Cartes'])).code, 0);
  d = await v(); assert.deepEqual([d.numero, d.nouveautes.map(x => x.numero)], [14, [14, 13, 12]]); assert.deepEqual(readdirSync(D).sort(), ['ardoise-13.apk', 'ardoise-14.apk', 'versions.json'], 'les vieux fichiers partent, pas leurs textes');
});

test('la clé d’adresse ne marche que sur la machine même, une autre origine est refusée', async () => {
  assert.equal((await fetch(`${U}/hall?cle=${lire('cles.json').eleve}`, { headers: { 'x-forwarded-for': '100.64.0.9' } })).status, 403, 'à travers un relais, ce n’est plus la machine même');
  const ip = Object.values((await import('node:os')).networkInterfaces()).flat().find(a => a.family === 'IPv4' && !a.internal)?.address, cle = lire('cles.json').eleve;
  assert.equal((await fetch(`${U}/hall?cle=${cle}`)).status, 200); if (ip) assert.equal((await fetch(`http://${ip}:${P}/hall?cle=${cle}`)).status, 403);
  assert.equal((await app('/hall/action', { quoi: 'dossier', nom: 'x' }, { origin: 'https://blocus.exemple.com' })).status, 403);
});

test('les notes de l’app : gardées ici, pour un appareil autorisé seulement', async () => {
  const id = '33333333-3333-4333-8333-333333333333', N = '/notes/' + id, H = { cookie, 'x-ardoise': '1' }, o = Buffer.from([0, 200, 255, 10]), S = createHash('sha256').update(o).digest('hex');
  assert.equal((await fetch(U + '/notes')).status, 403); assert.equal((await fetch(U + '/notes', { headers: { cookie } })).status, 403); assert.equal(await (await app('/notes')).text(), '{"notes":[]}');
  assert.equal((await fetch(U + N + '/sync', { method: 'POST', headers: H, body: '{"meta":{"title":{"v":"Chimie","t":5},"w":{"v":1000.0,"t":5}}}' })).status, 200); assert.match(await (await app(N + '/sync?since=0&limit=5')).text(), /"w":\{"v":1000\.0,"t":5\}/, 'un nombre à virgule le reste');
  assert.equal((await fetch(U + N + '/assets/' + S, { method: 'PUT', headers: { ...H, 'content-type': 'application/octet-stream' }, body: o })).status, 204); assert.deepEqual(Buffer.from(await (await app(N + '/assets/' + S)).arrayBuffer()), o);
  for (const r of ['/notes/x/sync', N, N + '/assets/x', N + '/sync/../../../c/cles.json']) assert.equal((await app(r)).status, 404, r); assert.equal((await fetch(U + N + '/sync', { method: 'DELETE', headers: H })).status, 404);
  await arreter(); await lancer(); assert.deepEqual((await (await app('/notes')).json()).notes.map(n => [n.id, n.meta.title.v]), [[id, 'Chimie']], 'encore là après un redémarrage');
});

test('un script du tableau ne peut lire ni les notes, ni le hall, par aucun chemin', async () => {
  await E.aller(U + '/'); await pause(500);
  const essais = await E.evalue(`(async () => { const r = {}, h = { headers: { 'x-ardoise': '1' } }, tenter = async (n, f) => { try { r[n] = String(await f()).slice(0, 300); } catch (e) { r[n] = 'BLOQUÉ'; } };
    await tenter('fetch', async () => (await fetch('/notes', h)).text()); await tenter('appareil', async () => (await fetch('/appareils/lien', { method: 'POST', ...h, body: '{}' })).text()); await tenter('hall', async () => (await fetch('/hall/donnees')).text());
    await tenter('flux', () => new Promise((ok, ko) => { const e = new EventSource('/claude/etat'); e.onmessage = m => ok(m.data); e.onerror = ko; }));
    await tenter('module', () => import('/notes')); await tenter('travailleur', () => navigator.serviceWorker.register('/sw.js'));
    await tenter('cadre', async () => { const f = document.createElement('iframe'); f.src = '/web/style.css'; document.body.append(f); await new Promise(o => setTimeout(o, 600)); return (await f.contentWindow.fetch('/notes', h)).text(); });
    return r; })()`);
  for (const [n, v] of Object.entries(essais)) assert.equal(v, 'BLOQUÉ', `${n} : ${v}`);
  await E.envoie('Runtime.evaluate', { expression: `window.w = window.open('/web/style.css'); 1`, userGesture: true }); await pause(900);
  assert.equal(await E.evalue(`(async () => { try { return await (await w.fetch('/notes', { headers: { 'x-ardoise': '1' } })).text(); } catch { return 'BLOQUÉ'; } })()`), 'BLOQUÉ', 'fenêtre ouverte');
  await E.envoie('Page.bringToFront');
});

test('la commande à distance : jouer, rapporter l’image, déposer un fichier, un outil, une fiche', async () => {
  let r = await ardoise(['joue'], "t.titre('À distance')"); assert.equal(r.code, 0, r.s); const f = /Image : (\S+)/.exec(r.s)[1]; assert.ok(f.startsWith(path.join(T, 'h'))); assert.ok(existsSync(f));
  r = await ardoise(['fichier', 'web/icones/192.png']); assert.match(r.s, /t\.image\('192\.png'/);
  writeFileSync(path.join(T, 'f.md'), '# Maths\n## 1. Suites\n- [ ] Limites ★\n'); r = await ardoise(['programme', 'maths', '--depuis', path.join(T, 'f.md')]); assert.match(r.s, /Limites/);
  writeFileSync(path.join(T, 'rond.js'), "/*\nt.rond() — un rond.\n\nExemple :\n  t.rond();\n*/\nexport default (t) => () => { const g = t.figure({ w: 90, h: 90 }); g.cercle(45, 45, 30); return g; };\n"); r = await ardoise(['outil', path.join(T, 'rond.js')]); assert.equal(r.code, 0, r.s);
  const j = lire('cles.json').prof, image = f => fetch(U + '/prof/image', { method: 'POST', headers: { 'x-prof': j }, body: JSON.stringify({ f }) }); assert.equal((await image(path.join(T, 'c', 'cles.json'))).status, 404); assert.equal((await image(path.join(T, 's', '..', 'c', 'x.png'))).status, 404);
});

test('hors réseau : l’app fermée puis rouverte renvoie les traits', async () => {
  await E.aller(U + '/'); await pause(600); await arreter();
  const s = (type, x, y) => E.envoie('Input.dispatchMouseEvent', { type, x, y, button: 'left', buttons: type === 'mouseReleased' ? 0 : 1, clickCount: 1 }); await s('mousePressed', 100, 300); await s('mouseMoved', 160, 340); await s('mouseMoved', 200, 300); await s('mouseReleased', 200, 300);
  await jusque('!!localStorage.getItem("ardoise-a-envoyer")'); await E.aller('about:blank'); await lancer(); await E.aller(U + '/'); await jusque('document.querySelectorAll(".trait-eleve").length === 1'); assert.equal(await E.evalue('localStorage.getItem("ardoise-a-envoyer")'), null);
});

test('la pastille dit si Claude est là, et permet de l’appeler sinon', async () => {
  assert.equal((await fetch(U + '/presence')).status, 403);
  const vu = async () => (await app('/presence')).json(); let p = await vu(); assert.equal(p.etat, 'absent'); assert.ok(p.seance);
  await E.aller(U + '/'); await jusque('document.querySelector("#etat").textContent.includes("L’appeler")');
  const a = fetch(U + '/prof/attendre', { method: 'POST', headers: { 'x-prof': lire('cles.json').prof }, body: JSON.stringify({ delai: 1500 }) });
  await jusque('document.querySelector("#etat").textContent === "Claude est prêt" && document.querySelector("#etat").dataset.etat === "attend"'); p = await vu(); assert.equal(p.etat, 'attend');
  await a; await jusque('document.querySelector("#etat").textContent.includes("L’appeler")', 20000); await E.evalue('document.querySelector("#etat").click()'); await jusque('location.pathname === "/claude"');
  await jusque('document.querySelector("#titre").textContent === "Claude n’est pas là"');
});
test('les cartes de révision : Claude les écrit, l’app les lit et rend ses essais', async () => {
  const r = await ardoise(['cartes', 'Chimie', '--depuis', '-'], 'Le benzène ? :: $C_{6}H_{6}$ :: six\n'); assert.equal(r.code, 0, r.s); assert.match(r.s, /1 ajoutée/);
  const d = await (await app('/cartes/donnees')).json(); assert.equal(d.cours[0].nom, 'Chimie'); const carte = d.cours[0].cartes[0].id;
  assert.equal((await app('/cartes/essais', { essais: [{ id: 'x1', carte, h: Date.now(), bon: false }] })).status, 200);
  assert.match((await ardoise(['cartes', 'Chimie'])).s, /1 essai, 1 raté/); assert.match((await ardoise(['accueil'])).s, /Chimie : 1 cartes, 1 ratées/);
  assert.equal((await fetch(U + '/cartes/donnees', { headers: { 'x-ardoise': '1' } })).status, 403); const f = await ardoise(['cartes', 'Chimie', '--depuis', '-'], 'sans réponse'); assert.equal(f.code, 1); assert.match(f.s, /ligne 1/);
});
