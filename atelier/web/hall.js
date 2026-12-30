// Le hall : naviguer dans les dossiers, ouvrir, créer, ranger.
const $ = s => document.querySelector(s);
const params = new URLSearchParams(location.search), cle = params.get('cle') ?? '', suffixe = params.has('tablette') ? '&tablette' : '';
const url = (chemin, q = {}) => `${chemin}?${new URLSearchParams({ cle, ...q })}`;
const el = (tag, cls, txt, parent) => { const e = document.createElement(tag); if (cls) e.className = cls; if (txt != null) e.textContent = txt; parent?.append(e); return e; };
const COULEURS = ['violet', 'vert', 'orange', 'bleu', 'rose', 'gris'];
let D = { dossiers: [], ardoises: [], fichiers: [], travail: [] };

const ou = () => { const id = location.hash.slice(1); return D.dossiers.some(d => d.id === id) ? id : null; };
const aller = id => { $('#cherche').value = ''; if ((id ?? '') === location.hash.slice(1)) dessiner(); else location.hash = id ?? ''; };
const duree = s => s < 60 ? '' : s < 3600 ? `${Math.floor(s / 60)} min` : `${Math.floor(s / 3600)} h ${String(Math.floor(s / 60) % 60).padStart(2, '0')}`;
const heure = h => new Date(h).toLocaleTimeString('fr-BE', { hour: '2-digit', minute: '2-digit' });
function jour(h) {
  const m = d => new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime(), n = Math.round((m(new Date()) - m(new Date(h))) / 864e5);
  return n === 0 ? 'aujourd’hui' : n === 1 ? 'hier' : new Date(h).toLocaleDateString('fr-BE', { weekday: 'short', day: 'numeric', month: 'short' });
}
const plat = s => s.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();

let msgT;
function dire(texte) { const m = $('#message'); m.textContent = texte; m.hidden = !texte; clearTimeout(msgT); if (texte) msgT = setTimeout(() => dire(''), 7000); }
async function demander(chemin, q, corps) {
  let r; try { r = await fetch(url(chemin, q), corps == null ? {} : { method: 'POST', body: corps instanceof Blob ? corps : JSON.stringify(corps) }); } catch { throw new Error('L’Ardoise ne répond pas. Demande à Claude de la rouvrir.'); }
  if (!r.ok) throw new Error(await r.text()); return r.json();
}
async function charger() { try { D = await demander('/hall/donnees'); dessiner(); } catch (e) { dire(e.message); } }
async function agir(corps) { try { await demander('/hall/action', {}, corps); await charger(); return true; } catch (e) { dire(e.message); return false; } }
const versTableau = () => { location.href = `/?cle=${encodeURIComponent(cle)}${suffixe}`; };
async function ouvrir(id) { try { await demander('/hall/action', {}, { quoi: 'ouvrir', id }); versTableau(); } catch (e) { dire(e.message); } }
async function deposer(liste) {
  const dans = ou() ?? ''; let rate = '';
  for (const f of liste) { dire(`J’ajoute « ${f.name} »…`); try { await demander('/hall/depot', { nom: f.name, dans }, f); } catch (e) { rate = `« ${f.name} » : ${e.message}`; } }
  await charger(); dire(rate);
}

/** Tout ce qu'un dossier contient, ses sous-dossiers compris. */
function contenu(id, vus = new Set()) {
  if (vus.has(id)) return { ardoises: [], fichiers: [] }; vus.add(id);
  const r = { ardoises: D.ardoises.filter(a => a.dans === id), fichiers: D.fichiers.filter(f => f.dans === id) };
  for (const d of D.dossiers.filter(d => d.dans === id)) { const c = contenu(d.id, vus); r.ardoises.push(...c.ardoises); r.fichiers.push(...c.fichiers); }
  return r;
}
function chemin(id) { const l = []; for (let d = D.dossiers.find(k => k.id === id); d && !l.includes(d); d = D.dossiers.find(k => k.id === d.dans)) l.unshift(d); return l; }

// ---------------------------------------------------------------- glisser une carte dans un dossier

