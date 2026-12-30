# Les dossiers d'un cours

Les règles de l'app (`lib/atlas/files/course_folders.dart`).

```
Électricité
├─ Théorie
│    Notes - Électricité        la grande feuille infinie, une seule par cours
│    Ch. 2 - Lenz-Faraday       les slides et le syllabus du prof
│    une Ardoise de théorie
├─ Exercices
│    Séance 3 - Circuits magnétiques
│    une Ardoise d'exercices
├─ Labos
│    Labo 1 - Transformateur
└─ Examen
     Consignes
     Examen janvier 2026
     Ma synthèse
```

1. **Quatre dossiers, toujours les mêmes**, dans cet ordre, sans rien en dessous. Un dossier n'existe que s'il y a quelque chose dedans : on le crée en y mettant le premier fichier. On n'invente jamais un nouveau dossier de cours.
2. **La théorie tient sur une seule feuille infinie.** On ne découpe pas par chapitre et on ne sait pas toujours quand un chapitre commence. L'app retrouve les jours de cours toute seule (`sheet_days.dart` : le journal sait quand chaque trait a été écrit) et les titres écrits avec `#`. La feuille s'ouvre là où l'écriture s'est arrêtée.
3. **Les fichiers rangés tout seuls s'appellent « numéro - sujet »** : « Séance 3 - Circuits magnétiques », « Labo 1 - … », « Ch. 2 - … ». Sans numéro connu, la date : « Séance du 6 janvier », ou « Séance du 6 janvier - Comparateur » si le sujet est lisible. Le PDF de préparation finit par « (prépa) », une nouvelle version par « (mis à jour le 6 janvier) ». Jamais le nom de fichier du prof.
4. **Une Ardoise va avec son sujet** : une leçon dans Théorie, un exercice au tableau dans Exercices. Créée depuis la page d'un cours, elle va dans Théorie.
5. **Ce que l'élève a rangé ou renommé ne bouge plus.**

## La corbeille

Une note supprimée reste 30 jours dans la corbeille, d'où elle revient à sa place. Il n'y a rien à confirmer : « Annuler » suffit. Supprimer un dossier demande encore, et ses notes vont dans la corbeille une par une.

- **Sur l'appareil** (`lib/atlas/files/note_bin.dart`) : la note et ses fichiers sont copiés hors du dossier des notes *avant* d'être supprimés. Si la copie rate, la note reste.
- **Sur le serveur** : une note supprimée n'est que marquée (`deleted`). Avant d'être marquée pour de bon, elle envoie ses derniers traits. La page montre donc aussi ce que les autres appareils ont supprimé (`AtlasSyncService.deletedNotes`).
- **Revenir** : l'appareil note d'abord que la note revient (`restored.json`), et remet le fichier ensuite. Dans l'autre ordre, la synchronisation la supprimerait aussitôt.
- Si son nom est pris, elle revient à côté : « Cours (2) ».
- **Après 30 jours**, elle disparaît de la page et de l'appareil. Le serveur, lui, garde encore ses données : rien ne les efface.
