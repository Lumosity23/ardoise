// La calculatrice du tableau : trouver les lignes, calculer avec des unités, se taire dans le doute.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { evaluer, trouver } from '../web/calcul.js';

test('elle calcule de haut en bas, avec les unités', () => {
  for (const [l, r] of [
    [['12+5='], '17'], [['\\frac{12}{4}+3='], '6'], [['3^{2}\\times2='], '18'], [['\\sqrt{16}='], '4'], [['\\sin30^{\\circ}='], '0,5'], [['2,5\\times4='], '10'], [['1/3='], '0,3333333333'],
    [['5mA\\times2k\\Omega='], '10 V'], [['U=12V', 'R=4k\\Omega', '\\frac{U}{R}='], '3 mA'], [['4,7\\times10^{3}\\Omega='], '4,7 kΩ'], [['R_{1}=2', 'R_{1}+1='], '3'], [['3m/s\\times2s='], '6 m'], [['x=5', '2x='], '10'], [['m=3', '2m='], '6'], [['2m\\times3m='], '6 m²'], [['U=12-8=2\\times2='], '4'], [['-3-(2-5)='], '0'], [['8^{\\frac{1}{3}}='], '2'],
  ]) assert.equal(evaluer(l).at(-1), r, l.join(' ; '));
});
test('elle se tait dans le doute', () => {
  for (const l of ['F=ma', 'x+1=', '5V+3A=', '3 4=', '1/0=', '\\int x=', '2+=', '(2+3=', 'V=', '=', '', '\\sqrt{-4}=', '2\\frac{1}{2}=']) assert.equal(evaluer([l])[0], null, l);
});
test('elle trouve la ligne du « = », pas le reste', () => {
  const t = (id, x, y, w, h) => ({ id, b: { x, y, w, h } });
  const l = trouver([t('1', 100, 100, 3, 40), t('2', 115, 100, 25, 40), t('+', 150, 118, 30, 3), t('+b', 164, 104, 2, 30), t('5', 190, 100, 25, 40), t('=a', 230, 112, 30, 2), t('=b', 230, 126, 30, 2), t('loin', 700, 100, 30, 40), t('dessous', 100, 300, 30, 40), t('seule', 100, 400, 60, 2)]);
  assert.equal(l.length, 1); assert.deepEqual(l[0].ids, ['+', '+b', '1', '2', '5', '=a', '=b'].sort()); assert.equal(l[0].h, 40);
});
