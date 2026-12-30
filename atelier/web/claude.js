// La session de Claude : est-il là, le lancer, le fermer.
const $ = s => document.querySelector(s), cle = new URLSearchParams(location.search).get('cle'), suite = cle ? '?cle=' + encodeURIComponent(cle) : '';
for (const a of document.querySelectorAll('a[href]')) a.href = a.getAttribute('href') + suite;
async function demander(route, post, corps = {}) { let r; try { r = await fetch(route + suite, { method: post ? 'POST' : 'GET', headers: { 'x-ardoise': '1' }, body: post ? JSON.stringify(corps) : undefined }); } catch { throw new Error('Pas de réseau. Je réessaie.'); } if (!r.ok) throw new Error(await r.text()); return r.json(); }
let occupe = '', depart = 0;
const depuis = t => { const m = Math.round((Date.now() - t) / 60e3); return m < 1 ? 'à l’instant' : m < 60 ? `il y a ${m} min` : `il y a ${Math.floor(m / 60)} h ${String(m % 60).padStart(2, '0')}`; };
function dessiner(p, s) {
  const la = p.etat !== 'absent', arrive = !la && s.marche && Date.now() - s.depuis < 4 * 60e3, bloque = !la && s.marche && !arrive;
  document.body.dataset.etat = occupe || arrive ? 'prepare' : p.etat;
  $('#titre').textContent = occupe || (arrive ? 'Claude arrive…' : p.etat === 'attend' ? 'Claude est prêt' : la ? p.phrase || 'Claude travaille' : bloque ? 'Claude ne répond pas' : 'Claude n’est pas là');
  $('#detail').textContent = la ? `Il est sur « ${p.seance} »${s.marche ? `, lancé ${depuis(s.depuis)}` : ', depuis une session ouverte ailleurs (ton PC)'}.`
    : arrive ? 'Il lit le guide et ton tableau. Tu peux déjà écrire, il verra tout.' : bloque ? 'Sa session tourne, mais il n’écoute plus. Relance-la.'
    : !s.branche ? 'Il se lance depuis le terminal de ton PC.' : !s.connecte ? 'Son compte n’est pas encore relié au serveur.' 
    : s.fils?.includes(p.id) ? `Il peut reprendre « ${p.seance} » là où vous en étiez, ou repartir de zéro.` : `Lance-le, et il te rejoint sur « ${p.seance} ». Il se fermera quand tu ouvriras un autre cours.`;
  const m = s.modeles?.[p.id]; if (m && (s.marche || s.fils?.includes(p.id))) $('#detail').textContent += ` Modèle : ${m}.`;
  const suite = !!s.fils?.includes(p.id); $('#lancer').textContent = suite ? 'Reprendre avec Claude' : 'Lancer Claude';
  $('#vers-tableau').hidden = !la && !arrive; $('#lancer').hidden = la || s.marche || !s.connecte; $('#fermer').hidden = !s.marche; $('#relancer').hidden = !s.marche && (la || !s.connecte || !suite);
  $('#modele').hidden = $('#relancer').hidden && ($('#lancer').hidden || suite);
  for (const b of document.querySelectorAll('.choix button')) b.disabled = !!occupe;
}
let D = null;
/** La même liste que « /model » ; si elle manque, les trois noms de la page suffisent. */
async function remplir() { let l; try { l = await demander('/claude/modeles'); } catch { return; } if (!l.length) return; const q = $('#quel'), avant = q.value, opt = m => { const o = document.createElement('option'); o.value = m.valeur; o.textContent = m.nom; return o; }, vieux = document.createElement('optgroup'); vieux.label = 'Versions d’avant'; q.replaceChildren(...l.filter(m => !m.ancien).map(opt)); vieux.append(...l.filter(m => m.ancien).map(opt)); if (vieux.children.length) q.append(vieux); if (l.some(m => m.valeur === avant)) q.value = avant; }
async function voir() { try { const [p, s] = await Promise.all([demander('/presence'), demander('/claude/etat')]); D = [p, s]; dessiner(p, s); if (!occupe) $('#avis').textContent = ''; } catch (e) { $('#avis').textContent = e.message; } }
async function agir(route, dit) { if (occupe) return; occupe = dit; if (D) dessiner(...D); let souci = ''; try { await demander('/claude/' + route, true, route === 'fermer' ? {} : { modele: $('#quel').value }); } catch (e) { souci = e.message; } occupe = ''; await voir(); if (souci) $('#avis').textContent = souci; }
$('#lancer').addEventListener('click', () => agir('lancer', 'Je lance Claude…'));
$('#relancer').addEventListener('click', () => { if (confirm('Commencer une nouvelle session ? Claude oublie votre conversation sur ce cours. Ton tableau ne change pas.')) agir('relancer', 'Je relance Claude…'); });
$('#fermer').addEventListener('click', () => { if (confirm('Fermer la session de Claude ? Tu pourras la reprendre plus tard.')) agir('fermer', 'Je ferme la session…'); });
remplir(); await voir(); setInterval(() => { if (!document.hidden && !occupe) voir(); }, 4000);
