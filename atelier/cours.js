// Les cours de l'élève, pour Claude : tout ce qui est dans le dossier d'un cours de l'app (PDF, feuilles écrites à la main, Ardoises, fichiers),
// et les fichiers de l'école gardés sur le serveur. Lecture seule : rien ici n'écrit dans une note. Ce qui n'est pas dans un cours reste fermé.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { execFile } from 'node:child_process';

const plat = s => String(s ?? '').normalize('NFKD').replace(/[\u0300-\u036f]/g, '').toLowerCase(), court = s => createHash('sha256').update(s).digest('hex').slice(0, 5);
const RANGES = ['theorie', 'exercices', 'labos', 'examen'], FRAIS = 20e3, TILE = 1000;

/** « 144 - Chimie organique » et « Chimie » sont le même cours ; « Onde. optique » et « Ondes et optique » aussi. */
export function memeCours(a, b) {
  const mots = t => plat(t).split(/[^a-z0-9]+/).filter(m => m.length > 3 && !/^\d+$/.test(m)), A = mots(a), B = mots(b);
  const pareil = (x, y) => { const m = Math.min(x.length, y.length); return x === y || ((m >= 6 || m >= 4 && Math.abs(x.length - y.length) <= 1) && (x.startsWith(y) || y.startsWith(x))); }, dans = (tout, part) => part.every(x => tout.some(y => pareil(x, y)));
  return !A.length || !B.length ? plat(a).trim() === plat(b).trim() : dans(A, B) || dans(B, A);
}
/** Le BSON d'un trait, tel que l'app l'envoie. */
export function lireBson(b, i = 0, liste = false) {
  const fin = i + b.readInt32LE(i), r = liste ? [] : {}; i += 4;
  while (i < fin - 1 && b[i]) {
    const g = b[i], j = b.indexOf(0, i + 1), cle = b.toString('utf8', i + 1, j); let v, n; i = j + 1;
    if (g === 1) { v = b.readDoubleLE(i); n = 8; } else if (g === 2) { n = 4 + b.readInt32LE(i); v = b.toString('utf8', i + 4, i + n - 1); } else if (g === 3 || g === 4) { n = b.readInt32LE(i); v = lireBson(b, i, g === 4); }
    else if (g === 5) { n = 5 + b.readInt32LE(i); v = b.subarray(i + 5, i + n); } else if (g === 8) { v = b[i] === 1; n = 1; } else if (g === 10) { v = null; n = 0; } else if (g === 16) { v = b.readInt32LE(i); n = 4; }
    else if (g === 18) { v = Number(b.readBigInt64LE(i)); n = 8; } else if (g === 7) { v = null; n = 12; } else if (g === 9) { v = null; n = 8; } else throw new Error('BSON inconnu : ' + g);
    if (liste) r.push(v); else r[cle] = v; i += n;
  }
  return r;
}
/** Le serveur nomme un carré de la feuille infinie par un UUID qui contient sa place (lib/atlas/canvas/tile.dart). */
export function carre(id) {
  let m = /^t:(-?\d+):(-?\d+)$/.exec(id ?? ''); if (m) return { x: +m[1], y: +m[2] };
  m = /^a71a5e00-7111-8000-([0-9a-f]{4})-([0-9a-f]{12})$/.exec(id ?? ''); if (!m) return null; const h = m[1] + m[2]; return { x: parseInt(h.slice(0, 8), 16) | 0, y: parseInt(h.slice(8), 16) | 0 };
}
const lancer = (cmd, args, o = {}) => new Promise((ok, non) => execFile(cmd, args, { timeout: 60e3, maxBuffer: 1 << 28, ...o }, (e, out) => e ? non(new Error(`Ce PDF ne se lit pas (${cmd}).`)) : ok(out)));

/** Les 140 pages d'une note demandent toutes le même fichier en même temps : il n'est cherché qu'une fois. Un échec n'est pas gardé. */
function unSeul(l, cle, faire, max = Infinity) {
  if (!l.has(cle)) { const p = faire(); l.set(cle, p); p.catch(() => l.delete(cle)); if (l.size > max) l.delete(l.keys().next().value); } return l.get(cle);
}

