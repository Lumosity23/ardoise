// L'arrivée d'un nouvel appareil : le code est après le # de l'adresse, il ne part au serveur qu'au clic.
const $ = s => document.querySelector(s), code = location.pathname === '/entrer' ? location.hash.slice(1) : '';
if (code) { $('#avis').textContent = 'Tu pourras ouvrir tes Ardoises d’ici sans rien retaper.'; $('#oui').hidden = false; }
// Le QR code scanné par un téléphone ouvre le navigateur : l'app est sans doute là, elle prend la suite (« ; wv » : on est déjà dans l'app).
const ua = navigator.userAgent;
if (code && /Android/.test(ua) && !/; wv\)/.test(ua)) { $('#app').hidden = false; $('#vers-app').href = `ardoise:///entrer?lien=${encodeURIComponent(location.href)}`; $('#avis').textContent = 'Ouvre l’app Ardoise pour relier cet appareil.'; $('#oui').textContent = 'Rester dans le navigateur'; $('#oui').classList.remove('oui'); }
$('#oui').addEventListener('click', async () => {
  $('#oui').disabled = true; let r; try { r = await fetch('/entrer', { method: 'POST', body: JSON.stringify({ code }) }); } catch { $('#avis').textContent = 'Pas de réseau. Réessaie.'; $('#oui').disabled = false; return; }
  if (r.ok) location.replace('/hall'); else { $('#avis').textContent = await r.text() + ' Demandes-en un autre dans « Ajouter un appareil ».'; $('#oui').hidden = true; }
});
