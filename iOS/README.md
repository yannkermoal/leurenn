# Leurenn pour iPhone

La télécommande de scène de Leurenn, vos bibliothèques dans la poche, et un carnet de post-it et de tâches. iOS 26
ou plus récent, et watchOS 26 pour l'app Apple Watch. En préparation : l'app n'est pas encore sur l'App Store.

## Fonctionnalités

- **Télécommande du Mac** : scannez le QR code de « Télécommande sur iPhone ». Diapo suivante ou précédente
  (diaporama de Leurenn, Keynote, PowerPoint, PDF…), notes en grand, minuteur, dessin, projecteur, sous-titres.
  L'écran reste allumé.
- **Questions du public** : les plus votées en tête, à marquer « répondu ».
- **Écran verrouillé et Dynamic Island** : diapo, temps, et les deux boutons, sans déverrouiller.
- **Vibrations** : à une minute de la fin, à la fin, et quand une question prend la tête.
- **Présenter sans le Mac** : un post-it devient un diaporama, sur un écran externe (AirPlay ou câble) ou en plein écran
  sur l'iPhone. Les notes restent sur le téléphone.
- **Écoute** : l'iPhone (ou le Mac, choisi depuis l'iPhone) entend la réunion ou le public, repère chaque question et
  affiche une réponse à dire, tirée de vos bibliothèques et de ce qui vient d'être dit. « Répondre maintenant » vaut
  pour ce qui n'était pas une question. Sur scène, le bouton « Écoute » montre la réponse au-dessus de vos notes.
- **Apple Watch** : touchez « Écouter », la montre entend la question et la réponse s'affiche à votre poignet, avec une
  vibration. Si l'iPhone ou le Mac écoute déjà, la montre montre ses réponses, sans second micro. Vous pouvez aussi lui
  dicter une question.
- **Répétition** : dans le menu de la scène, « Répéter et faire le bilan ». L'iPhone écoute, suit les diapos, puis donne
  le temps par diapo, le débit, les mots de remplissage, les silences et des conseils. À garder en post-it ou à partager.
- **Documents** : parcourez vos bibliothèques, cherchez, lisez les notes Markdown (liens entre notes, images, tableaux),
  les PDF et les images. Loin du Mac, les documents déjà ouverts gardent leur mise en page, les autres se lisent en texte
  seul. Une note à plusieurs diapos se présente
  depuis l'iPhone.
- **Carnet** : post-it et tâches en Markdown, au même format que sur le Mac. Dès que l'iPhone est relié au Mac, les deux
  carnets se suivent en direct ; deux textes changés des deux côtés deviennent deux post-it. Vous pouvez aussi choisir un
  dossier d'iCloud Drive.
- **Tâches** : la même liste que sur le Mac, avec ses échéances, ses priorités et ses projets en couleur. Écrivez
  « Appeler Paul demain à 14h », tout est compris. Glissez une tâche pour la cocher ou la reporter, touchez-la pour la
  régler. Une coche ou une suppression s'annule. Celles du jour sont aussi sur l'accueil, et les cases d'un post-it s'ajoutent d'un appui.
- **Rappels** : à l'heure dite, app fermée et loin du Mac, avec « Marquer comme faite », « Dans une heure » et « Demain ».
  En scène et pendant une écoute, ils se rangent sans rien afficher.
- **Tâches à la voix** : « Dis Siri, ajoute une tâche dans Leurenn », même iPhone verrouillé, et « Dis Siri, qu'ai-je
  à faire dans Leurenn ? », iPhone déverrouillé.
- **Idées à la voix** : « Dis Siri, note une idée dans Leurenn ». Siri demande l'idée, la relit et en fait un
  post-it, sans ouvrir l'app, même iPhone verrouillé. Aussi dans Spotlight, l'app Raccourcis et sur le bouton Action
  (Réglages › Bouton Action › Raccourci › Noter une idée).
- **Discussions avec l'IA** : onglet « Demander », puis « Discussions ». Photos, appareil photo, PDF, Word et fichiers
  texte joints, réponses écrites au fur et à mesure, schémas, graphiques, tableaux et code dessinés, recherche sur le Web
  avec ses sources, réflexion approfondie, vos bibliothèques consultées, dictée et lecture à voix haute. Arrêter,
  refaire avec un autre modèle, corriger une question, repartir d'une réponse. L'historique se cherche, s'épingle, se
  renomme et se partage ; une suppression s'annule. Il faut votre clé API Claude ; les discussions restent sur l'iPhone.
