// Ce qui grandit : les outils partagés, la fiche de l'élève, la tablette.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { existsSync, readFileSync, writeFileSync, readdirSync } from 'node:fs';
import path from 'node:path';
import { Chrome } from '../coulisse.js';
import { T, env, ardoise, joue, pause, E, url, jusque, traits } from './aide.js';

test('chaque outil partagé passe son propre exemple', async () => {
  for (const f of readdirSync('outils').filter(f => f.endsWith('.js'))) { const r = await ardoise(['outil', 'outils/' + f]); assert.equal(r.code, 0, f + ' : ' + r.s); }
});

test('un outil ajouté sert tout de suite, et une vieille leçon garde sa version', async () => {
  const f = path.join(T, 'salut.js'), ecrire = mot => writeFileSync(f, `/*\nt.salut(nom) — dit bonjour.\n\nExemple :\n  t.salut('toi');\n*/\nexport default (t, L, lib) => nom => t.ecrire('${mot} ' + nom, { id: 'sal' + nom });\n`);
  let r = await ardoise(['outil', f]); assert.equal(r.code, 1, 'refusé sans fichier'); ecrire('Bonjour');
  r = await ardoise(['outil', f]); assert.equal(r.code, 0, r.s); assert.match((await ardoise(['outils'])).s, /t\.salut\(nom\) — dit bonjour/);
  r = await joue("t.colonne(); t.salut('Sacha')"); assert.equal(r.code, 0, r.s); ecrire('Coucou'); r = await ardoise(['outil', f]); assert.match(r.s, /mis à jour/);
  await E.aller(url); await jusque('document.body.innerText.includes("Bonjour Sacha")');
  writeFileSync(f, readFileSync(f, 'utf8').replace("t.ecrire(", "t.nimporte(")); r = await ardoise(['outil', f]); assert.equal(r.code, 1); assert.match(r.s, /outil salut, ligne/);
  assert.match((await joue("t.salut('x')", '--essai')).s, /rien à signaler/, 'l’outil cassé n’a pas remplacé le bon');
});

test('sans préciser de place, rien ne recouvre ce qui est déjà là', async () => {
  const r = await joue("t.titre('Bonjour', {id:'b'}); t.va({x:0,y:0}); for (let i = 0; i < 4; i++) t.ecrire('une ligne ' + i); t.corrige('b', 'Une remarque assez longue pour prendre deux lignes'); t.page('Autre idée'); t.ecrire('dedans'); t.question('Combien ?', {id:'rep'}); t.ecrire('après la réponse', {id:'ap'}); const a = t.boite('rep'), b = t.boite('ap'); if (b.y < a.y + a.h) throw new Error('dans la place réservée');", '--essai');
  assert.equal(r.code, 0, r.s); assert.match(r.s, /rien à signaler/);
});

test('la phrase de Claude s’affiche, puis s’efface quand c’est à l’élève', async () => {
  await ardoise(['dis', 'Je', 'prépare', 'un', 'exercice']); await jusque('document.querySelector("#etat").textContent === "Je prépare un exercice"');
  const p = spawn(process.execPath, [path.resolve('bin/ardoise.js'), 'attendre'], { env }); await jusque('document.querySelector("#etat").textContent === "Claude est prêt"'); p.kill(); await jusque('document.querySelector("#etat").textContent.includes("pas là")');
});

