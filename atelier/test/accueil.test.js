// L'accueil : agendas, choses à faire, blocs, roadbooks. L'heure est fixée : jeudi 28 janvier 2027, 9 h à Bruxelles.
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { lireAgenda, genre, enCodes } from '../agenda.js';
import { creerAccueil } from '../accueil.js';

const T0 = Date.UTC(2027, 0, 28, 8), J = 864e5, T = fs.mkdtempSync(path.join(os.tmpdir(), 'accueil-')); after(() => fs.rmSync(T, { recursive: true, force: true }));
const cal = (...e) => `BEGIN:VCALENDAR\r\nVERSION:2.0\r\n${e.map(x => `BEGIN:VEVENT\r\n${x.join('\r\n')}\r\nEND:VEVENT`).join('\r\n')}\r\nEND:VCALENDAR\r\n`;
const iso = l => l.map(e => new Date(e.debut).toISOString().slice(0, 16));
const lire = (e, jours = 60) => lireAgenda(cal(...e), T0, T0 + jours * J);

test('une heure locale, une heure UTC, un fuseau inconnu et une journée entière', () => {
  const l = lire([['UID:1', 'DTSTART;TZID=Europe/Brussels:20270129T083000', 'DTEND;TZID=Europe/Brussels:20270129T103000', 'SUMMARY:Labo électronique\\, salle ', ' 12', 'LOCATION:1E04'], ['UID:2', 'DTSTART:20270129T083000Z', 'DURATION:PT1H30M', 'SUMMARY:UTC'], ['UID:3', 'DTSTART;TZID=Romance Standard Time:20270130T080000', 'SUMMARY:Outlook'], ['UID:4', 'DTSTART;VALUE=DATE:20270131', 'SUMMARY:Férié']]);
  assert.deepEqual(iso(l), ['2027-01-29T07:30', '2027-01-29T08:30', '2027-01-30T07:00', '2027-01-30T23:00']); assert.equal(l[0].titre, 'Labo électronique, salle 12'); assert.equal(l[0].fin - l[0].debut, 2 * 36e5); assert.equal(l[1].fin - l[1].debut, 1.5 * 36e5); assert.equal(l[3].jour, true); assert.equal(l[3].fin - l[3].debut, J);
});
test('un cours de chaque semaine garde son heure au changement d’heure, sauf les jours retirés ou déplacés', () => {
  const l = lire([['UID:c', 'DTSTART;TZID=Europe/Brussels:20270201T083000', 'DTEND;TZID=Europe/Brussels:20270201T103000', 'RRULE:FREQ=WEEKLY;BYDAY=MO,WE;UNTIL=20270407T220000Z', 'EXDATE;TZID=Europe/Brussels:20270203T083000', 'SUMMARY:Analyse'], ['UID:c', 'RECURRENCE-ID;TZID=Europe/Brussels:20270208T083000', 'DTSTART;TZID=Europe/Brussels:20270209T140000', 'SUMMARY:Analyse (déplacé)']], 90), t = iso(l);
  assert.equal(t[0], '2027-02-01T07:30'); assert.ok(!t.includes('2027-02-03T07:30'), 'retiré'); assert.ok(!t.includes('2027-02-08T07:30') && t.includes('2027-02-09T13:00'), 'déplacé'); assert.ok(t.includes('2027-03-24T07:30') && t.includes('2027-03-29T06:30'), 'heure d’été'); assert.equal(t.at(-1), '2027-04-07T06:30');
});
test('les autres répétitions : COUNT, mois, année, un sur deux, un anniversaire ancien', () => {
  assert.deepEqual(iso(lire([['UID:a', 'DTSTART:20270201T100000Z', 'RRULE:FREQ=DAILY;INTERVAL=2;COUNT=3', 'SUMMARY:x']])), ['2027-02-01T10:00', '2027-02-03T10:00', '2027-02-05T10:00']);
  assert.deepEqual(iso(lire([['UID:b', 'DTSTART:20260106T100000Z', 'RRULE:FREQ=MONTHLY;BYDAY=1TU', 'SUMMARY:x']])), ['2027-02-02T10:00', '2027-03-02T10:00']);
  assert.deepEqual(iso(lire([['UID:c', 'DTSTART;VALUE=DATE:20040214', 'RRULE:FREQ=YEARLY', 'SUMMARY:Anniversaire de Zoé']])), ['2027-02-13T23:00']);
  assert.equal(lire([['UID:d', 'DTSTART:20270201T100000Z', 'STATUS:CANCELLED', 'SUMMARY:x']]).length, 0); assert.equal(lire([['UID:e', 'DTSTART:20270201T100000Z', 'SUMMARY:x', 'BEGIN:VALARM', 'DESCRIPTION:bruit', 'END:VALARM']])[0].notes, ''); assert.throws(() => lireAgenda('<html>', 0, 1), /iCal/);
});
test('le genre d’un évènement', () => {
  for (const [t, s, g] of [['Examen Analyse', 'cours', 'examen'], ['Interro électronique', 'perso', 'examen'], ['Labo de physique', 'cours', 'labo'], ['Séance d’exercices méca', 'cours', 'exercices'], ['Analyse 2', 'cours', 'cours'], ['Resto', 'perso', 'autre'], ['Zoé', 'anniversaires', 'anniversaire'], ['Anniversaire Zoé', 'perso', 'anniversaire'], ['Collaboration', 'cours', 'cours'], ['Exposé', 'cours', 'cours']]) assert.equal(genre(t, s), g, t);
});

