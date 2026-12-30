// La coulisse : un Chrome sans fenêtre où le tableau est reconstruit depuis le journal.
// Sert à répéter un script avant de le montrer, et à photographier le tableau pour Claude.
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';

const CHROME = process.env.ARDOISE_CHROME || 'google-chrome';

export class Chrome {
  #n = 0; #att = new Map(); #evts = new Map();
  static async lancer(args = []) {
    const c = new Chrome(); c.dossier = mkdtempSync(path.join(tmpdir(), 'ardoise-chrome-'));
    c.proc = spawn(CHROME, ['--headless=new', '--remote-debugging-port=0', `--user-data-dir=${c.dossier}`, '--no-first-run', '--no-default-browser-check', '--disable-extensions', '--disable-background-networking', '--disable-sync', '--hide-scrollbars', '--mute-audio', '--force-color-profile=srgb', '--enable-unsafe-swiftshader', ...(process.env.ARDOISE_CHROME_OPTIONS ?? '').split(' ').filter(Boolean), ...args, 'about:blank'], { stdio: ['ignore', 'ignore', 'pipe'] });
    const ws = await new Promise((ok, ko) => {
      let s = ''; const t = setTimeout(() => ko(new Error('Chrome ne démarre pas')), 15000);
      c.proc.stderr.on('data', d => { s += d; const m = /DevTools listening on (ws:\S+)/.exec(s); if (m) { clearTimeout(t); ok(m[1]); s = ''; } });
      c.proc.on('error', ko); c.proc.on('exit', () => ko(new Error('Chrome s’est arrêté : ' + s.slice(-300))));
    });
    const { host } = new URL(ws), pages = await (await fetch(`http://${host}/json/list`)).json();
    c.ws = new WebSocket(pages.find(p => p.type === 'page').webSocketDebuggerUrl);
    await new Promise((ok, ko) => { c.ws.onopen = ok; c.ws.onerror = () => ko(new Error('Chrome injoignable')); });
    c.ws.onmessage = m => { const d = JSON.parse(m.data); if (d.id) { const p = c.#att.get(d.id); c.#att.delete(d.id); d.error ? p?.ko(new Error(d.error.message)) : p?.ok(d.result); } else c.#evts.get(d.method)?.splice(0).forEach(f => f(d.params)); };
    c.ws.onclose = () => { c.mort = true; for (const p of c.#att.values()) p.ko(new Error('Chrome s’est fermé')); };
    await c.envoie('Page.enable'); await c.envoie('Runtime.enable');
    return c;
  }
  envoie(method, params = {}) { return new Promise((ok, ko) => { const id = ++this.#n; this.#att.set(id, { ok, ko }); this.ws.send(JSON.stringify({ id, method, params })); }); }
  evenement(nom) { return new Promise(r => this.#evts.set(nom, [...this.#evts.get(nom) ?? [], r])); }
  async aller(url) { const p = this.evenement('Page.loadEventFired'); await this.envoie('Page.navigate', { url }); await p; }
  async evalue(expression) {
    const r = await this.envoie('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true });
    if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description ?? r.exceptionDetails.text);
    return r.result.value;
  }
  appelle(fn, ...args) { return this.evalue(`${fn}(${args.map(a => JSON.stringify(a) ?? 'undefined').join(',')})`); }
  taille(width, height) { return this.envoie('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: false }); }
  async photo() { return Buffer.from((await this.envoie('Page.captureScreenshot', { format: 'png' })).data, 'base64'); }
  fermer() { this.mort = true; try { this.ws?.close(); } catch {} this.proc.once('exit', () => rmSync(this.dossier, { recursive: true, force: true, maxRetries: 5 })); this.proc.kill(); }
}

export class Coulisse {
  #file = Promise.resolve(); #chrome = null; #repos;
  constructor(url) { this.url = url; }
  /** Une opération à la fois, sur un tableau fraîchement reconstruit. */
  avec({ journal, avances, limiter, seance, tailles, calculs }, fn) {
    const tour = this.#file.then(async () => {
      clearTimeout(this.#repos); let minuterie;
      if (!this.#chrome || this.#chrome.mort) this.#chrome = await Chrome.lancer();
      const c = this.#chrome;
      try {
        return await Promise.race([(async () => {
          await c.taille(1280, 900); await c.aller(this.url); await c.appelle('coulisse.charger', { journal, avances, limiter, seance, tailles, calculs });
          return fn(c);
        })(), new Promise((_, ko) => { minuterie = setTimeout(() => ko(Object.assign(new Error('la répétition ne finit pas (boucle infinie ?)'), { bloque: true })), 25000); })]);
      } catch (e) { if (e.bloque || c.mort) this.fermer(); throw e; }
      finally { clearTimeout(minuterie); this.#repos = setTimeout(() => this.fermer(), 20 * 60e3); this.#repos.unref(); }
    });
    this.#file = tour.catch(() => {}); return tour;
  }
  async photographier(c, b, marge = 40, max = 1500) {
    const w = b.w + 2 * marge, h = b.h + 2 * marge, z = Math.min(1.5, max / w, max / h);
    await c.taille(Math.max(80, Math.ceil(w * z)), Math.max(60, Math.ceil(h * z)));
    await c.appelle('coulisse.cadrer', { x: b.x - marge, y: b.y - marge, z });
    return c.photo();
  }
  fermer() { this.#chrome?.fermer(); this.#chrome = null; }
}
