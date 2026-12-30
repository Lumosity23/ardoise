// « ardoise etat » : court par défaut, complet sur demande.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { ardoise, joue, E, url, jusque, pause } from './aide.js';

test('l’état du tableau est court, et dit ce qu’il laisse de côté', async () => {
  await E.aller(url); const r = await joue("t.page('Beaucoup', { id: 'nomme' }); for (let i = 0; i < 24; i++) t.ecrire('l' + i)"); assert.equal(r.code, 0, r.s); assert.match(r.s, /… \d+ autres/); assert.match(r.s, /nomme/);
  await jusque('document.body.innerText.includes("l23")', 25000);
  let court; for (let i = 0; i < 20 && !(court = await ardoise(['etat'])).s.includes('« l23 »'); i++) await pause(300);
  const tout = await ardoise(['etat', 'tout']); assert.match(court.s, /autres \(ardoise etat tout\)/); assert.match(court.s, /l23/); assert.match(court.s, /nomme/); assert.ok(tout.s.length > court.s.length); assert.match(tout.s, /« l0 »/);
});
