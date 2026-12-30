# Le fichier d'une note

Une note est un fichier `.sbn2`, avec à côté ses images et ses PDF (`.sbn2.0`, `.sbn2.1`…).

## Pourquoi ce format

Avant, toute la note était réécrite à chaque enregistrement, du premier trait au dernier. Avec une feuille par cours pour toute l'année, cela prenait des secondes.

Maintenant, enregistrer **ajoute seulement ce qui est nouveau** à la fin du fichier.

Mesuré sur le PC avec 26 cours sur une même feuille (108 810 traits) :

| | Avant | Maintenant |
|---|---|---|
| Taille | 121 Mo | 53 Mo |
| Lire le fichier | plus de 30 s | 0,4 s |
| Enregistrer un trait | 4 s | 5 ms |

(« Avant » est mesuré en mode test, plus lent que l'app installée. Dans l'app, la feuille est à l'écran 1,5 s après le clic.)

## Ce qui ne change pas

- Le serveur et la synchro : les traits voyagent comme avant. Une ancienne version sur la tablette continue de marcher.
- L'export `.sba`.
- Les anciennes notes s'ouvrent. Elles passent au nouveau format au premier enregistrement.

Une ancienne version de l'app **ne sait pas ouvrir** un fichier du nouveau format. `scripts/ardoise/note.py ancien` remet une note dans l'ancien.

## Relire une note sans l'app

```
scripts/ardoise/note.py voir    ma-note.sbn2
scripts/ardoise/note.py ancien  ma-note.sbn2  sortie.sbn2
```

Le script est écrit à part, en Python, sans rien à installer. Un test vérifie qu'il lit la même chose que l'app.

## En détail

Les nombres sont écrits petit bout d'abord (*little endian*).

Le fichier commence par `ARDOISE` et l'octet `1`. Puis viennent des **parties** :

```
u32 longueur · u32 crc32 du contenu · contenu · u32 longueur
```

La première partie contient toute la note. Chaque enregistrement en ajoute une. Si l'app est coupée en pleine écriture, la partie abîmée est ignorée : on perd au pire le dernier enregistrement.

Le contenu est une suite de **sections** : `u8 genre · u32 longueur · données`. Un genre inconnu est sauté.

| Genre | Contenu |
|---|---|
| 1 · noms | `u32 longueur · texte`. Pages et appareils, numérotés dans l'ordre. |
| 2 · styles | des documents BSON : plume, couleur, taille… Numérotés aussi. |
| 3 · traits | voir plus bas |
| 4 · opérations | le journal : ajouté, effacé, remis |
| 5 · le reste | un document BSON : tout sauf les traits et le journal. Le dernier du fichier compte. |

**Un nom de trait** : `0` puis 16 octets (UUID), ou `1 · u32 longueur · texte`.

**Un trait** : `u8 drapeaux · u32 page · u32 style · nom · u32 nombre de points · points`.
- Un point fait 2 ou 3 `float32` : x, y, pression.
- Drapeaux : `1` le trait est écrit en BSON (`u8 · u32 page · BSON`), `2` il y a la pression, `4` il est effacé.
- Dans une partie ajoutée, la page vaut 0 : c'est l'opération du journal qui dit où va le trait.

**Une opération** : `u8 drapeaux · i64 date (ms) · u32 appareil · u32 numéro de page · nom de l'opération · nom du trait · [u32 page]`.
- Drapeaux : `1` écrite en BSON, `2` la page est là. Les 4 bits du haut : `0` ajouté, `1` effacé, `2` remis.

**Le reste** garde les clés d'avant. Une page qui a des traits porte `n: true`.

## Le ménage

À la fermeture d'une note, si ce qui a été ajouté dépasse la note elle-même (et 1 Mo), le fichier est réécrit d'un bloc. Rien n'est perdu : ni les traits effacés, ni le journal.

## Dans le code

- `lib/atlas/storage/note_file.dart` : lire et écrire le format
- `lib/atlas/storage/note_store.dart` : enregistrer, faire le ménage
- `lib/atlas/calc/ink_scan.dart` : chercher les calculs et les signes seulement là où ça a changé
