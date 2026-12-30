// Sur un téléphone : on vient lire. Les lettres tiennent à leur place, rien ne sort de l'écran, un doigt déplace la page, et l'endroit quitté revient tout de suite.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { ardoise, joue, pause, E, url, jusque, traits } from './aide.js';

const vue = async () => JSON.parse(await E.evalue(`(() => { const m = new DOMMatrix(getComputedStyle(document.querySelector('#monde')).transform); return JSON.stringify([-m.e / m.a, -m.f / m.a, m.a].map(v => Math.round(v))); })()`));
const doigt = async (...pts) => {
  const p = ([x, y]) => [{ x, y, id: 1 }]; await E.envoie('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: p(pts[0]) });
  for (const q of pts.slice(1)) { await E.envoie('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: p(q) }); await pause(20); }
  await E.envoie('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] }); await pause(120);
};
const clic = s => E.evalue(`document.querySelector(${JSON.stringify(s)}).click()`);
const ouverte = () => jusque(`!document.querySelector('#tableau.ouvre') && !!document.querySelector('#contenu .o')`, 9000);
const dedans = s => E.evalue(`(() => { const r = document.querySelector(${JSON.stringify(s)}).getBoundingClientRect(); return r.left >= 0 && r.right <= innerWidth && r.top >= 0 && r.bottom <= innerHeight; })()`);

test('un doigt déplace la page ; le crayon sert à écrire, puis on relit', async () => {
  await E.envoie('Emulation.setDeviceMetricsOverride', { width: 412, height: 870, deviceScaleFactor: 2, mobile: true, screenWidth: 412, screenHeight: 870 });
  await E.envoie('Emulation.setTouchEmulationEnabled', { enabled: true, maxTouchPoints: 5 });
  const jeu = await joue("t.plan(['Fin de journée', 'Un deuxième point au titre bien trop long pour tenir sur une seule ligne de téléphone']); t.titre('Fin de journée'); for (let i = 0; i < 6; i++) t.ecrire('ligne ' + i); const f = t.figure({ w: 300, h: 80 }); f.texte('étiquette', 150, 40); t.html({ w: 300 }, el => { el.innerHTML = '<b style=\"font-size:30px\">html</b><button>oui</button>'; });"); assert.equal(jeu.code, 0, jeu.s);
  await E.aller(url); await ouverte(); await jusque(`!document.querySelector('#etat').textContent.includes('écrit')`, 15000); await pause(900);
  const avant = await vue(); await doigt([200, 500], [200, 440], [200, 380]);
  assert.equal(await traits(), 0, 'un doigt n’écrit pas'); assert.ok(Math.abs((await vue())[1] - avant[1]) > 60, 'il déplace la page');
  assert.equal(await E.evalue(`[...document.querySelectorAll('#barre button')].filter(b => b.offsetWidth).map(b => b.dataset.outil ?? b.id).join()`), 'stylo', 'la barre se réduit au crayon');
  await clic('[data-outil=stylo]'); const ici = await vue(); await doigt([150, 500], [200, 520], [250, 500]);
  assert.equal(await traits(), 1, 'le crayon écrit'); assert.deepEqual(await vue(), ici);
  await clic('[data-outil=stylo]'); await doigt([150, 500], [200, 520]); assert.equal(await traits(), 1, 'crayon rangé : on relit');
});

test('le plan et le temps restent dans l’écran, au-dessus de la barre', async () => {
  await E.evalue(`document.querySelector('#temps').hidden = false`); await clic('#ou'); await pause(200);
  const h = s => E.evalue(`JSON.stringify(document.querySelector(${JSON.stringify(s)}).getBoundingClientRect())`).then(JSON.parse);
  assert.ok(await dedans('#panneau')); const p = await h('#panneau'), b = await h('#barre'); assert.ok(p.bottom <= b.top && p.right - p.left > 340, JSON.stringify([p, b]));
  assert.ok((await h('#ou')).right <= (await h('#temps')).left, 'le titre ne passe pas sous l’heure'); await clic('#ou');
});

test('des lettres grossies par le téléphone gardent leur taille sur le tableau', async () => {
  const tailles = () => E.evalue(`JSON.stringify(['.o.ecrit', '.lab', '.vif b', '.vif button'].map(s => parseFloat(getComputedStyle(document.querySelector('#contenu ' + s)).fontSize)))`).then(JSON.parse);
  const net = await tailles(); assert.deepEqual(net, [52, 21, 30, 20]);
  // Chrome ne sait pas imiter ce réglage d'Android : on vérifie que chaque taille est bien divisée par ce qu'on a mesuré
  await E.envoie('Page.addScriptToEvaluateOnNewDocument', { source: `{ const vrai = window.getComputedStyle; window.getComputedStyle = (e, ...r) => e.style?.cssText.includes('font-size: 100px') ? { fontSize: '125px' } : vrai(e, ...r); }` });
  await E.aller(url); await ouverte(); await pause(300);
  (await tailles()).forEach((t, i) => assert.ok(Math.abs(t - net[i] / 1.25) < .1, `${t} au lieu de ${net[i] / 1.25}`));
});

test('l’endroit quitté s’affiche avant que la séance soit rejouée, et ce qu’on écrit pendant ce temps reste', async () => {
  await doigt([200, 500], [200, 430], [200, 400]); await pause(2200); const la = await vue();
  // les polices se font attendre : l'ouverture dure
  await E.envoie('Page.addScriptToEvaluateOnNewDocument', { source: `window.vu = ''; const charger = FontFace.prototype.load; FontFace.prototype.load = function () { return new Promise(ok => setTimeout(() => charger.call(this).then(ok), 1500)); };
    new MutationObserver(() => { const i = document.querySelector('#image'); if (i?.children.length > 1) window.vu ||= i.textContent; }).observe(document, { childList: true, subtree: true });` });
  await E.aller(url); await jusque(`!!document.querySelector('#tableau.ouvre #image')`); await clic('[data-outil=stylo]'); await doigt([150, 300], [200, 320], [250, 300]);
  assert.equal(await E.evalue(`document.querySelectorAll('#image svg:last-child .trait-eleve[d]').length`), 1, 'on voit ce qu’on écrit');
  await ouverte(); assert.match(await E.evalue('window.vu'), /ligne 3/); assert.equal(await E.evalue(`!!document.querySelector('#image')`), false);
  assert.deepEqual(await vue(), la, 'au même endroit'); assert.equal(await E.evalue(`document.querySelectorAll('#encre .trait-eleve[d]').length`), 2);
  await pause(500); await E.aller(url); await ouverte(); assert.equal(await traits(), 2, 'et c’est enregistré');
});
