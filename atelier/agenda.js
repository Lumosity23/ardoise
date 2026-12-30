// Lire un agenda iCal (horaire de l'école, Google) : seulement ce qu'il faut pour savoir ce qui arrive, dans l'heure d'ici.
export const ZONE = process.env.ARDOISE_ZONE || 'Europe/Brussels', JOUR = 864e5;
const formats = new Map();
const format = z => { if (!formats.has(z)) { let f; try { f = new Intl.DateTimeFormat('en-GB', { timeZone: z, hourCycle: 'h23', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', second: '2-digit' }); } catch { f = format(ZONE); } formats.set(z, f); } return formats.get(z); };
/** L'heure lue sur une montre à cet endroit, écrite comme si c'était UTC. */
export const montre = (t, z) => { const p = Object.fromEntries(format(z).formatToParts(t).map(x => [x.type, +x.value])); return Date.UTC(p.year, p.month - 1, p.day, p.hour, p.minute, p.second); };
export const versUtc = (mur, z) => { let t = mur - (montre(mur, z) - mur); return mur - (montre(t, z) - t); };

const deplier = s => s.replace(/\r?\n[ \t]/g, '').split(/\r?\n/);
const texte = s => s.replace(/\\n/gi, '\n').replace(/\\([,;\\])/g, '$1').trim();
/** { mur, jour, z } : l'heure de montre, « toute la journée » ou non, et le fuseau. */
function date(v, params) {
  const m = /^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})?(Z)?)?$/.exec(v.trim()); if (!m) return null;
  return { mur: Date.UTC(+m[1], m[2] - 1, +m[3], +(m[4] ?? 0), +(m[5] ?? 0), +(m[6] ?? 0)), jour: !m[4], z: m[7] ? 'UTC' : /TZID="?([^":;]+)/.exec(params)?.[1] ?? ZONE };
}
const duree = v => { const m = /^([+-])?P(?:(\d+)W)?(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$/.exec(v); return m ? ((+(m[2] ?? 0) * 7 + +(m[3] ?? 0)) * 86400 + +(m[4] ?? 0) * 3600 + +(m[5] ?? 0) * 60 + +(m[6] ?? 0)) * 1000 : 0; };
const JOURS = ['SU', 'MO', 'TU', 'WE', 'TH', 'FR', 'SA'];

/** Les heures de montre où une répétition tombe, dans l'ordre, jusqu'à [fin]. */
function* repeter(regle, d, fin) {
  const r = Object.fromEntries(regle.split(';').map(x => x.split('='))), pas = Math.max(1, +(r.INTERVAL ?? 1) || 1), max = r.COUNT ? +r.COUNT : Infinity;
  let limite = fin; if (r.UNTIL) { const u = date(r.UNTIL, ''); if (u) limite = Math.min(fin, u.jour ? u.mur + JOUR - 1 : u.z === 'UTC' ? montre(u.mur, d.z) : u.mur); }
  const j0 = new Date(d.mur), heure = d.mur % JOUR, jours = r.BYDAY?.split(',').map(x => { const m = /^([+-]?\d+)?([A-Z]{2})$/.exec(x); return m && { n: +(m[1] ?? 0), j: JOURS.indexOf(m[2]) }; }).filter(Boolean), dates = r.BYMONTHDAY?.split(',').map(Number), mois = r.BYMONTH?.split(',').map(Number);
  /** Les jours d'un mois qui conviennent. */
  const duMois = (a, m) => {
    const n = new Date(Date.UTC(a, m + 1, 0)).getUTCDate(), l = [];
    for (let j = 1; j <= n; j++) {
      const s = new Date(Date.UTC(a, m, j)).getUTCDay();
      if (dates ? dates.some(x => (x > 0 ? x : n + 1 + x) === j) && (!jours || jours.some(x => x.j === s)) : jours ? jours.some(x => x.j === s && (!x.n || (x.n > 0 ? Math.ceil(j / 7) === x.n : Math.ceil((n - j + 1) / 7) === -x.n))) : j === j0.getUTCDate()) l.push(Date.UTC(a, m, j) + heure);
    }
    const pos = r.BYSETPOS?.split(',').map(Number); return pos ? l.filter((_, i) => pos.includes(i + 1) || pos.includes(i - l.length)) : l;
  };
  let n = 0;
  for (let k = 0; k < 20000; k++) {
    let l;
    if (r.FREQ === 'DAILY') { const t = d.mur + k * pas * JOUR, s = new Date(t); l = (!jours || jours.some(x => x.j === s.getUTCDay())) && (!mois || mois.includes(s.getUTCMonth() + 1)) ? [t] : []; if (t > limite) return; }
    else if (r.FREQ === 'WEEKLY') { const lundi = d.mur - ((j0.getUTCDay() + 6) % 7) * JOUR + k * pas * 7 * JOUR; l = (jours ?? [{ j: j0.getUTCDay() }]).map(x => lundi + ((x.j + 6) % 7) * JOUR).sort((a, b) => a - b); if (lundi > limite) return; }
    else if (r.FREQ === 'MONTHLY') { const m = j0.getUTCMonth() + k * pas; l = duMois(j0.getUTCFullYear() + Math.floor(m / 12), m % 12); if (Date.UTC(j0.getUTCFullYear(), m, 1) > limite) return; }
    else if (r.FREQ === 'YEARLY') { const a = j0.getUTCFullYear() + k * pas; l = (mois ?? [j0.getUTCMonth() + 1]).flatMap(m => duMois(a, m - 1)); if (Date.UTC(a, 0, 1) > limite) return; }
    else return void (yield d.mur);
    for (const t of l) { if (t < d.mur) continue; if (t > limite || ++n > max) return; yield t; }
  }
}

/** Les évènements d'un agenda entre deux instants, répétitions comprises. */
export function lireAgenda(ics, debut, fin) {
  if (!/BEGIN:VCALENDAR/.test(ics)) throw new Error('Ce lien ne donne pas un agenda iCal.');
  const evs = []; let e = null, dedans = 0;
  for (const l of deplier(ics)) {
    if (l === 'BEGIN:VEVENT') { e = { exdates: [] }; dedans = 0; continue; } if (!e) continue;
    if (l === 'END:VEVENT') { if (e.debut) evs.push(e); e = null; continue; }
    if (l.startsWith('BEGIN:')) { dedans++; continue; } if (l.startsWith('END:')) { dedans--; continue; } if (dedans) continue; // une alarme a aussi une description
    const m = /^([A-Z-]+)((?:;(?:"[^"]*"|[^":])*)?):(.*)$/s.exec(l); if (!m) continue; const [, nom, params, v] = m;
    if (nom === 'DTSTART') e.debut = date(v, params); else if (nom === 'DTEND') e.fin = date(v, params); else if (nom === 'DURATION') e.duree = duree(v);
    else if (nom === 'SUMMARY') e.titre = texte(v); else if (nom === 'LOCATION') e.lieu = texte(v); else if (nom === 'DESCRIPTION') e.notes = texte(v).slice(0, 600);
    else if (nom === 'UID') e.uid = v; else if (nom === 'RRULE') e.regle = v; else if (nom === 'STATUS') e.annule = v === 'CANCELLED'; else if (nom === 'RECURRENCE-ID') e.remplace = date(v, params);
    else if (nom === 'EXDATE') e.exdates.push(...v.split(',').map(x => date(x, params)).filter(Boolean));
  }
  const instant = (d, mur = d.mur) => d.jour ? versUtc(mur, ZONE) : versUtc(mur, d.z), l = [];
  const deplaces = new Set(evs.filter(x => x.remplace).map(x => x.uid + '@' + instant(x.remplace)));
  for (const x of evs) {
    if (x.annule) continue; const long = x.duree ?? (x.fin ? instant(x.fin) - instant(x.debut) : x.debut.jour ? JOUR : 0), sauf = new Set(x.exdates.map(d => instant(d)));
    for (const mur of x.regle && !x.remplace ? repeter(x.regle, x.debut, montre(fin, x.debut.jour ? ZONE : x.debut.z)) : [x.debut.mur]) {
      const t = instant(x.debut, mur); if (t >= fin || t + long <= debut || sauf.has(t) || (!x.remplace && deplaces.has(x.uid + '@' + t))) continue;
      l.push({ id: `${x.uid ?? x.titre}@${t}`, titre: x.titre || 'Sans titre', lieu: x.lieu ?? '', notes: x.notes ?? '', debut: t, fin: t + long, jour: x.debut.jour });
    }
  }
  return l.sort((a, b) => a.debut - b.debut);
}

