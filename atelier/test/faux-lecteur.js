// À importer avant aide.js : un faux lecteur d'écriture, pour que le serveur du test ne dépende pas d'InkTeX. VRAI_LECTEUR=<url> essaie le vrai.
import http from 'node:http';
export const lecteur = { demandes: 0 };
if (process.env.VRAI_LECTEUR) process.env.LECTEUR_URL = process.env.VRAI_LECTEUR;
else {
  const s = http.createServer((q, r) => { lecteur.demandes++; q.resume().on('end', () => r.end(JSON.stringify({ latex: '12+5=', confiance: .99, pire: .98 }))); });
  s.listen(7610, '127.0.0.1'); s.unref(); process.env.LECTEUR_URL = 'http://127.0.0.1:7610'; // sans attendre : aide.js lit l'environnement juste après
}
