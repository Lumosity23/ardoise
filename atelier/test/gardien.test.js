// Le gardien n'accepte que la commande « ardoise », jamais autre chose glissé à côté.
import test from 'node:test';
import assert from 'node:assert/strict';
import { permis } from '../prof/gardien.js';

test('la commande ardoise seule passe', () => {
  for (const c of ['ardoise etat', 'ardoise coche 9 --vu; ardoise eleve note "Chimie" "Confond C=O : corrigé"', "ardoise joue <<'JS'\nt.ecrire(L`$x$ ${a} && rm -rf /`);\nconst f = (a) => { return a | 1; };\nJS", "ardoise joue --coupe <<'JS'\nt.a();\nJS\nardoise outils molecule", "ardoise roadbook 'Chimie' --depuis - <<'FIN'\n# C’est `ici` $(non)\nFIN\n", 'ardoise voir 1,-2,30,40 2>&1', "ardoise joue <<'A' && ardoise etat\nx\nA".replace(' && ardoise etat', '')]) assert.equal(permis(c), true, c);
});
test('tout le reste est laissé aux règles', () => {
  for (const c of ['', 'rm -rf /', 'ardoise etat; rm -rf /', 'ardoise etat && cat ~/.claude.json', 'ardoise etat | sh', 'ardoise dis "$(cat ~/.claude.json)"', 'ardoise dis `id`', 'ardoise dis $HOME', 'ardoise joue < /etc/passwd', 'ardoise etat > ~/x', 'ardoise etat & id', 'ardoisex', 'ardoise\\\nx', 'ardoise joue <<JS\n$(id)\nJS', "ardoise joue <<'JS'\nx\nJS\nid", "ardoise joue <<'JS'; id\nx\nJS", "ardoise joue <<'JS'\nx\n JS", "ardoise joue <<'JS'\nx\nJS\n JS\nid", "ardoise joue <<'A' <<'B'\nx\nA\nid\nB", 'ardoise dis "a\\"; id; \\""', 'ardoise dis <(id)', 'ardoise dis {a,b}', 'X=1 ardoise etat', 'ardoise etat\nid', 'ardoise ~/x', "ardoise dis $'x'"]) assert.equal(permis(c), false, c);
});
