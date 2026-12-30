// Ligne d'état de Claude Code : reçoit l'état de la session, garde de quoi montrer le contexte utilisé dans l'app.
import fs from 'node:fs';
import path from 'node:path';
let s = ''; for await (const x of process.stdin) s += x;
try {
  const e = JSON.parse(s), c = e.context_window ?? {}, d = path.join(process.env.HOME, '.cache', 'prof'), id = String(e.session_id ?? '');
  if (/^[0-9a-f-]{36}$/.test(id) && c.context_window_size) { fs.mkdirSync(d, { recursive: true }); fs.writeFileSync(path.join(d, id + '.json'), JSON.stringify({ taille: c.context_window_size, modele: e.model?.display_name ?? '' })); }
} catch { /* une ligne d'état ne doit jamais gêner la session */ }
