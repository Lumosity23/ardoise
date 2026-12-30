// Ouvrir vite : l'appareil garde sa copie, le serveur n'envoie que la suite ; et le stylet de l'app PC.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { E, url, pause, jusque, trait, traits, souris, joue } from './aide.js';

const adresse = r => new URL(r, url).href, cle = () => new URL(url).searchParams.get('cle');
async function depart(garde = '', tetes = {}) {
  const a = new AbortController(), r = await fetch(`${adresse('/flux')}?cle=${cle()}&garde=${encodeURIComponent(garde)}`, { headers: tetes, signal: a.signal }), l = r.body.pipeThrough(new TextDecoderStream()).getReader(); let s = '';
  while (!s.includes('\n\n')) s += (await l.read()).value; a.abort(); return { d: JSON.parse(/data: (.*)/.exec(s)[1]), r };
}

test('seul le nouveau est envoyé, et rien ne manque à l’écran', async () => {
  await joue("t.ecrire('Bonjour')"); for (let i = 0; i < 3; i++) await trait([[300, 400 + i * 40], [340, 410 + i * 40], [380, 400 + i * 40]]); await pause(900);
  let { d, r } = await depart(); assert.equal(d.la, 0); assert.equal(r.headers.get('content-encoding'), 'gzip');
  const suite = await depart(`${d.id}~${d.journal.length}~${d.sceau}`); assert.equal(suite.d.la, d.journal.length); assert.equal(suite.d.journal.length, 0);
  const j = await (await fetch(`${adresse('/journal')}?cle=${cle()}&id=${d.id}&de=1&a=3`)).json(); assert.deepEqual(j, d.journal.slice(1, 3)); assert.equal((await fetch(`${adresse('/journal')}?cle=${cle()}&id=autre`)).status, 409); assert.equal((await fetch(`${adresse('/journal')}?id=${d.id}`)).status, 403);
  assert.equal((await depart(`${d.id}~2~faux`)).d.la, 0, 'une copie différente ne sert pas'); assert.equal((await depart(`${d.id}~9999~${d.sceau}`)).d.la, 0);
  const lu = `new Promise(ok => { const o = indexedDB.open('ardoise-tableaux', 1); o.onsuccess = () => { const q = o.result.transaction('meta').objectStore('meta').getAll(); q.onsuccess = () => ok(q.result[0]?.n ?? 0); }; o.onerror = () => ok(0); })`;
  await E.aller(url); await jusque('document.querySelectorAll(".trait-eleve").length === 3'); await pause(2000); assert.ok(await E.evalue(lu) > 0, 'la copie est gardée');
  await trait([[600, 400], [640, 430], [690, 400]]); await pause(700);
  await E.aller(url); await jusque('document.querySelectorAll(".trait-eleve").length === 4'); await jusque('[...document.querySelectorAll(".trait-eleve")].every(p => p.getAttribute("d"))');
  assert.equal(await E.evalue('document.querySelectorAll(".o").length'), 1);
  await E.evalue(`new Promise(ok => { const o = indexedDB.open('ardoise-tableaux', 1); o.onsuccess = () => { const t = o.result.transaction('journal', 'readwrite'); t.objectStore('journal').clear(); t.oncomplete = () => { o.result.close(); ok(1); }; }; })`);
  await E.aller(url); await jusque('document.querySelectorAll(".trait-eleve").length === 4', 6000); // copie abîmée : on retélécharge
});

test('les fichiers portent leur version, et l’appareil les garde', async () => {
  const h = await (await fetch(url)).text(), f = /"(\/web\/v-[0-9a-f]{12}\/tableau\.js)"/.exec(h)[1];
  assert.match((await fetch(adresse(f))).headers.get('cache-control'), /immutable/); assert.equal((await fetch(adresse('/web/tableau.js'))).headers.get('cache-control'), 'no-cache');
  const vieux = await fetch(adresse('/web/v-000000000000/tableau.js')); assert.equal(vieux.status, 200); assert.equal(vieux.headers.get('cache-control'), 'no-cache');
});

