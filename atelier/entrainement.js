// L'écriture de l'élève, gardée pour entraîner un modèle : des lignes dont on sait ce qu'elles disent, et toutes ses notes. Rien ne sort de ce serveur.
import fs from 'node:fs';
import path from 'node:path';

const ID = /^[\w-]{1,64}$/, GENRES = /^[a-z]{1,20}$/;
export function creerEntrainement({ ELEVE, Refus }) {
  const D = path.join(ELEVE, 'entrainement'), N = path.join(D, 'notes'), F = path.join(D, 'lignes.jsonl'); fs.mkdirSync(N, { recursive: true });
  const nombres = (l, max) => Array.isArray(l) && l.length <= max && l.every(Number.isFinite), trait = s => s && nombres(s.p, 40000) && s.p.length >= 2 && (s.f === undefined || nombres(s.f, 20000)) && (s.t === undefined || nombres(s.t, 20000));
  const connues = new Map(); // id → genre et source : une ligne renvoyée après une coupure ne compte qu'une fois
  if (fs.existsSync(F)) for (const l of fs.readFileSync(F, 'utf8').split('\n')) try { const e = JSON.parse(l); if (e.strokes) connues.set(e.id, [e.genre, e.source]); else if (e.retire) connues.delete(e.id); } catch { /* coupée pendant l'écriture */ }
  const bilan = () => { const genres = {}; for (const [g, s] of connues.values()) if (s === 'practice') genres[g] = (genres[g] ?? 0) + 1; return { lignes: connues.size, genres, notes: fs.readdirSync(N).filter(f => f.endsWith('.json')).length }; };
  return {
    bilan,
    /** Des lignes avec leur texte. Une ligne sans traits complète une ligne déjà là (ce qu'InkTeX en a lu) ou la retire. Une ligne illisible est écartée et comptée : refusée, elle bloquerait les autres sur l'appareil. */
    lignes({ lignes }) {
      if (!Array.isArray(lignes) || lignes.length > 500) throw new Refus('Lignes illisibles.'); const garde = []; let ecartees = 0;
      for (const e of lignes) {
        if (!ID.test(e?.id ?? '')) { ecartees++; continue; }
        if (e.strokes === undefined) { if (connues.has(e.id)) { garde.push(e); if (e.retire) connues.delete(e.id); } continue; }
        if (!Array.isArray(e.strokes) || !e.strokes.length || e.strokes.length > 2000 || !e.strokes.every(trait) || !GENRES.test(e.genre ?? '') || typeof (e.latex ?? e.text) !== 'string') { ecartees++; continue; }
        if (connues.has(e.id)) continue; garde.push(e); connues.set(e.id, [e.genre, e.source]);
      }
      if (garde.length) fs.appendFileSync(F, garde.map(e => JSON.stringify(e) + '\n').join('')); return { ...bilan(), ecartees };
    },
    /** Toute l'encre d'une note, dans sa dernière version. */
    note(n) {
      if (!ID.test(n?.id ?? '') || !Array.isArray(n.pages) || !n.pages.every(p => Array.isArray(p) && p.every(trait))) throw new Refus('Note illisible.');
      const f = path.join(N, n.id + '.json'); fs.writeFileSync(f + '.part', JSON.stringify(n)); fs.renameSync(f + '.part', f); return {};
    },
  };
}
