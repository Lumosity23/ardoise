// Ctrl+F sur le tableau.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { writeFileSync } from 'node:fs';
import path from 'node:path';
import { T, ardoise, joue, E, url, jusque, touche, pause } from './aide.js';

const compte = () => E.evalue("document.querySelector('#recherche span').textContent");
const chercher = async mot => { await E.evalue(`(() => { const c = document.querySelector('#recherche input'); c.value = ${JSON.stringify(mot)}; c.dispatchEvent(new Event('input')); })()`); await pause(60); return compte(); };
/** Un PDF d'une page qui contient une phrase. */
const pdf = mots => { const s = `BT /F1 24 Tf 60 700 Td (${mots}) Tj ET`, o = ['<</Type/Catalog/Pages 2 0 R>>', '<</Type/Pages/Kids[3 0 R]/Count 1>>', '<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Contents 4 0 R/Resources<</Font<</F1 5 0 R>>>>>>', `<</Length ${s.length}>>stream\n${s}\nendstream`, '<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>']; let t = '%PDF-1.4\n'; const x = o.map((c, i) => { const p = t.length; t += `${i + 1} 0 obj${c}endobj\n`; return p; }), d = t.length; return t + `xref\n0 6\n0000000000 65535 f \n${x.map(p => String(p).padStart(10, '0') + ' 00000 n \n').join('')}trailer<</Size 6/Root 1 0 R>>\nstartxref\n${d}\n%%EOF`; };

test('Ctrl+F trouve ce que Claude a écrit, une figure, et un PDF', async () => {
  await E.aller(url); const f = path.join(T, 'cours.pdf'); writeFileSync(f, pdf('Theoreme de Thevenin'));
  const im = await ardoise(['fichier', f]); assert.equal(im.code, 0, im.s); const appel = /t\.image\(.*\)/.exec(im.s)[0];
  const r = await joue(`t.titre('L’énergie du condensateur', { id: 'a' }); t.ecrire('L’ÉNERGIE se conserve'); const g = t.figure({ w: 200, h: 90 }); g.texte('résistance', 90, 40); t.ecrire('C₃H₈ brûle'); ${appel}`, '--tel-quel'); assert.equal(r.code, 0, r.s);
  await jusque("!!document.querySelector('#contenu img')", 12000); await pause(1500);
  await touche('f', { modifiers: 2 }); await jusque("document.querySelector('#recherche input') === document.activeElement");
  assert.equal(await chercher("l'energie"), '1 / 2', 'sans les accents ni les majuscules'); await touche('Enter'); assert.equal(await compte(), '2 / 2'); await touche('Enter'); assert.equal(await compte(), '1 / 2');
  assert.equal(await chercher('resistance'), '1 / 1'); assert.equal(await chercher('c3h8'), '1 / 1');
  await pause(800); await chercher('thevenin'); await pause(400); assert.equal(await chercher('thevenin'), '1 / 1', 'dans le PDF'); assert.equal(await chercher('zzz'), 'Rien trouvé');
  await chercher('condensateur'); await pause(1500);
  if (process.env.PHOTO) writeFileSync(process.env.PHOTO, Buffer.from((await E.envoie('Page.captureScreenshot', { format: 'png' })).data, 'base64'));
  const [x, y, w, h, W, H] = await E.evalue("(() => { const b = document.querySelector('.trouve').getBoundingClientRect(); return [b.left, b.top, b.width, b.height, innerWidth, innerHeight]; })()");
  assert.ok(w > 20 && x > 0 && y > 0 && x + w < W && y + h < H, `le résultat est à l’écran : ${[x, y, w, h, W, H]}`);
  await touche('Escape'); assert.equal(await E.evalue("document.querySelector('#recherche').hidden && document.querySelector('.trouve').hidden"), true);
});