test('un horaire d’école en codes : les codes deviennent des noms', () => {
  const e = (titre, notes, lieu = 'A12;B07') => { const { genre, titre: t, lieu: l, notes: n } = enCodes({ titre, notes, lieu }) ?? {}; return [genre, t, l, n]; };
  assert.deepEqual(e('®-PH1L-L2-1BA-A', 'Act:Laboratoire d\'électronique\nGroupe:1BA-s2\nEns:XYZ'), ['labo', 'Laboratoire d\'électronique', 'A12, B07', '']); assert.deepEqual(e('CH1T-X1-1BA-A', 'Act:Chimie - Exercices\nRem:Apporter la blouse')[3], 'Apporter la blouse'); assert.equal(e('®-PH1T-T1-1BA-A>', 'Act:Electronique')[0], 'cours');
  assert.deepEqual(e('CH1T:Chimie 1', 'CH1T:Chimie 1[ECRIT]\\ \nEns:XYZ'), ['examen', 'Chimie 1', 'A12, B07', 'Écrit']); assert.equal(enCodes({ titre: 'Resto', notes: '', lieu: '' }), null);
});

class Refus extends Error {}
let t = T0; const lireJson = (f, d) => { try { return JSON.parse(fs.readFileSync(f, 'utf8')); } catch { return d; } }, nommer = s => s.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '');
const neuf = () => creerAccueil({ CONFIG: T, ELEVE: T, lireJson, nommer, Refus, maintenant: () => t, examens: () => [{ nom: 'Analyse', faits: 3, total: 12 }] });

