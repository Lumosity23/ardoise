// Annuler et rétablir : au clavier, aux doigts, au stylet.
import test from 'node:test';
import assert from 'node:assert/strict';
import { E, jusque, pause, trait, traits, touche } from './aide.js';

const n = v => jusque(`document.querySelectorAll(".trait-eleve").length === ${v}`);
const doigts = async (nb, { bouge = 0, attend = 40 } = {}) => {
  const p = d => Array.from({ length: nb }, (_, i) => ({ x: 500 + i * 90 + d, y: 420 + d, id: i }));
  await E.envoie('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: p(0) });
  if (bouge) await E.envoie('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: p(bouge) });
  await pause(attend); await E.envoie('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] }); await pause(80);
};

test('annuler puis rétablir : clavier, doigts, double tap', async () => {
  await E.envoie('Emulation.setTouchEmulationEnabled', { enabled: true, maxTouchPoints: 5 });
  await trait([[200, 300], [260, 330], [320, 300]]); await trait([[200, 500], [260, 530], [320, 500]]); await n(2);
  await touche('z', { modifiers: 2 }); await n(1); await touche('z', { modifiers: 2 | 8 }); await n(2);
  await doigts(2); await n(1); await doigts(2); await n(0);
  await doigts(3); await n(1); await doigts(3); await n(2); await doigts(3); await n(2);
  await doigts(2, { bouge: 60 }); assert.equal(await traits(), 2); // déplacer la vue n'annule pas
  await doigts(2, { attend: 400 }); assert.equal(await traits(), 2); // poser la main non plus
  await E.evalue('ardoiseStylet("annuler")'); await n(1);
  await trait([[600, 300], [660, 330], [700, 300]]); await n(2); await doigts(3); await n(2); // un nouveau trait : plus rien à rétablir
  await E.evalue('ardoiseStylet("gomme")'); assert.equal(await E.evalue('document.querySelector("[data-outil=gomme]").getAttribute("aria-pressed")'), 'true');
  await E.evalue('ardoiseStylet("gomme")'); assert.equal(await E.evalue('document.querySelector("[data-outil=stylo]").getAttribute("aria-pressed")'), 'true');
});

test('le zoom à la molette est petit, progressif, et reste sous le curseur', async () => {
  const z = () => E.evalue('new DOMMatrix(getComputedStyle(document.querySelector("#monde")).transform).a'), sous = () => E.evalue('(() => { const m = new DOMMatrix(getComputedStyle(document.querySelector("#monde")).transform); return [(400 - m.e) / m.a, (300 - m.f) / m.a]; })()');
  const cran = (dy, o = {}) => E.envoie('Input.dispatchMouseEvent', { type: 'mouseWheel', x: 400, y: 300, deltaX: 0, deltaY: dy, modifiers: 2, ...o });
  await touche('0', { modifiers: 2 }); await pause(700); assert.ok(Math.abs(await z() - 1) < .001); const p0 = await sous();
  await E.evalue('window.zs = []; (function s() { zs.push(new DOMMatrix(getComputedStyle(document.querySelector("#monde")).transform).a); if (zs.length < 60) requestAnimationFrame(s); })()');
  await cran(-120); await pause(900); const zs = await E.evalue('zs'), fin = await z();
  assert.ok(Math.abs(fin - Math.exp(.2)) < .001, `un cran : ${fin}`); assert.ok(new Set(zs.map(v => v.toFixed(4))).size > 5, 'par étapes'); assert.ok(zs.every((v, i) => !i || v >= zs[i - 1] - 1e-6), 'sans revenir en arrière');
  const p1 = await sous(); assert.ok(Math.hypot(p1[0] - p0[0], p1[1] - p0[1]) < .6, 'le même point sous le curseur');
  await cran(120); await cran(120); await pause(900); assert.ok(Math.abs(await z() - Math.exp(-.2)) < .001, 'des crans qui se suivent s’ajoutent');
  await touche('+', { modifiers: 2 }); await pause(700); assert.ok(Math.abs(await z() - Math.exp(-.2) * 1.2) < .001); await touche('0', { modifiers: 2 }); await pause(700); assert.ok(Math.abs(await z() - 1) < .001);
});
