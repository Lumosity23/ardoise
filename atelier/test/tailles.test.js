// Les tailles relevées à la répétition commandent la mise en page, quel que soit le moteur.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { T, E, url, ardoise, joue, pause, jusque } from './aide.js';

const long = 'R1 consomme toujours un courant constant, et la bobine garde le sien pendant que le transistor se bloque.';
const boites = () => E.evalue(`[...document.querySelectorAll('.o.ecrit')].map(e => [e.offsetTop, e.offsetWidth, e.offsetHeight])`);

test('un autre moteur garde la mise en page de référence', async () => {
  await joue(`t.ecrire(${JSON.stringify(long)}, { largeur: 560 }); t.ecrire('Dessous');`);
  await jusque(`document.querySelectorAll('.o.ecrit').length === 2`); await pause(300);
  const avant = await boites(), f = path.join(T, 's', 'test', 'journal.jsonl'), e = readFileSync(f, 'utf8').split('\n').filter(Boolean).map(JSON.parse).find(e => e.t === 'code');
  assert.equal(e.tailles.length, 2); assert.deepEqual(e.tailles.map(t => t.slice(0, 2)), avant.map(b => b.slice(1)));
  // un moteur dont les lettres sont plus larges : une ligne de plus
  await E.envoie('Page.addScriptToEvaluateOnNewDocument', { source: `document.addEventListener('DOMContentLoaded', () => { const s = document.createElement('style'); s.textContent = '.ecrit { letter-spacing: .06em }'; document.head.append(s); });` });
  await E.aller(url); await jusque(`document.querySelectorAll('.o.ecrit').length === 2`); await pause(300);
  assert.deepEqual(await boites(), avant);
  assert.ok(await E.evalue(`(e => e.scrollHeight <= e.clientHeight + 4)(document.querySelector('.o.ecrit'))`), 'le texte tient dans sa taille');
});

test('une leçon d’avant, sans tailles : le serveur les relève', async () => {
  const d = path.join(T, 's', 'test'), f = path.join(d, 'journal.jsonl'), l = readFileSync(f, 'utf8').split('\n').filter(Boolean).map(JSON.parse), ref = l.find(e => e.t === 'code').tailles;
  await ardoise(['ouvrir', 'Ailleurs', '--sans-fenetre']); writeFileSync(f, l.map(({ tailles, ...e }) => JSON.stringify(e) + '\n').join(''));
  await ardoise(['ouvrir', 'Test', '--sans-fenetre']); await E.aller(url); await jusque(`document.querySelectorAll('.o.ecrit').length === 2`, 9000);
  assert.deepEqual(JSON.parse(readFileSync(path.join(d, 'tailles.json'), 'utf8')).s1, ref);
});