test('ce qu’on apprend de l’élève est gardé et redonné', async () => {
  await ardoise(['eleve', 'note', 'profil', 'Aime les dessins']); await ardoise(['eleve', 'note', 'Chimie organique', 'Compte bien les carbones']);
  const g = (await ardoise(['guide'])).s; assert.match(g, /Aime les dessins/); assert.match(g, /chimie-organique/); assert.match(g, /t\.salut/); assert.doesNotMatch(g, /<!--/); assert.match(g, /ardoise guide animer/); assert.ok(g.length < 9000, `court : ${g.length}`); assert.doesNotMatch(g, /t\.boucle/); assert.match((await ardoise(['guide', 'animer'])).s, /t\.boucle/); assert.match((await ardoise(['guide', 'tout'])).s, /t\.boucle/); assert.match((await ardoise(['guide', 'rien'])).s, /ardoise guide dessin/);
  assert.match((await ardoise(['eleve', 'chimie organique'])).s, /Compte bien les carbones/);
  assert.equal((await ardoise(['soul', 'evite', 'Les pavés de texte'])).code, 0); await ardoise(['soul', 'fais', 'Une idée à la fois']); await ardoise(['soul', 'fais', 'Une idée à la fois']);
  const soul = (await ardoise(['soul'])).s; assert.match(soul, /## À savoir\n- Aime les dessins\n\n## Évite\n- Les pavés de texte\n\n## Fais\n- Une idée à la fois\n$/, 'rangé, et jamais deux fois');
  const long = await ardoise(['soul', 'fais', 'x'.repeat(3000)]); assert.equal(long.code, 1); assert.match(long.s, /trop long/); assert.equal((await ardoise(['soul'])).s, soul);
});

test('la tablette : même tableau, l’encre passe d’un écran à l’autre, « Suite » vaut pour les deux', async () => {
  const r = await ardoise(['tablette']), u = /(http:\S+tablette)/.exec(r.s)[1]; assert.match(u, /127\.0\.0\.2/); await jusque('document.querySelector(".carte-tablette svg")');
  const B = await Chrome.lancer(), surB = async (expr, ms = 5000) => { const t = Date.now(); while (Date.now() - t < ms) { if (await B.evalue(expr)) return; await pause(60); } throw new Error('jamais vrai sur la tablette : ' + expr); };
  try {
    await B.taille(1100, 700); await B.aller(u); await surB('document.querySelectorAll(".o").length > 0'); await jusque('!document.querySelector(".carte-tablette")'); await pause(400);
    const n = await traits(), st = (type, x, y) => B.envoie('Input.dispatchMouseEvent', { type, x, y, button: 'left', buttons: type === 'mouseReleased' ? 0 : 1, clickCount: 1, pointerType: 'pen', force: .6 });
    await st('mousePressed', 200, 600); await st('mouseMoved', 260, 610); await st('mouseReleased', 300, 600);
    await jusque(`document.querySelectorAll(".trait-eleve").length === ${n + 1} && document.querySelector("#envoyer").classList.contains("pret")`);
    const j = await joue("t.colonne(); t.ecrire('avant'); await t.suite(); t.ecrire('milieu'); await t.suite(); t.ecrire('fin de page')"); assert.equal(j.code, 0, j.s);
    await jusque('!document.querySelector("#suite").hidden'); await surB('!document.querySelector("#suite").hidden');
    await E.evalue('document.querySelector("#suite").click()'); await surB('document.body.innerText.includes("milieu") && !document.querySelector("#suite").hidden'); await jusque('!document.querySelector("#suite").hidden');
    await B.evalue('document.querySelector("#suite").click()'); await jusque('[...document.querySelectorAll(".o")].some(e => e.textContent.includes("fin") && !e.querySelector(".cache"))');
  } finally { B.fermer(); await ardoise(['tablette', '--arret']); }
  await assert.rejects(fetch(u));
});

test('une réaction s’écrit bien, et prévient si elle n’est pas équilibrée', async () => {
  let r = await joue("t.page('Réactions'); t.reaction('C3H8 + 5 O2 -> 3 CO2 + 4 H2O'); t.reaction('Ca(OH)2 + 2 HCl -> CaCl2 + 2 H2O(l)')", '--essai'); assert.equal(r.code, 0, r.s); assert.doesNotMatch(r.s, /pas équilibrée/); assert.match(r.s, /C₃H₈/);
  r = await joue("t.page('Réactions'); t.reaction('C3H8 + 4 O2 -> 3 CO2 + 4 H2O')", '--essai'); assert.match(r.s, /pas équilibrée : O 8 ≠ 10/);
});