test('un lien d’agenda : https public seulement, et il ne ressort jamais', async () => {
  const a = neuf(); for (const url of ['http://exemple.be/a.ics', 'https://127.0.0.1/a.ics', 'https://localhost/a', 'https://serveur.local/a', 'https://x:y@exemple.be/a', 'https://exemple.be:8443/a', 'file:///etc/passwd', 'rien']) await assert.rejects(a.ajouterAgenda({ nom: 'x', url, sorte: 'cours' }), Refus, url);
  const vrai = globalThis.fetch; let vus = []; globalThis.fetch = async u => { vus.push(u); return u.includes('renvoi') ? new Response('', { status: 302, headers: { location: 'https://127.0.0.1/interne' } }) : new Response(cal(['UID:1', 'DTSTART:20270129T083000Z', 'SUMMARY:Labo élec'])); };
  try {
    await assert.rejects(a.ajouterAgenda({ nom: 'x', url: 'https://exemple.be/renvoi', sorte: 'cours' })); assert.ok(!vus.some(u => u.includes('127.0.0.1')));
    await a.ajouterAgenda({ nom: 'École', url: 'webcal://exemple.be/JETON-SECRET.ics', sorte: 'cours' }); const d = await a.donnees(); assert.equal(d.evenements[0].genre, 'labo'); assert.ok(!JSON.stringify(d).includes('JETON-SECRET')); assert.ok(!(await a.pourClaude()).includes('JETON-SECRET'));
    t += 40 * 60e3; globalThis.fetch = async () => { throw new Error('panne'); }; const e = await neuf().donnees({ frais: true }); assert.equal(e.evenements.length, 1, 'en panne, on garde ce qu’on savait'); assert.ok(e.agendas[0].souci);
  } finally { globalThis.fetch = vrai; t = T0; }
});
test('ce que Claude lit de l’accueil', async () => assert.match(await neuf().pourClaude(), /Analyse : 3\/12/));
test('à faire : le plus récent gagne, élément par élément, et rien ne revient', () => {
  const a = neuf(), x = { id: 'x1', texte: 'Prépa labo', maj: T0 - 1000 }; a.todo.fusionner([x]); a.todo.fusionner([{ ...x, fait: true, maj: T0 }]); a.todo.fusionner([{ ...x, texte: 'vieux', maj: T0 - 500 }]); assert.equal(a.todo.tout()[0].fait, true); assert.equal(a.todo.tout()[0].texte, 'Prépa labo');
  a.todo.fusionner([{ ...x, efface: true, maj: T0 + 1 }]); a.todo.fusionner([{ ...x, maj: T0 }]); assert.equal(a.todo.vivants().length, 0); assert.equal(neuf().todo.tout().length, 1, 'gardé sur le disque, marqué'); a.todo.fusionner([{ id: '../x', texte: 'y', maj: T0 }]); assert.equal(a.todo.tout().length, 1); assert.throws(() => a.todo.fusionner('x'), Refus);
});
test('la couleur d’un cours est la même partout, la dernière choisie', async () => {
  const a = neuf(), x = { id: 'c-chimie', cours: 'Chimie', couleur: 'rose', maj: T0 }; a.couleurs.fusionner([x]); a.couleurs.fusionner([{ ...x, couleur: 'teal', maj: T0 - 5 }]);
  assert.deepEqual((await neuf().donnees()).couleurs, [x]); assert.equal(a.couleurs.fusionner([{ ...x, couleur: '<b>', maj: T0 + 5 }])[0].couleur, '');
});
test('ses goûts sont les mêmes partout, et le dernier choix gagne', async () => {
  const a = neuf(), x = { id: 'r-theme', valeur: 'dark', maj: T0 }; a.reglages.fusionner([x]); a.reglages.fusionner([{ ...x, valeur: 'light', maj: T0 - 5 }]);
  assert.deepEqual((await neuf().donnees()).reglages, [x]); const l = a.reglages.fusionner([{ id: 'r-signes', valeur: false, maj: T0 }, { id: 'r-cours-agenda', valeur: ['Chimie\t/Chimie', 3], maj: T0 }]);
  assert.equal(l.find(y => y.id === 'r-signes').valeur, false); assert.deepEqual(l.find(y => y.id === 'r-cours-agenda').valeur, ['Chimie\t/Chimie', '3']);
});
test('Claude ne touche ni un bloc épinglé, ni un bloc de l’élève', () => {
  const a = neuf(); assert.equal(a.blocs.tout().length, a.CATALOGUE.length); a.blocClaude({ id: 'matin', titre: 'Jeudi', texte: 'Labo demain' }); const b = () => a.blocs.tout().find(x => x.id === 'matin'); assert.equal(b().par, 'claude'); a.blocClaude({ id: 'matin', texte: 'Autre' }); assert.equal(b().texte, 'Autre'); assert.equal(b().titre, 'Jeudi');
  a.blocs.fusionner([{ ...b(), epingle: true, maj: T0 + 5000 }]); assert.throws(() => a.blocClaude({ id: 'matin', texte: 'Encore' }), /épinglé/); assert.throws(() => a.blocClaude({ id: 'matin', retirer: true }), /épinglé/);
  a.blocs.fusionner([{ id: 'moi', type: 'texte', texte: 'à moi', maj: T0 }]); assert.throws(() => a.blocClaude({ id: 'moi', texte: 'x' }), /élève/); assert.throws(() => a.blocClaude({ id: 'todo', texte: 'x' }), /tout seul/); assert.throws(() => a.blocClaude({ id: 'todo', retirer: true }), /propres/); a.blocClaude({ id: 'todo', rang: 3 }); assert.equal(a.blocs.tout().find(x => x.id === 'todo').rang, 3);
  for (const n of ['a1', 'a2', 'a3']) a.blocClaude({ id: n, texte: 'x' }); assert.throws(() => a.blocClaude({ id: 'a4', texte: 'x' }), /quatre/);
});
test('un roadbook remplacé garde le précédent', () => {
  const a = neuf(); assert.throws(() => a.roadbook({ cours: 'Élec', contenu: 'rien' }), Refus); a.roadbook({ cours: 'Élec', contenu: '# Élec\nun' }); a.roadbook({ cours: 'Élec', contenu: '# Élec\ndeux' }); assert.match(a.roadbook({ cours: 'elec' }), /deux/); assert.match(fs.readFileSync(path.join(T, 'roadbook', 'elec.avant'), 'utf8'), /un/); assert.equal(a.roadbook({}), '- Élec');
});

test('l’encre d’une case voyage avec elle, si elle est propre, et part avec elle', () => {
  const a = neuf(), c = (id, encre, x) => ({ id, texte: 'Case', maj: T0, note: { chemin: '/a', trait: id, lu: '', encre }, ...x }), de = id => a.todo.tout().find(x => x.id === id);
  a.todo.fusionner([c('e1', [[1, 2.4, 3, 4]]), c('e2', [[1, 'x']]), c('e3', [[1]]), c('e4', 'x')]); assert.deepEqual(de('e1').note.encre, [[1, 2, 3, 4]]); for (const i of ['e2', 'e3', 'e4']) assert.equal(de(i).note.encre, undefined);
  a.todo.fusionner([c('e1', [[1, 2]], { maj: T0 + 1, efface: true })]); assert.equal(de('e1').note.encre, undefined);
});
