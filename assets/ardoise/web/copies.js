// Une page sans rien à voir, que l'app ouvre en arrière-plan : elle garde une copie de chaque Ardoise sur l'appareil, et la page du tableau elle-même (sw.js).
// Elle n'exécute jamais le code d'un tableau : c'est elle, et pas lui, qui a le droit d'installer sw.js.
import { liste, oublier, rafraichir, reparer } from './garde.js';

const cle = new URLSearchParams(location.search).get('cle') ?? '';
async function toutGarder() {
  const r = await fetch(`/copies/liste?cle=${cle}`); if (!r.ok) return false;
  await reparer(); const la = await r.json(), ici = new Map((await liste()).map(x => [x.id, x])); let tout = true;
  for (const id of ici.keys()) if (!la.some(x => x.id === id)) await oublier(id);
  for (const { id, n, sceau, f, vu } of la) {
    const m = ici.get(id); if (m && m.n === n && m.sceau === sceau && m.f === f) continue;
    const fiche = await rafraichir(id, cle, vu); if (!fiche) { tout = false; continue; }
    // ses images passent par sw.js, qui les garde
    for (const nom of fiche.images) await fetch(`/fichiers/${encodeURIComponent(nom)}?cle=${cle}&seance=${id}`).then(r => r.arrayBuffer()).catch(() => { tout = false; });
  }
  const gardees = new Map((await liste()).map(x => [x.id, x.n])); // vraiment écrites, pas seulement téléchargées
  return tout && la.every(x => gardees.get(x.id) >= x.n);
}
let bien = false;
try {
  if (navigator.serviceWorker) { await navigator.serviceWorker.register('/sw.js'); await Promise.race([navigator.serviceWorker.ready, new Promise(ok => setTimeout(ok, 20000))]); }
  bien = await toutGarder();
} catch (e) { console.error(e); }
document.title = bien ? 'Copies à jour' : 'Copies incomplètes';
window.Ardoise?.postMessage(bien ? 'fini' : 'incomplet'); // l'app Android peut fermer cette page
