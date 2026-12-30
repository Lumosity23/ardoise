<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/logo-sombre.svg">
    <img src="docs/images/logo.svg" width="96" height="96" alt="">
  </picture>
</p>

<h1 align="center">Ardoise</h1>

<p align="center">Tes cours, tes notes, et un prof qui t'explique au tableau.</p>

<p align="center"><img src="docs/images/lecon.gif" width="820" alt="Le prof écrit une leçon sur les alcools et dessine une molécule. L'élève répond « éthanol » à la main et envoie. Le prof coche la réponse et l'explique."></p>
<p align="center"><sub>Le vrai tableau d'Ardoise. La leçon est un exemple écrit d'avance, pas la réponse d'une IA. <a href="docs/images/lecon.mp4">La vidéo, plus nette</a>.</sub></p>

> [!WARNING]
> **Attention : c'est une première version, et tout n'a pas encore été testé correctement.** Il y aura des défauts, et certaines choses peuvent ne pas marcher du tout sur ton appareil. N'y mets rien d'important sans en garder une copie ailleurs.
>
> La liste honnête : [ce qui a été essayé, et ce qui ne l'a pas encore été](docs/ALPHA.md).

## Ce que fait Ardoise

<p align="center"><img src="docs/images/panneau.png" width="820" alt="Huit choses qu'Ardoise sait faire : un prof au tableau, le plan du cours, les signes à la main, les calculs, les formes nettes, les cartes de révision, la journée sur l'accueil, et tous tes appareils reliés."></p>

- **Un prof au tableau.** Une IA écrit, dessine et anime sur un tableau blanc infini. Tu réponds en écrivant dessus.
- **Des notes à la main.** Pages, feuille infinie, PDF à annoter, couleurs, formes. Écris `12 × 4 =` et le résultat arrive (à la main ou au clavier).
- **Des signes que l'app comprend.** `#` devant un titre fait le plan du cours. Un cadre garde une formule, une case devient une tâche, un « ? » se demande au prof.
- **Un dossier par cours.** Le prof peut lire les notes et les PDF du cours où il se trouve, et rien d'autre.
- **Des cartes pour réviser.** Ton prof en fait, tu en écris, ou tu importes celles de Quizlet et d'Anki.
- **Tout reste chez toi.** Pas de compte et pas de serveur. Tes notes sont sur ton appareil.
- **Ton horaire du jour.** Colle le lien iCal de ton école, de Google ou d'Outlook. Ta journée est sur l'accueil. Le lien reste sur ton appareil.

| | |
|---|---|
| ![L'accueil : l'horaire du jour, les tâches et un dossier par cours](docs/images/accueil.png) | ![Une feuille infinie écrite à la main : une molécule d'éthanol, son nom et sa formule](docs/images/note.png) |
| **L'accueil** : ta journée, ce qu'il y a à faire, tes cours. | **Une note** : une feuille infinie, écrite à la main. |
| ![Une carte de révision : la question, la réponse écrite à la main, puis « À revoir » ou « Je savais »](docs/images/cartes.png) | ![Le choix du prof : ChatGPT, Claude Agent ou une clé d'API](docs/images/prof.png) |
| **Les cartes** : tu écris ta réponse, puis tu vérifies. | **Ton prof** : c'est toi qui choisis. |

Captures de l'app sur ordinateur, avec des cours d'exemple.

## Installer

Prends le fichier de ton appareil dans la page [Versions](https://github.com/Lumosity23/ardoise/releases).

| Appareil | Fichier | La première fois |
|---|---|---|
| Windows 10 ou 11 | `Ardoise-Windows.exe` | Windows prévient que l'éditeur est inconnu : « Informations complémentaires », puis « Exécuter quand même ». |
| Mac | `Ardoise-Mac.zip` | Ouvre l'app une fois, puis va dans Réglages, « Confidentialité et sécurité », « Ouvrir quand même ». |
| Linux : Ubuntu 24.04, Mint 22, Pop!_OS 24.04, Debian 13, ou plus récent | `Ardoise-Linux.deb` | `sudo apt install ./Ardoise-Linux.deb`, dans le dossier où il est. |
| Android | `Ardoise-Android.apk` | Autorise ton navigateur à installer des apps. |

L'iPhone et l'iPad viendront plus tard.

## Les mises à jour

Ardoise te prévient quand il y a du nouveau, et dit ce qui change. Tu touches « Mettre à jour », et c'est tout : tes notes ne bougent pas. Tu peux aussi regarder dans les Paramètres, « Mises à jour ». Sur Linux, pas encore : reprends le fichier `.deb` à chaque version.

Pour le savoir, l'app lit la page des versions sur GitHub. Elle n'y envoie rien de toi.

## Choisir son prof

À la première ouverture, ou dans **Paramètres**, « Ton prof ».

| Avec | Où |
|---|---|
| Ton abonnement Claude | par Claude Code. Sur Android, l'app l'installe pour toi. Sur un ordinateur, tu l'[installes](https://code.claude.com/docs/fr/setup) d'abord |
| Ton abonnement ChatGPT | tu te connectes sur la page d'OpenAI. Un compte gratuit ne suffit pas |
| Une clé d'API | OpenRouter, Anthropic, OpenAI, Mistral, DeepSeek, Groq, xAI : tu paies ce que tu utilises |
| Un modèle sur ton ordinateur | Ollama : gratuit, et rien ne sort de chez toi |

- Ton mot de passe ne passe jamais par Ardoise. Une clé est gardée dans le coffre de ton appareil.
- Ce que tu envoies au tableau, et les pages du cours que le prof lit, partent chez l'IA que tu as choisie. Tout ce qui sort de ton appareil est écrit dans [Tes données](CONFIDENTIALITE.md).
- Un modèle qui voit les images est bien meilleur : il peut lire ce que tu écris.
- Le prof peut se tromper. Vérifie ce qui compte.

Ardoise est un projet indépendant. Elle n'est liée ni à Anthropic, ni à OpenAI.

## Sur tous tes appareils

C'est facultatif : sans rien de tout ça, Ardoise marche aussi. Tes notes ne passent par aucun serveur à nous. Tes appareils se parlent par [Tailscale](https://tailscale.com), gratuit pour un usage personnel.

**Le plus simple : ton PC.** Dans l'Ardoise de ton PC, ouvre **Paramètres**, puis l'atelier. Elle te guide, sans terminal. Ensuite :

- sur ta tablette ou ton téléphone, tu touches « Scanner le code », et c'est relié ;
- tu coches ce que tu partages : notes, tableaux, cartes, prof, tâches, horaires, réglages ;
- Ardoise continue en arrière-plan. Tu choisis si elle démarre avec le PC.

Ça marche tant que ton PC est allumé.

**Ou un serveur.** Pour un ordinateur sous Linux qui reste toujours allumé, une seule ligne :

```sh
curl -fsSL https://github.com/Lumosity23/ardoise/releases/latest/download/atelier.sh | bash
```

La suite est dans [atelier/README.md](atelier/README.md).

## Compiler soi-même

Il faut [Flutter](https://docs.flutter.dev/get-started/install) 3.47.8.

```sh
flutter run                                   # essayer
flutter test                                  # les tests
flutter test integration_test -d windows      # une leçon entière, avec un faux prof (ou macos, linux)
flutter build windows                         # ou macos, linux, apk
```

Sous Windows, lance d'abord `patches/pre/remove_permission_handler.sh`.

Pour sortir une version :

```sh
python3 scripts/version.py nouvelle 0.1.0-alpha.2 "Ce qui change" "Autre chose"
git commit -am "Version 0.1.0-alpha.2" && git tag v0.1.0-alpha.2 && git push --follow-tags origin main v0.1.0-alpha.2
```

GitHub fabrique les fichiers et prépare la version en brouillon. Quand quelqu'un la publie, toutes les Ardoises la proposent. Ne coche pas « pre-release » : les apps ne la verraient pas.

| Dossier | |
|---|---|
| `lib/atlas/harness` | le prof : fournisseurs, Claude Code, conversation, outils, mémoire |
| `lib/atlas/atelier` | l'atelier : ton PC ou ton serveur, et ce qui est partagé |
| `lib/atlas/engine` | les tableaux, gardés sur l'appareil |
| `assets/ardoise` | le tableau blanc et les outils de dessin du prof |
| `lib/atlas` (le reste) | ce qu'Ardoise ajoute à l'éditeur de notes |

## Participer

[Raconte ce qui coince](https://github.com/Lumosity23/ardoise/issues/new/choose), c'est ce qui aide le plus. Pour le code, voir [CONTRIBUTING.md](CONTRIBUTING.md). Pour une faille, [SECURITY.md](SECURITY.md).

## Merci

- [Saber](https://github.com/saber-notes/saber), d'Adil Hanney : l'éditeur de notes sur lequel Ardoise est construite.
- [A0 Lite](https://github.com/agent0ai/a0lite) : l'idée d'un moteur d'IA aussi petit.
- [PRoot](https://github.com/termux/proot), de Termux, [Mobile-Harness](https://github.com/techjarves/Mobile-Harness) et [Alpine Linux](https://alpinelinux.org) : ce qui fait tourner Claude Code sur Android.
- [KaTeX](https://katex.org), [RDKit](https://www.rdkit.org), [InkTeX](https://github.com/Wosca/inktex), [rnote-egui](https://github.com/anyhowfeel/rnote-egui) et [Shantell Sans](https://shantellsans.com).

## Licence

[GPL-3.0](LICENSE.md), comme Saber. Ce qui vient d'ailleurs est dans [LICENCES.md](LICENCES.md).
