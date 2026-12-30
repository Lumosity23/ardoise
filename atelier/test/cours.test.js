// Claude fouille dans les cours : le dossier de l'app (PDF, écriture à la main, Ardoises) et les fichiers de l'école. Avec un faux magasin de notes.
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { creerCours, memeCours, lireBson, carre } from '../cours.js';
import { creerHall, Refus } from '../hall.js';
import { Chrome } from '../coulisse.js';

const T = fs.mkdtempSync(path.join(os.tmpdir(), 'cours-')); after(() => fs.rmSync(T, { recursive: true, force: true }));
const lireJson = (f, d) => { try { return JSON.parse(fs.readFileSync(f, 'utf8')); } catch { return d; } }, ecrire = (f, s) => { f = path.join(T, f); fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, s); return f; };
/** Un vrai petit PDF : une ligne de texte par page. */
function pdf(...pages) {
  const o = ['<</Type/Catalog/Pages 2 0 R>>', `<</Type/Pages/Kids[${pages.map((_, i) => `${4 + 2 * i} 0 R`).join(' ')}]/Count ${pages.length}>>`, '<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>', ...pages.flatMap((t, i) => { const c = `BT /F1 24 Tf 60 700 Td (${t}) Tj ET`; return [`<</Type/Page/Parent 2 0 R/MediaBox[0 0 600 800]/Resources<</Font<</F1 3 0 R>>>>/Contents ${5 + 2 * i} 0 R>>`, `<</Length ${c.length}>>\nstream\n${c}\nendstream`]; })];
  let s = '%PDF-1.4\n'; const ou = o.map((x, i) => { const n = s.length; s += `${i + 1} 0 obj\n${x}\nendobj\n`; return n; }), x = s.length; return Buffer.from(s + `xref\n0 ${o.length + 1}\n0000000000 65535 f \n${ou.map(p => String(p).padStart(10, '0') + ' 00000 n \n').join('')}trailer<</Size ${o.length + 1}/Root 1 0 R>>\nstartxref\n${x}\n%%EOF`);
}
/** Un trait comme l'app l'écrit : des doubles, un entier de 64 bits pour la couleur, des points en petits paquets. */
function trait(pts) {
  const cle = (g, k, v) => Buffer.concat([Buffer.from([g]), Buffer.from(k + '\0'), v]), i32 = n => { const b = Buffer.alloc(4); b.writeInt32LE(n); return b; }, dbl = n => { const b = Buffer.alloc(8); b.writeDoubleLE(n); return b; }, i64 = n => { const b = Buffer.alloc(8); b.writeBigInt64LE(BigInt(n)); return b; }, doc = l => { const c = Buffer.concat(l); return Buffer.concat([i32(c.length + 5), c, Buffer.from([0])]); };
  const p = pts.map(([x, y]) => { const b = Buffer.alloc(12); b.writeFloatLE(x, 0); b.writeFloatLE(y, 4); b.writeFloatLE(.5, 8); return b; });
  return doc([cle(2, 'ty', Buffer.concat([i32(12), Buffer.from('fountainPen\0')])), cle(10, 'shape', Buffer.alloc(0)), cle(8, 'pe', Buffer.from([1])), cle(16, 'i', i32(0)), cle(18, 'c', i64(0xffff0000)), cle(1, 's', dbl(12)), cle(4, 'p', doc(p.map((b, i) => cle(5, String(i), Buffer.concat([i32(b.length), Buffer.from([0]), b])))))]);
}
const TUILE = 'a71a5e00-7111-8000-ffff-ffff00000002', P1 = pdf('Le glucose est un aldose', 'Rien a voir'), sha = createHash('sha256').update(P1).digest('hex'), appels = [];
const meta = o => Object.fromEntries(Object.entries(o).map(([k, v]) => [k, { v, t: 1 }])), NOTES = {
  'n-pdf': { meta: meta({ title: 'Séance 3 - Glucides', folder: '/Chimie/Exercices', pages: [{ id: 'a', w: 1000, h: 1333 }, { id: 'b', w: 1000, h: 1333 }], 'page:a': { b: { e: '.pdf', sha, pdfi: 0, x: 0, y: 0, w: 1000, h: 1333 } }, 'page:b': { b: { e: '.pdf', sha, pdfi: 1, x: 0, y: 0, w: 1000, h: 1333 }, q: [{ insert: 'Ma remarque tapée\n' }] } }), ops: [] },
  'n-feuille': { meta: meta({ title: 'Notes - Chimie', folder: '/Chimie/Théorie', layout: 'canvas', pages: [{ id: 't:-1:2', w: 1000, h: 1000, x: -1, y: 2 }], 'rep:r': { n: 'Fischer', x: -900, y: 2100 } }), ops: [['add', 's1'], ['add', 's2'], ['erase', 's2']] },
  'n-perso': { meta: meta({ title: 'Journal intime', folder: '/Perso', pages: [{ id: 'z', w: 1000, h: 1000 }] }), ops: [] }, 'n-racine': { meta: meta({ title: 'Brouillon', folder: '/', pages: [] }), ops: [] }, 'n-jetee': { meta: meta({ title: 'Jetée', folder: '/Chimie', deleted: true, pages: [] }), ops: [] },
};
let panne = false; const relayer = async (m, route) => {
  appels.push([m, route]); if (panne) throw new Error('coupure'); const [, , id, quoi] = route.split(/[/?]/), rep = c => ({ code: 200, corps: Buffer.isBuffer(c) ? c : Buffer.from(JSON.stringify(c)) }); if (!id) return rep({ notes: Object.entries(NOTES).map(([id, n]) => ({ id, meta: n.meta })) }); if (quoi === 'assets') return rep(P1);
  const de = +/since=(\d+)/.exec(route)[1], l = NOTES[id].ops.slice(de, de + 2); return rep({ ops: l.map(([kind, stroke_id]) => ({ kind, stroke_id, page_id: TUILE })), strokes: Object.fromEntries(l.filter(o => o[0] === 'add').map(o => [o[1], trait([[100, 100], [900, 900]]).toString('base64')])), meta: {}, cursor: de + l.length, has_more: de + l.length < NOTES[id].ops.length });
};
ecrire('ecole/144 - Chimie organique/01 Cours/syllabus.pdf', pdf('x')); ecrire('ecole/144 - Chimie organique/01 Cours/syllabus.md', '<!-- source: x -->\n\n<!-- page 1 -->\nTable\n\n<!-- page 2 -->\nAldoses et cétoses\nUn aldose porte un aldéhyde.\n'); ecrire('ecole/Onde. optique et physique moderne/Examens/2024/Janvier.pdf', pdf('Fentes de Young'));
ecrire('s/.hall/hall.json', JSON.stringify({ dossiers: [{ id: 'd1', nom: 'Chimie', dans: null }, { id: 'd2', nom: 'Théorie', dans: 'd1' }], places: { lecon: 'd2' }, noms: {}, fichiers: [] })); ecrire('s/lecon/etat.json', '{"nom":"Leçon 1"}'); ecrire('s/lecon/journal.jsonl', JSON.stringify({ t: 'code', id: 's1', code: 't.ecrire(`Un cétose porte une cétone`)' }) + '\n');
const hall = creerHall({ SEANCES: path.join(T, 's'), nommer: s => s, lireJson, progres: () => null }), neuf = () => creerCours({ BIBLIO: path.join(T, 'ecole'), CACHE: path.join(T, 'cache'), relayer, hall, SEANCES: path.join(T, 's'), lireJson, Refus, Chrome }), c = neuf();
const id = (s, titre) => s.split('\n').find(l => l.includes(titre)).trim().split(/\s+/)[0];

