// Ctrl+F sur le tableau : ce que Claude a écrit, ce que l'élève a tapé, ses calculs lus, et le texte des PDF posés.
export const simple = s => s.normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[’‘]/g, "'").replace(/[\s\u00a0\u202f]+/g, ' ').toLowerCase();
const CHIFFRES = { '₀': 0, '₁': 1, '₂': 2, '₃': 3, '₄': 4, '₅': 5, '₆': 6, '₇': 7, '₈': 8, '₉': 9 }, plat = s => simple(s).replace(/[₀-₉]/g, c => CHIFFRES[c]);

/** `sources()` rend [{ texte, boite }] ; `fichiers()` rend [{ nom, boite }] ; `montrer(boite)` y va. */
export function creerRecherche({ sources, fichiers, montrer, contenu, lireFichier }) {
  const textes = new Map(); let barre, champ, compte, marque, l = [], i = 0;
  const bouton = (nom, signe, fait) => { const b = document.createElement('button'); b.type = 'button'; b.title = nom; b.setAttribute('aria-label', nom); b.textContent = signe; b.addEventListener('click', fait); barre.append(b); };
  function construire() {
    barre = document.createElement('div'); barre.id = 'recherche'; barre.setAttribute('role', 'search'); barre.hidden = true;
    champ = document.createElement('input'); champ.type = 'text'; champ.placeholder = 'Chercher sur ce tableau'; champ.setAttribute('aria-label', 'Chercher sur ce tableau'); champ.enterKeyHint = 'search'; champ.autocomplete = 'off'; champ.spellcheck = false;
    compte = document.createElement('span'); compte.setAttribute('role', 'status'); barre.append(champ, compte);
    bouton('Précédent', '↑', () => passer(-1)); bouton('Suivant', '↓', () => passer(1)); bouton('Fermer', '✕', fermer);
    champ.addEventListener('input', () => chercher(true)); champ.addEventListener('keydown', e => { e.stopPropagation(); if (e.key === 'Escape') { e.preventDefault(); fermer(); } else if (e.key === 'Enter') { e.preventDefault(); passer(e.shiftKey ? -1 : 1); } else if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'f') { e.preventDefault(); champ.select(); } });
    for (const t of ['pointerdown', 'wheel']) barre.addEventListener(t, e => e.stopPropagation());
    marque = document.createElement('div'); marque.className = 'trouve'; marque.hidden = true; contenu.append(marque); document.body.append(barre);
  }
  function chercher(neuf) {
    charger();
    const q = plat(champ.value).trim(); if (neuf) i = 0;
    l = q ? [...sources(), ...fichiers().map(f => ({ texte: textes.get(f.nom) ?? '', boite: f.boite }))].filter(s => s.boite.w && plat(s.texte).includes(q)).sort((a, b) => a.boite.y - b.boite.y || a.boite.x - b.boite.x) : [];
    i = Math.min(i, Math.max(0, l.length - 1)); compte.textContent = !q ? '' : l.length ? `${i + 1} / ${l.length}` : 'Rien trouvé'; pointer();
  }
  function pointer() { const s = l[i]; marque.hidden = !s; if (!s) return; const b = s.boite; Object.assign(marque.style, { left: b.x - 8 + 'px', top: b.y - 6 + 'px', width: b.w + 16 + 'px', height: b.h + 12 + 'px' }); montrer(b); }
  function passer(d) { chercher(false); if (!l.length) return; i = (i + d + l.length) % l.length; compte.textContent = `${i + 1} / ${l.length}`; pointer(); }
  function fermer() { barre.hidden = true; marque.hidden = true; champ.blur(); }
  /** Le texte d'un PDF posé pendant la recherche compte aussi. */
  async function charger() {
    const neufs = fichiers().filter(f => !textes.has(f.nom)); if (!neufs.length) return; for (const f of neufs) textes.set(f.nom, '');
    await Promise.all(neufs.map(async f => textes.set(f.nom, await lireFichier(f.nom).catch(() => '')))); if (!barre.hidden && champ.value) chercher(false);
  }
  function ouvrir() { if (!barre) construire(); barre.hidden = false; champ.focus(); champ.select(); chercher(false); }
  return { ouvrir, fermer };
}
