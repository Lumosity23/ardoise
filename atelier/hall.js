// Le hall : des dossiers (nom, couleur), et dedans des dossiers, des Ardoises et des fichiers.
// Rien n'est déplacé sur le disque : hall.json dit seulement qui est rangé où. Rien ne se supprime
// ici, sauf un dossier, dont le contenu remonte d'un étage.
import fs from 'node:fs';
import path from 'node:path';
import { randomBytes } from 'node:crypto';

export const FICHIERS = { '.pdf': 'application/pdf', '.png': 'image/png', '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.webp': 'image/webp', '.gif': 'image/gif', '.txt': 'text/plain; charset=utf-8', '.md': 'text/plain; charset=utf-8' };
const COULEURS = new Set(['violet', 'vert', 'orange', 'bleu', 'rose', 'gris']);
const TROU = 15 * 60e3; // une pause plus longue sépare deux périodes de travail
class Refus extends Error {}
export { Refus };

export function creerHall({ SEANCES, nommer, lireJson, progres }) {
  const D = path.join(SEANCES, '.hall'), F = path.join(D, 'hall.json'); fs.mkdirSync(path.join(D, 'fichiers'), { recursive: true });
  const lire = () => ({ dossiers: [], places: {}, noms: {}, fichiers: [], ...lireJson(F, {}) });
  const garder = h => { const t = F + '.tmp'; fs.writeFileSync(t, JSON.stringify(h, null, 1)); fs.renameSync(t, F); };
  const seances = () => fs.readdirSync(SEANCES, { withFileTypes: true }).filter(d => d.isDirectory() && !d.name.startsWith('.')).map(d => d.name);
  const existe = id => typeof id === 'string' && nommer(id) === id && seances().includes(id);
  const propre = s => { const n = String(s ?? '').replace(/\s+/g, ' ').trim().slice(0, 80); if (!n) throw new Refus('Il faut un nom.'); return n; };

  /** Quand l'élève a travaillé, d'après son encre : [[début, fin], …]. Relu seulement si le journal a changé. */
  const cache = new Map();
  function periodes(id) {
    const f = path.join(SEANCES, id, 'journal.jsonl'); let m; try { m = fs.statSync(f).mtimeMs; } catch { return []; }
    if (cache.get(id)?.m === m) return cache.get(id).l;
    const l = [];
    for (const s of fs.readFileSync(f, 'utf8').split('\n')) { let e; try { e = JSON.parse(s); } catch { continue; } if (e.t === 'code' || e.t === 'coupe' || !e.h) continue; const d = l.at(-1); if (d && e.h - d[1] < TROU) d[1] = Math.max(d[1], e.h); else l.push([e.h, e.h]); }
    cache.set(id, { m, l }); return l;
  }
  function donnees(ici, parSeance) {
    const h = lire(), ok = new Set(h.dossiers.map(d => d.id)), dans = v => ok.has(v) ? v : null;
    const ardoises = seances().map(id => { const m = lireJson(path.join(SEANCES, id, 'etat.json'), {}), nom = m.nom ?? id, p = periodes(id); return { id, nom: h.noms[id] ?? nom, dans: dans(h.places[id]), fin: p.at(-1)?.[1] ?? null, temps: parSeance[nom] ?? 0, matiere: m.matiere ?? null, progres: progres(m.matiere), ici: id === ici }; });
    const travail = ardoises.flatMap(a => periodes(a.id).map(([debut, fin]) => ({ id: a.id, nom: a.nom, debut, fin }))).sort((a, b) => b.fin - a.fin).slice(0, 6);
    return { dossiers: h.dossiers.map(d => ({ ...d, dans: dans(d.dans) })), ardoises, fichiers: h.fichiers.map(f => ({ ...f, dans: dans(f.dans) })), travail };
  }
  const trouver = (h, id) => h.dossiers.find(d => d.id === id) ?? (() => { throw new Refus('Ce dossier n’existe plus.'); })();
  const cible = (h, id) => id == null ? null : trouver(h, id).id;
  const couleur = c => COULEURS.has(c) ? c : 'bleu';
  const ACTIONS = {
    dossier(h, q) { h.dossiers.push({ id: 'd' + randomBytes(5).toString('hex'), nom: propre(q.nom), couleur: couleur(q.couleur), dans: cible(h, q.dans) }); },
    couleur(h, q) { trouver(h, q.id).couleur = couleur(q.couleur); },
    renommer(h, q) {
      if (q.type === 'dossier') trouver(h, q.id).nom = propre(q.nom);
      else if (q.type === 'fichier') { const f = h.fichiers.find(f => f.id === q.id); if (!f) throw new Refus('Ce fichier n’existe plus.'); f.nom = propre(q.nom); }
      else { if (!existe(q.id)) throw new Refus('Cette Ardoise n’existe plus.'); h.noms[q.id] = propre(q.nom); } // le nom affiché seulement : le dossier sur le disque et le temps de travail gardent l'ancien
    },
    ranger(h, q) {
      const ou = cible(h, q.dans);
      if (q.type === 'ardoise') { if (!existe(q.id)) throw new Refus('Cette Ardoise n’existe plus.'); h.places[q.id] = ou; }
      else if (q.type === 'fichier') { const f = h.fichiers.find(f => f.id === q.id); if (!f) throw new Refus('Ce fichier n’existe plus.'); f.dans = ou; }
      else { const d = trouver(h, q.id); for (let x = ou, n = 0; x && n < 200; n++) { if (x === d.id) throw new Refus('Un dossier ne se range pas dans lui-même.'); x = h.dossiers.find(k => k.id === x)?.dans; } d.dans = ou; }
    },
    /** Le contenu remonte dans le dossier du dessus : rien n'est perdu. */
    defaire(h, q) {
      const d = trouver(h, q.id), haut = d.dans ?? null; h.dossiers = h.dossiers.filter(k => k !== d);
      for (const k of [...h.dossiers, ...h.fichiers]) if (k.dans === d.id) k.dans = haut;
      for (const k in h.places) if (h.places[k] === d.id) h.places[k] = haut;
    },
  };
  /** Le nom affiché d'une Ardoise et le cours où elle est rangée : le dossier du dessus de tous les autres. */
  function coursDe(id) {
    const h = lire(); let d = h.dossiers.find(k => k.id === h.places[id]); for (let n = 0; d?.dans && n < 200; n++) d = h.dossiers.find(k => k.id === d.dans) ?? { nom: d.nom };
    return { nom: h.noms[id] ?? lireJson(path.join(SEANCES, id, 'etat.json'), {}).nom ?? id, dossier: d?.nom ?? null };
  }
  return {
    coursDe,
    donnees, existe, toutes: seances, periodes,
    action(q) { const h = lire(); if (!Object.hasOwn(ACTIONS, q.quoi)) throw new Refus('Action inconnue.'); ACTIONS[q.quoi](h, q); garder(h); },
    placer(id, dans) { const h = lire(); h.places[id] = cible(h, dans); garder(h); },
    deposer(nom, dans, b) {
      const ext = path.extname(nom).toLowerCase(); if (!FICHIERS[ext]) throw new Refus('PDF, image ou texte seulement.');
      const h = lire(), id = 'f' + randomBytes(6).toString('hex') + ext, ou = cible(h, dans);
      fs.writeFileSync(path.join(D, 'fichiers', id), b); h.fichiers.push({ id, nom: propre(path.basename(nom, path.extname(nom))), ext: ext.slice(1), dans: ou, h: Date.now() }); garder(h);
    },
    fichier(id) { const f = lire().fichiers.find(f => f.id === id); return f && { chemin: path.join(D, 'fichiers', f.id), type: FICHIERS['.' + f.ext] }; },
  };
}
