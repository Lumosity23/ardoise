// La mini-carte : tout le tableau sur une petite ardoise, avec un cadre autour de ce qu'on voit. La même que sur les feuilles infinies de l'app
// (lib/atlas/canvas/mini_map.dart). On touche un endroit pour y aller, ou on tire le cadre. Elle s'en va pendant qu'on écrit.
const MARGE = 14, MOINDRE = .01, PATIENCE = 1200;
const borne = (v, a, b) => Math.max(a, Math.min(b, v));

/** Comment le tableau se pose sur la carte : tout, aussi grand que possible ; s'il est trop vaste, ce qui entoure (cx, cy). */
export function placer(tout, w, h, cx, cy) {
  const e = Math.min(.12, (w - 2 * MARGE) / Math.max(tout.w, 1), (h - 2 * MARGE) / Math.max(tout.h, 1));
  if (e >= MOINDRE) return { e, x: w / 2 - (tout.x + tout.w / 2) * e, y: h / 2 - (tout.y + tout.h / 2) * e };
  const m = MARGE / MOINDRE, milieu = (c, de, a, cote) => a - de <= cote ? (de + a) / 2 : borne(c, de + cote / 2, a - cote / 2);
  return { e: MOINDRE, x: w / 2 - milieu(cx, tout.x - m, tout.x + tout.w + m, w / MOINDRE) * MOINDRE, y: h / 2 - milieu(cy, tout.y - m, tout.y + tout.h + m, h / MOINDRE) * MOINDRE };
}

