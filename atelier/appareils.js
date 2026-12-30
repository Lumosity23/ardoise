// Les appareils autorisés (téléphone, tablette, PC). Un code à usage unique, en QR, pose un cookie sur l'appareil.
import fs from 'node:fs';
import path from 'node:path';
import { createHash, randomBytes } from 'node:crypto';

const VIE_CODE = 10 * 60e3, UN_AN = 365 * 86400;
const empreinte = s => createHash('sha256').update(s).digest('hex');

export function creerAppareils({ CONFIG, lireJson, securise }) {
  const F = path.join(CONFIG, 'appareils.json'), COOKIE = securise ? '__Host-ardoise' : 'ardoise', codes = new Map();
  let l = lireJson(F, []);
  const garder = () => { fs.writeFileSync(F + '.tmp', JSON.stringify(l, null, 1), { mode: 0o600 }); fs.renameSync(F + '.tmp', F); };
  const nommer = ua => { const quoi = /iPad|Tablet/.test(ua) || (/Android/.test(ua) && !/Mobile/.test(ua)) ? 'Tablette' : /Android|iPhone/.test(ua) ? 'Téléphone' : 'Ordinateur'; return quoi; };
  return {
    code() { const t = Date.now(); for (const [c, fin] of codes) if (fin < t) codes.delete(c); const c = randomBytes(18).toString('base64url'); codes.set(c, t + VIE_CODE); return c; },
    valable: c => (codes.get(c) ?? 0) > Date.now(),
    /** Échange un code contre le cookie de l'appareil. Le code ne sert qu'une fois. */
    entrer(c, ua = '') {
      if (!this.valable(c)) return null; codes.delete(c);
      const jeton = randomBytes(32).toString('base64url'), t = Date.now(); l.push({ id: randomBytes(5).toString('hex'), h: empreinte(jeton), nom: nommer(ua), cree: t, vu: t }); garder();
      return `${COOKIE}=${jeton}; Path=/; Max-Age=${UN_AN}; HttpOnly; SameSite=Lax${securise ? '; Secure' : ''}`;
    },
    qui(req) {
      const m = (req.headers.cookie ?? '').split(/;\s*/).find(c => c.startsWith(COOKIE + '=')); if (!m) return null;
      const h = empreinte(m.slice(COOKIE.length + 1)), a = l.find(a => a.h === h); if (!a) return null;
      if (Date.now() - a.vu > 3600e3) { a.vu = Date.now(); garder(); } return a;
    },
    liste: moi => l.map(({ id, nom, cree, vu }) => ({ id, nom, cree, vu, ici: id === moi })),
    retirer(id) { l = l.filter(a => a.id !== id); garder(); },
  };
}