let tenu = null;
function recevoir(e, dans) {
  e.addEventListener('dragover', v => { if (!tenu || (tenu.type === 'dossier' && tenu.id === dans)) return; v.preventDefault(); e.classList.add('cible'); });
  e.addEventListener('dragleave', () => e.classList.remove('cible'));
  e.addEventListener('drop', v => { e.classList.remove('cible'); if (!tenu) return; v.preventDefault(); v.stopPropagation(); agir({ quoi: 'ranger', ...tenu, dans }); });
}

function carte(type, o, sous, remplir, ouvre) {
  const c = el('article', `carte ${type}${type === 'dossier' ? ' c-' + o.couleur : ''}${o.ici ? ' ici' : ''}`), b = el('button', 'ouvre', null, c); b.type = 'button';
  remplir(el('span', 'image', null, b)); el('span', 'nom', o.nom, b); const s = el('span', 'sous', null, b); sous.filter(Boolean).forEach((x, i) => { if (i) s.append(' · '); s.append(x); });
  b.addEventListener('click', ouvre);
  const p = el('button', 'plus', '⋯', c); p.type = 'button'; p.setAttribute('aria-label', `Ranger ou modifier « ${o.nom} »`); p.addEventListener('click', () => modifier(type, o));
  c.draggable = true;
  c.addEventListener('dragstart', v => { tenu = { type, id: o.id }; v.dataTransfer.effectAllowed = 'move'; v.dataTransfer.setData('text/plain', o.nom); setTimeout(() => c.classList.add('part')); });
  c.addEventListener('dragend', () => { tenu = null; c.classList.remove('part'); });
  if (type === 'dossier') recevoir(c, o.id);
  return c;
}
const compte = (n, mot) => n ? `${n} ${mot}${n > 1 ? 's' : ''}` : '';
const vert = p => p ? el('b', '', `✓ ${p.faits}/${p.total}`) : null;
const cartes = {
  dossier(d) {
    const c = contenu(d.id), progs = new Map(c.ardoises.filter(a => a.progres).map(a => [a.matiere, a.progres])), n = c.ardoises.length + c.fichiers.length;
    return carte('dossier', d, [progs.size === 1 ? vert([...progs.values()][0]) : null, duree(c.ardoises.reduce((s, a) => s + a.temps, 0)), n ? '' : 'vide', n && !c.ardoises.length ? compte(c.fichiers.length, 'fichier') : ''], i => { i.innerHTML = '<svg viewBox="0 0 218 142" preserveAspectRatio="none" aria-hidden="true"><path vector-effect="non-scaling-stroke" d="M2 14q0-10 10-10h56q6 0 9 5l8 13h121q10 0 10 10v98q0 10-10 10H12q-10 0-10-10z"/></svg>'; }, () => aller(d.id));
  },
  ardoise(a) {
    return carte('ardoise', a, [a.fin ? jour(a.fin) : 'pas commencée', duree(a.temps)], i => { if (a.fin) { const m = el('img', '', null, i); m.alt = ''; m.loading = 'lazy'; m.draggable = false; m.onerror = () => m.remove(); m.src = url('/hall/miniature', { id: a.id, v: a.fin }); } }, () => ouvrir(a.id));
  },
  fichier(f) {
    const lien = url('/hall/fichier', { id: f.id });
    return carte('fichier', f, [f.ext.toUpperCase()], i => { if (/^(png|jpe?g|webp|gif)$/.test(f.ext)) { const m = el('img', '', null, i); m.alt = ''; m.loading = 'lazy'; m.draggable = false; m.src = lien; } else i.textContent = f.ext; }, () => window.open(lien, '_blank', 'noopener'));
  },
};

