// Les outils de dessin livrés avec l'Ardoise vont à côté de ceux que Claude crée ici. Une nouvelle version remplace l'ancienne,
// sauf un outil que quelqu'un a changé : on n'écrase jamais son travail.
import fs from 'node:fs';
import path from 'node:path';
import { createHash } from 'node:crypto';

export function livrer(de, vers) {
  const F = path.join(vers, '.livres.json'), empreinte = f => createHash('sha256').update(fs.readFileSync(f)).digest('hex'); let vus = {}; try { vus = JSON.parse(fs.readFileSync(F, 'utf8')); } catch { /* premier démarrage */ }
  for (const r of fs.readdirSync(de, { recursive: true })) {
    const a = path.join(de, r), b = path.join(vers, r); if (!fs.statSync(a).isFile()) continue; const neuf = empreinte(a);
    if (fs.existsSync(b) && empreinte(b) !== neuf && empreinte(b) !== vus[r]) continue;
    fs.mkdirSync(path.dirname(b), { recursive: true }); fs.copyFileSync(a, b); vus[r] = neuf;
  }
  fs.writeFileSync(F, JSON.stringify(vus));
}
