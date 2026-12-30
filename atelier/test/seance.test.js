// Le plan de la séance, les points de matière sur leurs lignes, le programme d'examen qui se coche, la vue de loin.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import path from 'node:path';
import { T, ardoise, joue, pause, E, jusque, touche, souris } from './aide.js';

const ou = () => E.evalue('document.querySelector("#ou").textContent.trim() || null');
const boite = id => E.evalue(`(() => { const e = [...document.querySelectorAll('#contenu .o')].find(o => o.textContent.includes(${JSON.stringify(id)})); return e && { x: e.offsetLeft, y: e.offsetTop, w: e.offsetWidth, h: e.offsetHeight }; })()`);
const fini = () => jusque('!document.querySelector("#etat").textContent.includes("écrit") && !document.querySelector("#etat").textContent.includes("remontre")', 9000);
const F = () => path.join(T, 'e', 'programme', 'essai.md');

test('sans programme, la commande dit comment en faire un', async () => {
  const r = await ardoise(['programme']); assert.match(r.s, /## 1\. Premier chapitre/); assert.equal(await ou(), null);
  await joue("t.ecrire('Avant tout', {id:'avant'})"); // du contenu déjà là
  const k = await joue("t.point('X', { programme: 1 })", '--essai'); assert.notEqual(k.code, 0); assert.match(k.s, /aucun programme/);
});

test('un programme lié à la séance apparaît en haut à gauche', async () => {
  mkdirSync(path.dirname(F()), { recursive: true });
  writeFileSync(F(), '# Essai — examen de janvier\nListe des consignes.\n\n## 1. Les bases\n- [ ] Lire une molécule ★\n- [ ] Nommer une molécule\n\n## 2. La suite\n- [ ] La lumière polarisée\n');
  const r = await ardoise(['programme', 'essai']); assert.equal(r.code, 0, r.s); assert.match(r.s, /○  1 ★ Lire une molécule/); assert.match(r.s, /lié à cette séance/);
  await jusque('document.querySelector("#ou")?.textContent.includes("0/3")'); assert.match(await ou(), /Ton programme/);
  assert.match((await ardoise(['eleve'])).s, /Programme d'examen « essai »/);
});

test('le plan, puis chaque point sur sa ligne ; t.page continue à droite', async () => {
  let r = await joue("t.plan(['Lire', { titre: 'Nommer', programme: 2, pourquoi: 'Tombe à chaque examen.' }, 'La lumière'], { id: 'plan' })"); assert.equal(r.code, 0, r.s);
  await jusque('document.querySelector("#ou").textContent.includes("Plan de la séance")', 9000); await fini();
  const av = await boite('Avant tout'), pl = await boite('Plan de la séance'); assert.ok(pl.y > av.y + av.h + 200, 'le plan ouvre une ligne en dessous'); assert.equal(pl.x, av.x);
  assert.match(await E.evalue('document.body.innerText'), /Ça te va/);
  r = await joue("t.point('Lire une molécule', { intro: 'On commence par lire.' }); t.ecrire('dans la colonne', {id:'col'}); t.page('Deuxième page', {id:'p2'})"); assert.equal(r.code, 0, r.s);
  await jusque('/1\\/3 · Lire une molécule/.test(document.querySelector("#ou").textContent)', 9000); await fini();
  const p1 = await boite('Point 1 sur 3'), t1 = await boite('Lire une molécule'), col = await boite('dans la colonne'), p2 = await boite('Deuxième page');
  assert.equal(p1.x, pl.x); assert.ok(p1.y > pl.y + 300, 'sous le plan'); assert.ok(t1.y > p1.y && col.y > t1.y && col.x === p1.x); assert.ok(p2.x > p1.x + 600 && Math.abs(p2.y - p1.y) < 5, 'la page suivante va à droite, sur la même ligne');
  r = await joue("t.page('Troisième page', {id:'p3'})"); const p3 = await boite('Troisième page'); assert.ok(p3.x > p2.x + 600 && Math.abs(p3.y - p1.y) < 5, 'un script plus tard : toujours sur la ligne');
  r = await joue("await t.suite(); t.point('Nommer', { programme: 2, examen: 'un nom à donner' })"); assert.equal(r.code, 0, r.s);
  await jusque('!document.querySelector("#suite").hidden'); await touche('ArrowRight'); await jusque('/2\\/3 · Nommer/.test(document.querySelector("#ou").textContent)', 9000); await fini();
  const p2b = await boite('Point 2 sur 3'); assert.equal(p2b.x, p1.x); assert.ok(p2b.y > col.y + 100); assert.match(await E.evalue('document.body.innerText'), /À l’examen\s:\sun nom à donner · programme n°2/);
  await touche('ArrowLeft'); await jusque('/1\\/3 · Lire/.test(document.querySelector("#ou").textContent)'); await touche('ArrowRight'); await fini(); await jusque('/2\\/3/.test(document.querySelector("#ou").textContent)');
});

test('le panneau montre le plan et le programme ; un clic y emmène', async () => {
  await E.evalue('document.querySelector("#ou").click()'); await jusque('!document.querySelector("#panneau").hidden');
  const t = await E.evalue('document.querySelector("#panneau").innerText'); assert.match(t, /aujourd’hui/i); assert.match(t, /✓\s*Lire/); assert.match(t, /Nommer une molécule/); assert.match(t, /★ tombe souvent/);
  const avant = await E.evalue('document.querySelector("#monde").style.transform');
  await E.evalue('[...document.querySelectorAll("#panneau button.etape")].find(b => b.textContent.includes("Lire")).click()'); await pause(1000);
  assert.notEqual(await E.evalue('document.querySelector("#monde").style.transform'), avant); assert.equal(await E.evalue('document.querySelector("#panneau").hidden'), true);
  await E.evalue('document.querySelector("#ou").click()'); await E.evalue('[...document.querySelectorAll("#panneau button.etape")].find(b => b.textContent.includes("La lumière")).disabled'); await touche('Escape'); assert.equal(await E.evalue('document.querySelector("#panneau").hidden'), true);
});

test('cocher un point : le fichier change, l’élève le voit', async () => {
  let r = await ardoise(['coche', '2']); assert.equal(r.code, 0, r.s); assert.match(r.s, /n°2 maîtrisé : Nommer une molécule/);
  assert.match(readFileSync(F(), 'utf8'), /- \[x\] Nommer une molécule/); await jusque('document.querySelector("#ou .compte").textContent === "✓ 1/3"');
  assert.match(await E.evalue('document.querySelector("#bravo").hidden ? "" : document.querySelector("#bravo").textContent'), /Maîtrisé : Nommer/);
  r = await ardoise(['coche', 'lumière', '--vu']); assert.equal(r.code, 0, r.s); assert.match(readFileSync(F(), 'utf8'), /- \[~\] La lumière/);
  r = await ardoise(['coche', 'molécule']); assert.notEqual(r.code, 0); assert.match(r.s, /Plusieurs points/);
  r = await ardoise(['coche', '9']); assert.notEqual(r.code, 0);
  r = await joue("t.point('X', { programme: 9 })", '--essai'); assert.notEqual(r.code, 0); assert.match(r.s, /pas de point n°9/);
});

test('le plan suit la séance : points en plus, suite changée, et pareil à la réouverture', async () => {
  const liste = () => E.evalue('(() => { const p = document.querySelector("#panneau"), f = p.hidden; if (f) document.querySelector("#ou").click(); const l = [...p.querySelectorAll(".etapes .etape")].map(b => b.innerText.replace(/\\s+/g, " ").trim()); if (f) document.querySelector("#ou").click(); return l.join(" | "); })()');
  let r = await joue("t.plan(['Les isomères', { titre: 'La lumière', programme: 3 }, 'Lire encore'], { suite: true, id: 'suite1' })"); assert.equal(r.code, 0, r.s); assert.match(r.s, /1\. Lire ✓ · 2\. Nommer ✓ · 3\. Les isomères · 4\. La lumière · 5\. Lire encore/); await fini();
  await jusque('/2\\/5 · Nommer/.test(document.querySelector("#ou").textContent)', 9000); assert.equal(await liste(), '✓ Lire | ● Nommer | 3 Les isomères | 4 La lumière | 5 Lire encore');
  r = await joue("t.plan(['Lire encore'], { suite: true })"); assert.equal(r.code, 0, r.s); await fini(); await jusque('/2\\/3 · /.test(document.querySelector("#ou").textContent)', 9000);
  r = await joue("t.point('Lire encore'); t.point('Un point en plus', { programme: 1 })"); assert.equal(r.code, 0, r.s); await fini();
  await jusque('/4\\/4 · Un point en plus/.test(document.querySelector("#ou").textContent)', 9000); assert.equal(await liste(), '✓ Lire | ✓ Nommer | ✓ Lire encore | ● Un point en plus ★'); assert.ok(await boite('Point 4 sur 4'));
  await E.evalue('document.querySelector("#ou").click()'); assert.equal(await E.evalue('[...document.querySelectorAll("#panneau .etapes .etape")].at(-1).disabled'), false, 'un clic emmène au point ajouté'); await touche('Escape');
  await E.envoie('Page.reload'); await pause(700); await jusque('/4\\/4 · Un point en plus/.test(document.querySelector("#ou")?.textContent ?? "")', 9000); await fini(); assert.equal(await liste(), '✓ Lire | ✓ Nommer | ✓ Lire encore | ● Un point en plus ★');
  r = await joue("t.plan(['Demain'])", '--essai'); assert.equal(r.code, 0, r.s); assert.match(r.s, /un nouveau plan/); assert.doesNotMatch(r.s, /déjà pris/);
});

test('de loin, les titres des points restent lisibles sans rien déplacer', async () => {
  const avant = await boite('Point 2 sur 3');
  for (let i = 0; i < 12; i++) await E.envoie('Input.dispatchMouseEvent', { type: 'mouseWheel', x: 640, y: 400, deltaX: 0, deltaY: 120, modifiers: 2 });
  await jusque('document.querySelector("#tableau").classList.contains("loin")');
  const k = await E.evalue('new DOMMatrix(getComputedStyle([...document.querySelectorAll(".repere")].at(-1)).transform).a'); assert.ok(k > 1.5, 'agrandi : ' + k);
  const r = await joue("t.ecrire('écrit de loin', {id:'loin'})"); assert.equal(r.code, 0, r.s); await jusque('document.body.innerText.includes("écrit de loin")', 9000);
  assert.deepEqual(await boite('Point 2 sur 3'), avant);
  const v = await ardoise(['voir', 'tout']); assert.equal(v.code, 0, v.s);
  const q = await joue("t.repere('Ce matin', { en: [0, -300], id: 'matin' })"); assert.equal(q.code, 0, q.s); assert.doesNotMatch(q.s, /que du texte/);
  await jusque('document.querySelectorAll(".repere").length === 6');
});

test('rouvrir une séance par son nom court garde son vrai nom', async () => {
  await ardoise(['ouvrir', 'Une autre', '--sans-fenetre']); await ardoise(['ouvrir', 'test', '--sans-fenetre']);
  const r = await ardoise(['seances']); assert.match(r.s, /▸ Test/); assert.match(r.s, /  Une autre/);
});