test('l’app PC envoie les points du stylet avec leur pression', async () => {
  const n = await traits(), journal = async () => (await depart()).d.journal.filter(e => e.t === 'trait');
  await E.evalue('ardoisePoints(true, [500, 600, .2]), 1'); await souris('mousePressed', 500, 600); await E.evalue('ardoisePoints(false, [510, 605, .5, 520, 600, .9]), 1'); await souris('mouseMoved', 520, 600);
  await E.evalue('ardoisePoints(false, [530, 610, .4]), 1'); await souris('mouseReleased', 530, 610); await pause(700);
  assert.equal(await traits(), n + 1); assert.deepEqual((await journal()).at(-1).pts.map(q => q[2]), [.2, .5, .9, .4]);
  await trait([[500, 680], [540, 690], [580, 680]]); await pause(700); assert.equal((await journal()).at(-1).pts[0].length, 2, 'la souris reste une souris');
});

test('un stylet levé qui se croit encore posé ne dessine pas', async () => {
  const combien = () => E.evalue("document.querySelectorAll('#encre .trait-eleve, .trait-eleve').length"), n = await combien();
  const air = (x, f, k = 14) => Array.from({ length: k }, (_, i) => [x + i * 4, 420 + i, f]).flat();
  // tout le trait en l'air : rien
  await E.evalue(`ardoisePoints(true, [300, 420, .37123]), 1`); await souris('mousePressed', 300, 420); await E.evalue(`ardoisePoints(false, ${JSON.stringify(air(304, .37123))}), 1`); await souris('mouseReleased', 360, 434); await pause(250);
  assert.equal(await combien(), n, 'aucun trait');
  // un vrai trait, puis la main levée : seul le vrai reste
  await E.evalue(`ardoisePoints(true, [300, 470, .02]), 1`); await souris('mousePressed', 300, 470); await E.evalue(`ardoisePoints(false, [310, 470, .3, 320, 470, .4, 330, 470, .21, ${air(340, .21)}]), 1`); await souris('mouseReleased', 396, 434); await pause(250);
  assert.equal(await combien(), n + 1);
  const large = async () => { await pause(500); const x = (await depart()).d.journal.filter(e => e.t === 'trait').at(-1).pts.map(q => q[0]); return Math.max(...x) - Math.min(...x); }, l = await large(); assert.ok(l < 60, `la main levée : trait de ${l}`);
  // le stylet frôle la tablette 22 ms : rien. Un point sur un i, 37 ms : gardé.
  for (const [ms, plus] of [[22, 1], [37, 2]]) { await E.evalue('ardoisePoints(true, [300, 560, .11]), 1'); await souris('mousePressed', 300, 560); await E.evalue(`ardoisePoints(false, [301, 561, .16, 302, 562, .08], ${ms}), 1`); await souris('mouseReleased', 302, 562); await pause(250); assert.equal(await combien(), n + plus, `${ms} ms`); }
  // « levé » perdu : le premier mouvement sans appui termine le trait
  await souris('mousePressed', 300, 520); await souris('mouseMoved', 320, 520); await souris('mouseMoved', 420, 520, { buttons: 0, button: 'none' }); await souris('mouseMoved', 520, 520, { buttons: 0, button: 'none' }); await pause(250);
  const w = await large(); assert.ok(w < 60, `levé perdu : trait de ${w}`);
});

test('un gros tableau passe par le téléchargement, rien ne se perd', async () => {
  const n = await traits(), entrees = Array.from({ length: 80 }, (_, i) => ({ t: 'trait', id: 'gros' + i, pts: [[i * 10, 900], [i * 10 + 5, 930]], e: 3.4 }));
  await fetch(`${adresse('/eleve')}?cle=${cle()}`, { method: 'POST', body: JSON.stringify({ cid: 'x', entrees }) });
  assert.equal((await depart()).d.journal, null); await E.evalue(`indexedDB.deleteDatabase('ardoise-tableaux'), 1`);
  await E.aller(url); await jusque(`document.querySelectorAll(".trait-eleve").length === ${n + 80}`, 6000);
});
