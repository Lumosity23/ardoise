import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { creerEntrainement } from '../entrainement.js';

class Refus extends Error {}
const T = fs.mkdtempSync(path.join(os.tmpdir(), 'entrainement-')); after(() => fs.rmSync(T, { recursive: true, force: true }));
const neuf = () => creerEntrainement({ ELEVE: T, Refus }), F = path.join(T, 'entrainement', 'lignes.jsonl');
const l = (id, x = {}) => ({ id, genre: 'calcul', source: 'practice', latex: '2+2=', strokes: [{ p: [0, 0, 5, 5], f: [50, 60], t: [0, 8] }], ...x });

test('une ligne compte une fois, même renvoyée, même après un redémarrage', () => {
  let e = neuf(); assert.equal(e.lignes({ lignes: [l('a'), l('b', { genre: 'texte', latex: undefined, text: 'Bonjour' })] }).lignes, 2);
  e.lignes({ lignes: [l('a'), { id: 'a', lu: '2+2=', sur: .98 }, { id: 'inconnue', lu: 'x' }] });
  e = neuf(); assert.deepEqual(e.bilan(), { lignes: 2, genres: { calcul: 1, texte: 1 }, notes: 0 }); e.lignes({ lignes: [l('b')] });
  const tout = fs.readFileSync(F, 'utf8').trim().split('\n').map(JSON.parse); assert.equal(tout.length, 3); assert.equal(tout[2].lu, '2+2=');
});
test('ce qui n’est pas de l’écriture est écarté sans bloquer le reste', () => {
  const e = neuf(), mauvaises = [null, l('../x'), l('c', { strokes: [] }), l('c', { strokes: [{ p: ['a', 1] }] }), l('c', { latex: 3 }), l('c', { genre: '<b>' })];
  const r = e.lignes({ lignes: [...mauvaises, l('bonne')] }); assert.equal(r.ecartees, 6); assert.equal(r.lignes, 3);
  assert.throws(() => e.note({ id: '../../x', pages: [] }), Refus);
});
test('une ligne retirée ne compte plus, même après un redémarrage', () => {
  neuf().lignes({ lignes: [{ id: 'bonne', retire: true }] }); assert.equal(neuf().bilan().lignes, 2);
});
test('une note est gardée dans sa dernière version', () => {
  const e = neuf(); e.note({ id: 'n1', nom: '/Élec/Ohm', pages: [[{ p: [0, 0] }]] }); e.note({ id: 'n1', nom: '/Élec/Ohm', pages: [[{ p: [0, 0] }, { p: [1, 1] }]] });
  assert.equal(e.bilan().notes, 1); assert.equal(JSON.parse(fs.readFileSync(path.join(T, 'entrainement', 'notes', 'n1.json'))).pages[0].length, 2);
});
