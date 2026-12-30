// Les exercices d'un énoncé et ceux que le prof demande, avec les tournures vues dans de vraies annonces.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { listeExercices, demandes } from '../enonces.js';

const pdf = ['  Séance d’exercices 7\nExercices 7.1 : Expérience de Young.\nSur une figure\nExercices 7.2 :\nDeux fentes\n', 'Exercice 7.3 : Taches d’Airy.\nVoir l’exercice 7.1 pour rappel.\n1. Pourquoi ?\nExercice 7.10 : Réseau\nExercice 7.13 : Fin\n'], ex = listeExercices(pdf), nums = r => r.liste.map(x => x.numero + (x.quand === 'prepa' ? 'p' : ''));

test('les exercices du PDF, avec leur titre et leur page', () => { assert.deepEqual(ex.map(x => [x.numero, x.titre, x.page]), [['7.1', 'Expérience de Young', 1], ['7.2', '', 1], ['7.3', 'Taches d’Airy', 2], ['7.10', 'Réseau', 2], ['7.13', 'Fin', 2]]); assert.deepEqual(listeExercices(['', 'rien ici']), []); });
test('ceux que le prof demande, et quand', () => {
  assert.deepEqual(nums(demandes('Au menu :\nPrépa : 7.1, 7.3 si le temps vous le permet\nEn séance : 7.2, 7.10 (et le reste si vous êtes en forme !)', ex)), ['7.1p', '7.3p', '7.2', '7.10']);
  const deux = 'En séance (interférences) : 7.1, 7.2, 7.10, 7.13 et plus si affinité\n\nEn séance (relativité) : 8.1, 8.2'; assert.deepEqual(demandes(deux, ex), { liste: ['7.1', '7.2', '7.10', '7.13'].map(numero => ({ numero, quand: 'seance' })), absents: [] }, 'les 8.x sont pour l’autre énoncé');
  assert.deepEqual(nums(demandes('En séance : 7.1 à 7.10', ex)), ['7.1', '7.2', '7.3', '7.10']); assert.deepEqual(demandes('Faites 7.2 et 7.20.', ex), { liste: [{ numero: '7.2', quand: 'seance' }], absents: ['7.20'] });
  assert.deepEqual(demandes('La dernière séance se trouve sur Moodle.', ex).liste, []); assert.deepEqual(demandes(undefined, ex).liste, []);
});
test('des numéros simples : seulement quand la ligne parle d’exercices', () => { const e = listeExercices(['Exercice 2 :\nExercice 4 :\nExercice 7 :\nExercice 12 :']); assert.deepEqual(nums(demandes('Rendez-vous à 12h45 au B07, le 7 décembre.\nFaites les exercices 2, 4 et 7.', e)), ['2', '4', '7']); });