test('le même cours sous plusieurs noms', () => { for (const [a, b, r] of [['144 - Chimie organique', 'Chimie', true], ['Onde. optique et physique moderne', 'Ondes et optique', true], ['Electricite', 'Électricité', true], ['Électronique', 'Électricité', false], ['Dessin technique', 'Informatique', false]]) assert.equal(memeCours(a, b), r, `${a} / ${b}`); });
test('le trait et le carré, lus comme l’app les écrit', () => { const t = lireBson(trait([[1, 2], [3, 4]])); assert.equal(t.ty, 'fountainPen'); assert.equal(t.c, 0xffff0000); assert.equal(t.s, 12); assert.equal(t.p[1].readFloatLE(4), 4); assert.deepEqual(carre(TUILE), { x: -1, y: 2 }); assert.deepEqual(carre('t:-1:2'), { x: -1, y: 2 }); assert.equal(carre('n'), null); });

test('la liste : son dossier et l’école ensemble, rien d’autre', async () => {
  const { texte: s } = await c.commande({}, 'Chimie'); assert.match(s, /^Chimie : 4 documents/); assert.match(s, /Exercices\/Séance 3 - Glucides {3}\(PDF dans l’app, 2 p\.\)/); assert.match(s, /Théorie\/Notes - Chimie {3}\(feuille infinie, 1 carré écrit\)/); assert.match(s, /lecon +Théorie\/Leçon 1 {3}\(Ardoise\)/); assert.match(s, /01 Cours\/syllabus {3}\(2 p\.\)/); assert.match(s, /Autres cours : Onde\. optique/);
  const { docs, cours } = await c.tout(), tous = JSON.stringify([docs.map(d => d.titre), cours]); assert.doesNotMatch(tous, /intime|Perso|Brouillon|Jetée/, 'ce qui n’est pas dans un cours reste fermé');
});
test('chercher : partout dans le cours, les meilleures pages d’abord', async () => {
  const { texte: s } = await c.commande({ cherche: 'ALDOSES' }, 'Chimie'); assert.match(s, /2 pages dans Chimie/); assert.match(s, /p\.2 {2}syllabus : « Aldoses et cétoses … Un aldose porte/); assert.match(s, /p\.1 {2}Séance 3 - Glucides : « Le glucose est un aldose »/);
  assert.match((await c.commande({ cherche: 'cetone' }, 'Chimie')).texte, /lecon p\.1 {2}Leçon 1/); assert.match((await c.commande({ cherche: 'fischer' }, 'Chimie')).texte, /Notes - Chimie/); assert.match((await c.commande({ cherche: 'remarque tapee' }, 'Chimie')).texte, /p\.2 {2}Séance 3/); assert.match((await c.commande({ quoi: 'Ondes', cherche: 'young' }, 'Chimie')).texte, /Janvier/); assert.match((await c.commande({ cherche: 'zorglub' }, 'Chimie')).texte, /Rien sur/);
});
test('un gros PDF est demandé une seule fois, même lu page par page', () => assert.equal(appels.filter(([, r]) => r.includes('/assets/')).length, 1));
test('lire des pages, et des refus qui aident', async () => {
  const l = (await c.commande({}, 'Chimie')).texte, s = id(l, 'Cours/syllabus'); assert.match((await c.commande({ quoi: s })).texte, /p\.2 {2}Aldoses et cétoses/); assert.match((await c.commande({ quoi: s, pages: '2' })).texte, /— p\. 2 —\nAldoses/); assert.match((await c.commande({ quoi: id(l, 'Séance 3'), pages: '1-2' })).texte, /glucose[\s\S]*Ma remarque/);
  await assert.rejects(c.commande({ quoi: s, pages: '9' }), /Pages de 1 à 2/); await assert.rejects(c.commande({ quoi: 'Latin' }), /Ni un document, ni un cours/); await assert.rejects(c.commande({ pages: '1' }, 'Chimie'), /De quel document/);
  const f = await c.commande({ quoi: s, image: '2', zone: '0,0,50,50' }); assert.ok(f.fichier.endsWith('syllabus.pdf')); assert.deepEqual([f.page, f.rogne], [2, '0,0,50,50']); assert.deepEqual(await c.commande({ quoi: 'lecon', zone: '1,2,3,4' }), { ardoise: 'lecon', zone: '1,2,3,4' });
});
test('voir son écriture, sans ce qu’il a gommé', async () => {
  const l = (await c.commande({}, 'Chimie')).texte, r = await c.commande({ quoi: id(l, 'Notes - Chimie'), image: '1' }); assert.match(r.dit, /^1 trait/); assert.equal(r.png.readUInt32BE(0), 0x89504e47); assert.ok(r.png.readUInt32BE(16) >= 1200);
  const p = await c.commande({ quoi: id(l, 'Séance 3'), image: '1' }); assert.ok(p.png.length > 3000, 'le PDF est dessous'); await assert.rejects(c.commande({ quoi: id(l, 'Séance 3'), image: '7' }), /Pages de 1 à 2/);
});
test('jamais une écriture dans ses notes ; une panne se dit', async () => {
  assert.ok(appels.length && appels.every(([m]) => m === 'GET')); panne = true; const r = await neuf().commande({}, 'Chimie'); assert.match(r.texte, /syllabus/); assert.match(r.texte, /ne répondent pas \(coupure\)/); panne = false;
});
