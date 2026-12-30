// La calculatrice sur le vrai tableau : allumée, elle répond ; la gomme retire le résultat ; rien n'entre dans le journal.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { copyFileSync, writeFileSync } from 'node:fs';
import { lecteur } from './faux-lecteur.js';
import * as aide from './aide.js';

const ligne = (a, b, n = 8) => Array.from({ length: n + 1 }, (_, i) => [a[0] + (b[0] - a[0]) * i / n, a[1] + (b[1] - a[1]) * i / n]);
const suite = (...p) => p.slice(1).flatMap((q, i) => ligne(p[i], q, 5));
const resultat = () => aide.E.evalue('document.querySelector(".resultat-calcul")?.textContent ?? ""');

test('« 12 + 5 = » reçoit 17, la gomme le retire', async () => {
  const x = 420, y = 300;
  const ecrire = async () => {
    await aide.trait(ligne([x, y], [x, y + 50]));
    await aide.trait(suite([x + 22, y + 10], [x + 32, y], [x + 46, y + 4], [x + 46, y + 18], [x + 22, y + 50], [x + 50, y + 50]));
    await aide.trait(ligne([x + 70, y + 27], [x + 106, y + 27])); await aide.trait(ligne([x + 88, y + 9], [x + 88, y + 45]));
    await aide.trait(suite([x + 126, y], [x + 126, y + 21], [x + 143, y + 19], [x + 153, y + 32], [x + 143, y + 49], [x + 124, y + 48])); await aide.trait(ligne([x + 126, y], [x + 152, y]));
    await aide.trait(ligne([x + 176, y + 20], [x + 212, y + 20])); await aide.trait(ligne([x + 176, y + 36], [x + 212, y + 36]));
  };
  await ecrire(); await aide.pause(1200);
  assert.equal(await resultat(), '', 'éteinte, elle ne fait rien'); assert.equal(lecteur.demandes, 0);
  await aide.E.evalue('document.querySelector("#calculer").click()'); await aide.pause(1200);
  assert.equal(lecteur.demandes, 0, 'ce qui était déjà là n’est pas envoyé');
  await aide.touche('z', { modifiers: 2 }); await aide.pause(150); await aide.trait(ligne([x + 176, y + 36], [x + 212, y + 36]));
  await aide.jusque('document.querySelector(".resultat-calcul")?.textContent === "17"', 9000);
  // Claude voit la même chose : dans la liste, et sur la photo ; la zone d'une ligne va jusqu'après le résultat
  await aide.pause(300); const etat = async () => (await aide.ardoise(['etat'])).s, avec = await etat(); assert.match(avec, /calculatrice lui affiche en vert « 12\+5= 17 »/);
  const [, gx, gw] = /— x(-?\d+) y-?\d+ (\d+)×/.exec(avec.split('L’élève :')[1]).map(Number), bord = await aide.E.evalue('(() => { const e = document.querySelector(".resultat-calcul"); return parseFloat(e.style.left) + e.offsetWidth; })()'); assert.ok(gx + gw >= bord - 2, `${gx + gw} ≥ ${bord}`);
  const vue = /: (\/\S+\.png)/.exec((await aide.ardoise(['voir'])).s)[1]; if (process.env.VUE) copyFileSync(vue, process.env.VUE);
  if (process.env.PHOTO) writeFileSync(process.env.PHOTO, await aide.E.photo());
  const n = await aide.traits(); assert.equal(n, 8, 'le résultat n’est pas un trait');
  await aide.touche('z', { modifiers: 2 }); await aide.jusque('!document.querySelector(".resultat-calcul")', 3000);
  await aide.pause(300); assert.doesNotMatch(await etat(), /calculatrice/, 'effacé chez lui, effacé pour Claude');
  // « = » puis Envoyer tout de suite : le résultat part avec
  await aide.trait(ligne([x + 176, y + 36], [x + 212, y + 36])); await aide.E.evalue('document.querySelector("#envoyer").click()');
  assert.match((await aide.ardoise(['attendre'])).s, /calculatrice lui affiche en vert « 12\+5= 17 »/);
  // éteinte, plus rien
  await aide.E.evalue('document.querySelector("#calculer").click()'); await aide.pause(400); assert.doesNotMatch(await etat(), /calculatrice/);
});
