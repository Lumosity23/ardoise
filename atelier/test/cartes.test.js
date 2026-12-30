import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { creerCartes } from '../cartes.js';

class Refus extends Error {}
const T = fs.mkdtempSync(path.join(os.tmpdir(), 'cartes-')); after(() => fs.rmSync(T, { recursive: true, force: true }));
const nommer = s => s.toLowerCase().normalize('NFD').replace(/[^a-z0-9]+/g, '-'), neuf = (x = {}) => creerCartes({ ELEVE: T, nommer, Refus, ...x });

test('des cartes s’ajoutent, se corrigent sans perdre leurs essais, et se retirent', () => {
  let c = neuf(); assert.match(c.commande({}), /Aucune carte/);
  assert.match(c.commande({ cours: 'Chimie', contenu: '# titre\n\n- Le benzène ? :: $C_{6}H_{6}$ :: six\nLiaisons du carbone ? :: trois\n' }), /2 ajoutées, 0 corrigée, 2 en tout/);
  const id = c.donnees().cours[0].cartes[1].id; c.essayer({ essais: [{ id: 'e1', carte: id, h: 5, bon: false }] });
  assert.match(c.commande({ cours: 'chimie', contenu: 'liaisons du  carbone ? :: quatre' }), /0 ajoutée, 1 corrigée, 2 en tout/);
  c = neuf(); const d = c.donnees(); assert.equal(d.cours[0].nom, 'Chimie'); assert.deepEqual(d.cours[0].cartes[1], { id, q: 'liaisons du  carbone ?', r: 'quatre', indice: undefined }); assert.deepEqual(d.essais, [{ id: 'e1', carte: id, h: 5, bon: false }]);
  assert.match(c.commande({ cours: 'Chimie' }), /1 essai, 1 raté, le dernier aussi/); assert.match(c.resume()[0], /1 ratées la dernière fois \(liaisons/);
  c.commande({ cours: 'Chimie', retirer: id }); assert.equal(c.donnees().cours[0].cartes.length, 1); assert.deepEqual(c.donnees().essais, []); assert.throws(() => c.commande({ cours: 'Chimie', retirer: id }), Refus);
});
test('un lot avec une faute n’ajoute rien, et dit où', () => {
  const c = neuf({ signes: new Set(['x', '\\frac', '1', '2']) }), avant = JSON.stringify(c.donnees());
  for (const [l, dit] of [['sans réponse', /ligne 2/], ['q :: le $x$ vaut', /soit des mots/], ['q :: $\\frac{1}{2$', /accolades/], ['q :: $}x{$', /accolades/], ['q :: $\\ce{x}$', /ne connaît pas « \\ce »/], ['q $x :: 2', /refermé/], ['q :: ' + 'a'.repeat(90), /trop longue/]]) assert.throws(() => c.commande({ cours: 'Chimie', contenu: 'bonne ? :: oui\n' + l }), e => e instanceof Refus && dit.test(e.message), l);
  assert.equal(JSON.stringify(c.donnees()), avant); assert.match(c.commande({ cours: 'Maths', contenu: 'q :: $\\frac{1}{2}$' }), /1 ajoutée/);
});
test('un essai renvoyé ne compte qu’une fois, même après un redémarrage', () => {
  let c = neuf({ maintenant: () => 1000 }); const id = c.donnees().cours[0].cartes[0].id, e = { id: 'e2', carte: id, h: 9e9, bon: true };
  assert.equal(c.essayer({ essais: [e, e, { id: '../x', carte: id, h: 1, bon: true }, null, { id: 'e3', carte: id, h: 'x', bon: true }] }).gardes, 1); c = neuf(); assert.equal(c.essayer({ essais: [e] }).gardes, 0);
  assert.equal(c.donnees().essais.length, 1); assert.equal(c.donnees().essais[0].h, 61000); assert.throws(() => c.essayer({}), Refus);
});