export function creerCours({ BIBLIO = null, CACHE = path.join(os.tmpdir(), 'ardoise-cours'), relayer = null, hall, SEANCES, lireJson, Refus, Chrome }) {
  // --------------------------------------------------------------- les fichiers de l'école
  let biblio = null;
  function ecole() {
    if (biblio && Date.now() - biblio.h < 60e3) return biblio.l; const l = new Map();
    const marcher = (d, fait, rel = '') => { let e = []; try { e = fs.readdirSync(path.join(d, rel), { withFileTypes: true }); } catch { return; } for (const x of e) { if (x.name.startsWith('.')) continue; const r = path.join(rel, x.name); if (x.isDirectory()) marcher(d, fait, r); else if (x.isFile()) fait(r); } };
    if (BIBLIO) marcher(BIBLIO, rel => { // <cours>/…/fichier.pdf, .md ou .txt ; à côté d'un PDF, un .md du même nom donne son texte
      const p = rel.split(path.sep), m = /\.(pdf|md|txt)$/i.exec(rel); if (!m || p.length < 2) return; const nom = rel.slice(0, -m[0].length), f = path.join(BIBLIO, rel);
      l.set(nom, { ...l.get(nom) ?? { id: court(nom), cours: p[0].replace(/^\d+\s*-\s*/, ''), titre: path.basename(nom), ou: p.slice(1, -1).join('/'), ecole: true }, ...m[1].toLowerCase() === 'pdf' ? { pdf: f } : { md: f } });
    });
    biblio = { h: Date.now(), l: [...l.values()] }; return biblio.l;
  }

  // --------------------------------------------------------------- les notes de l'app, gardées par notes.js
  let vues = null; const encre = new Map();
  const demander = async route => { const r = await relayer('GET', route); if (r.code >= 300) throw new Error(`les notes répondent ${r.code}`); return r.corps; };
  const val = (n, k) => n.meta[k]?.v;
  const COUVERTURE = '_couverture'; // le dessin sur un cours : une note cachée de l'app (lib/atlas/files/cover_note.dart), pas un document
  async function notes() {
    if (!relayer) return { l: [] }; if (vues && Date.now() - vues.h < FRAIS) return vues;
    try { vues = { h: Date.now(), l: JSON.parse(await demander('/notes')).notes.filter(n => val(n, 'deleted') !== true && val(n, 'title') !== COUVERTURE && Array.isArray(val(n, 'pages'))) }; } catch (e) { return { l: vues?.l ?? [], souci: e.message }; }
    return vues;
  }
  /** Les feuilles d'une note, dans l'ordre. Sur la feuille infinie : les carrés où il y a quelque chose, de haut en bas. */
  function feuilles(n) {
    const infinie = val(n, 'layout') === 'canvas', l = val(n, 'pages').map(p => ({ ...p, ...infinie && (carre(p.id) ?? { x: p.x, y: p.y }), c: val(n, 'page:' + p.id) ?? {} }));
    return infinie ? l.sort((a, b) => a.y - b.y || a.x - b.x) : l;
  }
  /** Un fichier d'une note, gardé un moment ici. Son nom est son empreinte : il ne change jamais. */
  async function fichier(n, sha, ext) {
    if (!/^[0-9a-f]{64}$/.test(sha ?? '') || !/^\.[a-z0-9]{1,5}$/i.test(ext ?? '')) throw new Error('fichier inconnu'); const f = path.join(CACHE, sha + ext.toLowerCase()); if (fs.existsSync(f)) return f; return unSeul(enRoute, f, () => descendre(n, sha, f).finally(() => enRoute.delete(f)));
  }
  const enRoute = new Map();
  async function descendre(n, sha, f) {
    fs.mkdirSync(CACHE, { recursive: true, mode: 0o700 }); const b = await demander(`/notes/${n.id}/assets/${sha}`); fs.writeFileSync(f + '.part', b, { mode: 0o600 }); fs.renameSync(f + '.part', f);
    const l = fs.readdirSync(CACHE).map(x => [x, fs.statSync(path.join(CACHE, x)).mtimeMs]).sort((a, b) => b[1] - a[1]); for (const [x] of l.slice(80)) fs.rmSync(path.join(CACHE, x), { force: true }); return f;
  }
  /** Les traits qui sont encore sur la note. On ne redemande que ce qui est nouveau. */
  async function traits(n) {
    const e = encre.get(n.id) ?? { de: 0, l: new Map() }; encre.delete(n.id); encre.set(n.id, e); if (encre.size > 3) encre.delete(encre.keys().next().value);
    for (let encore = true; encore;) {
      const r = JSON.parse(await demander(`/notes/${n.id}/sync?since=${e.de}&limit=1000`)); encore = r.has_more && r.cursor > e.de; e.de = r.cursor;
      for (const o of r.ops) {
        const t = e.l.get(o.stroke_id); if (o.kind === 'erase') { if (t) t.la = false; continue; } if (t) { t.la = true; t.page = o.page_id ?? t.page; continue; }
        const b = r.strokes[o.stroke_id]; if (!b) continue; const s = lireBson(Buffer.from(b, 'base64')); s.p = (s.p ?? []).map(p => [p.readFloatLE(0), p.readFloatLE(4)]); e.l.set(o.stroke_id, { la: true, page: o.page_id, s });
      }
    }
    return [...e.l.values()].filter(t => t.la);
  }
  const reperes = n => Object.entries(n.meta).filter(([k, m]) => k.startsWith('rep:') && m.v && !m.v.del).map(([, m]) => m.v);
  const ecrit = q => (Array.isArray(q) ? q : []).map(o => typeof o.insert === 'string' ? o.insert : '').join('').trim();

  // --------------------------------------------------------------- les documents d'un cours
  async function tout() {
    const { l: ns, souci } = await notes(), h = hall.donnees('', {}), haut = id => { let d = h.dossiers.find(x => x.id === id); const p = []; for (let n = 0; d && n < 50; n++) { p.unshift(d.nom); d = h.dossiers.find(x => x.id === d.dans); } return p; };
    const e = ecole(), docs = [], cours = h.dossiers.filter(d => !d.dans).map(d => d.nom), ajouter = nom => { if (!cours.some(c => plat(c) === plat(nom))) cours.push(nom); };
    const chemin = n => String(val(n, 'folder') ?? '').split('/').filter(Boolean);
    for (const n of ns) { const p = chemin(n); if (p.length && (RANGES.includes(plat(p[1])) || e.some(d => memeCours(p[0], d.cours)))) ajouter(p[0]); }
    for (const d of e) if (!cours.some(c => memeCours(c, d.cours))) cours.push(d.cours);
    const est = nom => cours.find(c => plat(c) === plat(nom));
    for (const n of ns) { const p = chemin(n), c = p.length && est(p[0]); if (c) docs.push({ id: court(n.id), cours: c, ou: p.slice(1).join('/'), titre: val(n, 'title') ?? 'Sans titre', note: n }); }
    for (const a of h.ardoises) { const p = haut(a.dans); if (p.length) docs.push({ id: a.id, cours: p[0], ou: p.slice(1).join('/'), titre: a.nom, ardoise: a.id }); }
    for (const f of h.fichiers) { const p = haut(f.dans), x = p.length && hall.fichier(f.id); if (x) docs.push({ id: court(f.id), cours: p[0], ou: p.slice(1).join('/'), titre: f.nom, ...f.ext === 'pdf' ? { pdf: x.chemin } : /^(txt|md)$/.test(f.ext) ? { md: x.chemin } : { image: x.chemin } }); }
    for (const d of e) for (const c of cours.filter(c => memeCours(c, d.cours))) docs.push({ ...d, cours: c });
    return { cours, docs, souci };
  }
  const textes = new Map(); // un PDF ne change pas : son texte est lu une fois
  const pagesPdf = f => unSeul(textes, f, async () => String(await lancer('pdftotext', ['-layout', f, '-'])).split('\f').slice(0, -1), 60);
  /** Le texte de chaque page. L'écriture à la main n'a pas de texte : elle se regarde. */
  async function lire(d) {
    if (d.md) { const s = fs.readFileSync(d.md, 'utf8').replace(/^<!-- source:.*-->\n?/, ''), m = s.split(/<!-- page (\d+) -->/); if (m.length < 3) return [s.trim()]; const r = []; for (let i = 1; i < m.length; i += 2) r[m[i] - 1] = m[i + 1].trim(); return Array.from(r, x => x ?? ''); }
    if (d.pdf) return pagesPdf(d.pdf);
    if (d.ardoise) { const v = path.join(SEANCES, d.ardoise, 'journal.jsonl'), l = fs.existsSync(v) ? fs.readFileSync(v, 'utf8').split('\n').flatMap(x => { try { return [JSON.parse(x)]; } catch { return []; } }) : []; return [l.flatMap(x => x.t === 'texte' ? [x.texte ?? ''] : x.t === 'code' ? [...String(x.code).matchAll(/`((?:\\.|[^`\\])*)`|'((?:\\.|[^'\\])*)'|"((?:\\.|[^"\\])*)"/g)].map(m => m[1] ?? m[2] ?? m[3]).filter(t => t.includes(' ')) : []).join('\n')]; }
    if (!d.note) return ['']; const reps = reperes(d.note);
    return Promise.all(feuilles(d.note).map(async f => {
      const b = f.c.b, t = []; if (b?.sha && b.e === '.pdf') try { t.push((await pagesPdf(await fichier(d.note, b.sha, b.e)))[b.pdfi ?? 0] ?? ''); } catch (e) { t.push(`(${e.message})`); }
      t.push(ecrit(f.c.q)); if (f.x !== undefined) t.push(...reps.filter(r => Math.floor(r.x / TILE) === f.x && Math.floor(r.y / TILE) === f.y).map(r => '# ' + r.n)); return t.filter(Boolean).join('\n').trim();
    }));
  }
  const nombre = d => d.md ? (fs.readFileSync(d.md, 'utf8').match(/<!-- page \d+ -->/g) ?? [1]).length : d.note ? feuilles(d.note).length : null;
  function sorte(d) {
    if (d.ardoise) return 'Ardoise'; if (d.image) return 'image'; const n = nombre(d), p = n ? `${n} p.` : 'PDF'; if (!d.note) return d.pdf ? p : `texte, ${p}`;
    if (val(d.note, 'layout') === 'canvas') return n ? `feuille infinie, ${n} carré${n > 1 ? 's' : ''} écrit${n > 1 ? 's' : ''}` : 'feuille infinie, vide'; return feuilles(d.note).some(f => f.c.b?.e === '.pdf') ? `PDF dans l’app, ${p}` : `note, ${p}`;
  }

  // --------------------------------------------------------------- voir une page
  const HTML = s => String(s).replace(/[&<>"]/g, c => `&#${c.charCodeAt(0)};`);
  function traitSvg({ s }, dx, dy) {
    const c = s.c >>> 0, coul = `rgb(${c >> 16 & 255},${c >> 8 & 255},${c & 255})`, op = (c >>> 24) / 255 * (/highlighter/i.test(s.ty) ? .4 : 1), a = `fill="none" stroke="${coul}" stroke-opacity="${op.toFixed(2)}" stroke-width="${Math.max(1.5, s.s ?? 3)}"`;
    if (s.shape === 'circle') return `<circle cx="${s.cx + dx}" cy="${s.cy + dy}" r="${s.r}" ${a}/>`; if (s.shape === 'rect') return `<rect x="${s.rl + dx}" y="${s.rt + dy}" width="${s.rw}" height="${s.rh}" ${a}/>`;
    if (!s.p.length) return ''; const p = s.p.length < 2 ? [...s.p, [s.p[0][0] + .1, s.p[0][1]]] : s.p; return `<path d="M${p.map(([x, y]) => `${(x + dx).toFixed(1)} ${(y + dy).toFixed(1)}`).join('L')}" ${a}/>`;
  }
  /** La photo d'une page de note, ou d'une zone de la feuille infinie : le PDF dessous, les images, le texte tapé, puis son écriture. */
  async function photo(d, page, zone) {
    const n = d.note, fs_ = feuilles(n), infinie = val(n, 'layout') === 'canvas', t = await traits(n); let z, l;
    if (infinie) {
      const f = fs_[page - 1]; if (!zone && !f) throw new Refus(fs_.length ? `Carrés de 1 à ${fs_.length}.` : 'Cette feuille est vide.');
      z = zone ? { x: zone[0], y: zone[1], w: zone[2], h: zone[3] } : { x: f.x * TILE - 60, y: f.y * TILE - 60, w: TILE + 120, h: TILE + 120 }; l = fs_.filter(f => (f.x + 1) * TILE > z.x - 200 && f.x * TILE < z.x + z.w + 200 && (f.y + 1) * TILE > z.y - 200 && f.y * TILE < z.y + z.h + 200).map(f => ({ ...f, dx: f.x * TILE, dy: f.y * TILE }));
    } else { const f = fs_[page - 1]; if (!f) throw new Refus(`Pages de 1 à ${fs_.length}.`); z = zone ? { x: zone[0], y: zone[1], w: zone[2], h: zone[3] } : { x: 0, y: 0, w: f.w, h: f.h }; l = [{ ...f, dx: 0, dy: 0 }]; }
    if (!(z.w > 0 && z.h > 0)) throw new Refus('Zone : x,y,largeur,hauteur.');
    const dessous = [], dessus = [], cle = p => { const c = carre(p); return c ? `${c.x}:${c.y}` : p; };
    for (const f of l) {
      for (const i of [f.c.b, ...f.c.i ?? []]) if (i?.sha) try {
        let g = await fichier(n, i.sha, i.e), m = { '.png': 'image/png', '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.webp': 'image/webp', '.gif': 'image/gif', '.svg': 'image/svg+xml' }[i.e.toLowerCase()], o;
        if (i.e === '.pdf') { o = await lancer('pdftoppm', ['-png', '-r', '130', '-f', String((i.pdfi ?? 0) + 1), '-l', String((i.pdfi ?? 0) + 1), '-singlefile', g], { encoding: 'buffer' }); m = 'image/png'; } else if (m) o = fs.readFileSync(g); else continue;
        const w = i.w || f.w, h = i.h || f.h; dessous.push(`<img style="left:${(i.x ?? 0) + f.dx - z.x}px;top:${(i.y ?? 0) + f.dy - z.y}px;width:${w}px;height:${h}px" src="data:${m};base64,${o.toString('base64')}">`);
      } catch (e) { dessous.push(`<p style="left:${f.dx - z.x + 20}px;top:${f.dy - z.y + 20}px">(image illisible : ${HTML(e.message)})</p>`); }
      const q = ecrit(f.c.q); if (q) dessous.push(`<p style="left:${f.dx - z.x + 10}px;top:${f.dy - z.y + 10}px;width:${(f.w ?? TILE) - 20}px">${HTML(q)}</p>`);
      const k = infinie ? `${f.x}:${f.y}` : f.id; for (const x of t) if (cle(x.page) === k) dessus.push(traitSvg(x, f.dx, f.dy));
    }
    if (infinie) for (const r of reperes(n)) if (r.x > z.x && r.x < z.x + z.w && r.y > z.y && r.y < z.y + z.h) dessous.push(`<p style="left:${r.x - z.x}px;top:${r.y - z.y}px;font-weight:700">${HTML(r.n)}</p>`);
    const e = Math.min(1.5, 1500 / Math.max(z.w, z.h)), c = await Chrome.lancer();
    try {
      await c.taille(Math.max(80, Math.ceil(z.w * e)), Math.max(60, Math.ceil(z.h * e)));
      await c.evalue(`(async () => { document.documentElement.innerHTML = ${JSON.stringify(`<style>html,body{margin:0;background:#fff;overflow:hidden}#p{position:relative;width:${z.w}px;height:${z.h}px;transform:scale(${e});transform-origin:0 0}#p>*{position:absolute;margin:0}p{font:26px sans-serif;white-space:pre-wrap;color:#111}svg{left:0;top:0;stroke-linecap:round;stroke-linejoin:round}</style><div id="p">${dessous.join('')}<svg width="${z.w}" height="${z.h}" viewBox="${z.x} ${z.y} ${z.w} ${z.h}">${dessus.join('')}</svg></div>`)}; await Promise.all([...document.images].map(i => i.decode().catch(() => 0))); })()`);
      return { png: await c.photo(), traits: dessus.length };
    } finally { c.fermer(); }
  }

  // --------------------------------------------------------------- la commande
  const AIDE = 'Lire : ardoise cours <id> --pages 34-36   Voir (schémas, écriture) : ardoise cours <id> --image 34   Chercher : ardoise cours --cherche "mot"';
  const ligne = d => `  ${d.id.padEnd(6)} ${d.ou ? d.ou + '/' : ''}${d.titre}   (${sorte(d)})`;
  function trouverCours(cours, q) { return cours.find(c => plat(c) === plat(q)) ?? cours.find(c => memeCours(c, q)); }
  async function chercher(docs, q) {
    const mots = plat(q).split(/[^a-z0-9]+/).filter(m => m.length > 1).map(m => m.length > 4 ? m.replace(/[sx]$/, '') : m); if (!mots.length) throw new Refus('Chercher quoi ?'); const r = [];
    for (const d of docs) { let l; try { l = await lire(d); } catch { continue; } l.forEach((s, i) => {
      const p = plat(s + (i ? '' : ' ' + d.titre)), ici = mots.filter(m => p.includes(m)); if (!ici.length) return; const li = s.split('\n').map(x => x.replace(/\s+/g, ' ').trim()).filter(Boolean).map(x => [x, mots.filter(m => plat(x).includes(m)).length]).filter(x => x[1]).sort((a, b) => b[1] - a[1]).slice(0, 2).map(x => x[0].slice(0, 170));
      r.push({ d, n: i + 1, mots: ici.length, fois: ici.reduce((t, m) => t + Math.min(6, p.split(m).length - 1), 0), li });
    }); }
    const max = Math.max(0, ...r.map(x => x.mots)); return { l: r.filter(x => x.mots === max).sort((a, b) => b.fois - a.fois), manque: max < mots.length };
  }
  return {
    memeCours, tout,
    /** `ici` : le cours du tableau ouvert. Rend { texte }, ou { fichier, nom, page, rogne } pour une image. */
    async commande({ quoi, cherche, pages, image, zone }, ici) {
      const { cours, docs, souci } = await tout(), q = String(quoi ?? '').trim(), avis = souci ? `\nSes notes de l’app ne répondent pas (${souci}) : il manque peut-être des documents.` : ''; if (!cours.length) return { texte: `Aucun cours pour l’instant.${avis}` };
      const exact = q && docs.find(d => d.id === q), leCours = !exact && (q ? trouverCours(cours, q) : ici && trouverCours(cours, ici)); if (q && !exact && !leCours) throw new Refus(`Ni un document, ni un cours : « ${q} ». Cours : ${cours.join(', ')}.`);
      if (cherche !== undefined) {
        const parmi = exact ? [exact] : docs.filter(d => !leCours || d.cours === leCours), { l, manque } = await chercher(parmi, cherche); if (!l.length) return { texte: `Rien sur « ${cherche} » dans ${exact ? exact.titre : leCours ?? 'ses cours'}. L’écriture à la main ne se cherche pas : regarde ses feuilles avec --image.${avis}` };
        return { texte: [`${l.length} page${l.length > 1 ? 's' : ''} dans ${exact ? exact.titre : leCours ?? 'tous ses cours'}${manque ? ' (pas avec tous les mots)' : ''} :`, ...l.slice(0, 12).map(x => `  ${x.d.id} p.${x.n}  ${x.d.titre}${x.li.length ? ` : « ${x.li.join(' … ')} »` : ''}`), ...l.length > 12 ? [`  … et ${l.length - 12} autres : ajoute un mot.`] : [], AIDE].join('\n') + avis };
      }
      if (!exact) {
        if (pages || image !== undefined) throw new Refus('De quel document ? Son identifiant est au début de la ligne : ardoise cours');
        const de = c => docs.filter(d => d.cours === c), l = leCours ? de(leCours) : []; const tri = x => x.sort((a, b) => a.ou.localeCompare(b.ou, 'fr', { numeric: true }) || a.titre.localeCompare(b.titre, 'fr', { numeric: true }));
        const siens = tri(l.filter(d => !d.ecole)), autres = tri(l.filter(d => d.ecole));
        return { texte: [...leCours ? [`${leCours} : ${l.length} document${l.length > 1 ? 's' : ''}`, 'Dans son dossier :', ...siens.length ? siens.map(ligne) : ['  (rien)'], ...autres.length ? ['Fichiers de l’école (syllabus, slides, exercices, anciens examens) :', ...autres.map(ligne)] : []] : [], `${leCours ? 'Autres cours' : 'Ses cours'} : ${cours.filter(c => c !== leCours).map(c => `${c} (${de(c).length})`).join(', ') || 'aucun'}`, AIDE].join('\n') + avis };
      }
      const d = exact, z = zone && /^(-?[\d.]+),(-?[\d.]+),([\d.]+),([\d.]+)$/.exec(String(zone).replace(/\s/g, ''))?.slice(1).map(Number); if (zone && !z) throw new Refus('Zone : x,y,largeur,hauteur.');
      if (image !== undefined || zone) {
        const n = Math.max(1, parseInt(image, 10) || 1); if (d.ardoise) return { ardoise: d.ardoise, zone: z && z.join(',') }; if (d.image) return { fichier: d.image, nom: d.titre }; if (d.pdf) return { fichier: d.pdf, nom: d.titre, page: n, rogne: z && z.join(',') };
        if (!d.note) throw new Refus('Ce document n’a que du texte : --pages.'); const p = await photo(d, n, z); return { png: p.png, nom: `${d.titre}-p${n}`, dit: `${p.traits} trait${p.traits > 1 ? 's' : ''} de sa main.` };
      }
      if (d.ardoise && !pages) return { ardoise: d.ardoise }; if (d.image) return { fichier: d.image, nom: d.titre };
      const l = await lire(d), titre = `${d.titre} (${d.cours}${d.ou ? ', ' + d.ou : ''}), ${sorte(d)}`;
      if (pages) {
        const [a, b = a] = String(pages).split('-').map(Number); if (!(a >= 1) || !(b >= a) || a > l.length) throw new Refus(`Pages de 1 à ${l.length}, par exemple --pages 3-5.`); let reste = 14000; const r = [];
        for (let i = a; i <= Math.min(b, l.length); i++) { const s = (l[i - 1] || '(pas de texte : une image ou de l’écriture à la main, --image ' + i + ')').replace(/[ \t]{3,}/g, '   ').replace(/\n{3,}/g, '\n\n'); r.push(`— p. ${i} —`, s.slice(0, reste)); reste -= s.length; if (reste <= 0) { r.push(`(coupé : la suite avec --pages ${i}-${b})`); break; } }
        return { texte: [titre, ...r].join('\n') };
      }
      const carres = d.note && val(d.note, 'layout') === 'canvas' ? feuilles(d.note) : null;
      return { texte: [titre, ...l.slice(0, 250).map((s, i) => `  p.${i + 1}${carres ? ` (x ${carres[i].x * TILE}, y ${carres[i].y * TILE})` : ''}  ${s.split('\n').map(x => x.replace(/\s+/g, ' ').trim()).find(x => /\p{L}{3}/u.test(x))?.slice(0, 80) ?? (d.note ? '(écrit à la main, ou vide)' : '')}`), carres ? 'Voir un carré : --image <n>. Une zone : --zone x,y,largeur,hauteur' : AIDE].join('\n') };
    },
  };
}
