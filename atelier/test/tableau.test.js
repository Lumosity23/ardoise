// Le tableau de bout en bout : écrire, répondre, avancer, recharger.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { existsSync } from 'node:fs';
import path from 'node:path';
import { PORT, env, ardoise, joue, pause, E, url, texte, jusque, souris, trait, touche, traits } from './aide.js';

test('un script fautif n’arrive jamais chez l’élève', async () => {
  let r = await joue("t.ecrire('ok');\nt.nimporte();"); assert.equal(r.code, 1); assert.match(r.s, /ligne 2/);
  r = await joue("t.math('\\frac{1}{2}')"); assert.equal(r.code, 1); assert.match(r.s, /ligne 1 : \\frac/);
  r = await joue('t.math(L`\\frac{1}{`)'); assert.equal(r.code, 1);
  assert.equal(await E.evalue('document.querySelectorAll(".o").length'), 0);
});

test('l’écriture se déroule, puis c’est à l’élève', async () => {
  const r = await joue("// l'accent\nt.titre('Bonjour', {id:'b'}); t.ecrire('Une phrase assez longue pour être vue en train de s’écrire, mot après mot.'); t.math(L`\\part{u}{a}+b`, {id:'f'});");
  assert.equal(r.code, 0, r.s); assert.match(r.s, /rien à signaler/); assert.ok(existsSync(/Image : (.+)/.exec(r.s)[1]));
  await jusque('document.querySelectorAll(".cache").length > 0 && document.querySelector("#etat").textContent.includes("écrit")');
  await jusque('document.querySelectorAll(".o").length === 3 && !document.querySelector(".cache")');
});

test('une formule s’écrit de gauche à droite, elle n’apparaît pas d’un bloc', async () => {
  const r = await joue("t.math(L`\\part{u}{a}+b=c`, {id:'f2', duree:900})"); assert.equal(r.code, 0, r.s);
  await jusque('[...document.querySelectorAll(".maths .katex-base")].some(b => b.style.clipPath)'); await jusque('![...document.querySelectorAll(".maths .katex-base")].some(b => b.style.clipPath)');
  await joue("t.efface('f2')"); await jusque('document.querySelectorAll(".o").length === 3');
});

test('le chevauchement est signalé, l’essai ne montre rien', async () => {
  const r = await joue("t.ecrire('par-dessus', {x:0, y:0})", '--essai'); assert.match(r.s, /chevauche b/);
  const f = await joue("t.ecrire('par-dessus', {x:0, y:0})"); assert.equal(f.code, 1); assert.match(f.s, /Rien n’est affiché/); // et refusé pour de bon
  assert.equal(await E.evalue('document.querySelectorAll(".o").length'), 3);
});

test('l’élève écrit, dessine, envoie ; Claude est réveillé avec une image', async () => {
  const a = ardoise(['attendre']); await jusque('document.querySelector("#etat").textContent === "Claude est prêt"');
  await trait([[300, 420], [330, 460], [360, 420], [390, 460]]); assert.equal(await traits(), 1);
  await souris('mouseMoved', 300, 560, { button: 'none', buttons: 0 });
  await touche('p'); for (const c of 'ourquoi ?') await touche(c);
  await touche('Enter', { modifiers: 2 });
  const r = await a; assert.match(r.s, /« pourquoi \? »/); assert.match(r.s, /1 trait à la main/); assert.ok(existsSync(/Image : (.+)/.exec(r.s)[1]));
  assert.match(await texte(), /Claude lit/);
});

test('annuler et gommer', async () => {
  await E.evalue('document.querySelector("[data-outil=stylo]").click()');
  await trait([[600, 420], [640, 420]]); assert.equal(await traits(), 2);
  await touche('z', { modifiers: 2 }); assert.equal(await traits(), 1);
  await E.evalue('document.querySelector("[data-outil=gomme]").click()'); await trait([[330, 440], [331, 470]]); assert.equal(await traits(), 0);
  await touche('z', { modifiers: 2 }); assert.equal(await traits(), 1);
  await E.evalue('document.querySelector("[data-outil=stylo]").click()');
});

test('suite : Espace fait avancer, le geste sur un bouton réveille Claude', async () => {
  const a = ardoise(['attendre']);
  const r = await joue("t.va({x:700,y:0}); t.ecrire('un'); await t.suite(); t.ecrire('deux', {id:'deux'}); const b = t.html({}, e => { e.innerHTML = '<button id=go>Go</button>'; t.quand(e.firstChild, 'click', () => { t.ecrire('cliqué', {id:'clic'}); t.envoie({ choix: 2 }); }); });");
  assert.equal(r.code, 0, r.s);
  await jusque('!document.querySelector("#suite").hidden'); assert.equal(await E.evalue('document.body.innerText.includes("deux")'), false);
  await touche(' '); await jusque('document.querySelector("#go") && !document.querySelector("#go").closest(".cache")'); await pause(500);
  const b = await E.evalue('(r => [r.x + r.width / 2, r.y + r.height / 2])(document.querySelector("#go").getBoundingClientRect())');
  await souris('mousePressed', ...b); await souris('mouseReleased', ...b);
  assert.match((await a).s, /"choix":2/); await jusque('document.body.innerText.includes("cliqué") && !document.querySelector(".cache")');
});