function dessiner() {
  const id = ou(), q = plat($('#cherche').value.trim()), G = $('#grille'), C = $('#chemin'); G.replaceChildren(); C.replaceChildren();
  const pas = chemin(id);
  if (id) { const b = el('button', '', 'Tes dossiers', C); b.type = 'button'; b.addEventListener('click', () => aller(null)); recevoir(b, null); }
  pas.forEach((d, i) => { el('span', '', '›', C); if (i === pas.length - 1) el('h1', '', d.nom, C); else { const b = el('button', '', d.nom, C); b.type = 'button'; b.addEventListener('click', () => aller(d.id)); recevoir(b, d.id); } });
  if (!id) el('h1', '', 'Tes dossiers', C);
  const garde = o => q ? plat(o.nom).includes(q) : o.dans === id, abc = (a, b) => a.nom.localeCompare(b.nom, 'fr', { numeric: true });
  G.append(...D.dossiers.filter(garde).sort(abc).map(cartes.dossier), ...D.ardoises.filter(garde).sort((a, b) => (b.fin ?? Infinity) - (a.fin ?? Infinity)).map(cartes.ardoise), ...D.fichiers.filter(garde).sort(abc).map(cartes.fichier));
  if (!G.children.length) el('p', 'vide', q ? 'Rien ne porte ce nom.' : 'Ce dossier est vide. Crée une Ardoise, ou dépose un fichier ici.', G);
  const T = $('#travail'), L = T.querySelector('div'); L.replaceChildren(); T.hidden = !!id || !!q || !D.travail.length;
  for (const t of D.travail) { const b = el('button', '', null, L); b.type = 'button'; el('span', 'q', jour(t.debut), b); el('span', 'q', `${heure(t.debut)} → ${heure(t.fin)}`, b); el('span', '', t.nom, b); b.addEventListener('click', () => ouvrir(t.id)); }
}

// ---------------------------------------------------------------- créer, modifier

const F = $('#fenetre'), form = F.querySelector('form');
/** Une petite fenêtre : un nom, une couleur, un endroit. `faire` reçoit les valeurs. */
function demanderQuoi({ titre, nom, couleur, dossiers, dans, oui, defaire }, faire) {
  form.replaceChildren(); el('h2', '', titre, form); let n, s;
  if (nom != null) { n = el('input', '', null, el('label', '', 'Nom', form)); n.type = 'text'; n.value = nom; n.maxLength = 80; n.required = true; n.autocomplete = 'off'; }
  if (couleur) { const f = el('fieldset', '', null, form); for (const c of COULEURS) { const l = el('label', 'c-' + c, null, f), i = el('input', '', null, l); i.type = 'radio'; i.name = 'couleur'; i.value = c; i.checked = c === couleur; i.setAttribute('aria-label', c); el('i', '', null, l); } }
  if (dossiers) { s = el('select', '', null, el('label', '', 'Rangé dans', form)); el('option', '', 'Tes dossiers', s).value = ''; for (const d of dossiers) el('option', '', chemin(d.id).map(k => k.nom).join(' › '), s).value = d.id; s.value = dans ?? ''; }
  const bas = el('div', 'bas', null, form); const o = el('button', 'oui', oui, bas); o.type = 'submit'; const non = el('button', '', 'Annuler', bas); non.type = 'button'; non.addEventListener('click', () => F.close());
  if (defaire) { const d = el('button', 'defaire', 'Enlever le dossier', bas); d.type = 'button'; d.title = 'Ce qu’il contient remonte d’un étage'; d.addEventListener('click', () => { F.close(); defaire(); }); }
  form.onsubmit = e => { e.preventDefault(); if (n && !n.value.trim()) return n.focus(); F.close(); faire({ nom: n?.value.trim(), couleur: form.querySelector('[name=couleur]:checked')?.value, dans: s ? s.value || null : undefined }); };
  F.showModal(); (n ?? s ?? o).focus(); n?.select();
}
document.querySelectorAll('[data-creer]').forEach(b => b.addEventListener('click', () => {
  if (b.dataset.creer === 'dossier') demanderQuoi({ titre: 'Nouveau dossier', nom: '', couleur: COULEURS[D.dossiers.length % 5], oui: 'Créer' }, v => agir({ quoi: 'dossier', ...v, dans: ou() }));
  else demanderQuoi({ titre: 'Nouvelle Ardoise', nom: '', oui: 'Créer et ouvrir' }, async v => { try { await demander('/hall/action', {}, { quoi: 'nouvelle', nom: v.nom, dans: ou() }); versTableau(); } catch (e) { dire(e.message); } });
}));
function modifier(type, o) {
  const dedans = d => type === 'dossier' && chemin(d.id).some(k => k.id === o.id); // un dossier ne va pas dans lui-même
  demanderQuoi({ titre: o.nom, nom: type === 'ardoise' ? null : o.nom, couleur: type === 'dossier' ? o.couleur : null, dossiers: D.dossiers.filter(d => !dedans(d)), dans: o.dans, oui: 'Enregistrer', defaire: type === 'dossier' && (() => agir({ quoi: 'defaire', id: o.id })) }, async v => {
    if (v.nom && v.nom !== o.nom && !await agir({ quoi: 'renommer', type, id: o.id, nom: v.nom })) return;
    if (v.couleur && v.couleur !== o.couleur && !await agir({ quoi: 'couleur', id: o.id, couleur: v.couleur })) return;
    if (v.dans !== o.dans) await agir({ quoi: 'ranger', type, id: o.id, dans: v.dans });
  });
}

