// L'accueil : ce qui compte maintenant. Les agendas, les choses à faire, les blocs que l'élève ou Claude arrangent, et le roadbook de chaque cours.
import fs from 'node:fs';
import path from 'node:path';
import { randomBytes, randomUUID } from 'node:crypto';
import { lireAgenda, genre, enCodes, montre, versUtc, ZONE } from './agenda.js';

const JOUR = 864e5, SORTES = ['cours', 'perso', 'anniversaires'], ID = /^[\w-]{1,64}$/;
/** Les blocs qui savent se remplir tout seuls. Un bloc « texte » porte ce qu'on y écrit. */
const CATALOGUE = ['prochain', 'examens', 'preparer', 'todo', 'anniversaires', 'sessions', 'temps', 'roadbooks'];
const court = (s, n) => String(s ?? '').replace(/\r/g, '').trim().slice(0, n);

/** Des traits [x, y, x, y, …], ou null si ce n'en est pas. Les nombres sont bornés : ils viennent d'un appareil. */
function traitsPropres(l, max = 12000) {
  if (!Array.isArray(l) || !l.length || l.length > 600) return null; let n = 0;
  for (const t of l) { if (!Array.isArray(t) || t.length < 2 || t.length % 2 || (n += t.length) > max || !t.every(v => Number.isFinite(v) && Math.abs(v) < 1e6)) return null; }
  return l.map(t => t.map(Math.round));
}