test('couper : la fin non montrée disparaît, la suite s’enchaîne', async () => {
  await joue("t.va({x:700,y:300}); t.ecrire('visible'); await t.suite(); t.ecrire('jamais vu');"); await jusque('!document.querySelector("#suite").hidden');
  const r = await joue("t.ecrire('à la place')", '--coupe'); assert.match(r.s, /coupé : s5/);
  await jusque('document.body.innerText.includes("à la place") && !document.querySelector(".cache")'); assert.equal(await E.evalue('document.body.innerText.includes("jamais vu")'), false);
});

test('recharger redonne exactement le même tableau', async () => {
  const lire = () => E.evalue('JSON.stringify([...document.querySelectorAll(".o, .eleve")].map(e => [e.textContent, e.style.left, e.style.top, getComputedStyle(e).visibility]).sort().concat(document.querySelectorAll(".trait-eleve").length))');
  await pause(300); const avant = await lire(); await E.aller(url); await jusque('document.querySelectorAll(".o").length > 5 && !document.querySelector(".cache")'); await pause(300);
  assert.equal(await lire(), avant);
});

test('un point déplacé par l’élève est retenu, et visible de Claude', async () => {
  const r = await joue("t.va({x:0,y:700}); const g = t.figure({id:'g',w:400,h:300,x:[0,4],y:[0,3]}); const l = g.texte('0', 3, 2.5); g.point(1, 1, {id:'pt'}).glisse((x) => l.maj({ txt: x.toFixed(1) }));"); assert.equal(r.code, 0, r.s);
  await jusque('!document.querySelector(".cache") && document.querySelector(".poignee")'); await pause(900);
  const [x, y] = await E.evalue('(r => [r.x + r.width / 2, r.y + r.height / 2])(document.querySelector(".poignee").getBoundingClientRect())'); const z = await E.evalue('new DOMMatrix(getComputedStyle(document.querySelector("#monde")).transform).a');
  await trait([[x, y], [x + 50 * z, y], [x + 100 * z, y]]); await pause(200);
  assert.equal(await E.evalue('document.querySelector(".figure .lab").textContent'), '2.0');
  await E.aller(url); await jusque('document.querySelector(".figure .lab")?.textContent === "2.0"');
});

test('le PC éteint : l’élève voit que Claude n’est pas là', async () => {
  const p = spawn(process.execPath, [path.resolve('bin/ardoise.js'), 'attendre'], { env }); await jusque('document.querySelector("#etat").textContent === "Claude est prêt"');
  p.kill(); await jusque('document.querySelector("#etat").textContent.includes("pas là")');
});

test('sans la clé, rien', async () => {
  const b = `http://127.0.0.1:${PORT}`; for (const p of ['/', '/flux', '/fichiers/x.png']) assert.equal((await fetch(b + p)).status, 403);
  assert.equal((await fetch(b + '/prof/joue', { method: 'POST', body: '{"code":"1"}' })).status, 403);
  assert.equal((await fetch(b + '/web/..%2f..%2fserveur.js')).status, 404);
});

test('la ponctuation ne se sépare jamais du mot coloré qui précède', async () => {
  for (const l of [150, 170, 190, 210, 230]) {
    const r = await joue(`t.va({x:3000,y:0}); t.ecrire('la chaîne la plus longue, 5 C, {bleu|pent}. Puis **gras**, et $x$.', {id:'p', largeur:${l}}); const v = [...t.$('p').el.querySelectorAll('.m')].filter(m => /^[.,]$/.test(m.textContent)); for (const m of v) { const q = m.previousElementSibling.getBoundingClientRect(), b = m.getBoundingClientRect(); if (b.left < q.left) throw new Error('séparé à ${l}'); }`, '--essai');
    assert.equal(r.code, 0, r.s);
  }
});


test('ce qui arrive après une pause évite ce que l’élève a écrit entre-temps, partout pareil', async () => {
  const r = await joue("t.va({x:0,y:2000}); t.ecrire('question', {id:'q'}); await t.suite(); const a = t.ecrire('indice', {id:'i1', sous:'q'}); t.ecrire('encore', {id:'i2'}); t.ecrire('fin', {id:'i3', sous:a, dx:200});"); assert.equal(r.code, 0, r.s);
  const y = mot => E.evalue(`(e => e ? parseFloat(e.style.top) : null)([...document.querySelectorAll(".o")].find(e => e.textContent === "${mot}"))`);
  await jusque('!document.querySelector("#suite").hidden'); await pause(700); const q = await y('question');
  const [x0, y0, z] = await E.evalue('(e => { const r = e.getBoundingClientRect(); return [r.x, r.bottom, r.height / e.offsetHeight]; })([...document.querySelectorAll(".o")].find(e => e.textContent === "question"))');
  await trait([[x0 + 5, y0 + 30 * z], [x0 + 60, y0 + 70 * z]]); await E.evalue('document.querySelector("#suite").click()'); await jusque('document.body.innerText.includes("encore") && !document.querySelector(".cache")');
  const apres = [await y('indice'), await y('encore'), await y('fin')]; assert.ok(apres[0] > q + 100, `indice sous l'encre (${q} → ${apres})`); assert.ok(apres[1] > apres[0] + 30); await pause(300);
  await E.aller(url); await jusque('document.body.innerText.includes("encore")'); await pause(300); assert.deepEqual([await y('indice'), await y('encore'), await y('fin')], apres);
  assert.match((await ardoise(['etat'])).s, new RegExp(`i1 +texte +x0 y${Math.round(apres[0])}`));
});
