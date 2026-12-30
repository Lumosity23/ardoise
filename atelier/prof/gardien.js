// Claude Code refuse par prudence les longs scripts donnés à « ardoise joue », alors que « ardoise » est permis. Ce gardien (hook PreToolUse)
// accepte une commande faite seulement de « ardoise … », avec du texte entre apostrophes que le shell n'interprète pas. Pour le reste il se tait : les règles habituelles décident.
import { fileURLToPath } from 'node:url';

const MOT = /^(?:[\p{L}\p{N}_.,:=+@%\/-]+|'[^']*'|"[^"$`\\!]*")+/u, BLANC = /^[ \t]+/;
export function permis(commande) {
  let s = String(commande ?? '').trim(); if (!s) return false; const prendre = r => { const m = r.exec(s); if (m) s = s.slice(m[0].length); return m; };
  while (s) {
    if (!prendre(/^ardoise(?=[\s;&]|$)/)) return false; let fin = null;
    while (prendre(BLANC)) {
      if (prendre(/^2>&1(?=[\s;&]|$)/)) continue;
      const t = !fin && prendre(/^<<\s*'([A-Za-z_]\w*)'(?=\s|$|;|&)/); if (t) { fin = t[1]; continue; }
      if (!prendre(MOT)) break;
    }
    if (fin) { // le texte va de la ligne suivante à la première ligne égale à la marque
      if (!prendre(/^[ \t]*\n/)) return false; const l = s.split('\n'), i = l.indexOf(fin); if (i < 0) return false;
      s = l.slice(i + 1).join('\n').trimStart(); continue;
    }
    if (!s) return true; if (!prendre(/^\s*(?:&&|;|\n)\s*/)) return false;
  }
  return true;
}
if (process.argv[1] === fileURLToPath(import.meta.url)) {
  let s = ''; for await (const x of process.stdin) s += x;
  try { const q = JSON.parse(s); if (q.tool_name === 'Bash' && q.tool_input?.command && permis(q.tool_input.command)) console.log(JSON.stringify({ hookSpecificOutput: { hookEventName: 'PreToolUse', permissionDecision: 'allow', permissionDecisionReason: 'Seulement la commande ardoise.' } })); } catch { /* il se tait */ }
}
