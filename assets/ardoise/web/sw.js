// La page du tableau, gardée sur l'appareil : elle s'ouvre tout de suite, et sans réseau. Ce que le serveur écrit ici : la version, les fichiers, et la règle de sécurité de la page.
const VERSION = '__VERSION__', REGLE = `__REGLE__`, COQUE = __COQUE__, PAGE = `ardoise-${VERSION}`, FICHIERS = 'ardoise-fichiers';
const HORS = `<!DOCTYPE html><html lang="fr"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Ardoise</title><body style="font:18px/1.5 system-ui;margin:15vh auto;max-width:26em;padding:0 24px;color:#23262b;background:#fdfdfc"><h1>Pas de réseau</h1><p>Cette page a besoin d’internet. Elle revient dès que tu es connecté.</p><button onclick="location.reload()" style="font:inherit;padding:10px 20px">Réessayer</button>`;
const hors = () => new Response(HORS, { status: 503, headers: { 'content-type': 'text/html; charset=utf-8' } });
self.addEventListener('install', e => e.waitUntil(caches.open(PAGE).then(c => c.addAll(['/', ...COQUE])).then(() => self.skipWaiting())));
self.addEventListener('activate', e => e.waitUntil(caches.keys().then(l => Promise.all(l.filter(n => n !== PAGE && n !== FICHIERS).map(n => caches.delete(n)))).then(() => self.clients.claim())));

/** La règle est remise à chaque fois : un script du tableau peut écrire dans ce cache, il ne doit pas pouvoir l'enlever. */
async function tableau(req, frais) {
  const garde = async () => { const r = await (await caches.open(PAGE)).match('/'); return r && new Response(r.body, { headers: { 'content-type': 'text/html; charset=utf-8', 'content-security-policy': REGLE, 'x-frame-options': 'DENY', 'referrer-policy': 'no-referrer', 'x-content-type-options': 'nosniff' } }); };
  if (!frais) { const r = await garde(); if (r) return r; }
  try { return await fetch(req); } catch { return await garde() ?? hors(); }
}
/** Rien de gardé ici ne sert aux autres pages (le hall, la page de Claude) : un script du tableau aurait pu y toucher. */
async function piece(e, u) {
  const c = e.clientId && await self.clients.get(e.clientId), ou = c && new URL(c.url).pathname, img = u.pathname.startsWith('/fichiers/');
  if (ou !== '/' && !(img && ou === '/copies')) return fetch(e.request);
  if (u.pathname.startsWith('/web/')) return await (await caches.open(PAGE)).match(e.request) ?? fetch(e.request);
  const k = await caches.open(FICHIERS);
  try { const r = await fetch(e.request); if (r.status === 200) await k.put(e.request, r.clone()).catch(() => {}); return r; } // le serveur d'abord : une image peut avoir changé
  catch (x) { const r = await k.match(e.request); if (r) return r; throw x; }
}
self.addEventListener('fetch', e => {
  const u = new URL(e.request.url); if (e.request.method !== 'GET' || u.origin !== self.location.origin) return;
  if (e.request.mode === 'navigate') return e.respondWith(u.pathname === '/' && !u.searchParams.has('coulisse') ? tableau(e.request, u.searchParams.has('frais')) : fetch(e.request).catch(hors));
  if (/^\/(web|fichiers|outils\/libs)\//.test(u.pathname)) e.respondWith(piece(e, u));
});
