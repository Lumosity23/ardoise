// Les points du fond tiennent au tableau comme ce qui est écrit dessus : à tous les zooms, jusqu'au bord de l'écran.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { E, pause } from './aide.js';

/** De combien, au pire et en moyenne, les points de l'écran s'écartent de leur place sur le tableau (en pixels de la page). */
async function ecarts() {
  const { data } = await E.envoie('Page.captureScreenshot', { format: 'png' });
  return E.evalue(`(async () => {
    const i = new Image(); i.src = 'data:image/png;base64,${data}'; await i.decode();
    const c = new OffscreenCanvas(i.width, i.height).getContext('2d'); c.drawImage(i, 0, 0);
    const d = c.getImageData(0, 0, i.width, i.height).data, r = i.width / innerWidth, gris = (x, y) => d[(y * i.width + x) * 4];
    const m = new DOMMatrix(document.querySelector('#monde').style.transform), z = m.a, pas = 32 * z * (z < .5 ? 4 : 1), l = [];
    const papier = Math.max(...Array.from({ length: 400 }, (_, k) => gris(200 + k, 300))), h = Math.min(pas / 2, 9);
    for (let X = Math.ceil((300 - m.e) / pas) * pas + m.e; X < innerWidth - 60; X += pas) for (let Y = Math.ceil((150 - m.f) / pas) * pas + m.f; Y < innerHeight - 170; Y += pas) {
      let s = 0, sx = 0, sy = 0;
      for (let y = Math.round((Y - h) * r); y < (Y + h) * r; y++) for (let x = Math.round((X - h) * r); x < (X + h) * r; x++) { const v = Math.abs(gris(x, y) - papier); if (v > 6) { s += v; sx += v * (x + .5); sy += v * (y + .5); } }
      l.push(s ? Math.hypot(sx / s / r - X, sy / s / r - Y) : 99);
    }
    return { z, points: l.length, pire: Math.max(...l), moyen: l.reduce((a, b) => a + b, 0) / l.length };
  })()`);
}

for (const finesse of [1, 2]) test(`les points restent à leur place, écran ×${finesse}`, async () => {
  await E.envoie('Emulation.setDeviceMetricsOverride', { width: 1280, height: 800, deviceScaleFactor: finesse, mobile: false }); await pause(300);
  const vus = [];
  for (const cran of [0, -37, -61, -90, 140, 230, 170, 260, 700]) {
    if (cran) await E.envoie('Input.dispatchMouseEvent', { type: 'mouseWheel', x: 333, y: 271, deltaX: 0, deltaY: cran, modifiers: 2 }); await pause(700);
    vus.push(await ecarts());
  }
  assert.ok(new Set(vus.map(v => v.z)).size > 4, 'le zoom a bougé');
  for (const v of vus) assert.ok(v.points > 10 && v.pire < .8, `au zoom ${v.z.toFixed(3)}, un point est à ${v.pire.toFixed(2)} px de sa place`);
});
