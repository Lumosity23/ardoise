// Entourer ses traits avec le bouton du stylet, puis les déplacer ou les effacer. Comme le lasso des notes.
const dedans = ([x, y], l) => { let oui = false; for (let i = 0, j = l.length - 1; i < l.length; j = i++) { const [a, b] = l[i], [c, d] = l[j]; if (b > y !== d > y && x < (c - a) * (y - b) / (d - b) + a) oui = !oui; } return oui; };

/** `eleve` : ce que l'élève a posé. `zoom()` : celui de l'écran. `changer(ids, neufs)` remplace ces objets par d'autres, en une seule fois à annuler ; rend les nouveaux ids. */
export function creerLasso({ calque, eleve, zoom, changer }) {
  const faire = nom => { const el = document.createElementNS('http://www.w3.org/2000/svg', 'path'); el.setAttribute('class', nom); return el; };
  const boucle = faire('lasso'), cadre = faire('lasso choix'); let ids = [], boite = null, trace = [];
  const tirer = (el, l) => { if (!l.length) return el.remove(); el.setAttribute('d', `M${l.map(p => p.map(v => v.toFixed(1)).join(' ')).join('L')}Z`); calque.append(el); };
  function choisir(l) {
    ids = l.filter(id => eleve.has(id)); const b = ids.map(id => eleve.get(id).boite), m = 8 / zoom();
    boite = ids.length ? { x: Math.min(...b.map(q => q.x)) - m, y: Math.min(...b.map(q => q.y)) - m, X: Math.max(...b.map(q => q.x + q.w)) + m, Y: Math.max(...b.map(q => q.y + q.h)) + m } : null;
    cadre.removeAttribute('transform'); tirer(cadre, boite ? [[boite.x, boite.y], [boite.X, boite.y], [boite.X, boite.Y], [boite.x, boite.Y]] : []);
  }
  const glisse = (dx, dy) => ids.forEach(id => { const el = eleve.get(id)?.el; if (el) el.style.translate = dx || dy ? `${dx}px ${dy}px` : ''; });
  return {
    get choisis() { return ids; }, oublier: () => { glisse(0, 0); choisir([]); },
    contient: p => !!boite && p.x > boite.x && p.x < boite.X && p.y > boite.y && p.y < boite.Y,
    entourer(p) { trace.push([p.x, p.y]); tirer(boucle, trace); },
    fermer() {
      const l = trace; trace = []; boucle.remove(); if (l.length < 3) return choisir([]);
      choisir([...eleve.values()].filter(o => o.t === 'trait' ? o.pts.filter(q => dedans(q, l)).length > o.pts.length * .7 : dedans([o.boite.x + o.boite.w / 2, o.boite.y + o.boite.h / 2], l)).map(o => o.id));
    },
    abandonner() { trace = []; boucle.remove(); glisse(0, 0); cadre.removeAttribute('transform'); },
    deplacer(dx, dy) { glisse(dx, dy); cadre.setAttribute('transform', `translate(${dx} ${dy})`); },
    poser(dx, dy) { glisse(0, 0); const r = v => Math.round(v * 10) / 10; choisir(changer(ids, o => o.t === 'trait' ? { ...o, pts: o.pts.map(([x, y, ...f]) => [r(x + dx), r(y + dy), ...f]) } : { ...o, x: r(o.x + dx), y: r(o.y + dy) })); },
    effacer() { const l = ids; choisir([]); changer(l, null); },
  };
}
