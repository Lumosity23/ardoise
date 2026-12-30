// L'app Android et ses mises à jour : la dernière version publiée, ce qu'elle apporte, et son fichier pour les appareils autorisés.
// Publier, dans le conteneur : node app.js publier <numéro> <sha256> <textes : liste JSON en base64> < ardoise.apk (voir publier-app.sh dans le dépôt de l'app)
import fs from 'node:fs';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { pipeline } from 'node:stream/promises';
import { fileURLToPath } from 'node:url';

const GARDEES = 2, NOUVELLES = 60; // une version d'avant reste : un appareil est peut-être en train de la télécharger

export function creerApp({ DOSSIER }) {
  const fiche = path.join(DOSSIER, 'versions.json'), apk = n => path.join(DOSSIER, `ardoise-${n}.apk`);
  const lire = () => { try { return JSON.parse(fs.readFileSync(fiche, 'utf8')); } catch (e) { if (e.code === 'ENOENT') return { versions: [] }; throw e; } };
  return {
    /** La dernière version, et les textes de toutes : l'appareil montre ceux qu'il n'a pas encore. Rien de publié : {}. */
    donnees() {
      const { versions } = lire(), v = versions[0]; if (!v || !fs.existsSync(apk(v.numero))) return {};
      return { ...v, textes: undefined, nouveautes: versions.map(({ numero, date, textes }) => ({ numero, date, textes })) };
    },
    /** Le fichier, en entier ou à partir d'un endroit (« Range: bytes=n- »). « no-store » : Cloudflare garderait sinon une copie ouverte à tous. */
    async envoyer(req, res, numero) {
      const f = /^\d{1,10}$/.test(numero) ? apk(numero) : null, taille = f && fs.statSync(f, { throwIfNoEntry: false })?.size;
      if (!taille) { res.writeHead(404, { 'content-type': 'text/plain; charset=utf-8', 'cache-control': 'no-store' }); return void res.end('Introuvable'); }
      const de = +(/^bytes=(\d+)-$/.exec(req.headers.range ?? '')?.[1] ?? 0), t = { 'content-type': 'application/vnd.android.package-archive', 'cache-control': 'no-store', 'accept-ranges': 'bytes', 'x-content-type-options': 'nosniff' };
      if (de >= taille) { res.writeHead(416, { ...t, 'content-range': `bytes */${taille}` }); return void res.end(); }
      res.writeHead(de ? 206 : 200, { ...t, 'content-length': taille - de, ...de && { 'content-range': `bytes ${de}-${taille - 1}/${taille}` } });
      await pipeline(fs.createReadStream(f, { start: de }), res).catch(() => {}); // l'appareil est parti : il reprendra
    },
    /** Rien n'est annoncé avant que le fichier soit arrivé entier. */
    async publier({ numero, sha256, textes, date = Date.now() }, flux) {
      const { versions } = lire();
      if (!Number.isSafeInteger(numero) || numero <= 0) throw new Error('Numéro illisible.');
      if (numero <= (versions[0]?.numero ?? 0)) throw new Error(`La version ${versions[0].numero} est déjà en ligne : il faut un numéro plus grand que ${numero}.`);
      if (!Array.isArray(textes) || !textes.length || !textes.every(t => typeof t === 'string' && t.trim())) throw new Error('Il manque ce que cette version apporte.');
      fs.mkdirSync(DOSSIER, { recursive: true }); const tmp = apk(numero) + '.tmp', h = createHash('sha256');
      try {
        await pipeline(flux, async function* (s) { for await (const b of s) { h.update(b); yield b; } }, fs.createWriteStream(tmp));
        if (h.digest('hex') !== sha256) throw new Error('Le fichier est arrivé abîmé : rien n’est publié.');
        fs.renameSync(tmp, apk(numero));
      } finally { fs.rmSync(tmp, { force: true }); }
      const v = { numero, date, taille: fs.statSync(apk(numero)).size, sha256, textes: textes.map(t => t.trim()) }, l = [v, ...versions].slice(0, NOUVELLES);
      fs.writeFileSync(fiche + '.tmp', JSON.stringify({ versions: l }, null, 1)); fs.renameSync(fiche + '.tmp', fiche);
      for (const x of l.slice(GARDEES)) fs.rmSync(apk(x.numero), { force: true });
      return v;
    },
  };
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const [quoi, numero, sha256, textes] = process.argv.slice(2);
  if (quoi !== 'publier') { console.error('node app.js publier <numéro> <sha256> <textes> < ardoise.apk'); process.exit(2); }
  try { const v = await creerApp({ DOSSIER: process.env.ARDOISE_APP }).publier({ numero: +numero, sha256, textes: JSON.parse(Buffer.from(textes, 'base64').toString()) }, process.stdin); console.log(`Version ${v.numero} en ligne : ${Math.round(v.taille / 1e6)} Mo.`); }
  catch (e) { console.error(e.message); process.exit(1); }
}
