// L'habillage de l'app autour du tableau : l'onglet, la mini-carte, annuler et refaire ; la journée et les points que Claude gère.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import path from 'node:path';
import { T, ardoise, joue, pause, E, jusque, souris, trait, traits } from './aide.js';

const vue = () => E.evalue('document.querySelector("#monde").style.transform'), carte = () => E.evalue('(() => { const c = document.querySelector("#carte"), r = c.getBoundingClientRect(), f = c.querySelector("i").getBoundingClientRect(); return { la: !c.classList.contains("partie"), x: r.x, y: r.y, w: r.width, h: r.height, fx: f.x + f.width / 2, fy: f.y + f.height / 2 }; })()');
const calme = async () => { let a = await vue(); for (let i = 0; i < 40; i++) { await pause(80); const b = await vue(); if (a === b) return; a = b; } };
const JOUR = new Date(Date.now() + 40 * 864e5).toISOString().slice(0, 10); // loin devant : jamais « déjà passé »

test('l’onglet porte le nom du tableau, et rien ne dépasse du bandeau', async () => {
  assert.equal(await E.evalue('document.querySelector("#onglet span").textContent'), 'Test');
  assert.ok(await E.evalue('[...document.querySelectorAll("#bandeau > :not([hidden]):not(.vide)")].every(e => { const r = e.getBoundingClientRect(); return r.width > 0 && r.top >= 0 && r.bottom <= 48 && r.right <= innerWidth; })'));
});

test('annuler et refaire ont leurs boutons, éteints quand il n’y a rien à faire', async () => {
  const eteint = id => E.evalue(`document.querySelector('${id}').disabled`); assert.deepEqual([await eteint('#annuler'), await eteint('#refaire')], [true, true]);
  await trait([[500, 300], [540, 330], [600, 300], [650, 340]]); await jusque('!document.querySelector("#annuler").disabled'); assert.equal(await traits(), 1);
  await E.evalue('document.querySelector("#annuler").click()'); assert.equal(await traits(), 0); assert.deepEqual([await eteint('#annuler'), await eteint('#refaire')], [true, false]);
  await E.evalue('document.querySelector("#refaire").click()'); assert.equal(await traits(), 1); assert.deepEqual([await eteint('#annuler'), await eteint('#refaire')], [false, true]);
});

test('la mini-carte : absente quand tout se voit, là ensuite, et elle emmène où on touche', async () => {
  await pause(1500); assert.equal((await carte()).la, false, 'tout est à l’écran');
  await joue("t.ecrire('Tout à gauche', { x: 0, y: 0 }); t.ecrire('Loin à droite', { x: 5000, y: 200 }); t.ecrire('Loin en bas', { x: 2600, y: 3000 })");
  await jusque('!document.querySelector("#carte").classList.contains("partie")', 12000); await calme(); await pause(1700); let c = await carte(); assert.ok(c.w <= 224 && c.x + c.w <= 1280 - 12);
  const a = await vue(); await souris('mousePressed', c.x + 20, c.y + 30); await souris('mouseReleased', c.x + 20, c.y + 30); await pause(100); await calme(); assert.notEqual(await vue(), a, 'un toucher y va');
  c = await carte(); assert.ok(Math.abs(c.fx - c.x - 20) < 12 && Math.abs(c.fy - c.y - 30) < 12, JSON.stringify(c)); assert.equal(await traits(), 1, 'toucher la carte n’écrit rien');
  await souris('mousePressed', c.fx, c.fy); for (const d of [20, 45, 70]) await souris('mouseMoved', c.fx + d, c.fy + 20); const d = await carte(); await souris('mouseReleased', c.fx + 70, c.fy + 20);
  assert.ok(Math.abs(d.fx - c.fx - 70) < 3 && Math.abs(d.fy - c.fy - 20) < 3, `le cadre suit la main ${JSON.stringify([c, d])}`);
});

test('elle s’en va pendant qu’on écrit', async () => {
  await souris('mousePressed', 400, 400); await souris('mouseMoved', 420, 410); await souris('mouseMoved', 450, 430); assert.equal((await carte()).la, false);
  await souris('mouseReleased', 450, 430); assert.equal((await carte()).la, false); await jusque('!document.querySelector("#carte").classList.contains("partie")');
});

