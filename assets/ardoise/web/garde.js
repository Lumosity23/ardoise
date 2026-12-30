// Ce que cet appareil garde des tableaux : de quoi les ouvrir tout de suite, et les lire sans réseau.

/** Un petit coin de stockage de l'appareil. Refusé ou en panne, on fait sans. */
export const baseDe = (nom, magasins) => fn => new Promise(ok => {
  try {
    const o = indexedDB.open(nom, 1); o.onupgradeneeded = () => { for (const m in magasins) o.result.createObjectStore(m, { keyPath: magasins[m] }); };
    o.onerror = o.onblocked = () => ok(undefined);
    o.onsuccess = () => { const b = o.result; try { const t = b.transaction(Object.keys(magasins), 'readwrite'); let r; t.oncomplete = () => { b.close(); ok(r?.result); }; t.onabort = t.onerror = () => { b.close(); ok(undefined); }; r = fn(m => t.objectStore(m)); } catch { b.close(); ok(undefined); } };
  } catch { ok(undefined); }
});

const GARDES = 60, tableaux = baseDe('ardoise-tableaux', { meta: 'id', journal: 'id' }), base = fn => tableaux(t => fn(t('meta'), t('journal')));
export const liste = async () => (await base(m => m.getAll())) ?? [];
export const sceaux = async () => (await liste()).map(x => `${x.id}~${x.n}~${x.sceau}`).join(',');
export const copie = id => base((m, j) => j.get(id));
export const oublier = id => base((m, j) => { m.delete(id); j.delete(id); });
/** Le stockage est abîmé (l'app fermée en pleine écriture) : on repart de zéro. À faire en ligne seulement, les copies reviennent du serveur. */
export const reparer = async () => await base(m => m.getAll()) ? undefined : new Promise(ok => { try { const q = indexedDB.deleteDatabase('ardoise-tableaux'); q.onsuccess = q.onerror = q.onblocked = () => ok(); } catch { ok(); } });
/** « fiche » : tout ce qu'il faut pour l'afficher sans le serveur (nom, tailles, où en est chaque script, programme, cours). */
export async function garder(id, { sceau, journal, fiche, f }, vu = Date.now()) {
  await base((m, j) => { m.put({ id, sceau, n: journal.length, vu, f }); j.put({ id, sceau, journal, fiche }); });
  for (const x of (await liste()).sort((a, b) => b.vu - a.vu).slice(GARDES)) await oublier(x.id);
}

/** Met la copie d'un tableau à jour : seule la suite est téléchargée. Rend la fiche, ou null si rien n'a pu se faire. */
export async function rafraichir(id, cle = '', vu) {
  const m = (await liste()).find(x => x.id === id), q = garde => `/copies/une?cle=${cle}&id=${encodeURIComponent(id)}&garde=${encodeURIComponent(garde)}`;
  let r; try { r = await fetch(q(m ? `${m.id}~${m.n}~${m.sceau}` : '')); if (!r.ok) return null; r = await r.json(); } catch { return null; }
  if (r.la) { const c = await copie(id); if (c?.sceau === m.sceau && c.journal.length === r.la) r.journal = c.journal.concat(r.journal); else { await oublier(id); return m ? rafraichir(id, cle, vu) : null; } }
  await garder(id, r, vu ?? m?.vu); return r.fiche;
}