/** Certains horaires d'école parlent en codes : « ®-PH1L-L2-1BA-A » (T théorie, X exercices, L labo), le vrai nom est dans la description. */
export function enCodes(e) {
  const c = /^(?:®-)?([A-Z]{2}\d[A-Z])-([TXL])\d*-/.exec(e.titre), x = /^([A-Z]{2}\d[A-Z]):(.+)$/.exec(e.titre), lieu = e.lieu.replace(/\s*;\s*/g, ', ');
  if (c) return { ...e, lieu, code: c[1], titre: /^Act:(.+)$/m.exec(e.notes)?.[1].trim() ?? e.titre, notes: /^Rem:(.+)$/m.exec(e.notes)?.[1].trim() ?? '', genre: { T: 'cours', X: 'exercices', L: 'labo' }[c[2]] };
  if (x && /\[(ECRIT|ORAL)\]/.test(e.notes)) return { ...e, lieu, code: x[1], titre: x[2].trim(), notes: /\[ORAL\]/.test(e.notes) ? 'Oral' : 'Écrit', genre: 'examen' };
  return null;
}

/** Ce qu'est un évènement, d'après son titre. Des règles simples : un rappel d'examen ne dépend pas d'une IA. */
export function genre(titre, sorte) {
  const t = titre.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase(), a = r => r.test(t);
  if (sorte === 'anniversaires' || a(/\banniv|\bbirthday|\bbday\b/)) return 'anniversaire';
  if (a(/\b(examens?|exam|interros?|interrogations?|partiels?|tests?|evaluations?|controle ecrit|defense|jury)\b/)) return 'examen';
  if (a(/\b(labos?|laboratoires?|lab|tp|travaux pratiques|manips?)\b/)) return 'labo';
  if (a(/\b(exercices?|exos?|td|travaux diriges|remediation)\b/)) return 'exercices';
  return sorte === 'cours' ? 'cours' : 'autre';
}
