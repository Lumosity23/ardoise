// Une flèche ou une ligne ne passe jamais sur un mot.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { joue } from './aide.js';

const boites = "const g = t.figure({ w: 680, h: 330 }); g.texte('**Nano**', 105, 55, { ancre: 'c' }); g.texte('**Moi**', 345, 85, { ancre: 'c' }); g.texte('**Le tableau**', 580, 55, { ancre: 'c' });";
test('une flèche courbe qui traverse un mot est refusée', async () => {
  const r = await joue(boites + "g.fleche(580, 128, 105, 128, { courbure: -.2 });");
  assert.equal(r.code, 1, r.s); assert.match(r.s, /fleche\) passe sur .*Moi/);
});
test('la même flèche par-dessous passe, et une flèche entre deux mots aussi', async () => {
  const r = await joue(boites + "g.fleche(580, 128, 105, 128, { courbure: .3 }); g.fleche(150, 55, 480, 55);");
  assert.equal(r.code, 0, r.s); assert.match(r.s, /rien à signaler/);
});