- **Questions à vos bibliothèques** : posez une question dans l'onglet « Demander », au clavier ou en la dictant. Le Mac
  cherche dans vos bibliothèques, rédige la réponse avec l'IA choisie dans ses réglages, et l'iPhone l'affiche avec les
  passages qui l'appuient, dont vous pouvez ouvrir le document. Une question de suivi reprend la conversation. Vous pouvez
  l'écouter, la garder en post-it ou la partager. Sans IA, vous recevez les passages
  trouvés. Loin du Mac et sans clé Claude, la question attend dans l'app et part à votre retour. À la voix : « Dis Siri, pose une question à
  Leurenn », iPhone déverrouillé.
- **Sans le Mac** : ajoutez votre clé API Claude dans Réglages › IA. L'iPhone cherche dans sa copie de vos bibliothèques
  et demande la réponse à Claude, pour les questions comme en écoute. « Répondre depuis l'iPhone », une fois éteint,
  redonne la main au Mac et à l'IA réglée chez lui ; l'iPhone prend le relais si le Mac se tait.
- **Vos bibliothèques sur l'iPhone** : leur texte est copié depuis le Mac, puis mis à jour dès qu'il est à portée. Les
  originaux restent où ils sont, sur Google Drive par exemple. La recherche mêle les mots et le sens, sur l'iPhone.
- **Menu Partager** : un texte ou une page Web d'une autre app devient une idée.

## Limites connues

- Apple impose le nom de l'app dans la phrase dite à Siri. Pour une phrase plus courte, créez dans l'app Raccourcis un
  raccourci à votre nom qui contient « Noter une idée ».
- Une idée partagée depuis une autre app rejoint le carnet à la prochaine ouverture de Leurenn, ou à la prochaine
  idée dictée.
- Écran verrouillé, l'iPhone n'écoute pas le Mac : une diapo changée sur le Mac n'apparaît qu'au prochain appui.
- La liaison dure le temps d'une ouverture de la télécommande. Pour la garder, activez « Rester relié à mon iPhone »
  sous le QR code du Mac ; sinon, un nouveau scan est demandé à chaque fois.
- L'iPhone et le Mac doivent être sur le même Wi-Fi, ou tous deux connectés au même compte Tailscale, et Leurenn
  ouvert sur le Mac. Une question en attente part quand l'app iPhone est ouverte, pas en arrière-plan.
- Un document ajouté pendant que le Mac est éteint n'arrive sur l'iPhone qu'au retour du Mac : c'est lui qui lit le Drive.
- La montre n'a pas de reconnaissance vocale ouverte aux apps : l'iPhone doit rester à sa portée, il transcrit pour elle.
- Chaque réponse rédigée est un appel à votre IA, avec votre clé, que le Mac ou l'iPhone réponde. En mode écoute, 60 réponses au plus
  partent toutes seules par écoute ; ensuite, un appui les demande.
- Avec son propre micro, l'iPhone écoute quand l'app est à l'écran. La quitter, un appel ou une autre app qui prend le micro arrête l'écoute.
- La première écoute peut demander à iOS de télécharger le modèle de transcription de votre langue.
- Le carnet se partage quand l'app iPhone est ouverte et reliée au Mac. Loin de lui, les changements attendent.
- Une tâche datée sur le Mac n'a son rappel sur l'iPhone qu'après la prochaine ouverture de l'app. Les deux appareils
  rappellent une tâche ; chacun a son réglage.
- iOS garde 64 rappels au plus par app : les 60 prochains sont prêts, les suivants le sont au fil des ouvertures.
- Une image du Web dans une note n'est pas chargée : son site saurait que vous la lisez.
- Google Drive et Dropbox ne se laissent pas toujours choisir comme dossier sur iPhone. iCloud Drive, oui.

## Liaison avec le Mac

Le QR code contient l'adresse de la page du navigateur, puis, après le « # », un port et un secret tiré au sort à chaque
ouverture. Avec « Rester relié à mon iPhone », ce secret est gardé dans le trousseau du Mac et la liaison s'ouvre avec
Leurenn ; éteindre le réglage l'efface et coupe l'iPhone aussitôt. L'app s'en sert comme clé partagée TLS 1.2 (`Sources/RemoteLink.swift`), exigée à chaque connexion. Un
navigateur n'envoie jamais ce qui suit le « # ». L'app ne parle qu'à votre Mac et, avec votre clé, à l'API d'Anthropic :
pas de compte, pas de statistiques.

