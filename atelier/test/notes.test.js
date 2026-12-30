// Les notes de l'app sur l'atelier : les mêmes règles qu'attend l'app (lib/atlas/sync/http_sync_transport.dart).
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import { createHash, randomUUID } from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { creerNotes } from '../notes.js';
import { livrer } from '../livrer.js';

const T = fs.mkdtempSync(path.join(os.tmpdir(), 'notes-')); let n = creerNotes({ DOSSIER: path.join(T, 'n') }); after(() => { n.fermer(); fs.rmSync(T, { recursive: true, force: true }); });
const j = r => JSON.parse(r.corps), envoyer = (id, c) => n.relayer('POST', `/notes/${id}/sync`, Buffer.from(typeof c === 'string' ? c : JSON.stringify(c))), lire = async (id, de = 0, max = 500) => j(await n.relayer('GET', `/notes/${id}/sync?since=${de}&limit=${max}`));
const trait = (s = 'x') => ({ id: randomUUID(), payload: Buffer.from(s).toString('base64') }), op = (t, kind = 'add', o = {}) => ({ id: randomUUID(), ts: 1, device: 'pc', kind, stroke_id: t.id, page_id: null, ...o });

test('un lot renvoyé ne crée rien, un trait n’est jamais réécrit', async () => {
  const id = randomUUID(), a = trait('a'), o = op(a), c = { ops: [o], strokes: [a], meta: {} }; let r = await envoyer(id, c); assert.equal(r.code, 200); assert.deepEqual([j(r).created_ops, j(r).created_strokes], [1, 1]);
  r = await envoyer(id, { ...c, strokes: [{ ...a, payload: Buffer.from('b').toString('base64') }] }); assert.deepEqual([j(r).created_ops, j(r).created_strokes], [0, 0]); const l = await lire(id); assert.equal(Buffer.from(l.strokes[a.id], 'base64').toString(), 'a'); assert.equal(l.ops.length, 1); assert.deepEqual(Object.keys(l.ops[0]).sort(), ['device', 'id', 'kind', 'page_id', 'stroke_id', 'sync_seq', 'ts']);
});
test('la suite se demande par morceaux, sans rien sauter ni répéter', async () => {
  const id = randomUUID(), l = Array.from({ length: 7 }, (_, i) => trait('' + i)); await envoyer(id, { ops: l.map(t => op(t)), strokes: l }); await envoyer(randomUUID(), { ops: [], strokes: [] }); await envoyer(id, { ops: [op(l[0], 'erase')] });
  const vus = []; let de = 0; for (let r; ;) { r = await lire(id, de, 3); vus.push(...r.ops); assert.ok(r.cursor >= de); de = r.cursor; if (!r.has_more) break; } assert.deepEqual(vus.map(o => o.stroke_id), [...l.map(t => t.id), l[0].id]); assert.equal(vus.at(-1).kind, 'erase');
  const fin = await lire(id, de); assert.deepEqual([fin.ops, fin.cursor, fin.has_more], [[], de, false]); assert.deepEqual((await lire(id, vus.at(-2).sync_seq)).strokes, {}, 'un trait gommé n’a pas besoin de voyager');
});
test('les réglages : le plus récent gagne, un par un, et les nombres à virgule le restent', async () => {
  const id = randomUUID(); await envoyer(id, '{"meta":{"title":{"v":"A","t":5},"page:a":{"v":{"w":1000.0,"h":1333.5,"n":3,"x":-0.0},"t":5}}}'); await envoyer(id, { meta: { title: { v: 'égalité', t: 5 }, folder: { v: '/Chimie', t: 1 } } }); await envoyer(id, { meta: { title: { v: 'vieux', t: 4 } } });
  const s = (await envoyer(id, {})).corps.toString(); assert.match(s, /"w":1000\.0,"h":1333\.5,"n":3,"x":-0\.0/); assert.deepEqual([JSON.parse(s).meta.title.v, JSON.parse(s).meta.folder.v], ['A', '/Chimie']); await envoyer(id, { meta: { title: { v: 'neuf', t: 6 } } }); assert.equal((await lire(id)).meta.title.v, 'neuf');
  assert.match((await n.relayer('GET', '/notes')).corps.toString(), /"w":1000\.0/);
});
test('un mauvais lot est refusé en entier', async () => {
  const id = randomUUID(), a = trait(), autre = randomUUID(); await envoyer(autre, { strokes: [a], ops: [op(a)] });
  for (const c of ['{', '[]x', { ops: [op(trait())], strokes: [trait()], meta: { title: { v: 'x', t: 1 } } }, { ops: [op(a)] }, { strokes: [{ id: 'x', payload: '' }] }, { strokes: [{ id: randomUUID(), payload: '*' }] }, { strokes: [a], ops: [op(a, 'autre')] }, { meta: { a: 1 } }, { meta: { a: { v: 1, t: -1 } } }, { ops: Array(2001).fill(op(a)) }]) assert.equal((await envoyer(id, c)).code, 422, JSON.stringify(c).slice(0, 60));
  assert.equal((await n.relayer('GET', `/notes/${id}/sync`)).code, 404, 'rien n’est resté'); assert.equal((await n.relayer('GET', '/notes/../../x')).code, 404); assert.equal((await n.relayer('GET', '/notes/x/sync')).code, 422);
});
test('un fichier n’entre que sous son vrai nom, et ne sort que par sa note', async () => {
  const id = randomUUID(), b = Buffer.from('%PDF'), sha = createHash('sha256').update(b).digest('hex'), put = (s, c) => n.relayer('PUT', `/notes/${id}/assets/${s}`, c); assert.equal((await put(sha, Buffer.from('autre'))).code, 422); assert.equal((await put(sha, b)).code, 204); assert.equal((await put(sha, b)).code, 204);
  const r = await n.relayer('GET', `/notes/${id}/assets/${sha}`); assert.deepEqual([r.code, r.type, r.corps], [200, 'application/octet-stream', b]); assert.equal((await n.relayer('GET', `/notes/${randomUUID()}/assets/${sha}`)).code, 404); assert.equal((await n.relayer('GET', `/notes/${id}/assets/..%2f..`)).code, 404);
});
test('tout est encore là après un redémarrage', async () => { const avant = (await n.relayer('GET', '/notes')).corps.toString(); n.fermer(); n = creerNotes({ DOSSIER: path.join(T, 'n') }); assert.equal((await n.relayer('GET', '/notes')).corps.toString(), avant); });

test('les outils livrés se mettent à jour, ceux qu’on a changés restent', () => {
  const de = path.join(T, 'de'), vers = path.join(T, 'vers'), ecrire = (d, f, s) => { fs.mkdirSync(path.dirname(path.join(d, f)), { recursive: true }); fs.writeFileSync(path.join(d, f), s); }, vu = f => fs.readFileSync(path.join(vers, f), 'utf8'); fs.mkdirSync(vers);
  ecrire(de, 'a.js', 'a1'); ecrire(de, 'libs/b.js', 'b1'); ecrire(vers, 'mien.js', 'à moi'); livrer(de, vers); assert.deepEqual([vu('a.js'), vu('libs/b.js'), vu('mien.js')], ['a1', 'b1', 'à moi']);
  ecrire(vers, 'a.js', 'changé'); ecrire(de, 'a.js', 'a2'); ecrire(de, 'libs/b.js', 'b2'); livrer(de, vers); assert.deepEqual([vu('a.js'), vu('libs/b.js')], ['changé', 'b2']);
});
