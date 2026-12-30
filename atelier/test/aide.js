// Commun aux tests : un vrai serveur, la vraie commande, et un élève simulé dans un Chrome sans fenêtre.
import { before, after } from 'node:test';
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync, cpSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { Chrome } from '../coulisse.js';

export const T = mkdtempSync(path.join(tmpdir(), 'ardoise-test-')), PORT = 7500 + [...path.basename(process.argv[1] ?? '')].reduce((h, c) => (h * 31 + c.charCodeAt(0)) % 9973, 7) % 89; // un port par fichier de test : ils tournent en même temps
export const env = { ...process.env, ARDOISE_PORT: PORT, ARDOISE_SEANCES: path.join(T, 's'), ARDOISE_CONFIG: path.join(T, 'c'), ARDOISE_ELEVE: path.join(T, 'e'), ARDOISE_RESEAU: '127.0.0.2', ARDOISE_OUTILS: path.join(T, 'o') };
cpSync('outils', path.join(T, 'o'), { recursive: true });
export const ardoise = (args, entree = '') => new Promise(ok => { const p = spawn(process.execPath, [path.resolve('bin/ardoise.js'), ...args], { env }); let s = ''; p.stdout.on('data', d => s += d); p.stderr.on('data', d => s += d); p.on('close', code => ok({ code, s })); p.stdin.end(entree); });
export const joue = (code, ...o) => ardoise(['joue', ...o], code);
export const pause = ms => new Promise(r => setTimeout(r, ms));
export let E, url;
export const texte = () => E.evalue('document.querySelector("#etat").textContent');
export const jusque = async (expr, ms = 4000) => { const t = Date.now(); while (Date.now() - t < ms) { if (await E.evalue(expr)) return true; await pause(60); } throw new Error('jamais vrai : ' + expr); };
export const souris = (type, x, y, o = {}) => E.envoie('Input.dispatchMouseEvent', { type, x, y, button: 'left', buttons: type === 'mouseReleased' ? 0 : 1, clickCount: 1, pointerType: 'mouse', ...o });
export async function trait(pts) { await souris('mousePressed', ...pts[0]); for (const p of pts.slice(1)) await souris('mouseMoved', ...p); await souris('mouseReleased', ...pts.at(-1)); }
export const touche = async (key, o = {}) => { await E.envoie('Input.dispatchKeyEvent', { type: 'keyDown', key, code: key === ' ' ? 'Space' : key, text: key.length === 1 && !o.modifiers ? key : key === 'Enter' ? '\r' : undefined, windowsVirtualKeyCode: { Enter: 13, ' ': 32, Escape: 27, z: 90 }[key], ...o }); await E.envoie('Input.dispatchKeyEvent', { type: 'keyUp', key, code: key === ' ' ? 'Space' : key, ...o }); };
export const traits = () => E.evalue('document.querySelectorAll(".trait-eleve").length');

before(async () => { const r = await ardoise(['ouvrir', 'Test', '--sans-fenetre']); url = /(http:\S+)/.exec(r.s)[1]; E = await Chrome.lancer(); await E.taille(1280, 800); await E.aller(url); await pause(500); });
after(async () => { E.fermer(); await ardoise(['arret']); await pause(400); rmSync(T, { recursive: true, force: true, maxRetries: 5 }); });

