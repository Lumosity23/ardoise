// Les exercices d'un énoncé, et ceux que le prof demande. Rien n'est deviné : un numéro vient du PDF, ou il n'est pas repris.
import { execFile } from 'node:child_process';

const plat = s => String(s ?? '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
/** Le texte d'un PDF, page par page. Un PDF scanné rend des pages vides. */
export const textePdf = fichier => new Promise(ok => execFile('pdftotext', ['-layout', fichier, '-'], { timeout: 30000, maxBuffer: 2e7 }, (e, out) => ok(e ? [] : String(out).split('\f').slice(0, -1))));

/** « Exercice 8.2 : Paradoxe des jumeaux. » → { numero, titre, page }. */
export function listeExercices(pages) {
  const l = new Map(); pages.forEach((t, i) => { for (const [, n, suite] of t.matchAll(/^[ \t]*(?:Exercices?|Exo|Ex\.|Probl[èe]me|Question)[ \t]+(\d{1,2}(?:\.\d{1,2})*)(?!\d)[ \t]*(?:[:.)–-][ \t]*(.*)|(?=\n|$))/gmi)) if (!l.has(n)) l.set(n, { numero: n, titre: (suite ?? '').replace(/\s+/g, ' ').replace(/[ .:]+$/, '').slice(0, 90), page: i + 1 }); }); return [...l.values()];
}

/** Ceux que l'annonce demande : [{ numero, quand }], et les numéros du même énoncé qu'elle cite mais que le PDF n'a pas. */
export function demandes(annonce, exercices) {
  const connus = new Map(exercices.map((x, i) => [x.numero, i])), entiers = exercices.length > 0 && exercices.every(x => /^\d+$/.test(x.numero)), tetes = new Set(exercices.map(x => x.numero.split('.')[0])), l = new Map(), absents = new Set(); let quand = 'seance';
  for (const ligne of String(annonce ?? '').split('\n')) {
    const p = plat(ligne); if (/\bprepa|\bavant (la|le|de)\b|\ba domicile\b|\bchez vous\b/.test(p)) quand = 'prepa'; else if (/\ben (seance|classe)\b|\bpendant\b/.test(p)) quand = 'seance'; else if (/\bseance|\bexercice/.test(p)) quand = 'seance';
    if (entiers && !/\b(exercices?|exos?|ex\.?)\b/.test(p)) continue; const motif = entiers ? /(?<![\d.,h/])(\d{1,2})(?!\d|\.\d|[h/]|\s*(?:h\b|min\b|janv|fev|mars|avr|mai|juin|sept|oct|nov|dec))/g : /(?<![\d.])(\d{1,2}(?:\.\d{1,2})+)(?![\d]|\.\d)/g;
    const vus = [...p.matchAll(motif)]; vus.forEach((m, i) => {
      const suite = i && /^\s*(a|-|–|jusqu'?a)\s*$/.test(p.slice(vus[i - 1].index + vus[i - 1][1].length, m.index)), de = suite ? connus.get(vus[i - 1][1]) : undefined, a = connus.get(m[1]); // « 7.1 à 7.6 »
      if (a === undefined) { if (!entiers && tetes.has(m[1].split('.')[0])) absents.add(m[1]); return; } for (let k = de !== undefined && de < a ? de + 1 : a; k <= a; k++) if (!l.has(exercices[k].numero)) l.set(exercices[k].numero, quand);
    });
  }
  return { liste: [...l].map(([numero, quand]) => ({ numero, quand })), absents: [...absents] };
}
