// Les cartes de révision : une question de cours, une réponse courte que l'élève écrit à la main, de mémoire. Claude les écrit, l'app les fait passer,
// et chaque réponse sûre devient aussi un exemple de son écriture (voir entrainement.js). Quand revoir une carte se calcule dans l'app, d'après les essais gardés ici.
import fs from 'node:fs';
import path from 'node:path';
import { createHash } from 'node:crypto';

const ID = /^[\w-]{1,64}$/, SIGNE = /\\[A-Za-z]+|\\.|[^\s{}\\]/g, MOTS = 80, FORMULE = 120, QUESTION = 240, LOT = 60, MAX = 400, PASSE = 40;
export const FORMAT = `Une carte par ligne : question :: réponse :: indice (l'indice est facultatif).
La réponse s'écrit à la main sur une seule ligne : des mots (${MOTS} caractères au plus), ou une formule entière entre $…$. Jamais un mélange. La question peut contenir des $…$.
Combien de liaisons fait le carbone ? :: quatre
Formule brute du benzène ? :: $C_{6}H_{6}$ :: un cycle à six carbones`;

/** `signes` : ce qu'InkTeX sait écrire. Une réponse avec un autre signe ne lui apprendrait rien. */
export function creerCartes({ ELEVE, nommer, Refus, signes = null, maintenant = Date.now }) {
  const D = path.join(ELEVE, 'cartes'), F = path.join(D, 'essais.jsonl'); fs.mkdirSync(D, { recursive: true });
  const essais = new Map(); // carte → [{ id, h, bon }], du plus ancien au plus récent
  const vus = new Set(), noter = e => { vus.add(e.id); const l = essais.get(e.carte) ?? []; l.push(e); l.sort((a, b) => a.h - b.h); essais.set(e.carte, l); };
  if (fs.existsSync(F)) for (const l of fs.readFileSync(F, 'utf8').split('\n')) try { const e = JSON.parse(l); if (!vus.has(e.id)) noter(e); } catch { /* coupée pendant l'écriture */ }
  const fichier = cours => path.join(D, nommer(cours) + '.json'), lire = f => JSON.parse(fs.readFileSync(f, 'utf8'));
  const paquets = () => fs.readdirSync(D).filter(f => f.endsWith('.json')).map(f => ({ id: f.slice(0, -5), ...lire(path.join(D, f)) })).sort((a, b) => a.cours.localeCompare(b.cours));
  const vivantes = p => p.cartes.filter(c => !c.efface);
  const garder = (f, p) => { if (fs.existsSync(f)) fs.copyFileSync(f, f.replace(/\.json$/, '.avant')); fs.writeFileSync(f + '.tmp', JSON.stringify(p, null, 1)); fs.renameSync(f + '.tmp', f); };

  function lireLigne(l) {
    const [q, r, indice = '', trop] = l.replace(/^[-*]\s+/, '').split(/\s*::\s*/).map(x => x.trim()); if (!q || !r || trop !== undefined) throw new Refus('il faut « question :: réponse » (et un indice si tu veux)');
    if (q.length > QUESTION) throw new Refus(`question trop longue (${QUESTION} au plus)`); if (indice.length > QUESTION) throw new Refus('indice trop long');
    for (const x of [q, indice]) if (x.split('$').length % 2 === 0) throw new Refus('un $ n’est pas refermé');
    if (r.includes('$')) {
      const t = /^\$([^$]+)\$$/.exec(r)?.[1]; if (!t) throw new Refus('la réponse est soit des mots, soit une formule entière entre $…$'); if (t.length > FORMULE) throw new Refus(`formule trop longue (${FORMULE} au plus)`);
      let n = 0; for (const c of t) { if (c === '{') n++; else if (c === '}' && --n < 0) break; } if (n) throw new Refus('accolades mal fermées');
      const inconnu = signes && (t.match(SIGNE) ?? []).find(s => !signes.has(s) && !/^\\(left|right|[,;:! ])$/.test(s)); if (inconnu) throw new Refus(`le lecteur d’écriture ne connaît pas « ${inconnu} » : écris-le autrement, ou en mots`);
    } else if (r.length > MOTS) throw new Refus(`réponse trop longue à écrire (${MOTS} caractères au plus)`);
    return { q, r, ...indice && { indice } };
  }
  const bilan = c => { const l = essais.get(c.id) ?? []; return { n: l.length, rates: l.filter(e => !e.bon).length, dernier: l.at(-1) }; };
  const montrer = c => { const b = bilan(c); return `  ${c.id}  ${c.q} :: ${c.r}  [${b.n ? `${b.n} essai${b.n > 1 ? 's' : ''}, ${b.rates} raté${b.rates > 1 ? 's' : ''}${b.dernier.bon ? '' : ', le dernier aussi'}` : 'jamais vue'}]`; };
  return {
    /** Pour l'app : les cartes, et les derniers essais de chacune. */
    donnees: () => ({ cours: paquets().map(p => ({ id: p.id, nom: p.cours, cartes: vivantes(p).map(({ id, q, r, indice }) => ({ id, q, r, indice })) })).filter(p => p.cartes.length), essais: paquets().flatMap(p => vivantes(p).flatMap(c => (essais.get(c.id) ?? []).slice(-PASSE))) }),
    /** Des essais faits sur un appareil, peut-être il y a longtemps. Renvoyé après une coupure, un essai ne compte qu'une fois. */
    essayer({ essais: l }) {
      if (!Array.isArray(l) || l.length > 500) throw new Refus('Essais illisibles.'); const neufs = [];
      for (const e of l) { if (!ID.test(e?.id ?? '') || !ID.test(e.carte ?? '') || !Number.isFinite(e.h) || typeof e.bon !== 'boolean' || vus.has(e.id)) continue; const x = { id: e.id, carte: e.carte, h: Math.min(e.h, maintenant() + 60e3), bon: e.bon }; vus.add(x.id); neufs.push(x); }
      if (neufs.length) { try { fs.appendFileSync(F, neufs.map(e => JSON.stringify(e) + '\n').join('')); } catch (e) { for (const x of neufs) vus.delete(x.id); throw e; } neufs.forEach(noter); } return { gardes: neufs.length };
    },
    /** La commande de Claude : voir, ajouter ou corriger (même question = même carte), retirer. */
    commande({ cours, contenu, retirer }) {
      if (!cours) return paquets().map(p => { const l = vivantes(p); return `- ${p.cours} : ${l.length} cartes, ${l.filter(c => !essais.has(c.id)).length} jamais vues, ${l.filter(c => bilan(c).dernier?.bon === false).length} ratées la dernière fois`; }).join('\n') || `Aucune carte. Écris-en : ardoise cartes "Cours" --depuis - <<'FIN'\n${FORMAT}`;
      const f = fichier(cours), p = fs.existsSync(f) ? lire(f) : { cours: String(cours).trim().slice(0, 80), cartes: [] };
      if (retirer) { const ids = String(retirer).split(/[\s,]+/).filter(Boolean), l = vivantes(p).filter(c => ids.includes(c.id)); if (l.length !== ids.length) throw new Refus('Carte inconnue. Les identifiants : ardoise cartes "Cours"'); for (const c of l) c.efface = true; garder(f, p); return `${l.length} carte${l.length > 1 ? 's' : ''} retirée${l.length > 1 ? 's' : ''}.`; }
      if (contenu === undefined) return vivantes(p).length ? [`${p.cours} :`, ...vivantes(p).map(montrer)].join('\n') : `Pas encore de cartes pour « ${cours} ».\n${FORMAT}`;
      const lignes = String(contenu).split('\n').map((l, i) => [l.trim(), i + 1]).filter(([l]) => l && !l.startsWith('#')), fautes = [], neuves = [];
      if (!lignes.length) throw new Refus(FORMAT); if (lignes.length > LOT) throw new Refus(`${LOT} cartes à la fois au plus.`);
      for (const [l, i] of lignes) try { neuves.push(lireLigne(l)); } catch (e) { if (!(e instanceof Refus)) throw e; fautes.push(`ligne ${i} : ${e.message}`); }
      if (fautes.length) throw new Refus(`Rien n’est ajouté.\n${fautes.join('\n')}`); let ajoutees = 0, changees = 0;
      for (const c of neuves) {
        const id = createHash('sha256').update(nommer(cours) + '\n' + c.q.toLowerCase().replace(/\s+/g, ' ')).digest('hex').slice(0, 16), i = p.cartes.findIndex(x => x.id === id), n = { id, ...c, maj: maintenant() };
        if (i < 0) { p.cartes.push(n); ajoutees++; } else { if (p.cartes[i].efface || p.cartes[i].r !== c.r || p.cartes[i].indice !== c.indice) changees++; p.cartes[i] = n; }
      }
      if (vivantes(p).length > MAX) throw new Refus(`${MAX} cartes au plus par cours : retires-en.`); garder(f, p); return `${p.cours} : ${ajoutees} ajoutée${ajoutees > 1 ? 's' : ''}, ${changees} corrigée${changees > 1 ? 's' : ''}, ${vivantes(p).length} en tout.`;
    },
    /** Une ligne par cours, pour préparer l'accueil. */
    resume: () => paquets().filter(p => vivantes(p).length).map(p => { const r = vivantes(p).filter(c => bilan(c).dernier?.bon === false); return `  ${p.cours} : ${vivantes(p).length} cartes, ${r.length} ratées la dernière fois${r.length ? ` (${r.slice(0, 5).map(c => c.q.slice(0, 60)).join(' ; ')})` : ''}`; }),
  };
}
