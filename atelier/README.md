# Ardoise-atelier

Ton propre serveur pour Ardoise.

Il garde tes notes, les passe d'un appareil à l'autre, et fait tourner le prof avec **ton abonnement Claude**. Le prof marche alors sur tous tes appareils, tablette et téléphone compris.

Sans atelier, Ardoise marche aussi : tout reste sur l'appareil.

## Ce qu'il te faut

- Un ordinateur sous Linux qui reste allumé : un vieux PC, un mini PC, ou une machine louée. 4 Go de mémoire et 10 Go de place.
- Un abonnement Claude, pour le prof. Les notes marchent sans.
- Un compte [Tailscale](https://tailscale.com), gratuit pour un usage personnel. Ou ton propre nom de domaine.

## Installer

Ouvre un terminal sur cet ordinateur, et copie cette ligne :

```sh
curl -fsSL https://github.com/Lumosity23/ardoise/releases/latest/download/atelier.sh | bash
```

Elle te guide. Compte une dizaine de minutes. S'il manque Docker, elle demande avant de l'installer. Puis :

1. **Tailscale.** Ouvre le lien affiché et connecte-toi. La première fois, active aussi « MagicDNS » et « HTTPS Certificates » sur [cette page](https://login.tailscale.com/admin/dns).
2. **La construction.** Compte quelques minutes.
3. **Ton compte Claude.** Ouvre le lien, connecte-toi chez Anthropic, colle le code. Ton mot de passe ne passe jamais par Ardoise.
4. **Ton premier appareil.** Un lien et un QR code s'affichent.

Si ça s'arrête en route, relance la même ligne : elle reprend où elle en était.

Tout est dans `~/ardoise-atelier/atelier`. Pour lire le script avant de le lancer : [`commencer.sh`](commencer.sh).

## Relier un appareil

1. Installe Tailscale sur l'appareil, avec le même compte.
2. Dans Ardoise : **Paramètres**, puis **Ton atelier**.
3. Colle le lien. Sur Android, touche plutôt « Scanner le code ».

Un lien sert une seule fois, pendant 10 minutes. Pour un autre :

```sh
cd ~/ardoise-atelier/atelier
./installer.sh appareil
```

**L'atelier ne répond pas ?** Regarde d'abord que Tailscale est allumé sur l'appareil. Si tu as déjà changé les [règles d'accès](https://login.tailscale.com/admin/acls) de ton Tailscale, elles doivent laisser passer tes appareils vers la machine « ardoise », port 443.

## Mettre à jour

La même ligne que pour installer. Tes notes, tes cours et tes connexions restent.

## Les autres commandes

Dans `~/ardoise-atelier/atelier` :

| Commande | Ce qu'elle fait |
|---|---|
| `./installer.sh claude` | Connecte ton compte Claude, ou en change |
| `./installer.sh tailscale` | Se reconnecte à Tailscale, ou change de compte |
| `./installer.sh mettre-a-jour` | Prend seulement le dernier Claude Code |
| `./installer.sh --adresse https://ardoise.exemple.com` | Installe sans Tailscale. Ton domaine doit mener à `127.0.0.1:7420` |
| `docker compose logs -f` | Montre ce qui se passe |

## Les fichiers de tes cours

Mets-les dans `cours/`, un dossier par cours. Le prof peut les lire, jamais les changer. Voir `cours/LISEZ-MOI.md`.

## Où sont tes données

Tout est sur ton serveur, dans `donnees/`. Pour une sauvegarde, copie ce dossier pendant que l'atelier est arrêté :

```sh
docker compose down
sudo cp -a donnees une-copie-ailleurs
docker compose up -d
```

`donnees/` contient aussi ta connexion à Claude et à Tailscale. Ne le partage pas.

Aucun port n'est ouvert sur Internet. Ce que tu demandes au prof part chez Anthropic, comme avec Claude Code.

## Bon à savoir

- Un atelier, c'est pour **une personne**, avec son propre compte Claude.
- Ardoise lance Claude Code sans le modifier. Ardoise n'est pas fait par Anthropic, ni lié à Anthropic.
