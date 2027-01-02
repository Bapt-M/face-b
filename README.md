<div align="center">

# Face B

**Un salon avec une platine vinyle, posé sur le bureau de votre Mac.**

La pochette, le disque et le bras suivent le morceau en cours dans Deezer.

![macOS 15+](https://img.shields.io/badge/macOS-15%2B-3b3b3b)
![Swift 6](https://img.shields.io/badge/Swift-6-e8542f)
![Licence MIT](https://img.shields.io/badge/licence-MIT-2f7a52)

[Installer](#installer) · [Fonctions](#ce-que-fait-lapplication) · [Lecteurs](#lecteurs-pris-en-charge) · [Limites](#limites-connues) · [English](#english)

<img src="docs/screenshots/day-wide.jpg" alt="Le salon de jour : un meuble bas avec la platine et les pochettes, une lampe orange, un cadre, un buste et un fauteuil en cuir" width="100%">

</div>

Face B s'affiche derrière les icônes, à la place du fond d'écran. Lancez un morceau : sa pochette se pose à
côté de la platine, le disque tourne et le bras avance avec la lecture. Le précédent, le suivant et ceux qui
viennent après sont rangés sur le meuble.

Les pochettes des images de cette page sont inventées.

## Le salon : jour et nuit, quatre cadrages

| | Jour | Nuit |
| :---: | :---: | :---: |
| **Large** | <img src="docs/screenshots/day-wide.jpg" alt="Cadrage large, de jour" width="400"> | <img src="docs/screenshots/night-wide.jpg" alt="Cadrage large, de nuit" width="400"> |
| **Moyen** | <img src="docs/screenshots/day-mid.jpg" alt="Cadrage moyen, de jour" width="400"> | <img src="docs/screenshots/night-mid.jpg" alt="Cadrage moyen, de nuit" width="400"> |
| **Proche** | <img src="docs/screenshots/day-close.jpg" alt="Cadrage proche, de jour" width="400"> | <img src="docs/screenshots/night-close.jpg" alt="Cadrage proche, de nuit" width="400"> |
| **Télévision** | <img src="docs/screenshots/day-television.jpg" alt="Cadrage télévision, de jour" width="400"> | <img src="docs/screenshots/night-television.jpg" alt="Cadrage télévision, de nuit" width="400"> |

Le cadrage télévision est la vue depuis un canapé : bien en face, à 3,50 m du meuble et 1,30 m de haut, avec le bord avant
du meuble sur le bas de l'écran.

## Le bureau : la lampe prend la couleur de la pochette

| | |
| :---: | :---: |
| <img src="docs/screenshots/desk-day.jpg" alt="Le bureau, de jour" width="400"> | <img src="docs/screenshots/desk-night.jpg" alt="Le bureau, de nuit, lampe orange" width="400"> |
| <img src="docs/screenshots/desk-night-teal.jpg" alt="Le bureau, de nuit, lampe turquoise" width="400"> | <img src="docs/screenshots/desk-night-violet.jpg" alt="Le bureau, de nuit, lampe violette" width="400"> |

Un deuxième décor, à choisir dans le menu « Décor » : un bureau en noyer vu de tout près, avec la pochette en cours sur
son support et les prochains morceaux posés à côté de la platine. La nuit, la lampe prend la couleur dominante de la
pochette. Avec une pochette grise ou en noir et blanc, elle garde sa lumière orangée. Cette option existe aussi pour le
salon, où elle est désactivée au départ.

Chaque décor garde ses objets, son cadrage et ses réglages. Dans les deux, le mode automatique fixe le jour de 8 h à 19 h.

Pour garder plusieurs aménagements, choisissez « Décor → Enregistrer le décor actuel… » et donnez-lui un nom. Il s'ajoute
au menu, et un clic le remet en place avec ses objets, ses images, son cadrage et la place des paroles.

## Ce que fait l'application

- **La musique se voit.** Pochette en cours, étiquette du disque et position du bras suivent la lecture. Avec
  Deezer, le bac montre aussi les prochains morceaux.
- **Le bureau se clique.** Les pochettes « précédent » et « suivant » changent de morceau, la platine lance ou
  met en pause, la lampe s'allume et s'éteint. Les autres pochettes ouvrent le lecteur de musique. Ces zones se
  désactivent dans les réglages. Une zone peut recouvrir une icône du bureau placée en dessous.
- **Les paroles s'affichent sur le mur**, si vous les activez, et suivent le morceau. On les place où l'on veut,
  avec une position par cadrage.
- **Deux décors**, un salon et un bureau, et cinq cadrages. Vos aménagements s'enregistrent sous un nom.
- **La pièce se change.** On déplace, ajoute ou retire des objets, et chaque cadre reçoit sa propre image.
- **Deux rendus.** Un rendu réaliste, ou une 3D simple calculée en direct, avec un fond transparent possible
  pour garder son fond d'écran.
- **Le Mac reste tranquille.** Le rendu s'arrête quand des fenêtres couvrent le bureau, quand l'écran dort ou
  quand la session est inactive. « Réduire les animations » est respecté.
- **Plusieurs écrans**, au choix. Si aucun écran choisi n'est branché, le salon passe sur celui du Mac.

Tout se règle depuis l'icône en forme de disque dans la barre des menus.

## Installer

Il faut macOS 15 ou plus récent et Swift 6. Les Command Line Tools suffisent (`xcode-select --install`), Xcode
n'est pas nécessaire. Aucune version déjà compilée n'est proposée pour l'instant.

```bash
git clone https://github.com/Bapt-M/face-b.git
cd face-b
scripts/build-app.sh
open "build/Face B.app"
```

Le dépôt pèse environ 280 Mo : il contient les modèles 3D et les images du rendu réaliste.

<details>
<summary>Ouvrir une copie compilée sur un autre Mac</summary>

L'application n'est pas notarisée par Apple : elle porte une simple signature locale. macOS refuse donc de
l'ouvrir la première fois.

1. Ouvrir `Face B.app` une première fois et fermer le message.
2. Aller dans Réglages Système > Confidentialité et sécurité.
3. Cliquer sur « Ouvrir quand même », puis confirmer.

Une application compilée sur votre Mac s'ouvre sans cette étape.

</details>

## Aménager la pièce

<img src="docs/screenshots/editor.jpg" alt="L'éditeur : le catalogue d'objets à gauche, la pièce au centre avec un cadre sélectionné, le choix de l'image du cadre à droite" width="100%">

Dans le menu, « Aménager… » ouvre l'éditeur. On y prend des objets dans le catalogue, on les déplace à la
souris ou au clavier, et on choisit une image pour chaque cadre.

« Importer un modèle USDZ… » ajoute vos propres objets (100 Mo au plus). Le modèle est
copié dans `~/Library/Application Support/FaceB`.

<details>
<summary>Ajouter un objet au projet lui-même</summary>

1. Placer le fichier `.usdz` dans `Sources/RoomKit/Resources`, en suivant les conventions de
   [docs/ASSETS.md](docs/ASSETS.md) (mètres, axe Y vers le haut, origine sous la base, face vers +Z).
2. Ajouter une entrée dans `Sources/RoomKit/Resources/catalog.json`.
3. Noter la source, l'auteur et la licence dans `docs/ASSETS.md`.

N'ajoutez que des modèles dont la licence permet la redistribution.

</details>

## Lecteurs pris en charge

| Lecteur | Par défaut |
| --- | --- |
| Deezer | suivi |
| Spotify | non suivi, à activer dans Réglages > Lecteurs suivis |
| Apple Music | non suivi, à activer au même endroit |

L'option « Réagir à toutes les applications », désactivée par défaut, ajoute les autres lecteurs que macOS
signale.

Les navigateurs (Safari et ses applications web, Chrome, Firefox, Edge, Arc, Brave, Opera, Vivaldi,
Orion…) ne sont jamais suivis, quels que soient les réglages. Une vidéo dans un onglet ne change donc pas le
disque.

Quand une autre application devient la source de lecture de macOS, la platine continue de suivre Deezer,
relu toutes les trois secondes. En revanche, macOS enverrait les commandes à cette autre application : le
menu et les zones cliquables de lecture sont alors sans effet, jusqu'à ce que Deezer redevienne la source
active.

La pochette est celle que le lecteur transmet à macOS. Deezer n'y envoie qu'une image de 150 pixels : elle est
remplacée par la grande pochette quand le morceau est trouvé dans la file d'attente.

## Comment ça marche

### Le rendu réaliste

La lumière de la pièce est calculée à l'avance avec Blender. L'application ne dessine en direct que ce qui
bouge : le bras, l'étiquette du disque, les pochettes, les images des cadres et l'éclairage. Les images
fournies correspondent aux décors d'origine : quatre cadrages pour le salon, « Au plus près » pour le bureau.

Un décor aménagé s'affiche d'abord en 3D simple. Si [Blender](https://www.blender.org) est installé, le bouton
« Calculer » des réglages refait les images pour ce décor, sur votre Mac et en arrière-plan. Comptez de 10 à
40 minutes selon le Mac et environ 300 Mo de disque. Les images des décors enregistrés
sont gardées. Pour les autres, seul le dernier calcul reste.
Changer l'image d'un cadre ne demande pas de nouveau calcul. Si un cadrage manque à un décor déjà calculé, il
s'affiche en 3D simple, et « Calculer » n'ajoute que ses images.

Sur un Mac M5, un disque qui tourne demande environ 2 % d'un cœur et 260 Mo de mémoire en rendu réaliste, 9 %
et 900 Mo en 3D simple. Rien n'est dessiné quand le bureau est couvert.

La 3D simple est aussi utilisée avec le fond transparent, sur un écran vertical ou très large, et quand
« Rendu réaliste » est désactivé.

### Les prochains morceaux

macOS ne donne que le morceau en cours. Pour le précédent et les suivants, Face B lit la file d'attente que l'application
Deezer enregistre sur le Mac, sans jamais la modifier, puis demande les pochettes à l'interface publique de
Deezer. Ce format de fichier n'est pas documenté : une mise à jour de Deezer peut le changer. Les emplacements
montrent alors les derniers morceaux écoutés, comme avec Spotify et Apple Music.

Deezer n'enregistre sa file qu'environ une fois par minute. Après le lancement d'une nouvelle playlist, les
pochettes peuvent donc mettre jusqu'à une minute à arriver. Ensuite, elles suivent chaque changement de morceau.

### Les paroles

Elles sont désactivées au départ. On les active dans le menu ou dans Réglages > Paroles, et on y glisse le bloc
pour le placer. Elles viennent de [LRCLIB](https://lrclib.net), une base libre et sans compte. Seules les
paroles synchronisées s'affichent : si un morceau n'en a pas, le mur reste vide et les réglages le signalent.

## Limites connues

- Essayé uniquement sur un Mac Apple Silicon sous macOS 26, avec Deezer. Spotify, Apple Music, les Mac Intel
  et macOS 15 restent à essayer : vos retours sont utiles.
- L'interface est en français.

**Une dépendance fragile.** macOS n'offre pas d'interface publique pour savoir ce que lisent les autres applications. Face B passe par
une interface privée, MediaRemote, au moyen de
[mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) et du Perl fourni avec macOS. Une mise
à jour de macOS peut casser cette lecture à tout moment. La pièce reste alors affichée, mais elle ne suit
plus la musique. Quand le composant s'arrête de lui-même, le menu indique « Lecture indisponible sur ce
macOS ».

## Données

Les réglages et la disposition de la pièce sont enregistrés dans `~/Library/Application Support/FaceB`.

Deux fonctions utilisent le réseau, sans compte ni cookie :

- **Les pochettes des prochains morceaux**, actives au départ. Face B envoie à `api.deezer.com` le numéro de
  chaque morceau et télécharge les images depuis les serveurs de Deezer. Réglage : Réglages > Deezer.
- **Les paroles**, désactivées au départ. Face B envoie à `lrclib.net` le titre, l'artiste et la durée du
  morceau en cours. Réglage : Réglages > Paroles.

Si les deux sont désactivées, l'application ne fait aucune requête.

## Développer

```bash
scripts/test.sh
```

| Dossier | Contenu |
| --- | --- |
| `Sources/FaceBCore` | Types partagés, réglages, disposition de la pièce |
| `Sources/NowPlaying` | Lecture et commandes des lecteurs, file d'attente de Deezer, recherche des paroles |
| `Sources/RoomKit` | La pièce en 3D simple et le rendu réaliste |
| `Sources/Editor` | L'éditeur « Aménager » |
| `Sources/DesktopShell` | Fenêtres du bureau, menu, réglages |
| `Sources/FaceBApp` | L'application qui assemble le tout |
| `scripts/` | Compilation, tests, calcul des images avec Blender |

Les règles du projet sont dans [docs/CONVENTIONS.md](docs/CONVENTIONS.md). `scripts/build-adapter.sh` ne sert
qu'après une modification des sources de mediaremote-adapter : le composant compilé est déjà dans le dépôt.

## Crédits et licences

- Code : licence MIT, voir [LICENSE](LICENSE).
- Modèles et textures : [Poly Haven](https://polyhaven.com), CC0 1.0. Liste et auteurs dans
  [docs/ASSETS.md](docs/ASSETS.md).
- Paroles : [LRCLIB](https://lrclib.net). Aucune parole n'est livrée avec l'application.
- mediaremote-adapter : BSD 3 clauses, voir [THIRD_PARTY.md](THIRD_PARTY.md).

Face B est un projet indépendant. Il n'est ni affilié à l'application commerciale qui l'a inspiré, ni à
Deezer, Spotify ou Apple.

## English

Face B is an open source (MIT) macOS app that shows a near-photorealistic living room or desk with a working
turntable on your desktop, behind the icons. The desk lamp can take the main colour of the album cover. It
follows Deezer by default. Spotify and Apple Music can be switched on but have not been tested yet; web browsers
are never followed. Synced lyrics from LRCLIB can be shown on the wall (off by default). It needs macOS 15 or
later and builds with the Command Line Tools only (see [Installer](#installer)). It is not notarised and relies
on a private macOS interface, so a system update may break it. The interface is in French.
