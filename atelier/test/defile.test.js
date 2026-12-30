// Taper un long texte près du bord ne doit jamais faire défiler la page sous le stylo.
import test from 'node:test';
import assert from 'node:assert/strict';
import { E, jusque, pause, souris, touche, trait, traits } from './aide.js';

test('un long texte tapé au bord ne décale pas le stylo', async () => {
  await jusque('!!document.querySelector("#tableau")'); await pause(500);
  await souris('mouseMoved', 1180, 740, { button: 'none', buttons: 0 });
  for (const c of 'abc') await touche(c);
  await E.envoie('Input.insertText', { text: 'mot '.repeat(60) });
  for (const c of 'fin') await touche(c);
  await touche('Enter'); for (const c of 'une ligne') await touche(c); await touche('Enter'); for (const c of 'encore') await touche(c);
  await pause(300);
  const s = await E.evalue(`(() => { const e = document.activeElement; const l = ['#tableau', 'body', 'html'].map(q => { const x = document.querySelector(q); return [q, x.scrollLeft, x.scrollTop]; }); const r = document.querySelector('#tableau').getBoundingClientRect(); return JSON.stringify({ l, r: [r.x, r.y], long: e.textContent.length }); })()`);
  const d = JSON.parse(s);
  assert.ok(d.long > 200, 'le texte est bien tapé');
  assert.deepEqual(d.l.map(x => [x[1], x[2]]), [[0, 0], [0, 0], [0, 0]]);
  // la caméra a suivi : le curseur de texte est à l'écran
  assert.ok(await E.evalue(`(() => { const b = document.activeElement.getBoundingClientRect(); return b.bottom > 0 && b.bottom < innerHeight && b.left < innerWidth && b.right > 0; })()`));
  // et un trait tombe exactement sous le stylo
  await touche('Escape'); await E.evalue(`document.querySelector('[data-outil=stylo]').click()`);
  const n = await traits(); await trait([[400, 300], [440, 340], [480, 300]]); assert.equal(await traits(), n + 1);
  const b = JSON.parse(await E.evalue(`(() => { const r = [...document.querySelectorAll('.trait-eleve')].at(-1).getBoundingClientRect(); return JSON.stringify([r.left, r.top, r.right]); })()`));
  assert.ok(Math.abs(b[0] - 400) < 6 && Math.abs(b[1] - 300) < 6 && Math.abs(b[2] - 480) < 6, 'décalé : ' + b);
});