test('Claude pose une séance dans la journée, la déplace, la retire ; jamais sur une autre', async () => {
  let r = await ardoise(['jour']); assert.equal(r.code, 0, r.s); assert.match(r.s, /il est .*\n[\s\S]*Libre, de 8 h à 22 h/);
  r = await ardoise(['jour', 'Chimie : isomères', '--le', JOUR, '--de', '14:00', '--a', '15h30', '--note', 'Points 6 à 8']); assert.equal(r.code, 0, r.s); const id = /14 h à 15 h 30 {2}Chimie : isomères {2}\[prévu par toi : (\w+)\]/.exec(r.s)[1]; assert.match(r.s, /Libre, de 8 h à 22 h : 8 h à 14 h, 15 h 30 à 22 h/);
  const k = await ardoise(['jour', 'Électronique', '--le', JOUR, '--de', '15', '--a', '16']); assert.notEqual(k.code, 0); assert.match(k.s, /Déjà pris : 14 h à 15 h 30, Chimie/);
  r = await ardoise(['jour', id, '--de', '16:00', '--titre', 'Chimie : R et S']); assert.equal(r.code, 0, r.s); assert.match(r.s, /16 h à 17 h 30 {2}Chimie : R et S/, 'elle garde sa durée et son jour'); assert.match(r.s, /Points 6 à 8/);
  for (const [a, m] of [[['Hier', '--le', '2020-01-02', '--de', '9', '--a', '10'], /passée/], [['X', '--le', JOUR, '--de', '9', '--a', '9:05'], /Entre 10 minutes/], [['X', '--le', JOUR, '--de', '25', '--a', '26'], /quelle heure/], [['nimporte', '--retirer'], /Pas de séance/], [['X', '--le', '2199-01-01', '--de', '9', '--a', '10'], /Trop loin/], [['bidule'], /Quel jour/]]) { const e = await ardoise(['jour', ...a]); assert.notEqual(e.code, 0, a.join(' ')); assert.match(e.s, m); }
  r = await ardoise(['jour', id, '--retirer']); assert.equal(r.code, 0, r.s); assert.match(r.s, /Retirée[\s\S]*rien de prévu/);
});

test('la séance du jour se voit sous l’heure', async () => {
  const d = new Date(), t0 = new Date(d.getFullYear(), d.getMonth(), d.getDate(), 0, 5).getTime(), cle = JSON.parse(readFileSync(path.join(T, 'c', 'cles.json'), 'utf8')).eleve, url = await E.evalue('location.origin');
  const rep = await fetch(`${url}/accueil/plan?cle=${cle}`, { method: 'POST', headers: { 'x-ardoise': '1' }, body: JSON.stringify({ elements: [{ id: 'essai1', titre: 'Relire le labo', note: 'La partie B', debut: t0, fin: t0 + 1800e3, maj: Date.now() }] }) }); assert.equal(rep.status, 200, await rep.text());
  await E.evalue('document.querySelector("#temps").click()'); await jusque('/Relire le labo/.test(document.querySelector("#detail-temps").innerText)'); assert.match(await E.evalue('document.querySelector("#detail-temps").innerText'), /Ta journée[\s\S]*00:05[\s\S]*jusqu’à 00:35 · La partie B/);
  await E.evalue('document.querySelector("#ou").click()'); assert.equal(await E.evalue('document.querySelector("#detail-temps").hidden'), true, 'un seul volet à la fois'); await E.evalue('document.querySelector("#ou").click()');
});

test('Claude ajoute, corrige et retire un point ; une liste réécrite garde ce qui est coché', async () => {
  const F = path.join(T, 'e', 'programme', 'essai.md'); mkdirSync(path.dirname(F), { recursive: true }); writeFileSync(F, '# Essai\n\n## 1. Les bases\n- [x] Lire une molécule ★\n- [~] Nommer\n\n## 2. La suite\n- [ ] La lumière\n'); await ardoise(['programme', 'essai']);
  let r = await ardoise(['point', 'Compter les liaisons', '--chapitre', 'bases', '--etoile']); assert.equal(r.code, 0, r.s); assert.match(readFileSync(F, 'utf8'), /- \[~\] Nommer\n- \[ \] Compter les liaisons ★\n\n## 2/); await jusque('document.querySelector("#ou").textContent.includes("1/4")');
  r = await ardoise(['point', '2', '--texte', 'Nommer une molécule']); assert.equal(r.code, 0, r.s); assert.match(readFileSync(F, 'utf8'), /- \[~\] Nommer une molécule\n/); assert.notEqual((await ardoise(['point', 'lire une Molécule'])).code, 0, 'déjà là'); assert.notEqual((await ardoise(['point', '12', '--retirer'])).code, 0);
  r = await ardoise(['point', 'Titrage', '--chapitre', '3. Le labo']); assert.match(readFileSync(F, 'utf8'), /## 3\. Le labo\n- \[ \] Titrage/); r = await ardoise(['point', '4', '--retirer']); assert.equal(r.code, 0, r.s); assert.doesNotMatch(readFileSync(F, 'utf8'), /lumière/);
  r = await ardoise(['programme', 'essai', '--depuis', '-'], '# Essai, version 2\n\n## 1. Les bases\n- [ ] Lire une molécule\n- [ ] Nommer une molécule ★\n- [ ] Un nouveau point\n'); assert.equal(r.code, 0, r.s);
  assert.equal(readFileSync(F, 'utf8'), '# Essai, version 2\n\n## 1. Les bases\n- [x] Lire une molécule\n- [~] Nommer une molécule ★\n- [ ] Un nouveau point\n');
});
