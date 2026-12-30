// Les notes de l'app, gardées ici pour tous les appareils : les traits, leur journal, les réglages, et les PDF ou images importés.
// Le serveur garde les traits sans les comprendre. Tout tient dans un dossier : une base (notes.db) et les fichiers, nommés par leur empreinte.
import fs from 'node:fs';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { DatabaseSync } from 'node:sqlite';

const LOT = 2000, UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/, B64 = /^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/;
const SORTES = ['add', 'erase', 'restore'], entier = n => Number.isSafeInteger(n) && n >= 0;
/** L'app distingue 1000 de 1000.0, JavaScript non : un nombre à virgule repart écrit comme il est arrivé. */
const lireNombres = s => JSON.parse(s, (k, v, { source }) => typeof v === 'number' && Number.isInteger(v) && /[.eE]/.test(source) ? JSON.rawJSON(source) : v);
class Mauvais extends Error { constructor(code, m) { super(m); this.code = code; } }
const non = m => { throw new Mauvais(422, m); };
const uuid = x => { const s = String(x ?? '').toLowerCase(); return UUID.test(s) ? s : non('Identifiant illisible.'); };

export function creerNotes({ DOSSIER }) {
  const FICHIERS = path.join(DOSSIER, 'fichiers'); fs.mkdirSync(FICHIERS, { recursive: true, mode: 0o700 });
  const db = new DatabaseSync(path.join(DOSSIER, 'notes.db'));
  db.exec(`PRAGMA journal_mode = WAL; PRAGMA synchronous = FULL; PRAGMA busy_timeout = 5000;
    CREATE TABLE IF NOT EXISTS notes (id TEXT PRIMARY KEY, meta TEXT NOT NULL) STRICT;
    CREATE TABLE IF NOT EXISTS traits (id TEXT PRIMARY KEY, note TEXT NOT NULL REFERENCES notes(id), contenu BLOB NOT NULL) STRICT;
    CREATE TABLE IF NOT EXISTS ops (rang INTEGER PRIMARY KEY AUTOINCREMENT, id TEXT NOT NULL UNIQUE, note TEXT NOT NULL REFERENCES notes(id), appareil TEXT NOT NULL, ts INTEGER NOT NULL, sorte TEXT NOT NULL, trait TEXT NOT NULL, page TEXT) STRICT;
    CREATE INDEX IF NOT EXISTS ops_note ON ops (note, rang);
    CREATE TABLE IF NOT EXISTS fichiers (note TEXT NOT NULL REFERENCES notes(id), sha TEXT NOT NULL, PRIMARY KEY (note, sha)) STRICT;`);
  const q = Object.fromEntries(Object.entries({
    toutes: 'SELECT id, meta FROM notes ORDER BY rowid', note: 'SELECT meta FROM notes WHERE id = ?', creer: `INSERT INTO notes (id, meta) VALUES (?, '{}') ON CONFLICT DO NOTHING`, meta: 'UPDATE notes SET meta = ? WHERE id = ?',
    trait: 'INSERT INTO traits (id, note, contenu) VALUES (?, ?, ?) ON CONFLICT DO NOTHING', connu: 'SELECT 1 FROM traits WHERE id = ? AND note = ?', contenu: 'SELECT contenu FROM traits WHERE id = ?',
    op: 'INSERT INTO ops (id, note, appareil, ts, sorte, trait, page) VALUES (?, ?, ?, ?, ?, ?, ?) ON CONFLICT (id) DO NOTHING', suite: 'SELECT * FROM ops WHERE note = ? AND rang > ? ORDER BY rang LIMIT ?',
    fichier: 'INSERT INTO fichiers (note, sha) VALUES (?, ?) ON CONFLICT DO NOTHING', aLa: 'SELECT 1 FROM fichiers WHERE note = ? AND sha = ?',
  }).map(([n, s]) => [n, db.prepare(s)]));
  /** Tout le lot, ou rien. */
  const ensemble = f => { db.exec('BEGIN IMMEDIATE'); try { const r = f(); db.exec('COMMIT'); return r; } catch (e) { db.exec('ROLLBACK'); throw e; } };
  const metaDe = id => { const n = q.note.get(id); if (!n) throw new Mauvais(404, 'Note inconnue.'); return lireNombres(n.meta); };
  const ou = sha => path.join(FICHIERS, sha.slice(0, 2), sha);

  /** Réglage par réglage, le plus récent gagne ; à égalité, ce qui est déjà là reste. */
  function fusionner(ici, neuf) {
    const r = new Map(Object.entries(ici));
    for (const [k, f] of Object.entries(neuf)) { if (!f || typeof f !== 'object' || !('v' in f) || !entier(f.t)) non('Réglage illisible.'); if (!r.has(k) || f.t > r.get(k).t) r.set(k, { v: f.v, t: f.t }); }
    return Object.fromEntries(r);
  }
  /** Idempotent : renvoyer un lot ne crée rien. Un trait déjà gardé n'est jamais réécrit. */
  function recevoir(id, corps) {
    let c; try { c = lireNombres(corps.toString('utf8')); } catch { non('Lot illisible.'); }
    const { ops = [], strokes = [], meta = {} } = c ?? {}; if (!Array.isArray(ops) || !Array.isArray(strokes) || ops.length > LOT || strokes.length > LOT || !meta || typeof meta !== 'object') non('Lot illisible.');
    return ensemble(() => {
      q.creer.run(id); let traits = 0, faites = 0;
      for (const s of strokes) { if (typeof s?.payload !== 'string' || !B64.test(s.payload)) non('Contenu du trait : base64 invalide.'); traits += Number(q.trait.run(uuid(s.id), id, Buffer.from(s.payload, 'base64')).changes); }
      for (const o of ops) {
        const t = uuid(o?.stroke_id); if (!SORTES.includes(o.kind) || !entier(o.ts) || typeof o.device !== 'string' || o.device.length > 100) non('Opération illisible.');
        if (!q.connu.get(t, id)) non(`Trait inconnu dans cette note : ${t}.`); // sinon un autre appareil ne pourrait pas l'appliquer
        faites += Number(q.op.run(uuid(o.id), id, o.device, o.ts, o.kind, t, o.page_id == null ? null : uuid(o.page_id)).changes);
      }
      const m = fusionner(metaDe(id), meta); q.meta.run(JSON.stringify(m), id); return { created_ops: faites, created_strokes: traits, meta: m };
    });
  }
  function rendre(id, depuis, max) {
    const meta = metaDe(id), l = q.suite.all(id, depuis, max + 1), reste = l.length > max; if (reste) l.pop();
    const strokes = {}; for (const o of l) if (o.sorte !== 'erase') strokes[o.trait] ??= Buffer.from(q.contenu.get(o.trait).contenu).toString('base64');
    return { ops: l.map(o => ({ id: o.id, ts: o.ts, device: o.appareil, kind: o.sorte, stroke_id: o.trait, page_id: o.page, sync_seq: o.rang })), strokes, meta, cursor: l.at(-1)?.rang ?? depuis, has_more: reste };
  }
  function deposer(id, sha, corps) {
    if (createHash('sha256').update(corps).digest('hex') !== sha) non('L’empreinte ne correspond pas au contenu.'); const f = ou(sha);
    if (!fs.existsSync(f)) { fs.mkdirSync(path.dirname(f), { recursive: true, mode: 0o700 }); const h = fs.openSync(f + '.part', 'w', 0o600); try { fs.writeSync(h, corps); fs.fsyncSync(h); } finally { fs.closeSync(h); } fs.renameSync(f + '.part', f); }
    ensemble(() => { q.creer.run(id); q.fichier.run(id, sha); });
  }

  const dire = d => ({ code: 200, type: 'application/json', corps: Buffer.from(JSON.stringify(d)) });
  /** Une demande de l'app, ou du serveur lui-même : { code, type, corps }. */
  async function relayer(methode, route, corps = Buffer.alloc(0)) {
    const u = new URL(route, 'http://x'), [, , id, quoi, sha] = u.pathname.split('/');
    try {
      if (u.pathname !== '/notes' && (u.pathname.split('/')[1] !== 'notes' || !id)) throw new Mauvais(404, 'Introuvable');
      if (!id) return dire({ notes: q.toutes.all().map(n => ({ id: n.id, meta: lireNombres(n.meta) })) });
      const note = uuid(id);
      if (quoi === 'sync' && methode === 'POST') return dire(recevoir(note, corps));
      if (quoi === 'sync') return dire(rendre(note, +(u.searchParams.get('since') ?? 0), Math.min(LOT, Math.max(1, +(u.searchParams.get('limit') ?? 500)))));
      if (quoi !== 'assets' || !/^[0-9a-f]{64}$/.test(sha ?? '')) throw new Mauvais(404, 'Introuvable');
      if (methode === 'PUT') { deposer(note, sha, corps); return { code: 204, type: 'application/json', corps: '' }; }
      if (!q.aLa.get(note, sha) || !fs.existsSync(ou(sha))) throw new Mauvais(404, 'Fichier inconnu.');
      return { code: 200, type: 'application/octet-stream', corps: await fs.promises.readFile(ou(sha)) };
    } catch (e) { if (e instanceof Mauvais) return { code: e.code, type: 'application/json', corps: Buffer.from(JSON.stringify({ detail: e.message })) }; throw e; }
  }
  return { relayer, fermer: () => db.close() };
}
