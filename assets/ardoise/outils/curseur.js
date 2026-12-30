/*
t.curseur(nom, options, fn) — un curseur que l'élève bouge ; fn(valeur) redessine tout de suite.

Options : celles de placement, et min (0), max (10), pas (0.1), depart, unite ('cm').
fn est aussi appelée une fois au début avec la valeur de départ. Dedans, change les dessins avec .maj({ … }).
Rend l'élément ; .valeur() donne la valeur actuelle.

Exemple :
  const g = t.figure({ w: 480, h: 240, x: [0, 6.3], y: [-3, 3], axes: true });
  const c = g.courbe(x => Math.sin(x), 0, 6.3, { couleur: 'rouge' });
  t.curseur('amplitude', { min: 0, max: 3, depart: 1 }, a => c.maj({ f: x => a * Math.sin(x) }));
*/
export default (t, L, lib) => (nom, o = {}, fn) => {
  const { min = 0, max = 10, pas = .1, depart = min, unite = '', ...place } = o; let v = depart;
  const ecrit = x => String(+(+x).toFixed(4)).replace('.', ',') + (unite ? ' ' + unite : '');
  const h = t.html({ w: 520, ...place }, el => {
    const n = document.createElement('span'), i = document.createElement('input'), s = document.createElement('b');
    el.style.cssText += 'display:flex;align-items:center;gap:16px;font-size:22px'; t.compose(nom, n); s.textContent = ecrit(v);
    Object.assign(i, { type: 'range', min, max, step: pas, value: v }); i.setAttribute('aria-label', nom); i.style.flex = '1'; s.style.minWidth = '4.5em'; el.append(n, i, s);
    t.quand(i, 'input', e => { v = +e.target.value; s.textContent = ecrit(v); fn?.(v); });
  });
  fn?.(v); h.valeur = () => v; return h;
};