Le QR code donne aussi les autres adresses du Mac, dont celle de Tailscale. L'iPhone les essaie ensemble et garde la
première qui répond. La clé reste exigée par Tailscale aussi : un réseau Tailscale peut contenir d'autres machines. La page
du navigateur, elle, n'est pas chiffrée.

La clé API Claude est gardée dans le trousseau de l'iPhone, sans copie iCloud. La copie des bibliothèques est chiffrée
par iOS tant que l'iPhone n'a pas été déverrouillé après un démarrage, et exclue de la sauvegarde iCloud.
Éteindre « Les garder sur l'iPhone » l'efface.

Le Mac ne donne que les documents de ses bibliothèques actives, jamais un autre fichier. La parole est transcrite sur
l'iPhone ou le Mac, sans enregistrement ; seules la question, les dernières phrases et des passages utiles partent à l'IA.
Prévenez les personnes que vous écoutez.

## Compiler

Il faut Xcode 27. Ouvrez `iOS/TouchPresent.xcodeproj`, choisissez un simulateur et lancez.

Pour l'installer sur votre iPhone (l'app et le menu Partager ont un groupe commun, `group.` suivi de l'identifiant ; Xcode
le crée avec votre équipe), créez `iOS/Local.xcconfig` (ignoré par Git) :

```
DEVELOPMENT_TEAM = votre identifiant d'équipe
APP_IDENTIFIER = un.identifiant.a.vous
```

## Code

| Dossier | Rôle |
|---|---|
| `App/AI` | API Claude, clé dans le trousseau, réponses rédigées depuis l'iPhone |
| `App/Chat` | discussions avec l'IA : historique, demandes, pièces jointes |
| `App/Library` | copie des bibliothèques : index SQLite, recherche par les mots et par le sens, mise à jour |
| `App/Wrist` | ce que l'iPhone répond à la montre |
| `App/Stage` | la scène : ce que l'iPhone pilote, diaporama local, vibrations |
| `App/Mac` | client de la liaison chiffrée, secret gardé dans le trousseau |
| `App/Notes` | carnet : lecture, écriture, conflits, partage en direct avec le Mac, rappels des tâches |
| `App/Listen` | micro, transcription, questions entendues et réponses |
| `App/Documents` | documents des bibliothèques : copies gardées, lecture du Markdown |
| `App/Rehearsal` | répétition et son bilan |
| `App/Vault` | questions aux bibliothèques : file d'attente, réponses, lecture à voix haute |
| `App/Siri` | « Noter une idée », « Poser une question » et leurs phrases (traduites dans `AppShortcuts.strings`) |
| `App/UI` | écrans |
| `Share` | menu Partager des autres apps |
| `Shared` | communs avec les extensions : couleurs, chronomètre, activité, idées en attente, textes |
| `Widgets` | carte de l'écran verrouillé et Dynamic Island |
| `Watch` | app Apple Watch : micro, écran, vibrations |
| `Wrist` | commun à l'iPhone et à la montre : messages et son compressé |
| `Tests` | API Claude, discussions, copie des bibliothèques, montre, format des fichiers, carnet et sa fusion, idées, questions, écoute, Markdown, bilan, chronomètre, diaporama, QR code |
| `../Sources` | fichiers communs avec le Mac : `RemoteLink`, `NoteFormat`, `Slides`, `AnswerText`, `Ear`, `Hearing`, `VaultFiles`, `NoteSync`, `RehearsalStats`, `ClaudeWire`, `Prompts`, `ChatTalk`, `AnswerBlocks`, `Diagram`, `DataChart`, `ViewState` |

Les textes sont en français dans le code, l'anglais est dans `Shared/en.lproj/Localizable.strings` et, pour la montre, `Watch/en.lproj/Localizable.strings`.

Dans le simulateur, une version Debug peut écouter un texte au lieu du micro, une phrase par ligne :
`SIMCTL_CHILD_PAROLES="Combien coûte l'abonnement ?" xcrun simctl launch booted <identifiant>`. De même,
`SIMCTL_CHILD_FAUSSE_IA=http://127.0.0.1:<port>` remplace l'API d'Anthropic par un serveur d'essai de cette machine.