/** `objets()` rend ce que le prof a posé, `eleve()` les traits et les textes de l'élève, `vue()` ce qu'on voit, `regarder(x, y, vite)` centre l'écran sur un point. */
export function creerCarte({ objets, eleve, vue, regarder }) {
  const el = document.createElement('div'); el.id = 'carte'; el.setAttribute('role', 'button'); el.setAttribute('aria-label', 'Mini-carte du tableau'); el.className = 'partie';
  const toile = document.createElement('canvas'), cadre = document.createElement('i'); el.append(toile, cadre); document.body.append(el);
  let tout = null, place = null, signe = '', loin = false, retour = 0, tenu = null, W = 0, H = 0;

  const signature = () => { let n = 0; for (const o of objets()) if (o.vu && !o.retire) n++; return n + ' ' + eleve().size + ' ' + innerWidth; };
  function relever() {
    signe = signature(); W = Math.min(224, innerWidth * .36); H = W * .53; el.style.width = W + 'px'; el.style.height = H + 'px';
    let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity; const poses = [];
    const compter = b => { x0 = Math.min(x0, b.x); y0 = Math.min(y0, b.y); x1 = Math.max(x1, b.x + b.w); y1 = Math.max(y1, b.y + b.h); };
    for (const o of objets()) { if (!o.vu || o.retire || o.fig || !o.solide || o.type === 'hud') continue; const b = o.boite; if (!(b.w > 0)) continue; compter(b); poses.push([o, b]); }
    for (const o of eleve().values()) { const b = o.boite; if (b.w > 0) compter(b); }
    tout = x1 > x0 ? { x: x0, y: y0, w: x1 - x0, h: y1 - y0, poses } : null; place = null; bouger();
  }
  function dessiner() {
    const d = Math.min(3, devicePixelRatio || 1); toile.width = W * d; toile.height = H * d; const g = toile.getContext('2d'), { e, x, y } = place; g.setTransform(d, 0, 0, d, 0, 0);
    const dedans = b => (b.x + b.w) * e + x > 0 && b.x * e + x < W && (b.y + b.h) * e + y > 0 && b.y * e + y < H;
    for (const [o, b] of tout.poses) if (dedans(b) && !['texte', 'formule', 'étiquette'].includes(o.type)) { g.fillStyle = '#39414C'; g.fillRect(b.x * e + x, b.y * e + y, b.w * e, b.h * e); }
    for (const [o, b] of tout.poses) {
      if (!dedans(b) || !['texte', 'formule', 'étiquette'].includes(o.type)) continue;
      const t = +/([\d.]+)px/.exec(o.el?.style.fontSize ?? '')?.[1] || 26, n = Math.max(1, Math.round(b.h / (t * 1.4))), pas = b.h / n * e, fort = t >= 40; g.fillStyle = fort ? '#F3F4F1' : 'rgba(213,218,224,.72)';
      for (let i = 0; i < n; i++) g.fillRect(b.x * e + x, b.y * e + y + pas * (i + .3), b.w * e * (n > 1 && i === n - 1 ? .6 : 1), Math.max(fort ? 1.2 : .7, pas * .42));
    }
    g.strokeStyle = '#A9B6FF'; g.lineWidth = .8; g.lineCap = g.lineJoin = 'round'; g.beginPath(); const saut = (.7 / e) ** 2;
    for (const o of eleve().values()) {
      const b = o.boite; if (!dedans(b)) continue; if (o.t !== 'trait') { g.rect(b.x * e + x, b.y * e + y + b.h * e * .3, b.w * e, .7); continue; }
      let p = o.pts[0]; g.moveTo(p[0] * e + x, p[1] * e + y); for (const q of o.pts) if ((q[0] - p[0]) ** 2 + (q[1] - p[1]) ** 2 >= saut) g.lineTo((p = q)[0] * e + x, p[1] * e + y);
      const f = o.pts.at(-1); g.lineTo(f[0] * e + x + .1, f[1] * e + y);
    }
    g.stroke();
  }
  /** Le cadre ne sort jamais de la carte, et reste assez grand pour être attrapé. */
  function cadreDe(v) { const w = borne(v.w * place.e, 18, W - 6), h = borne(v.h * place.e, 14, H - 6), cx = (v.x + v.w / 2) * place.e + place.x, cy = (v.y + v.h / 2) * place.e + place.y; return { x: borne(cx - w / 2, 3, W - 3 - w), y: borne(cy - h / 2, 3, H - 3 - h), w, h }; }
  /** À chaque mouvement de la vue. */
  function bouger() {
    if (!tout) return void el.classList.add('partie');
    const v = vue(), n = 20, utile = v.x - n > tout.x || v.y - n > tout.y || v.x + v.w + n < tout.x + tout.w || v.y + v.h + n < tout.y + tout.h;
    el.classList.toggle('partie', !utile || loin); if (!utile || loin) return;
    const cx = v.x + v.w / 2, cy = v.y + v.h / 2, p = placer(tout, W, H, cx, cy);
    // sur un très grand tableau, la carte ne glisse que quand le cadre approche du bord, et jamais sous le doigt
    const garde = place && place.e === p.e && (p.e > MOINDRE || tenu || (Math.abs(cx * place.e + place.x - W / 2) < W * .3 && Math.abs(cy * place.e + place.y - H / 2) < H * .3));
    if (!garde) { place = p; dessiner(); }
    const c = cadreDe(v); cadre.style.width = c.w + 'px'; cadre.style.height = c.h + 'px'; cadre.style.transform = `translate(${c.x}px,${c.y}px)`;
  }
  const point = e => { const r = el.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top]; };
  el.addEventListener('pointerdown', e => {
    e.stopPropagation(); e.preventDefault(); if (!place) return; el.setPointerCapture(e.pointerId); const [px, py] = point(e), v = vue(), c = cadreDe(v), sur = px >= c.x && px <= c.x + c.w && py >= c.y && py <= c.y + c.h;
    tenu = { id: e.pointerId, px, py, bouge: false, dx: sur ? v.x + v.w / 2 - (px - place.x) / place.e : 0, dy: sur ? v.y + v.h / 2 - (py - place.y) / place.e : 0 };
  });
  el.addEventListener('pointermove', e => {
    if (tenu?.id !== e.pointerId) return; const [px, py] = point(e); if (!tenu.bouge && Math.hypot(px - tenu.px, py - tenu.py) < 5) return;
    tenu.bouge = true; regarder((px - place.x) / place.e + tenu.dx, (py - place.y) / place.e + tenu.dy, true);
  });
  const lacher = e => { if (tenu?.id !== e.pointerId) return; const t = tenu; tenu = null; if (e.type === 'pointerup' && !t.bouge) regarder((t.px - place.x) / place.e, (t.py - place.y) / place.e, false); else bouger(); };
  el.addEventListener('pointerup', lacher); el.addEventListener('pointercancel', lacher);

  return {
    bouger, relever,
    /** À appeler de temps en temps : ne refait la carte que si le tableau a changé. */
    verifier() { if (!loin && !tenu && signature() !== signe) relever(); },
    ecrit(oui) { clearTimeout(retour); if (oui) { if (!loin) { loin = true; bouger(); } } else retour = setTimeout(() => { loin = false; relever(); }, PATIENCE); },
  };
}
