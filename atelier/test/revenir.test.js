// Revenir en arrière, revoir une animation, le temps de travail.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { T, ardoise, joue, pause, E, url, jusque, souris, touche } from './aide.js';

const etat = () => E.evalue(`JSON.stringify([...document.querySelectorAll('#contenu .o, #contenu .lab, #encre > g, .figure > svg > g')].map(e => { const v = [...e.querySelectorAll(':scope > div')].filter(d => !d.classList.contains('lab')); return [e.className.baseVal ?? e.className, v.length ? v.filter(x => !x.classList.contains('cache')).map(x => x.textContent) : e.textContent, getComputedStyle(e).visibility, [...e.querySelectorAll('path')].map(p => p.getAttribute('d') + p.getAttribute('stroke')).join()]; }))`);
const voit = mot => E.evalue(`[...document.querySelectorAll('.o, .lab')].some(e => [...(e.children.length && !e.classList.contains('lab') ? e.children : [e])].some(v => v.textContent.includes(${JSON.stringify(mot)}) && getComputedStyle(v).visibility === 'visible'))`);
const fini = () => jusque('!document.querySelector("#etat").textContent.includes("écrit") && !document.querySelector("#etat").textContent.includes("remontre")', 9000);

test('← efface la dernière étape, → la rejoue à l’identique, et le direct attend', async () => {
  const r = await joue("t.titre('Un', {id:'u'}); const g = t.figure({w:300,h:120}), c = g.cercle(30, 60, 12, {couleur:'rouge'}), l = g.texte('zéro', 30, 20); await t.suite(); t.ecrire('deux', {id:'d'}); t.anime(300, k => { c.maj({x: 30 + 200*k}); if (k > .5) l.maj({txt:'cent', couleur:'vert'}); }); const n = t.ecrire('{#a|avant} moi', {id:'n'}); n.devient('moi {#a|après}'); t.efface('u'); await t.suite(); t.ecrire('trois')");
  assert.equal(r.code, 0, r.s); await jusque('!document.querySelector("#suite").hidden'); const un = await etat();
  await touche('ArrowRight'); await jusque('document.querySelector("#etat").textContent.includes("écrit")'); await jusque('!document.querySelector("#suite").hidden', 9000); const deux = await etat(); assert.notEqual(deux, un); assert.equal(await voit('Un'), false);
  await touche('ArrowLeft'); await pause(80); assert.equal(await voit('Un'), true); assert.equal(await voit('deux'), false); assert.equal(await voit('zéro'), true); assert.match(await E.evalue('document.querySelector("#etat").textContent'), /Retour en arrière/);
  const j = await joue("t.ecrire('pendant ce temps', {id:'pt'})"); assert.equal(j.code, 0, j.s);
  await touche('ArrowLeft'); await pause(80); assert.equal(await voit('Un'), false);
  await touche('ArrowRight'); await fini(); assert.equal(await voit('Un'), true); await touche('ArrowRight'); await fini(); assert.equal(await etat(), deux);
  await touche('ArrowRight'); await jusque('document.body.innerText.includes("pendant ce temps")', 9000); await fini();
});

test('le petit bouton revoit une seule animation, et tout revient à sa place', async () => {
  assert.equal(await E.evalue('document.querySelectorAll(".rejouer:not([hidden])").length'), 2); const avant = await etat();
  for (const i of [0, 1]) { await E.evalue(`document.querySelectorAll(".rejouer:not([hidden])")[${i}].click()`); await pause(250); assert.notEqual(await etat(), avant, 'revenu au début'); await fini(); assert.equal(await etat(), avant); }
});

test('recharger, puis revenir en arrière dans une leçon déjà finie', async () => {
  await E.aller(url); await jusque('document.body.innerText.includes("pendant ce temps") && !document.querySelector("#contenu > .o.cache")'); await pause(300); const avant = await etat();
  for (let i = 0; i < 4; i++) { await touche('ArrowLeft'); await pause(60); } assert.equal(await voit('Un'), false); assert.equal(await voit('trois'), false);
  for (let i = 0; i < 4; i++) { await touche('ArrowRight'); await pause(60); await fini(); } assert.equal(await etat(), avant);
});

test('un script qui arrive pendant le retour attend le présent', async () => {
  await touche('ArrowLeft'); await pause(60); await joue("t.ecrire('tout neuf')"); await pause(500); assert.equal(await voit('tout neuf'), false);
  await touche('ArrowRight'); await jusque('document.body.innerText.includes("tout neuf")', 9000); await fini(); assert.equal(await voit('tout neuf'), true);
});

test('le temps de travail s’affiche et se garde', async () => {
  await souris('mouseMoved', 300, 300, { button: 'none', buttons: 0 }); await jusque('/min/.test(document.querySelector("#temps").textContent) && !document.querySelector("#temps").hidden');
  await pause(1700); const t = JSON.parse(readFileSync(path.join(T, 'e', 'temps.json'), 'utf8')); assert.equal(Object.keys(t).length, 1); assert.match((await ardoise(['eleve'])).s, /Temps de travail : \S+ : .*\(Test /);
  await E.evalue('document.querySelector("#temps").click()'); await jusque('!document.querySelector("#detail-temps").hidden');
  const p = await E.evalue('document.querySelector("#detail-temps").innerText'); assert.match(p, /aujourd’hui/i); assert.match(p, /Test/);
  await touche('Escape'); assert.equal(await E.evalue('document.querySelector("#detail-temps").hidden'), true);
  assert.match((await ardoise(['seances'])).s, /▸ Test — .* de travail/);
});

test('une fonction gardée dans t.mem dessine pour le script qui l’appelle', async () => {
  await joue("t.mem.bravo = s => t.ecrire(s)"); await joue("t.ecrire('avant bravo'); await t.suite(); t.mem.bravo('bravo un')"); await jusque('!document.querySelector("#suite").hidden'); await touche('ArrowRight'); await jusque('document.body.innerText.includes("bravo un")'); await fini();
  await touche('ArrowLeft'); await pause(60); assert.equal(await voit('bravo un'), false); assert.equal(await voit('avant bravo'), true); await touche('ArrowRight'); await fini();
  await E.aller(url); await jusque('document.body.innerText.includes("bravo un")'); assert.equal(await E.evalue('document.querySelector("#etat").textContent.includes("écrit")'), false);
});
