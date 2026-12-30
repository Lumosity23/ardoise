#!/usr/bin/env node
// Un lien pour relier un appareil, avec son QR code dans le terminal. À lancer dans le conteneur « ardoise ».
import fs from 'node:fs';
import path from 'node:path';
import qrcode from '../web/vendor/qrcode.mjs';

const { prof } = JSON.parse(fs.readFileSync(path.join(process.env.ARDOISE_CONFIG, 'cles.json'), 'utf8'));
const r = await fetch(`http://127.0.0.1:${process.env.ARDOISE_PORT || 7420}/prof/tablette`, { method: 'POST', headers: { 'x-prof': prof }, body: '{}' }), t = await r.text(), lien = /https?:\S+/.exec(t)?.[0];
if (!r.ok || !lien) { console.error(t); process.exit(1); }
const q = qrcode(0, 'L'); q.addData(lien); q.make(); const n = q.getModuleCount(), noir = (y, x) => y >= 0 && x >= 0 && y < n && x < n && q.isDark(y, x);
// deux carrés par caractère ; le fond est peint en blanc, pour marcher aussi dans un terminal sombre
for (let y = -2; y < n + 2; y += 2) { let s = ''; for (let x = -2; x < n + 2; x++) s += noir(y, x) ? noir(y + 1, x) ? '█' : '▀' : noir(y + 1, x) ? '▄' : ' '; console.log(`\x1b[30;107m${s}\x1b[0m`); }
console.log(`\n${lien}`);