// ---------------------------------------------------------------- l'app : pages voisines, appareils, installation

document.querySelectorAll('.voisin').forEach(a => { if (cle) a.href = url(a.dataset.page); });
const appareil = async (route, corps) => { const r = await fetch(url('/appareils/' + route), { method: corps ? 'POST' : 'GET', headers: { 'x-ardoise': '1' }, body: corps && JSON.stringify(corps) }); if (!r.ok) throw new Error(await r.text()); return r.json(); };
async function montrerAppareils() {
  let d; try { d = await appareil('liste'); } catch { return; } $('#appareils').hidden = !d.installe || !!ou(); const L = $('#appareils ul'); L.replaceChildren();
  for (const a of d.liste) {
    const li = el('li', '', null, L); el('span', '', a.nom + (a.ici ? ' (celui-ci)' : ''), li); el('span', 'q', `vu ${jour(a.vu)}`, li);
    if (!a.ici) { const b = el('button', '', 'Retirer', li); b.type = 'button'; b.addEventListener('click', async () => { if (!confirm(`Retirer « ${a.nom} » ? Il faudra l’autoriser à nouveau.`)) return; try { await appareil('retirer', { id: a.id }); } catch (e) { dire(e.message); } montrerAppareils(); }); }
  }
}
$('#ajouter-appareil').addEventListener('click', async () => {
  let d; try { d = await appareil('lien', {}); } catch (e) { return dire(e.message); }
  form.replaceChildren(); form.onsubmit = null; el('h2', '', 'Ajouter un appareil', form); el('div', 'qr', null, form).innerHTML = d.svg; el('p', '', 'Scanne ce code avec l’appareil. Il sert une seule fois, pendant 10 minutes.', form);
  const bas = el('div', 'bas', null, form); el('button', 'oui', 'Fermer', bas).type = 'submit'; const b = el('button', '', 'Copier le lien', bas); b.type = 'button'; b.addEventListener('click', async () => { try { await navigator.clipboard.writeText(d.url); b.textContent = 'Copié'; } catch { b.textContent = 'Impossible de copier'; } });
  F.addEventListener('close', montrerAppareils, { once: true }); F.showModal();
});
let invite = null;
addEventListener('beforeinstallprompt', e => { e.preventDefault(); invite = e; $('#installer').hidden = false; });
addEventListener('appinstalled', () => { $('#installer').hidden = true; });
$('#installer').addEventListener('click', () => invite?.prompt());
navigator.serviceWorker?.register('/sw.js').catch(() => {});
addEventListener('hashchange', montrerAppareils); montrerAppareils();

$('#fichier').addEventListener('change', e => { deposer([...e.target.files]); e.target.value = ''; });
addEventListener('dragover', e => { if (e.dataTransfer?.types.includes('Files')) e.preventDefault(); });
addEventListener('drop', e => { if (e.dataTransfer?.files.length) { e.preventDefault(); deposer([...e.dataTransfer.files]); } });
$('#cherche').addEventListener('input', dessiner);
addEventListener('hashchange', dessiner);
addEventListener('pageshow', e => { if (e.persisted) charger(); });
charger();
