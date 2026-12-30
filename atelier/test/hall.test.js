// Le hall : ranger, ouvrir, déposer ; et rien ne se perd en changeant d'Ardoise.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';
import path from 'node:path';
import { T, PORT, ardoise, joue, pause, E, url, jusque, trait, traits } from './aide.js';

const base = `http://127.0.0.1:${PORT}`, cle = () => new URL(url).searchParams.get('cle');
const action = c => fetch(`${base}/hall/action?cle=${cle()}`, { method: 'POST', body: JSON.stringify(c) });
const donnees = async () => (await fetch(`${base}/hall/donnees?cle=${cle()}`)).json();
const depot = (nom, dans = '') => fetch(`${base}/hall/depot?${new URLSearchParams({ cle: cle(), nom, dans })}`, { method: 'POST', body: 'bonjour' });

test('sans la clé, pas de hall', async () => {
  assert.equal((await fetch(base + '/hall')).status, 403); assert.equal((await fetch(base + '/hall/donnees')).status, 403);
});

test('des dossiers dans des dossiers ; en enlever un ne perd rien', async () => {
  await action({ quoi: 'dossier', nom: 'Chimie', couleur: 'violet' }); const a = (await donnees()).dossiers[0].id;
  await action({ quoi: 'dossier', nom: 'Labos', couleur: 'vert', dans: a }); const b = (await donnees()).dossiers[1].id;
  assert.equal((await action({ quoi: 'ranger', type: 'dossier', id: a, dans: b })).status, 422, 'pas de boucle');
  assert.equal((await action({ quoi: 'ranger', type: 'ardoise', id: '../x', dans: a })).status, 422);
  assert.equal((await action({ quoi: 'constructor' })).status, 422);
  await action({ quoi: 'ranger', type: 'ardoise', id: 'test', dans: b }); assert.equal((await depot('notes.txt', b)).status, 200);
  assert.equal((await depot('page.html', b)).status, 422, 'jamais de page web déposée');
  assert.equal((await action({ quoi: 'renommer', type: 'ardoise', id: 'test', nom: 'Acides' })).status, 200); assert.equal((await donnees()).ardoises.find(x => x.id === 'test').nom, 'Acides');
  assert.equal((await action({ quoi: 'renommer', type: 'ardoise', id: '../x', nom: 'Y' })).status, 422);
  await action({ quoi: 'defaire', id: b }); const d = await donnees();
  assert.deepEqual([d.dossiers.length, d.ardoises.find(x => x.id === 'test').dans, d.fichiers[0].dans], [1, a, a]);
  const f = await fetch(`${base}/hall/fichier?cle=${cle()}&id=${d.fichiers[0].id}`); assert.match(f.headers.get('content-type'), /text\/plain/); assert.equal(await f.text(), 'bonjour');
});

test('de l’Ardoise au hall, puis une nouvelle Ardoise dans le dossier', async () => {
  await joue("t.titre('Bonjour')"); await trait([[400, 400], [440, 440], [480, 400]]);
  await E.evalue('document.querySelector("#vers-hall").click()'); await jusque('!!document.querySelector(".carte.dossier")');
  await E.evalue('document.querySelector(".carte.dossier .ouvre").click()'); await jusque('!!document.querySelector(".carte.ardoise img")?.naturalWidth', 9000);
  const p = (await donnees()).travail[0]; assert.equal(p.id, 'test'); assert.ok(p.fin >= p.debut);
  await E.evalue('document.querySelector("[data-creer=ardoise]").click(); document.querySelector("#fenetre input").value = "Séance 2"; document.querySelector("#fenetre .oui").click()');
  await jusque('document.title.startsWith("Séance 2")'); assert.equal(await traits(), 0);
  const d = await donnees(); assert.equal(d.ardoises.find(x => x.id === 'seance-2').dans, d.dossiers[0].id); assert.equal((await action({ quoi: 'nouvelle', nom: 'Séance 2' })).status, 422, 'jamais deux du même nom');
});

test('un trait en retard rejoint son Ardoise, pas celle qui vient de s’ouvrir', async () => {
  const lire = s => readFileSync(path.join(T, 's', s, 'journal.jsonl'), 'utf8');
  await fetch(`${base}/eleve?cle=${cle()}`, { method: 'POST', body: JSON.stringify({ cid: 'x', seance: 'test', entrees: [{ t: 'trait', id: 'enretard', pts: [[1, 1], [2, 2]], e: 3 }] }) });
  assert.match(lire('test'), /enretard/); assert.ok(!existsSync(path.join(T, 's', 'seance-2', 'journal.jsonl')) || !/enretard/.test(lire('seance-2')));
});

test('un script commencé avant le changement ne s’écrit pas dans l’autre Ardoise', async () => {
  const j = joue("t.titre('Pour la séance 2'); await new Promise(r => setTimeout(r, 2500)); t.ecrire('fin');"); await pause(1500); await action({ quoi: 'ouvrir', id: 'test' }); const r = await j;
  assert.equal(r.code, 1, r.s); assert.match(r.s, /autre Ardoise/);
  assert.ok(!readFileSync(path.join(T, 's', 'test', 'journal.jsonl'), 'utf8').includes('Pour la séance 2'));
  assert.doesNotMatch((await ardoise(['seances'])).s, /hall/);
});
