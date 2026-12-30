// La session de Claude : lancée, fermée et relancée depuis l'app, avec un faux « claude » dans un vrai tmux.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { spawn, execFileSync } from 'node:child_process';
import { mkdtempSync, rmSync, writeFileSync, readFileSync, mkdirSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';

const tmux = (() => { try { execFileSync('tmux', ['-V']); return true; } catch { return false; } })();
const T = mkdtempSync(path.join(tmpdir(), 'ardoise-prof-')), H = path.join(T, 'h'), P = 7525, U = `http://localhost:${P}`, pause = ms => new Promise(r => setTimeout(r, ms)); let procs = [], cookie;
const env = { ...process.env, TMUX_TMPDIR: T, TMUX: '' };
const envoi = async (r, corps) => (await fetch(U + r, { method: 'POST', headers: { cookie, 'x-ardoise': '1' }, body: JSON.stringify(corps) }));
const app = (r, post) => fetch(U + r, { method: post ? 'POST' : 'GET', headers: { cookie, 'x-ardoise': '1' }, body: post ? '{}' : undefined });
const LISTE = JSON.stringify({ type: 'control_response', response: { response: { models: [{ value: 'default', resolvedModel: 'claude-opus-5-6', displayName: 'Default' }, ...[['opus', 'claude-opus-5-6', 'Opus 5.6'], ['haiku', 'claude-haiku-5-5', 'Haiku 5.5'], ['claude-opus-5-5', 'claude-opus-5-5', 'Opus 5.5', true]].map(([value, resolvedModel, displayName, overflow]) => ({ value, resolvedModel, displayName, description: 'Fort', overflow })), { value: 'x; rm', displayName: 'Non' }] } } });
before(async () => {
  if (!tmux) return;
  mkdirSync(path.join(H, '.config', 'ardoise'), { recursive: true });
  writeFileSync(path.join(T, 'claude'), `#!/bin/sh\nif [ "$1" = auth ]; then [ -e ${T}/relie ] && echo '{"loggedIn":true}' || echo '{"loggedIn":false}'; exit; fi\nprintf '%s\\n' "$@" >> ${T}/args\nif [ "$2" = --input-format ]; then read -r L; case "$L" in *control_request*) echo '${LISTE}'; sleep 5;; *) printf '%s\\n' "$L" >> ${T}/args; echo '{"type":"result","is_error":false,"result":"Parce que $U=RI$."}';; esac; exit; fi\n[ "$1" = -p ] && exit\nsleep 100\n`, { mode: 0o755 });
  procs.push(spawn(process.execPath, ['serveur.js'], { env: { ...env, ARDOISE_PORT: P, ARDOISE_PUBLIC: U, ARDOISE_SEANCES: path.join(T, 's'), ARDOISE_CONFIG: path.join(T, 'c'), ARDOISE_ELEVE: path.join(T, 'e'), ARDOISE_OUTILS: path.join(T, 'o'), PROF_URL: 'http://127.0.0.1:7526' }, stdio: 'ignore' }));
  for (let i = 0; i < 60 && !existsSync(path.join(T, 'c', 'cles.json')); i++) await pause(100); await pause(300);
  const prof = JSON.parse(readFileSync(path.join(T, 'c', 'cles.json'))).prof; writeFileSync(path.join(H, '.config', 'ardoise', 'serveur.json'), JSON.stringify({ url: U, prof }));
  writeFileSync(path.join(T, 'ardoise'), `#!/bin/sh\necho "ligne-$1"\n`, { mode: 0o755 });
  procs.push(spawn(process.execPath, ['prof/sessions.js'], { env: { ...env, PATH: `${T}:${env.PATH}`, HOME: H, PROF_PORT: 7526, PROF_CLAUDE: path.join(T, 'claude') }, stdio: 'ignore' }));
  const s = await new Promise(ok => { const p = spawn(process.execPath, ['bin/ardoise.js', 'appareil'], { env: { ...env, ARDOISE_CONFIG: path.join(H, '.config', 'ardoise') } }); let s = ''; p.stdout.on('data', d => s += d); p.on('close', () => ok(s)); });
  const r = await fetch(U + '/entrer', { method: 'POST', body: JSON.stringify({ code: /#(\S+)/.exec(s)[1] }) }); cookie = r.headers.get('set-cookie').split(';')[0]; await pause(300);
});
after(() => { for (const p of procs) p.kill(); if (tmux) try { execFileSync('tmux', ['kill-server'], { env, stdio: 'ignore' }); } catch { /* déjà fermé */ } rmSync(T, { recursive: true, force: true, maxRetries: 5 }); });

test('lancer, ne pas doubler, relancer, fermer', { skip: !tmux && 'tmux absent' }, async () => {
  assert.equal((await fetch(U + '/claude/etat')).status, 403); assert.equal((await fetch('http://127.0.0.1:7526/lancer', { method: 'POST' })).status, 403);
  let r = await app('/claude/lancer', true); assert.equal(r.status, 422); assert.match(await r.text(), /pas encore relié/);
  writeFileSync(path.join(T, 'relie'), ''); await pause(3100);
  const [a, b] = await Promise.all([app('/claude/lancer', true), app('/claude/lancer', true)]); const e = await a.json(); assert.equal(e.marche, true); assert.equal((await b.json()).depuis, e.depuis); await pause(300);
  const args = () => readFileSync(path.join(T, 'args'), 'utf8'), fois = () => args().match(/^--permission-mode$/gm).length;
  assert.equal(fois(), 1, 'une seule session'); assert.match(args(), /dontAsk/); assert.match(args(), /ardoise attendre/); assert.match(args(), /^--session-id$/m); assert.ok(e.cours); assert.deepEqual(e.fils, [e.cours]);
  assert.equal(JSON.parse(readFileSync(path.join(H, '.claude', 'settings.json'))).permissions.defaultMode, 'dontAsk');
  assert.doesNotMatch(args(), /^--model$/m, 'sans choix : celui du compte'); assert.equal((await envoi('/claude/relancer', { modele: 'gpt; rm' })).status, 422); assert.equal((await envoi('/claude/lancer', { modele: 'claude-opus-9' })).status, 422);
  assert.match(args(), /^--system-prompt$/m, 'nos consignes, à la place de celles de Claude Code'); assert.doesNotMatch(args(), /append-system-prompt/); assert.match(args(), /ligne-guide/); assert.match(args(), /ligne-etat/); assert.match(args(), /^Bash,Read,WebSearch$/m);
  const c = await (await app('/claude/consignes')).json(); assert.equal(c.length, 2); assert.match(c[0].texte, /Tu es le prof[\s\S]*ligne-guide/);
  const liste = await (await app('/claude/modeles')).json(); assert.deepEqual(liste.map(m => [m.valeur, m.nom, m.ancien]), [['opus', 'Opus 5.6', false], ['haiku', 'Haiku 5.5', false], ['claude-opus-5-5', 'Opus 5.5', true]]);
  assert.match(args(), /^--strict-mcp-config$/m, 'sans les connecteurs du compte'); assert.equal((await (await app('/claude/etat')).json()).depuis, e.depuis, 'un mauvais choix ne ferme rien');
  r = await (await envoi('/claude/relancer', { modele: 'haiku' })).json(); assert.equal(r.marche, true); assert.equal(r.modeles[e.cours], 'Haiku 5.5'); await pause(300); assert.equal(fois(), 2);
  await app('/claude/fermer', true); r = await (await envoi('/claude/lancer', { modele: 'opus' })).json(); assert.equal(r.marche, true); await pause(300); assert.deepEqual([...args().matchAll(/^--model\n(.+)$/gm)].map(m => m[1]), ['claude-haiku-5-5', 'claude-haiku-5-5'], 'une session reprise garde son modèle, et sa version');
  const ids = [...args().matchAll(/^--(session-id|resume)\n(.+)$/gm)].map(m => [m[1], m[2]]); assert.deepEqual(ids.map(i => i[0]), ['session-id', 'session-id', 'resume']); assert.equal(ids[2][1], ids[1][1], 'reprend la dernière conversation du cours');
  await new Promise(ok => spawn(process.execPath, ['bin/ardoise.js', 'ouvrir', 'Autre cours', '--sans-fenetre'], { env: { ...env, ARDOISE_CONFIG: path.join(H, '.config', 'ardoise') }, stdio: 'ignore' }).on('close', ok));
  for (let i = 0; i < 30 && (await (await app('/claude/etat')).json()).marche; i++) await pause(100);
  const apres = await (await app('/claude/etat')).json(); assert.equal(apres.marche, false, 'un autre cours s’ouvre : la session se ferme'); assert.equal(apres.fils.length, 1);
  assert.equal((await (await app('/claude/fermer', true)).json()).marche, false); assert.equal((await (await app('/claude/etat')).json()).marche, false);
  // la liste : contexte lu dans la conversation, puis suppression
  const cours = apres.fils[0], id = ids[2][1], d = path.join(H, '.claude', 'projects', path.join(H, 'cours', cours).replace(/[^a-zA-Z0-9]/g, '-')); mkdirSync(d, { recursive: true });
  writeFileSync(path.join(d, id + '.jsonl'), JSON.stringify({ message: { usage: { input_tokens: 2, cache_creation_input_tokens: 300, cache_read_input_tokens: 60000, output_tokens: 98 } } }) + '\n{"type":"x"}\n');
  execFileSync(process.execPath, ['prof/compteur.js'], { env: { ...env, HOME: H }, input: JSON.stringify({ session_id: id, model: { display_name: 'Opus' }, context_window: { context_window_size: 200000 } }) });
  const l = await (await app('/claude/sessions')).json(); assert.equal(l.connecte, true); assert.ok(l.presence.id); assert.equal(l.sessions.length, 1);
  assert.deepEqual([l.sessions[0].cours, l.sessions[0].marche, l.sessions[0].utilise, l.sessions[0].taille, l.sessions[0].modele], [cours, false, 60400, 200000, 'Opus']);
  const suppr = c => fetch(U + '/claude/supprimer', { method: 'POST', headers: { cookie, 'x-ardoise': '1' }, body: JSON.stringify({ cours: c }) });
  assert.equal((await suppr('../..')).status, 422); assert.equal((await suppr(cours)).status, 200); assert.equal(existsSync(path.join(d, id + '.jsonl')), false); assert.equal((await (await app('/claude/sessions')).json()).sessions.length, 0);
});

test('une conversation d’avant le choix du modèle se reprend et se supprime', { skip: !tmux && 'tmux absent' }, async () => {
  const cours = (await (await app('/claude/sessions')).json()).presence.id, vieux = '11111111-2222-4333-8444-555555555555'; writeFileSync(path.join(H, 'cours', 'fils.json'), JSON.stringify({ [cours]: vieux }));
  const e = await (await envoi('/claude/lancer', { modele: 'opus' })).json(); assert.equal(e.cours, cours); assert.equal(e.modeles[cours], null); await pause(300); const a = readFileSync(path.join(T, 'args'), 'utf8'); assert.match(a.slice(a.lastIndexOf('--resume')), /^--resume\n11111111-2222-4333-8444-555555555555\n--permission-mode/);
  await app('/claude/fermer', true); assert.equal((await envoi('/claude/supprimer', { cours })).status, 200);
});

test('une question posée dans une note', { skip: !tmux && 'tmux absent' }, async () => {
  assert.equal((await envoi('/claude/question', { id: '../x', texte: 'a' })).status, 422); assert.equal((await envoi('/claude/question', { id: 'q1' })).status, 422);
  assert.equal((await (await envoi('/claude/reponse', { id: 'q1' })).json()).etat, 'absent');
  assert.equal((await envoi('/claude/question', { id: 'q1', texte: 'Pourquoi ?', image: 'iVBORw0KGgo=', note: '/Élec/Ohm' })).status, 200);
  let r; for (let i = 0; i < 50 && (r = await (await envoi('/claude/reponse', { id: 'q1' })).json()).etat !== 'pret'; i++) await pause(100);
  assert.deepEqual([r.etat, r.texte], ['pret', 'Parce que $U=RI$.']); assert.ok(!existsSync(path.join(H, 'cours', 'questions', 'q1.png')), 'l’image ne reste pas');
  const args = readFileSync(path.join(T, 'args'), 'utf8'); assert.match(args, /Question : Pourquoi \?/); const dernier = s => [...s.matchAll(/^--model\n(.+)$/gm)].at(-1)[1]; assert.equal(dernier(args), 'haiku', 'rapide et économe par défaut'); assert.match(args, /"media_type":"image\/png","data":"iVBORw0KGgo="/, 'l’image est dans le message');
  assert.equal((await envoi('/claude/question', { id: 'q2', texte: 'Et là ?', modele: 'autre' })).status, 422);
  assert.equal((await envoi('/claude/question', { id: 'q2', texte: 'Et là ?', modele: 'claude-opus-5-5' })).status, 200);
  for (let i = 0; i < 50 && (r = await (await envoi('/claude/reponse', { id: 'q2' })).json()).etat !== 'pret'; i++) await pause(100);
  const suite = readFileSync(path.join(T, 'args'), 'utf8'); assert.equal(dernier(suite), 'claude-opus-5-5');
});
