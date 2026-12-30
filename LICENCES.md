# Licences

Ardoise est publiée sous [GNU GPL, version 3](LICENSE.md). Elle est construite sur **[Saber](https://github.com/saber-notes/saber)**, © 2022-2026 Adil Hanney et les personnes qui y ont participé, sous la même licence. Modifiée depuis octobre 2026 : le prof et son tableau, l'accueil, les cartes, l'atelier, et une partie de l'éditeur. Ardoise n'est pas une version officielle de Saber.

## Dans ce dépôt

| Quoi | Où | Licence |
|---|---|---|
| [PRoot](https://github.com/termux/proot), © STMicroelectronics et autres | `android/app/src/main/cpp/proot` | GPL-2.0 ou plus |
| [talloc](https://talloc.samba.org), © Andrew Tridgell, Stefan Metzmacher | `android/app/src/main/cpp/talloc` | LGPL-3.0 ou plus |
| [libandroid-shmem](https://github.com/termux/libandroid-shmem), © Sergii Pylypenko, Fredrik Fornwall | `android/app/src/main/cpp/shmem` | BSD-3-Clause |
| [Mobile-Harness](https://github.com/techjarves/Mobile-Harness), © 2026 Mobile Harness Contributors | la façon de compiler PRoot : `android/app/src/main/cpp` | MIT, [texte](assets/licences/mobile-harness.txt) |
| [A0 Lite](https://github.com/agent0ai/a0lite), © 2026 Agent Zero, s.r.o | repris en Dart dans `lib/atlas/harness` | MIT, [texte](assets/licences/a0lite.txt) |
| [rnote-egui](https://github.com/anyhowfeel/rnote-egui) | la reconnaissance des formes, réécrite : `lib/atlas/shapes`, `assets/ardoise/web/formes.js` | GPL-3.0 ou plus |
| [KaTeX](https://katex.org) | `assets/ardoise/web/vendor/katex` | MIT, [texte](assets/ardoise/web/vendor/katex/LICENSE) |
| [perfect-freehand](https://github.com/steveruizok/perfect-freehand), © 2021 Stephen Ruiz Ltd | `assets/ardoise/web/vendor/perfect-freehand.mjs` | MIT, [texte](assets/licences/perfect-freehand.txt) |
| [RDKit](https://www.rdkit.org) | `assets/ardoise/outils/libs` | BSD-3-Clause, [texte](assets/licences/rdkit.txt) |
| [QR Code Generator](http://www.d-project.com), © 2009 Kazuhiko Arase | `atelier/web/vendor/qrcode.mjs` | MIT, texte plus bas |
| Noms et prix des modèles, de [models.dev](https://models.dev) | `assets/modeles.json` | MIT, [texte](assets/licences/models-dev.txt) |
| sbn, d'Adil Hanney | `packages/sbn` | GPL-3.0, [texte](packages/sbn/LICENSE.md) |
| Polices Atkinson Hyperlegible Next, Dekko, Fira Mono, Neucha, Shantell Sans | `assets/google_fonts`, `assets/ardoise/web/vendor/polices` | SIL OFL 1.1, texte à côté de chacune |
| Dessins de [unDraw](https://undraw.co) | `assets/images/undraw_*.svg` | [licence unDraw](https://undraw.co/license) |

## Pris ailleurs, à la compilation ou à l'usage

| Quoi | Quand | Licence |
|---|---|---|
| Les paquets de `pubspec.yaml` | à la compilation | chacun la sienne, dans l'app : Paramètres, le numéro de version, « Licences » |
| [ONNX Runtime](https://onnxruntime.ai) | à la compilation | MIT, [texte](assets/licences/onnxruntime.txt) |
| [ZXing Android Embedded](https://github.com/journeyapps/zxing-android-embedded) | à la compilation, Android | Apache-2.0 |
| WebView2 de Microsoft | à la compilation, Windows | les conditions de Microsoft |
| [InkTeX](https://github.com/Wosca/inktex), © 2026 Oscar Laredo | son modèle, téléchargé pour lire les calculs écrits à la main | MIT selon son auteur, [texte](assets/licences/inktex.txt). Il a appris en partie sur des données réservées à un usage non commercial : [à vérifier](https://github.com/Wosca/inktex#license) avant tout usage commercial |
| [Alpine Linux](https://alpinelinux.org) | téléchargé si tu installes Claude Code sur Android | selon chaque programme |
| Claude Code | téléchargé chez Anthropic, sans être modifié | [conditions d'Anthropic](https://code.claude.com/docs/en/legal-and-compliance) |

## Noms et logos

Le logo et le nom d'Ardoise sont à ce projet. Les images de `docs/images` montrent l'app avec des données d'exemple ; elles utilisent les polices citées plus haut.

ChatGPT et son logo sont à OpenAI. Claude est à Anthropic. Nextcloud est à Nextcloud GmbH. Ils sont cités seulement pour dire avec quoi Ardoise marche. Ardoise est indépendante : aucune de ces entreprises ne l'a faite ni approuvée.

## Texte de la licence MIT

Pour QR Code Generator, Copyright (c) 2009 Kazuhiko Arase :

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
