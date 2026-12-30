// Une Ardoise se rouvre là où on l'a quittée.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { ardoise, joue, pause, E, url, jusque, souris } from './aide.js';

const vue = async () => JSON.parse(await E.evalue(`(() => { const m = new DOMMatrix(getComputedStyle(document.querySelector('#monde')).transform); return JSON.stringify({ x: -m.e / m.a, y: -m.f / m.a, z: m.a }); })()`));
const pres = (a, b, dire) => { for (const k of ['x', 'y', 'z']) assert.ok(Math.abs(a[k] - b[k]) < (k === 'z' ? .01 : 2), `${dire} : ${k} ${a[k]} au lieu de ${b[k]}`); };
const rouvrir = async mot => { await E.aller('about:blank'); await pause(150); await E.aller(url); await jusque(`document.body.innerText.includes(${JSON.stringify(mot)})`, 9000); await pause(900); };
const molette = (x, y, dx, dy, o = {}) => E.envoie('Input.dispatchMouseEvent', { type: 'mouseWheel', x, y, deltaX: dx, deltaY: dy, ...o });

test('on la rouvre au même endroit et au même zoom', async () => {
  await joue("t.titre('Haut', {id:'h'}); for (let i = 0; i < 12; i++) t.ecrire('ligne ' + i)"); await jusque('document.body.innerText.includes("ligne 11") && !document.querySelector("#etat").textContent.includes("écrit")', 15000); await pause(900);
  const fin = await vue();
  await molette(600, 400, 0, -900); await molette(600, 400, 300, 0); await pause(300); await molette(600, 400, 0, -240, { modifiers: 2 }); await pause(1500);
  const avant = await vue(); assert.ok(Math.abs(avant.y - fin.y) > 100 && Math.abs(avant.z - fin.z) > .05, 'la vue a bougé'); await rouvrir('ligne 11');
  pres(await vue(), avant, 'rouverte');
});

const aLEcran = mot => E.evalue(`(() => { const r = [...document.querySelectorAll('.o')].find(e => e.textContent.includes(${JSON.stringify(mot)})).getBoundingClientRect(); return r.top >= 0 && r.bottom <= innerHeight && r.left >= 0; })()`);
const lu = () => jusque('!document.querySelector("#etat").textContent.includes("Claude écrit…")', 9000);

test('Claude a écrit entre-temps : on reste où on était, et le bouton y mène', async () => {
  const avant = await vue(); await E.aller('about:blank'); await pause(200);
  await joue("t.ecrire('du neuf', {id:'neuf'})"); await rouvrir('du neuf'); await jusque('document.querySelector("#etat").textContent.startsWith("Voir")', 9000);
  pres(await vue(), avant, 'pas bougée'); assert.equal(await aLEcran('du neuf'), false);
  await E.evalue('document.querySelector("#etat").click()'); await pause(1200); assert.equal(await aLEcran('du neuf'), true);
});

test('… et si on le suivait, on continue de le suivre', async () => {
  await E.aller('about:blank'); await pause(200);
  await joue("for (let i = 0; i < 14; i++) t.ecrire('suite ' + i)"); await rouvrir('suite 13'); await lu(); await pause(1200);
  assert.equal(await aLEcran('suite 13'), true);
});

test('chaque Ardoise a la sienne', async () => {
  await molette(600, 400, 0, -700); await pause(1200); const ici = await vue();
  await ardoise(['ouvrir', 'Autre', '--sans-fenetre']); await jusque('document.title.startsWith("Autre")', 9000); await pause(500); await molette(600, 400, 500, 500); await pause(1200);
  await ardoise(['ouvrir', 'Test', '--sans-fenetre']); await jusque('document.title.startsWith("Test") && document.body.innerText.includes("suite 13")', 9000); await pause(1200);
  pres(await vue(), ici, 'revenue');
});

test('une vue abîmée ne gêne personne', async () => {
  await E.evalue(`localStorage.setItem('ardoise-vues', '{"x":')`); await rouvrir('suite 13'); assert.ok((await vue()).z > 0);
});