export function creerAccueil({ CONFIG, ELEVE, lireJson, nommer, Refus, examens = () => [], maintenant = Date.now }) {
  const D = path.join(ELEVE, 'accueil'), R = path.join(ELEVE, 'roadbook'); for (const d of [D, R]) fs.mkdirSync(d, { recursive: true });
  const ecrire = (f, d, mode = 0o600) => { fs.writeFileSync(f + '.tmp', typeof d === 'string' ? d : JSON.stringify(d), { mode }); fs.renameSync(f + '.tmp', f); };

  // --- les agendas : leurs liens ouvrent tout l'agenda, ils ne ressortent jamais d'ici
  const FA = path.join(CONFIG, 'agendas.json'), FC = path.join(CONFIG, 'agendas-copie.json');
  let agendas = lireJson(FA, []), copies = lireJson(FC, {}), tour = null;
  function lien(u) {
    let l; try { l = new URL(String(u ?? '').trim().replace(/^webcals?:/i, 'https:')); } catch { throw new Refus('Ce n’est pas un lien.'); }
    if (l.protocol !== 'https:' || !l.hostname.includes('.') || /^[\d.]+$|^\[|\.(local|internal|lan)$/.test(l.hostname) || l.username || (l.port && l.port !== '443')) throw new Refus('Il faut un lien public en https (ou webcal).'); return l.href;
  }
  async function chercher(a) {
    let u = a.url; // une adresse à la fois : un renvoi ne doit pas mener à l'intérieur du serveur
    for (let i = 0; i < 5; i++) {
      const r = await fetch(u, { redirect: 'manual', headers: { accept: 'text/calendar, */*' }, signal: AbortSignal.timeout(20000) });
      if (r.status >= 300 && r.status < 400 && r.headers.get('location')) { u = lien(new URL(r.headers.get('location'), u).href); continue; }
      if (!r.ok) throw new Error(`L’agenda répond ${r.status}.`); const l = []; let n = 0; for await (const x of r.body) { if ((n += x.length) > 2e7) throw new Error('Cet agenda est trop gros.'); l.push(x); } return Buffer.concat(l).toString('utf8');
    }
    throw new Error('Ce lien tourne en rond.');
  }
  const lireTout = (a, ics) => lireAgenda(ics, maintenant() - 30 * JOUR, maintenant() + 200 * JOUR).slice(0, 4000).map(e => ({ ...enCodes(e) ?? { ...e, genre: genre(e.titre, a.sorte) }, id: a.id + ':' + e.id }));
  /** Relit les agendas de plus d'une demi-heure. Un agenda en panne garde ce qu'il disait. */
  const rafraichir = (force = false) => tour ??= (async () => {
    await Promise.all(agendas.filter(a => force || maintenant() - (copies[a.id]?.vu ?? 0) > 30 * 60e3).map(async a => {
      const c = copies[a.id] ?? {}; try { copies[a.id] = { vu: maintenant(), bon: maintenant(), l: lireTout(a, await chercher(a)) }; } catch (e) { copies[a.id] = { ...c, vu: maintenant(), souci: e.name === 'TimeoutError' ? 'Ne répond pas.' : e.message }; }
    }));
    ecrire(FC, copies);
  })().finally(() => { tour = null; });
  const montrer = a => ({ id: a.id, nom: a.nom, sorte: a.sorte, chez: new URL(a.url).hostname, bon: copies[a.id]?.bon ?? null, souci: copies[a.id]?.souci ?? null, nombre: copies[a.id]?.l?.length ?? 0 });
  async function ajouterAgenda({ nom, url, sorte }) {
    if (agendas.length >= 12) throw new Refus('Douze agendas, c’est le maximum.'); if (!SORTES.includes(sorte)) throw new Refus('Quelle sorte d’agenda ?');
    const a = { id: randomBytes(6).toString('hex'), nom: court(nom, 60) || 'Agenda', url: lien(url), sorte }; let l;
    try { l = lireTout(a, await chercher(a)); } catch (e) { throw new Refus(e instanceof Refus || /agenda|lien/i.test(e.message) ? e.message : 'Ce lien ne répond pas.'); }
    agendas.push(a); ecrire(FA, agendas); copies[a.id] = { vu: maintenant(), bon: maintenant(), l }; ecrire(FC, copies); return montrer(a);
  }
  function retirerAgenda({ id }) { agendas = agendas.filter(a => a.id !== id); delete copies[id]; ecrire(FA, agendas); ecrire(FC, copies); }
  const evenements = (jours = 120) => { const vus = new Set(), t = maintenant(); return [...agendas.flatMap(a => copies[a.id]?.l ?? []), ...prevues()].filter(e => e.fin > t - JOUR && e.debut < t + jours * JOUR).sort((a, b) => a.debut - b.debut).filter(e => { const k = e.debut + e.titre; if (vus.has(k)) return false; vus.add(k); return true; }); };

  // --- ce que plusieurs appareils changent : le plus récent gagne, élément par élément ; rien n'est détruit, seulement marqué
  function liste(f, propre) {
    const F = path.join(D, f); let l = lireJson(F, []);
    return {
      tout: () => l, vivants: () => l.filter(x => !x.efface),
      fusionner(recus) {
        let change = false; if (!Array.isArray(recus) || recus.length > 2000) throw new Refus('Liste illisible.');
        for (const brut of recus) { if (!ID.test(brut?.id ?? '') || !Number.isFinite(brut.maj)) continue; const n = { ...propre(brut), id: brut.id, maj: Math.min(brut.maj, maintenant() + 60e3), ...brut.efface && { efface: true } }, i = l.findIndex(x => x.id === n.id); if (i < 0) l.push(n); else if (n.maj > l[i].maj) l[i] = n; else continue; change = true; }
        if (change) { l = l.filter(x => !x.efface || maintenant() - x.maj < 90 * JOUR); ecrire(F, l); } return l;
      },
    };
  }
  const encreDe = l => { const encre = traitsPropres(l); return encre && { encre }; };
  const todo = liste('todo.json', x => ({ texte: court(x.texte, 300), fait: !!x.fait, etoile: !!x.etoile, pour: /^\d{4}-\d{2}-\d{2}$/.test(x.pour ?? '') ? x.pour : null, note: x.note && { chemin: court(x.note.chemin, 400), nid: court(x.note.nid, 64), trait: court(x.note.trait, 64), lu: court(x.note.lu ?? '', 300), ...!x.efface && encreDe(x.note.encre) }, par: x.par === 'claude' ? 'claude' : 'moi', cree: Number.isFinite(x.cree) ? x.cree : maintenant() }));
  const blocs = liste('blocs.json', x => ({ type: CATALOGUE.includes(x.type) ? x.type : 'texte', titre: court(x.titre, 80), texte: court(x.texte, 4000), rang: Number.isFinite(x.rang) ? x.rang : 100, large: !!x.large, epingle: !!x.epingle, cache: !!x.cache, par: x.par === 'claude' ? 'claude' : 'moi' }));
  // les séances que Claude pose dans la journée, à côté de l'agenda (qui, lui, ne se modifie pas d'ici)
  const plan = liste('plan.json', x => ({ titre: court(x.titre, 120), note: court(x.note, 400), debut: Number.isFinite(x.debut) ? x.debut : 0, fin: Number.isFinite(x.fin) ? x.fin : 0 }));
  const prevues = () => plan.vivants().map(x => ({ id: 'plan:' + x.id, titre: x.titre, lieu: '', notes: x.note, debut: x.debut, fin: x.fin, jour: false, genre: 'revision' }));
  // la couleur choisie pour un cours : la même sur tous ses appareils (le dessin de la couverture, lui, est une note de l'app)
  const couleurs = liste('couleurs.json', x => ({ cours: court(x.cours, 200), couleur: /^[a-z]{1,20}$/.test(x.couleur ?? '') ? x.couleur : '' }));
  // ses goûts (thème, calculatrice…) : { id: 'r-theme', valeur: 'dark' }. L'app sait ce qu'ils veulent dire.
  const reglages = liste('reglages.json', x => ({ valeur: typeof x.valeur === 'boolean' ? x.valeur : Array.isArray(x.valeur) ? x.valeur.slice(0, 500).map(v => court(v, 400)) : court(x.valeur ?? '', 400) }));
  if (!blocs.tout().length) blocs.fusionner(CATALOGUE.map((type, i) => ({ id: type, type, titre: '', texte: '', rang: (i + 1) * 10, maj: 1 })));

  // --- le roadbook d'un cours : où il en est, ce qui vient, ce qui est prêt
  const fR = cours => path.join(R, nommer(cours) + '.md');
  const roadbooks = () => fs.readdirSync(R).filter(f => f.endsWith('.md')).map(f => { const s = fs.readFileSync(path.join(R, f), 'utf8'); return { id: f.slice(0, -3), cours: /^#\s+(.+)$/m.exec(s)?.[1].trim() ?? f.slice(0, -3), texte: s.slice(0, 20000), maj: fs.statSync(path.join(R, f)).mtimeMs }; });

  /** Où il en est pour un examen, si son programme porte à peu près le même nom. */
  const progres = titre => { const t = nommer(titre), p = examens().filter(x => x.total && (t.includes(nommer(x.nom)) || nommer(x.nom).includes(t))).sort((a, b) => b.nom.length - a.nom.length)[0]; return p ? { faits: p.faits, total: p.total } : null; };

  // --- la préparation du matin par Claude
  const FM = path.join(D, 'matin.json'); let matin = { actif: false, heure: 6, dernier: null, ...lireJson(FM, {}) };
  const regler = ({ actif, heure }) => { matin = { ...matin, actif: !!actif, heure: Number.isInteger(heure) && heure >= 0 && heure < 24 ? heure : matin.heure }; ecrire(FM, matin); };
  const prepare = () => { matin.dernier = maintenant(); ecrire(FM, matin); };

  // --- sa journée : les cours, ce qui est prévu, et les trous
  const heure = t => new Date(montre(t, ZONE)).toISOString().slice(11, 16).replace(/^0/, '').replace(':', ' h ').replace(' 00', ''), jourDe = t => new Date(montre(t, ZONE)).toISOString().slice(0, 10), a = (jour, h, m = 0) => versUtc(Date.parse(jour + 'T00:00:00Z') + (h * 60 + m) * 60e3, ZONE);
  function lireJour(s) {
    const m = String(s ?? '').trim() && nommer(String(s)); if (!m || m === 'aujourd-hui') return jourDe(maintenant()); if (m === 'demain') return jourDe(a(jourDe(maintenant()), 36)); if (m === 'apres-demain') return jourDe(a(jourDe(maintenant()), 60));
    if (/^\d{4}-\d{2}-\d{2}$/.test(m) && !Number.isNaN(Date.parse(m))) return m; throw new Refus(`Quel jour ? « ${s} » : écris demain ou 2027-01-28 pour la voir, ou donne --de et --a pour poser une séance.`);
  }
  function lireHeure(jour, s, quoi) { const m = /^(\d{1,2})\s*(?:h|:)?\s*(\d{2})?$/.exec(String(s ?? '').trim()); if (!m || +m[1] > 23 || +(m[2] ?? 0) > 59) throw new Refus(`À quelle heure ? ${quoi} 14:30`); return a(jour, +m[1], +(m[2] ?? 0)); }
  const duJour = jour => evenements(400).filter(e => e.debut < a(jour, 24) && e.fin > a(jour, 0));
  function direJour(jour) {
    const l = duJour(jour), pleins = l.filter(e => !e.jour && e.genre !== 'anniversaire'), trous = []; let t = Math.max(a(jour, 8), jour === jourDe(maintenant()) ? maintenant() : 0);
    for (const e of [...pleins, { debut: a(jour, 22), fin: a(jour, 22) }]) { if (e.debut - t >= 30 * 60e3) trous.push(`${heure(t)} à ${heure(e.debut)}`); t = Math.max(t, e.fin); }
    return [`${new Date(a(jour, 12)).toLocaleDateString('fr-BE', { timeZone: ZONE, weekday: 'long', day: 'numeric', month: 'long' })} (${jour})${jour === jourDe(maintenant()) ? `, il est ${heure(maintenant())}` : ''}`,
      ...l.map(e => `  ${e.jour ? 'toute la journée' : `${heure(e.debut)} à ${heure(e.fin)}`}  ${e.titre}${e.lieu ? ` (${e.lieu})` : ''}${e.genre === 'revision' ? `  [prévu par toi : ${e.id.slice(5)}]` : e.genre === 'autre' ? '' : `  [${e.genre}]`}${e.genre === 'revision' && e.notes ? `\n      ${e.notes}` : ''}`), ...l.length ? [] : ['  (rien de prévu)'], `Libre, de 8 h à 22 h : ${trous.join(', ') || 'rien'}`].join('\n');
  }
  /** Les séances du jour et du lendemain, pour le panneau du tableau. */
  const proches = () => evenements(2).filter(e => e.genre !== 'anniversaire').map(({ id, titre, lieu, notes, debut, fin, jour, genre }) => ({ id, titre, lieu, notes: genre === 'revision' ? notes : '', debut, fin, jour, genre }));
  /** Claude pose, déplace ou retire ses séances. Il ne touche ni aux cours, ni au passé. */
  function jourClaude({ quoi, de, a: jusque, le, note, titre, retirer }) {
    const id = String(quoi ?? '').trim(), x = plan.vivants().find(y => y.id === id);
    if (!retirer && !x && !de && !jusque) { const jour = lireJour(le ?? id); return direJour(jour); }
    if (retirer) { if (!x) throw new Refus(`Pas de séance « ${id} » posée par toi. Vois : ardoise jour`); if (x.fin < maintenant()) throw new Refus('Elle est passée : elle reste.'); plan.fusionner([{ ...x, efface: true, maj: Math.max(maintenant(), x.maj + 1) }]); return `Retirée.\n${direJour(jourDe(x.debut))}`; }
    if (x && x.fin < maintenant()) throw new Refus('Elle est passée : elle reste.');
    const jour = le ? lireJour(le) : x ? jourDe(x.debut) : jourDe(maintenant()), deX = t => new Date(montre(t, ZONE)).toISOString().slice(11, 16);
    const debut = lireHeure(jour, de ?? (x && deX(x.debut)), '--de'), fin = jusque ? lireHeure(jour, jusque, '--a') : x ? debut + x.fin - x.debut : lireHeure(jour, undefined, '--a'), nom = court(titre ?? x?.titre ?? id, 120);
    if (!nom) throw new Refus('Donne un titre : ardoise jour "Chimie : isomères" --de 14:00 --a 15:30'); if (fin - debut < 10 * 60e3 || fin - debut > 5 * 36e5) throw new Refus('Entre 10 minutes et 5 heures.'); if (debut > maintenant() + 366 * 864e5) throw new Refus('Trop loin : un an au plus.'); if (debut < maintenant() - 10 * 60e3) throw new Refus(`Cette heure est passée (il est ${heure(maintenant())}).`);
    const autres = duJour(jour).filter(e => e.id !== 'plan:' + x?.id), gene = autres.find(e => !e.jour && e.genre !== 'anniversaire' && e.debut < fin && e.fin > debut); if (gene) throw new Refus(`Déjà pris : ${heure(gene.debut)} à ${heure(gene.fin)}, ${gene.titre}.\n${direJour(jour)}`);
    if (!x && autres.filter(e => e.genre === 'revision').length >= 8) throw new Refus('Déjà huit séances ce jour-là : garde de l’air.');
    plan.fusionner([{ id: x?.id ?? randomBytes(3).toString('hex'), titre: nom, note: note ?? x?.note ?? '', debut, fin, maj: Math.max(maintenant(), (x?.maj ?? 0) + 1) }]); return `${x ? 'Changée' : 'Posée'}.\n${direJour(jour)}`;
  }

  const quand = e => new Date(e.debut).toLocaleString('fr-BE', { timeZone: 'Europe/Brussels', weekday: 'short', day: 'numeric', month: 'short', ...e.jour ? {} : { hour: '2-digit', minute: '2-digit' } });
  return {
    CATALOGUE, rafraichir, ajouterAgenda, retirerAgenda, regler, prepare, todo, blocs, plan, couleurs, reglages, evenements, proches, jourClaude, matin: () => matin, agendas: () => agendas.map(montrer),
    async donnees({ frais } = {}) { const attente = rafraichir(!!frais).catch(() => {}); if (frais || agendas.some(a => !copies[a.id])) await attente; return { maintenant: maintenant(), agendas: agendas.map(montrer), evenements: evenements().map(e => e.genre === 'examen' ? { ...e, progres: progres(e.titre) } : e), todo: todo.tout(), blocs: blocs.tout(), couleurs: couleurs.tout(), reglages: reglages.tout(), roadbooks: roadbooks(), examens: examens(), matin }; },
    /** Ce que Claude lit. */
    async pourClaude() {
      await rafraichir().catch(() => {}); const l = [`Nous sommes ${quand({ debut: maintenant() })}.`, '', 'Agenda (3 semaines, et les examens plus loin) :', ...evenements(120).filter(e => e.genre === 'examen' || e.debut < maintenant() + 21 * JOUR).slice(0, 90).map(e => `  ${quand(e)} — ${e.titre}${e.lieu ? ` (${e.lieu})` : ''}${e.genre === 'autre' ? '' : e.genre === 'revision' ? ` [prévu par toi : ${e.id.slice(5)}]` : ` [${e.genre}]`}`)];
      l.push('', 'À faire :', ...todo.vivants().filter(x => !x.fait).map(x => `  ${x.id}  ${x.etoile ? '★ ' : ''}${x.texte}${x.pour ? ` (pour le ${x.pour})` : ''}${x.par === 'claude' ? ' [ajouté par toi]' : ''}`));
      l.push('', 'Blocs de l’accueil, dans l’ordre :', ...blocs.vivants().sort((a, b) => a.rang - b.rang).map(b => `  ${b.id} — ${b.type}${b.titre ? ` « ${b.titre} »` : ''}, rang ${b.rang}${b.epingle ? ', ÉPINGLÉ (ne pas toucher)' : ''}${b.cache ? ', caché' : ''}${b.type === 'texte' ? `, écrit par ${b.par === 'claude' ? 'toi' : 'l’élève'} : ${b.texte.replace(/\n/g, ' / ').slice(0, 200)}` : ''}`));
      l.push('', 'Programmes d’examen :', ...examens().map(e => `  ${e.nom} : ${e.faits}/${e.total} maîtrisés`), '', `Roadbooks : ${roadbooks().map(r => `${r.cours} (du ${new Date(r.maj).toLocaleDateString('fr-BE')})`).join(', ') || 'aucun'}`);
      return l.join('\n');
    },
    blocClaude({ id, titre, texte, rang, retirer }) {
      id = nommer(String(id ?? '')); const b = blocs.tout().find(x => x.id === id && !x.efface); if (b?.epingle) throw new Refus(`« ${id} » est épinglé par l’élève : n’y touche pas.`);
      if (b && b.par !== 'claude' && b.type === 'texte') throw new Refus('Ce bloc est écrit par l’élève : n’y touche pas.');
      if (retirer) { if (!b) throw new Refus(`Pas de bloc « ${id} ».`); if (b.par !== 'claude') throw new Refus('Tu ne retires que tes propres blocs.'); blocs.fusionner([{ ...b, efface: true, maj: maintenant() }]); return `Bloc « ${id} » retiré.`; }
      if (b && b.type !== 'texte' && (texte || titre)) throw new Refus(`« ${id} » se remplit tout seul. Tu peux seulement le déplacer (--rang).`); if (!b && !court(texte, 1)) throw new Refus('Ce bloc serait vide.');
      if (!b && blocs.vivants().filter(x => x.par === 'claude').length >= 4) throw new Refus('Tu as déjà quatre blocs : retires-en un, l’accueil doit rester court.');
      blocs.fusionner([{ ...b ?? { id, type: 'texte', par: 'claude', rang: 15 }, ...titre && { titre }, ...texte && { texte }, ...Number.isFinite(rang) && { rang }, maj: Math.max(maintenant(), (b?.maj ?? 0) + 1) }]); return `Bloc « ${id} » ${b ? 'mis à jour' : 'ajouté'}.`;
    },
    todoClaude({ texte, pour, etoile }) { if (!court(texte, 1)) throw new Refus('Quoi faire ?'); const t = court(texte, 300); if (todo.vivants().some(x => x.texte.toLowerCase() === t.toLowerCase())) return 'Déjà dans la liste.'; todo.fusionner([{ id: randomUUID(), texte: t, pour, etoile, par: 'claude', cree: maintenant(), maj: maintenant() }]); return 'Ajouté.'; },
    roadbook({ cours, contenu }) {
      if (!cours) return roadbooks().map(r => `- ${r.cours}`).join('\n') || 'Aucun roadbook. Écris-en un : ardoise roadbook "Cours" --depuis fichier.md'; const f = fR(cours);
      if (contenu === undefined) return fs.existsSync(f) ? fs.readFileSync(f, 'utf8') : `Pas encore de roadbook pour « ${cours} ».`;
      if (court(contenu, 20001).length > 20000) throw new Refus('Trop long : un roadbook se lit en une minute.'); if (!/^#\s+\S/m.test(contenu)) throw new Refus('La première ligne doit être « # Nom du cours ».');
      if (fs.existsSync(f)) fs.copyFileSync(f, f.replace(/\.md$/, '.avant')); ecrire(f, contenu); return `Roadbook de « ${cours} » écrit.`;
    },
  };
}
