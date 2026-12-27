# Leurenn

**L'outil de présentation tout-en-un pour Mac** : dessinez sur l'écran, affichez vos touches,
capturez et annotez une zone, mettez en valeur votre curseur… le tout dans une interface en verre
(Liquid Glass), depuis la barre des menus.

*Leurenn*, « la scène » en breton, s'appelait « Touch Present » jusqu'à la version 1.28.
Vos réglages, vos clés et vos notes sont conservés, et les dossiers « Touch Present » déjà créés gardent leur nom.

> *English: Leurenn is a free, open-source macOS menu bar app for presenters and teachers:
> draw on screen, show keystrokes, pinned & annotated screenshots, spotlight, magnifier, timer,
> sticky notes that turn into slides, a to-do list, time tracking, on-device voice dictation, meeting transcription
> and a launcher with AI answers. The interface is available in English and French.*

![Licence MIT](https://img.shields.io/badge/licence-MIT-blue)
![macOS 13+](https://img.shields.io/badge/macOS-13%2B-black)
![Swift](https://img.shields.io/badge/Swift-6-orange)
![Gratuit](https://img.shields.io/badge/prix-gratuit-brightgreen)

![Leurenn : panneau de contrôle et discussion avec l'IA](docs/screenshot.png)

## Fonctionnalités

### Dessin sur l'écran
- Crayon, surligneur, **pointeur laser** (s'efface tout seul), **texte**
- Formes : flèche, double flèche, ligne, rectangle, cercle, triangle, étoile, bulle, **pastilles numérotées**,
  avec ou sans remplissage
- **Flouter** une zone, gomme, déplacer un élément, annuler, tout effacer
- 3 épaisseurs, 5 couleurs, **tableau blanc ou noir**
- Les dessins **suivent le défilement** de la page (molette ou deux doigts)

### Capture façon CleanShot
![Capture épinglée en cours d'annotation](docs/capture.png)

- `⌃⌥R` : sélectionnez une zone (dimensions affichées, `⇧` pour un carré)
- La capture est **copiée** dans le presse-papiers et **épinglée à l'écran**, à l'endroit capturé
- **Annotez-la** avec les mêmes outils que le dessin (double-clic ou `E`), puis `↩` : l'image annotée est recopiée
- **Copier**, **enregistrer** sur le Bureau, **glisser** vers une app (Mail, Slack, Finder…),
  **copier le texte** de l'image (reconnaissance de texte, français et anglais)
- Le flou **pixelise** vraiment la zone : mots de passe et données sensibles restent illisibles
- `⌃⌥P` : capture de tout l'écran, avec vos dessins

### Pendant la présentation
- **Touches affichées** à l'écran, comme des touches de clavier noires à écriture blanche (« ⌘ ⇧ S »,
  « ⌘ + clic », texte tapé…), jamais dans les gestionnaires de mots de passe (liste modifiable)
- **Curseur surligné** et clics visibles
- **Projecteur** : l'écran s'assombrit sauf autour du curseur
- **Loupe** ×2, ×3 ou ×4 qui suit le curseur
- **Minuteur** : chronomètre ou compte à rebours (orange la dernière minute, rouge au-delà)
- **Diaporama depuis un post-it** : le bouton ▶︎ d'un post-it (ou « Présenter : … » dans le lanceur) le montre en
  plein écran, une diapo par titre `#` ou `##` (ou par ligne `---`). Puces, cases à cocher, code, gras.
  Les lignes « Note : … » sont pour l'orateur. → Espace clic : suivante · ← clic droit : précédente ·
  D : dessiner · R : répétition · S : sous-titres · V : suivre ma voix · C : coach en direct ·
  Q : QR code des questions du public · E : schémas pas à pas · Échap : quitter.
- **Diapos illustrées** : un bloc ` ```mermaid ` ou un tableau Markdown dans le post-it devient un schéma, un graphique ou
  un tableau, agrandi à la taille de la diapo. Un schéma peut se dévoiler pas à pas, un clic par étape. Dans une réponse de
  l'IA, un bouton met le schéma dans un post-it, prêt à présenter.
- **Diapos qui suivent votre voix** (V) : la suivante s'affiche quand vous prononcez la fin de la diapo
  (la fin de ses notes, sinon de son texte). Mains libres, sans télécommande.
- **Diapos par l'IA** : le bouton ✦ d'un post-it transforme vos idées en vrai diaporama (titres, puces courtes,
  notes de l'orateur, un schéma quand il s'y prête) dans un nouveau post-it, prêt à présenter. Par Claude ou Gemini, avec votre clé ;
  seul le texte du post-it est envoyé.
- **Coach de répétition** : présentez à voix haute (R dans le diaporama, ou le lanceur) ; à la fin, débit en mots
  par minute, mots de remplissage (« euh », « du coup »…), silences et temps par diapo, avec des conseils.
  Transcrit sur ce Mac ; le bilan est rangé dans le dossier des notes, sous « Répétitions ».
- **Coach en direct** (C, ou le lanceur) : pendant la vraie présentation, un petit cadran que vous seul voyez
  (invisible au partage d'écran et dans les vidéos) montre votre débit, les « euh » de la dernière minute et le
  temps passé sur la diapo, et vous prévient : « Ralentissez », « Faites une pause », « Passez à la suite ».
- **Sous-titres en direct** : ce que vous dites s'affiche en bas de l'écran, pour le public et le partage d'écran
  (reconnaissance vocale d'Apple, sur le Mac quand la langue le permet). Le texte s'efface après 4 secondes sans parole.
  Pour les couper : la bulle bleue du dock, le × qui apparaît sous la souris, ou le lanceur.
  **Traduits** si vous le voulez : vous parlez français, le public lit en anglais (ou dans une autre langue), avec ou sans
  vos mots en dessous. Traduction d'Apple, sur ce Mac (macOS 26 ou plus récent) ; désactivée par défaut, dans
  Réglages › Projecteur, loupe, minuteur.
- **Télécommande sur iPhone** : scannez le QR code, une page s'ouvre sur le téléphone (même Wi-Fi, rien à installer) :
  diapo suivante ou précédente (diaporama de Leurenn, Keynote, PowerPoint, PDF…), notes, minuteur, dessin,
  sous-titres. Un code secret dans l'adresse protège l'accès. Une **app iPhone** est en préparation, reliée au Mac par
  le même QR code et une liaison chiffrée, en Wi-Fi ou par Tailscale : mode écoute, lecture de vos bibliothèques,
  post-it et tâches partagés en direct, répétition. Avec votre clé API Claude, elle répond aussi Mac éteint, et
  l'Apple Watch écoute et affiche les réponses. Voir [`iOS/`](iOS/README.md).
- **Mode écoute** (lanceur : « Mode écoute ») : le Mac écoute la salle (micro) ou une visio (son du Mac), repère chaque
  question et propose une réponse à dire, d'après vos bibliothèques et ce qui vient d'être dit. Une question déjà
  préparée dans le prompteur sort aussitôt, sans appel à l'IA. ↩ répond à ce qui vient d'être dit, Espace met en pause.
  La fenêtre reste hors du partage d'écran. Rien n'est enregistré : la parole est transcrite sur le Mac, seules la
  question et les dernières phrases partent à votre IA. Prévenez les personnes présentes.
  Au choix, l'app économise l'IA : une question déjà posée retrouve sa réponse, même dite autrement, puis un extrait
  de vos documents peut suffire. Éteint par défaut ; allumé, seules les réponses
  appuyées sur vos documents sont gardées, sur l'appareil. Le modèle de l'écoute se choisit à part (Haiku, par exemple).
- **Questions du public** : un second QR code (Q sur les diapos, ou le lanceur) ouvre une page où la salle pose
  ses questions, anonymement, et vote pour celles des autres. Vous les voyez sur la télécommande, les plus votées
  en tête, et les marquez « répondu ». Cette page ne peut pas piloter les diapos.
- **Enregistrement vidéo** de l'écran, avec les touches, le curseur et les dessins, le son de l'ordinateur et votre
  micro, et si vous voulez votre caméra dans une bulle. MP4 dans Vidéos › Leurenn ; la pastille d'arrêt n'est pas filmée.
- **Montage automatique** (lanceur, « Vidéo : … ») : **zoom** façon Screen Studio sur chaque clic (la caméra
  s'approche, suit les clics rapprochés, puis recule), **version verticale** 9:16 qui suit le curseur pour les
  réseaux, et **chapitres, résumé et sous-titres** `.srt` (transcription sur ce Mac ; chapitres par Apple
  Intelligence, sinon Claude ou Gemini avec votre clé, sinon découpage simple).
- **Page de partage** : la dernière vidéo, ses sous-titres et ses chapitres cliquables, les diapos avec leurs notes
  et le bilan de répétition, dans un dossier autonome (`index.html`) à envoyer ou mettre en ligne.
- **Mode Démo automatique** : dès que vous partagez votre écran (Zoom, Meet, Teams, Webex…), le mode Démo se lance,
  et tout revient comme avant à la fin du partage (désactivable dans Réglages › Effets).

### Post-it et tâches
- **Post-it** flottants en verre teinté (5 couleurs), déplaçables, redimensionnables
- **Réduire** un post-it à sa première ligne (bouton ou double-clic) et **aligner** tous les post-it
  en colonnes en haut à droite de l'écran
- **Post-it aimantés** : approchez-en un d'un autre (dessous, dessus, à côté) ou d'un bord de l'écran, il se colle.
  Collé dessous, il prend la largeur de la pile et pousse la suite vers le bas. Une pile se déplace d'un bloc ;
  réduire ou déplier un post-it fait remonter ou descendre ceux du dessous. ⌥ en glissant : détacher un post-it
  seul (la pile se referme) ; ⌘ : déplacer sans aimant.
- **Épingle** : un post-it épinglé reste au premier plan, au-dessus des apps ; les autres passent derrière.
- **Tâches** (`⌃⌥O`) : écrivez comme vous parlez, « Envoyer le devis vendredi à 14h #refonte !! ». Échéance, heure,
  répétition (« tous les lundis »), projet et priorité s'affichent en pastilles ; un clic sur l'une d'elles la refuse.
  Collez une liste : une tâche par ligne, sans doublon.
- **Rangées par échéance** : en retard, aujourd'hui, demain, 7 prochains jours, plus tard. Filtres par jour et par projet
  (ceux de Leurenn, avec leur couleur). Chaque suppression s'annule.
- **Rappel à l'heure dite**, avec « Marquer comme faite », « Dans une heure » et « Demain ». Pendant une présentation, il
  attend la fin.
- **Partout où une tâche naît** : les cases d'un post-it, les actions d'une réunion, une phrase dictée (⇥ pendant la
  dictée), une capture du lanceur (`+` puis la tâche). « Ma journée » montre celles du jour, une session de concentration
  peut porter sur l'une d'elles, et l'IA en découpe une grosse en étapes (seul son titre lui est envoyé).
- Sauvegarde automatique en **Markdown** dans votre dossier cloud (Google Drive, iCloud Drive ou Dropbox,
  détecté automatiquement, modifiable dans les réglages) :
  `Leurenn/Post-it/*.md` et `Leurenn/Tâches.md` (`- [ ]` / `- [x]`), lisibles partout,
  par exemple dans Obsidian. Les dates suivent l'écriture de son module Tasks (`📅 2026-12-24 ⏰ 14:30 🔁 every week ⏫`)

### Temps et concentration (inspiré de Rize)
- **Suivi automatique** du temps passé dans chaque app, classée par catégorie (code, design, documents,
  réunions, messagerie, divertissement, réseaux sociaux…). Les sites courants (YouTube, GitHub, Figma,
  Google Docs…) sont reconnus dans le navigateur. Une catégorie se change d'un clic.
- **Ma journée** (`⌃⌥J`) : score de concentration sur 100, temps actif, temps de concentration,
  changements de contexte, distractions, chronologie colorée, classement des apps et sites
- **Sessions de concentration** (`⌃⌥F`) de 25, 50 ou 90 min, avec le compte à rebours dans la barre des menus
- **Anti-distraction** : pendant une session, ouvrir une app ou un site qui distrait affiche un écran
  « Revenir au travail », avec 10 s d'attente avant de pouvoir continuer
- **Rappels de pause** après un temps de travail sans arrêt, et un écran de pause plein écran
- **Historique détaillé**, comme Rize : chaque bloc de travail avec l'app, le titre de la fenêtre et
  le site (adresse lue dans Safari, Chrome, Arc, Brave, Edge…), jour par jour, semaine et mois
- **Projets et facturation** : un projet regroupe des règles (site « github.com/client », app ou mot du
  titre de fenêtre), un client et un taux horaire. Le temps est compté automatiquement, chaque bloc
  peut être réattribué à la main, et l'export produit une synthèse Markdown et un relevé CSV
  (`Leurenn/Facturation/`)
- **Tout le projet au même endroit** : donnez-lui un ou plusieurs dossiers ; ses documents, réunions, tâches, post-it et
  rendez-vous se retrouvent sur sa page, dans le lanceur
- **Synthèse du jour en Markdown** dans `Leurenn/Journal/AAAA-MM-JJ.md` (projets, chronologie détaillée)
- **Réglages comme dans Rize** : horaires de travail (jours, début, fin) en dehors desquels rien n'est noté,
  objectifs du jour (temps actif, concentration) affichés dans Ma journée, délai d'inactivité (et un délai plus
  long pendant les visios et vidéos), durée minimale d'un bloc de concentration et interruption tolérée,
  type de chaque catégorie (travail, neutre, distraction), catégorie de chaque app ou site, apps et sites
  jamais suivis, attente de l'écran anti-distraction, export CSV de l'historique
- Le suivi s'arrête tout seul après 3 min d'inactivité (réglable), et ne dérange jamais pendant un dessin ou le minuteur

### Dictée et réunions (inspiré de Hex)
- **Dictée partout** : maintenez `⌥ Espace` et parlez, relâchez : le texte est collé là où vous écrivez.
  Un appui bref passe en mains libres (un nouvel appui colle), `Échap` annule. Le raccourci se change :
  `⌃⌥ Espace`, ou une touche seule (`⌥` droite, `⌘` droite, `fn`).
- **⇥ pendant la dictée** : choisir ce que l'on fait du texte (⇧⇥ revient) : coller tel quel, corriger,
  mettre en e-mail ou en liste à puces, traduire en anglais (avec une IA réglée), créer un post-it ou chercher
  dans le lanceur. Le choix s'affiche sous le logo.
- **Logo animé** en bas de l'écran, qui suit votre voix puis s'agite pendant la transcription. Sept dessins au choix dans
  Réglages › Dictée : Écho (par défaut), Perle noire, Fil vivant, Goutte, Cœur d'anneau, Couronne et Anneau
- **Plusieurs modèles, tous sur le Mac**, téléchargés d'un clic depuis les réglages :
  - **Parakeet Ultra** (par défaut, 740 Mo) : très rapide et précis, 25 langues européennes
  - **Cohere Transcribe 2** (2,35 Go) : le plus précis, 14 langues, et sa version **Nano** (528 Mo)
  - **Parakeet v3** (740 Mo), la transcription d'**Apple** (macOS 26) et la dictée Apple classique
  - **Whisper** Tiny à Large v3, via [whisper.cpp](https://github.com/ggml-org/whisper.cpp) (`brew install whisper-cpp`)

  Parakeet et Cohere tournent avec le moteur [transcribe.cpp](https://github.com/handy-computer/transcribe.cpp)
  (MIT), intégré à l'app : une phrase est transcrite en moins de 0,2 s une fois le modèle chargé.
  Les modèles déjà téléchargés par une autre app de dictée (Hex, BetterDictation…) sont réutilisés.
- **Historique des dictées** (recherche, copie), et le presse-papiers d'avant est remis après le collage
- **Enregistrement des appels et réunions** (`⌃⌥M`) : votre micro (« Moi ») et le son de l'ordinateur
  (« Participants ») sont enregistrés, transcrits avec horodatage, puis résumés par Apple Intelligence
  (synthèse, décisions, actions), ou à défaut par Claude ou Gemini si vous l'autorisez. Les actions deviennent
  des tâches dans un nouveau post-it. Le compte rendu Markdown et l'audio (m4a) vont dans `Leurenn/Réunions/`.
- **Détection des appels** : quand Zoom, Meet, Teams, FaceTime, Slack… utilisent le micro, Leurenn
  propose d'enregistrer

### Lanceur (façon Raycast)
- **⌘Espace** (si Spotlight ne l'utilise pas ; sinon ⇧⌘Espace, réglable) : une palette en verre au centre de l'écran. Tapez, ↑↓, ↩.
- **Recherche floue** des apps (« vsc » pour Visual Studio Code, le nom anglais marche aussi), des commandes
  de Leurenn, des rubriques des Réglages Système, des dossiers et des fichiers (Spotlight).
  Ce que vous ouvrez souvent remonte en tête. ⌘↩ : afficher dans le Finder · ⌘1 à ⌘9 : ouvrir directement.
- **Écran vide** : vos favoris (⌘P sur une app, une commande ou un texte), ce que vous lancez le plus, les apps
  ouvertes récemment, puis les commandes.
- **Le meilleur résultat garde la tête** : ↩ ouvre l'app ou la commande qui porte les mots tapés ; la ligne de l'IA ou
  du terminal ne passe devant que si rien ne porte ce nom.
- **Outils de fichiers** : tapez « / » pour les voir tous, puis par exemple « /compresser rapport ». `/compresser` (PDF,
  images, vidéos), `/fusionner` et `/diviser` (PDF), `/protéger` (mot de passe sur un PDF), `/convertir` (images, vidéos,
  sons), `/détourer` (une image sans son fond, macOS 14), `/nettoyer` (position, appareil et date d'une photo), `/couper`
  (un extrait), `/gif`, `/transcrire` (texte ou sous-titres). « je veux compresser une vidéo » marche aussi.
  Les fichiers viennent de leur nom, de la sélection du Finder, d'un copier ou d'un glisser sur le lanceur. Tout se fait
  sur ce Mac, l'original n'est jamais modifié, et le travail continue si vous fermez le lanceur. « / » donne aussi les
  commandes de Leurenn (« /dessiner »). Choix des outils et du dossier des résultats dans Réglages › Lanceur.
- **Garder le Mac éveillé** : une commande du lanceur, et d'office pendant un diaporama, le mode Démo, un enregistrement
  d'écran ou le prompteur (réglable).
- **Alias et raccourcis** : sur n'importe quelle ligne, ⌥ puis « Donner un alias… » (« saf » la met en tête) ou
  « Donner un raccourci… » (la combinaison marche depuis toutes les apps). Liste dans Réglages › Lanceur.
- **Liens rapides** : « yt lofi » cherche sur YouTube, « wiki lune » sur Wikipédia ; GitHub, Google Maps et Google
  Traduction aussi. Ajoutez les vôtres dans Réglages › Lanceur : une adresse, avec `{texte}` là où va votre saisie.
- **Emoji et symboles** : tapez « : » puis un mot (« :coeur », « :flèche »), en français ou en anglais. ← → ↑ ↓ pour
  choisir, ↩ colle, ⌘↩ copie ; les teintes de peau sont dans le menu ⌥. Les noms viennent de macOS, rien n'est téléchargé.
- **Mon agenda** : les rendez-vous des 7 prochains jours de l'app Calendrier ; ↩ rejoint la visio (Zoom, Meet, Teams…).
  Celui qui commence dans l'heure s'affiche à l'ouverture du lanceur. Tout est lu sur ce Mac ; un
  rendez-vous n'est transmis que si vous interrogez l'IA sur lui ou sur son projet.
- **Créer un rendez-vous en l'écrivant** : « déjeuner avec Paul jeudi 12 h 30 », « réunion budget demain 14h-15h30 »,
  « lunch with Paul Thursday 12:30 ». La date comprise s'affiche avant de valider ; ↩ l'ajoute à votre calendrier par
  défaut, et le message qui suit permet de l'annuler. Désactivable dans Réglages › Lanceur.
- **Fiche avant un rendez-vous** : dix minutes avant (réglable), Leurenn propose une fiche : la dernière réunion
  sur le sujet et ce qui y a été décidé, les tâches encore ouvertes, les documents récents. Rien n'est proposé s'il n'a
  rien trouvé, ni pendant un diaporama ou un partage d'écran. Aussi dans le menu ⌥ d'un rendez-vous. La fiche se fait
  sur ce Mac, sans IA ; ⌥↩ demande à l'IA de vous préparer. Désactivable dans Réglages › Réunions.
- **Tâches au clavier** : `+` puis votre phrase ajoute une tâche (↩), et ⌘↩ en enchaîne une autre. Sur une tâche : ↩ la
  coche, ⌘↩ la reporte à demain, ⌥ montre le reste, dont une session de concentration dessus.
- **Page d'un projet** : tapez son nom (ou celui du client) pour voir ses prochains rendez-vous, ses tâches ouvertes, ses
  réunions, ses documents, ses post-it et le temps passé. Sur la page, la saisie cherche dans tout le projet. Chaque ligne dit
  pourquoi elle est là : dossier du projet, mot cité (nom, client, mot-clé) ou réunion enregistrée pendant un rendez-vous du
  projet. ⌥ la retire ou en rattache une autre : votre choix l'emporte. Tout se calcule sur ce Mac, vos fichiers ne sont pas
  modifiés.
- **Retour d'un niveau** : Échap, ⌫ sur un champ vide ou la flèche ramènent à l'écran précédent, avec le texte tapé
  et la ligne choisie (Moniteur → Processus → Moniteur).
- **Calculatrice** : « 12*4,5 », « 150 + 10 % », « 20 % de 150 », « 3 h 20 en minutes », « 100 °F en °C »,
  « 2 Go en Mo », « 150 € en $ » (taux de la BCE), « 22 mars + 45 jours », « jours jusqu'au 25 décembre ».
  ↩ copie le résultat, ⇧↩ le colle.
- **Historique du presse-papiers** (⌃⌥V) : texte, liens, images et fichiers, avec aperçu, recherche,
  épinglage (⌘P) et collage direct (↩). Reste sur ce Mac ; les mots de passe des gestionnaires de mots de
  passe et les apps exclues ne sont jamais enregistrés.
- **Demander à l'IA** : tapez une question dans le lanceur, la ligne « Demander … à Claude » (ou Gemini, ou
  votre modèle local) la pose à l'IA ; ⌥↩ le fait depuis n'importe quelle ligne, et une saisie qui ressemble à
  une question met cette ligne en tête. La réponse s'appuie sur vos bibliothèques activées quand elles
  répondent, avec les sources citées ; si aucun passage n'a de rapport avec la question (moins de 60 % de ses
  mots), rien n'est envoyé de vos documents : c'est une demande classique, et c'est signalé. Avec Claude, l'IA
  peut alors chercher sur le Web (3 recherches au plus par question) : la recherche en cours s'affiche, les pages
  citées sont numérotées sous la réponse et s'ouvrent d'un clic ou avec ⌘1–9. Anthropic facture chaque recherche
  (environ 1 centime de dollar) ; le réglage « Chercher sur le Web quand vos documents ne répondent pas », dans
  Réglages › IA, la coupe. Gemini et le modèle local répondent d'après leurs seules connaissances. Pour enchaîner, tapez une
  **question de suivi** sous la réponse, puis ↩ : la conversation repart avec elle (10 questions de suivi au plus).
  Échap revient à la recherche. La ligne n'apparaît que si l'IA est activée (Réglages › IA).
- **L'IA connaît vos projets** : « où en est le projet Durand ? ». Quand la question cite un projet, la réponse s'appuie
  sur ses réunions, ses tâches, ses documents, ses post-it et ses rendez-vous, avec les sources à ouvrir. Sur la page d'un
  projet, ⌥↩ fait le point. Ces éléments partent alors au service d'IA choisi (rien ne sort avec un modèle local) ;
  désactivable dans Réglages › IA.
- **Réponses en images** : quand un dessin se comprend mieux qu'un texte (ou si vous le demandez : « fais-moi le
  schéma de… », « compare en tableau… »), l'IA l'écrit en Mermaid et Leurenn le dessine sur le Mac, sans page
  Web : organigrammes, séquences, états, cartes mentales, frises, barres, courbes, camemberts et tableaux. Chaque
  dessin s'épingle à l'écran, se copie en image ou en code Mermaid. Réglage « Dessiner des schémas et des graphiques ».
- **Météo** : « météo Lyon », « météo samedi » affiche la prévision sur sept jours, heure par heure, sans IA ; dans une
  réponse de l'IA, les chiffres viennent aussi du service météo, jamais du modèle. [Open-Meteo](https://open-meteo.com/)
  par défaut (sans clé, usage non commercial), ou Apple Weather avec la clé WeatherKit de votre compte développeur
  Apple (Réglages › Lanceur › Météo). Seule la ville est envoyée, jamais votre position.
- **Actions annexes (⌥)** : un appui sur ⌥ seule (ou ⌘K) ouvre le menu des actions de l'élément sélectionné
  (ouvrir, afficher dans le Finder, copier le chemin, ouvrir un terminal dans le dossier, chercher dans les
  bibliothèques, demander à l'IA dans un autre mode…). ↑↓ puis ↩, ou ⌘1–9 ; ⌥ ou Échap le referme. ⌥↩
  demande toujours à l'IA, dans la recherche comme dans une bibliothèque ; ⇥ exécute la saisie dans le terminal
  depuis la recherche, et ouvre ce menu dans les listes.
- **Terminal** : tapez « > » (ou le bouton à côté de la recherche) puis une commande ; ↩ l'exécute dans zsh
  et la sortie s'affiche dans le lanceur, avec le code de retour. `cd` est retenu, ↑ ↓ rappellent les commandes,
  ⌃C interrompt (deux fois : arrêt forcé), ⌃D termine une saisie, ⌘↩ ouvre dans l'app Terminal. Chaque commande a un vrai terminal : `ssh`, `sudo`, `python`… restent dans le lanceur, où l'on répond à leurs questions ligne par ligne (un mot de passe est saisi masqué et n'entre pas dans l'historique). Un programme qui dessine un menu (Claude Code sur un serveur, par exemple) reçoit aussi ↑ ↓ ← → ⇥, Espace et Échap quand rien n'est tapé. Seuls les programmes plein écran (vim, top, tmux…) vont directement dans l'app Terminal. Depuis la recherche,
  ⇥ exécute ce que vous avez tapé comme une commande. Le terminal reprend votre environnement zsh (PATH,
  variables, alias), lu une seule fois à la première ouverture du lanceur. Pour lire les mêmes dossiers
  protégés que l'app Terminal (Mail, Messages…), donnez l'**Accès complet au disque** à Leurenn
  (commande « Accès complet au disque pour le terminal »).
- **Agents de code** : Claude Code, opencode, Codex et Gemini CLI apparaissent dans le lanceur s'ils sont
  installés, et s'ouvrent dans l'app Terminal, dans le dossier courant. Leurs formes non interactives
  (`claude -p …`, `opencode run …`) s'exécutent directement dans le lanceur.
- **Commandes système** : verrouiller, mettre en veille, éteindre l'écran, redémarrer, éteindre, fermer la
  session, économiseur d'écran, vider la corbeille, éjecter les disques, couper le son, mode sombre, fichiers
  cachés, quitter toutes les apps. Les actions lourdes demandent confirmation.
- **Arrêter un processus** : apps et processus triés par processeur, avec leur mémoire ; ↩ quitte proprement,
  ⌘↩ force l'arrêt.
- **Moniteur système** : mémoire (pression, app, câblée, compressée, swap), processeur par cœur, réseau
  (débit, IP locale ; l'IP publique seulement si vous cliquez) et disque. Aussi en bulle depuis le
  bouton jauge du dock.
- **Fenêtres** : ⌃⌥← → ↑ ↓ rangent la fenêtre active sur une moitié de l'écran, ⌃⌥↩ en plein écran,
  ⌃⌥⌫ la remet comme avant ; tiers, quarts, centrer et écran suivant dans le lanceur (« Fenêtre : … »).
- **Raccourcis de texte** : « ;mail » devient votre adresse, n'importe où (Réglages › Presse-papiers).
  Variables {date}, {heure}, {presse-papiers}. Aussi dans le lanceur.
- **Mémoire de l'écran** (désactivée par défaut) : toutes les 45 s, le texte de la fenêtre au premier plan est lu
  sur ce Mac, seulement dans les apps que vous choisissez (Réglages › Presse-papiers). Retrouvez ensuite
  « le devis Durand » ou « le tableau de mardi » dans le lanceur. Aucune image gardée, rien ne quitte le Mac,
  fenêtres de mots de passe et navigation privée ignorées, effacé après 1, 7 ou 30 jours.
- **Corriger l'erreur à l'écran** : entourez une erreur, Leurenn lit son texte et ouvre Claude Code
  (ou Codex, ou Gemini CLI) dans le dossier de votre projet avec la capture ; l'agent explique la cause et
  montre le correctif avant de toucher un fichier.
- **Serveurs localhost** : les ports en écoute, avec le dossier du projet et le framework ; ↩ ouvre dans le
  navigateur, ⇧↩ copie l'adresse, ⌘↩ arrête le serveur.
- **Bibliothèques** : ajoutez vos propres dossiers (cours, documentation, notes) dans Réglages › Bibliothèques,
  puis tapez « ? » et votre question, ou le mot-clé de la bibliothèque suivi d'une espace. Les passages trouvés
  s'affichent avec leur extrait ; ↩ ouvre le PDF à la bonne page, mots surlignés. PDF, Markdown, texte, HTML, code
  et images (PNG, JPEG, HEIC…) : une image se retrouve par son nom, son dossier et le texte qu'on y lit, reconnu
  sur ce Mac ; elle s'affiche en aperçu dans les résultats, et sous la réponse de l'IA quand celle-ci la cite. Une
  note Markdown qui affiche une image (`![…](schema.png)`) la montre aussi. Avec Claude ou Gemini, les images des
  deux premiers passages partent avec la question : l'IA les voit et les explique (réglage « Montrer à l'IA les
  images trouvées », activé par défaut ; un modèle local ne reçoit que le texte lu, le mode étendu ou expert aussi). « Rappelle-moi l'archi du CRM » dans le
  lanceur suffit : la demande part à l'IA, qui affiche le schéma. Les types d'une bibliothèque déjà ajoutée se
  changent dans son menu « … ».
  Chaque passage garde son contexte (dossier › document › titres au-dessus) : la recherche par mots, par le sens et
  l'IA savent de quel document vient un extrait. Avec la recherche par le sens, les **documents liés** au passage
  choisi s'affichent en bas des résultats (un clic, ou le menu ⌥, ouvre l'autre document à la bonne page) : les
  passages d'autres fichiers sur le même sujet, en écartant les pages bâties sur le même modèle. Deux au plus
  accompagnent la question posée à l'IA (réglage « Ajouter les documents liés »). Il faut au moins quatre documents.
  **Mise à jour automatique** : un fichier ajouté, modifié, renommé ou supprimé est pris en compte en quelques
  secondes, et lui seul est relu. Si le dossier devient introuvable (disque débranché), son index est gardé. Sur un
  disque réseau, les changements faits depuis un autre ordinateur sont repris au lancement suivant ou avec
  « Réindexer maintenant ».
  Rien n'est importé sans votre accord ; vos fichiers ne sont ni copiés ni modifiés, seul un index reste sur ce Mac.
- **Réglages › IA** (tout est facultatif et désactivé par défaut) : un serveur local compatible OpenAI (Ollama,
  LM Studio, llama.cpp, vLLM, sur ce Mac ou sur une machine du réseau) ou des services en ligne ; vos clés API
  rangées dans le Trousseau Apple (iCloud si l'app est signée par un compte développeur, sinon le trousseau de ce Mac).
- **Recherche par le sens** : modèle d'embeddings local (par exemple `bge-m3`, sur ce Mac ou un serveur TEI du réseau),
  Google AI Studio (Gemini Embedding, offre gratuite possible) ou Voyage AI, avec un bouton Tester ; chaque passage
  est vectorisé une fois, les vecteurs restent sur ce Mac ; les résultats par mots arrivent tout de suite, puis sont
  mêlés à ceux par le sens.
- **Réponses avec leurs sources** : par un modèle local (par exemple `qwen3:8b`), par Gemini (Google AI Studio,
  offre gratuite possible) ou par Claude. Avec votre propre clé API, ⌥↩ (ou ⇥) dans une bibliothèque envoie
  la question et les 8 meilleurs passages à Claude (Sonnet 5.6, Haiku 5.5 ou Opus 5.6) ou à Gemini. La réponse arrive en direct,
  chaque affirmation porte le numéro de sa source, et ⌘1–9 ouvre la source à la bonne page. La clé reste dans le
  Trousseau ; vos fichiers ne sont jamais envoyés en entier. Les trois meilleurs passages partent avec un extrait
  de leurs voisins, pour qu'une explication coupée en deux reste entière.
- **Modes de réponse** : Simple (réponse courte, 8 passages), Étendu (20 passages, un analyste qui argumente,
  chaque extrait cité retrouvé mot pour mot dans sa source) ou Expert (en plus, un contradicteur qui cherche les
  faiblesses, une vérification de chaque affirmation par l'IA et un rapport Markdown dans le dossier Rapports).
  Chaque étape se désactive dans Réglages › IA ; les commandes « Réponses : mode… » du lanceur changent de mode.
- **Filtre par date** : `depuis:2025`, `depuis:2025-03` ou `avant:2024` dans la recherche ne garde que les fichiers
  modifiés dans l'intervalle.
- **Reranker** (facultatif) : un serveur local (TEI, Infinity, llama.cpp…) ou Voyage AI reclasse les 24 premiers
  passages avec la question.
- **Mesurer la recherche** : une commande du lanceur lit un fichier de questions (`question | fichier#page`)
  et compare mots seuls, mots + sens et reranker (première place, top 3, top 8, MRR), dans un rapport Markdown.
- **Prompteur** (⌃⌥E) : vos notes défilent près de la caméra, dans une fenêtre exclue du partage d'écran et
  des captures. Espace pour la pause, ↑ ↓ pour la vitesse, ⌘E pour modifier le texte.
  Le bouton ✦ fait anticiper par l'IA (Claude, ou Gemini à défaut) les questions probables du public : pour
  chacune, les passages les plus proches de vos bibliothèques (votre base de connaissances) sont cherchés, et la
  réponse courte à dire à voix haute est écrite avec le document qui l'appuie (« Source : Tarifs.pdf, p. 3 ») ;
  sans passage qui réponde, l'IA répond d'elle-même et le signale « (à vérifier) ». Réglage : bibliothèques puis
  IA, bibliothèques seulement, ou IA seule, sur toutes les bibliothèques ou une seule.
  **⇥ pendant la présentation** ouvre les réponses : tapez quelques mots de la question posée, la réponse
  préparée la plus proche s'affiche tout de suite, sans réseau ; ↑ ↓ passent aux autres, ↩ demande une réponse
  nouvelle à vos bibliothèques et à l'IA (elle est gardée avec vos notes) ; ⌘↩ la demande pour la question exacte
  quand la réponse proposée est celle d'une question voisine. Les questions du public (QR code)
  arrivent en tête, les plus votées d'abord ; leur réponse peut être préparée dès qu'elles arrivent (réglage
  désactivé par défaut, un appel à l'IA par question).
  **Écoute du son de l'ordinateur** (bouton oreille ou ⌘L) : la vidéo ou les participants d'une visio sont
  transcrits par la reconnaissance vocale d'Apple, dans la langue de la dictée, sur le Mac quand la langue le
  permet, sans rien enregistrer. Chaque question entendue arrive en tête des réponses avec la réponse préparée
  la plus proche ; ↩ en demande une nouvelle (ou d'office, réglage désactivé par défaut, 12 appels au plus).
  Notes à l'arrêt, le panneau s'ouvre tout seul ; pendant le défilement, un message signale la question. Le
  micro n'est pas écouté : votre voix reprendrait les mots de vos notes. Autorisation « Enregistrement de
  l'écran » nécessaire. Les passages qui appuient une réponse sont cherchés comme dans le lanceur : par mots,
  puis par le sens et avec le reranker quand ils sont réglés (Réglages › IA).
  Certaines apps de visio récentes capturent l'écran autrement : faites un essai avant de présenter.
- **Mode Démo** (⌃⌥G) : en un raccourci, icônes du bureau masquées, post-it rangés, touches et curseur
  affichés, minuteur lancé ; un second appui remet tout comme avant (choix dans Réglages › Effets).
- **Capture → IA** : la commande « Capture → IA » du lanceur capture une zone de l'écran (erreur, schéma, diapo)
  et la montre à Claude par son API (à défaut de clé Claude, à Gemini via Google AI Studio) ; écrivez votre question
  ou choisissez-en une (expliquer, retranscrire le texte, trouver l'erreur, résumer). L'image n'est pas enregistrée.
  Même chose depuis une capture épinglée (⌃⌥R) : le bouton ✦ de sa barre, ou la touche `I`, l'envoie au lanceur
  avec ses annotations ; la capture épinglée se ferme et reste dans le presse-papiers.
- **Raccourcis par app** : un raccourci ouvre l'app, ou la masque si elle est déjà devant.

### Discussions avec l'IA (⌃⌥I)
- **Une fenêtre pour échanger longuement** avec Claude, Gemini (avec votre propre clé) ou un modèle local. Le modèle se
  choisit sous chaque message. La réponse s'écrit au fil de l'eau ; on peut l'arrêter, la refaire (avec un autre modèle si
  on veut) ou repartir d'un message dans une nouvelle discussion.
- **Une page épurée** : une salutation et la zone de saisie. Les pièces jointes, les réglages et quelques idées pour
  commencer sont dans le menu « + » ; seuls les réglages en marche se montrent.
- **Réflexion visible** (Claude) : une ligne résume ce que l'IA a fait (réflexion, recherches, pages lues), un clic la déplie.
- **Corriger n'importe quelle question** : l'ancienne version et sa suite restent accessibles avec les flèches ‹ 1/2 ›.
- **Créations** : une page interactive, un dessin ou un document s'ouvre à côté de la discussion, avec son code et ses
  versions. Les pages sont coupées d'Internet.
- **Fichiers** (Claude, à activer dans « + ») : Excel, Word, PowerPoint, PDF ou calculs, préparés sur une machine d'Anthropic.
- **Projets** : des discussions rangées ensemble, avec leurs consignes et leurs documents. Quatre **styles** de réponse au choix.
- **Conversation vocale** : le bouton rond ; Espace envoie ou reprend la parole, Échap termine.
- **Discussion éphémère** : elle s'efface dès qu'on la quitte.
- **Images et documents** : collez, glissez ou capturez une zone de l'écran ; joignez un PDF, un fichier Word ou texte.
  L'IA lit les images, elle n'en fabrique pas.
- **Schémas, graphiques, tableaux et code** dessinés dans la réponse. Une galerie réunit les images envoyées,
  les schémas et les créations.
- **Historique** : discussions classées par date, titre automatique, recherche dans tous les messages, épinglage,
  export en Markdown, suppression annulable. Il reste sur ce Mac.
- **Recherche Web et réflexion longue** avec Claude ; **vos bibliothèques**, seulement dans les discussions où vous le demandez.
- Une réponse du lanceur se continue en discussion. À chaque message, la discussion repart au modèle choisi, avec ses
  images récentes : avec une clé, une longue discussion coûte plus cher. Désactivable dans Réglages › IA.

### Dock « Îlots » (⌃⌥B)

- Un rail en gouttes de verre au bord droit de l'écran : l'**activité en direct** en haut
  (enregistrement de réunion, minuteur, session de concentration, dictée), les **post-it** au milieu,
  les **outils** en bas (dessin, capture, minuteur, dictée, moniteur système, lanceur). Le bouton du moniteur
  affiche deux jauges en direct : le processeur (anneau extérieur) et la mémoire (anneau intérieur), orange puis
  rouge quand la charge monte.
- Chaque post-it est une pastille de sa couleur, avec le nombre de tâches à faire. Survol : son titre ;
  clic : il s'ouvre contre le rail, à sa hauteur (un seul à la fois), ou se range ; « + » : un nouveau post-it.
  Au lancement, seuls les post-it épinglés au premier plan restent ouverts ; les post-it vides partent à la Corbeille.
- **Agrandissement au survol** : les icônes grossissent sous le pointeur, et le rail grandit avec elles
  (désactivé si « Réduire les animations » est coché dans macOS).
- **Minuteurs** dans la goutte du haut : ils se cumulent (5, 10, 15, 25, 45 min ou chronomètre, depuis le bouton
  des outils). Clic sur un minuteur : pause, +1 min, +5 min, arrêter.
- Les **notifications** (appel détecté, mise à jour…) sortent de la goutte du haut au lieu de se poser
  sur vos post-it. Les post-it alignés ou aimantés au bord droit s'arrêtent avant le dock.
- **Masquage automatique** (activé par défaut ; Réglages › Général) : le dock rentre dans le bord de l'écran et ne
  laisse qu'une fine barre irisée animée. Poussez la souris contre le bord droit, à la hauteur du dock : il
  revient. Il repart quand elle le quitte, et sort de lui-même pour une notification.

### Réglages et mises à jour
- **Fenêtre de réglages** en verre fumé : recherche d'une option par son nom, qui mène droit à elle, rubriques en pastilles, cartes arrondies et
  interrupteurs : Général, Lanceur, Presse-papiers, Mises à jour,
  Touches, Curseur, Dessin, Projecteur, Post-it, Dictée, Réunions, Suivi du temps, Concentration,
  Catégories, Projets, Confidentialité
- **Mises à jour automatiques** : Leurenn vérifie chaque jour les versions publiées sur GitHub, télécharge
  la nouvelle version en arrière-plan, prévient par une notification du Mac, puis l'installe à l'arrêt ou au
  redémarrage du Mac (ou tout de suite, d'un clic). Après une mise à jour, les nouveautés s'affichent.
- **VoiceOver** : les boutons, les interrupteurs et les lignes du lanceur ont un nom lisible par le lecteur d'écran du Mac.
- **Français et anglais** : Réglages › Général › Langue (Automatique, Français, English). Les textes du code sont
  en français ; l'anglais est dans `Resources/en.lproj/Localizable.strings` (clé = texte français).

## Installation

### Télécharger
1. Téléchargez `Leurenn-x.y.dmg` dans les [Releases](../../releases) et ouvrez-le.
2. Glissez **Leurenn** sur **Applications**. Ou ouvrez-la directement depuis l'image disque :
   elle propose de se ranger toute seule dans Applications (une version déjà installée est remplacée,
   vos réglages et post-it sont conservés), se relance et éjecte l'image.
   L'app est signée et notariée par Apple : elle s'ouvre sans avertissement. Les mises à jour
   suivantes s'installent ensuite d'elles-mêmes (le `.zip` des releases leur sert).
3. L'icône apparaît dans la barre des menus. Cliquez dessus pour ouvrir le panneau.

### Compiler soi-même
Il suffit des outils en ligne de commande d'Apple (`xcode-select --install`), Xcode n'est pas nécessaire.

```bash
git clone https://github.com/yannkermoal/leurenn.git
cd leurenn
./build.sh install    # compile, copie dans /Applications et lance
```

`./build.sh` seul compile dans `build/`, et `./build.sh release` crée le zip à joindre à une release GitHub.

## Autorisations

| Autorisation | Pour quoi | Où |
|---|---|---|
| Surveillance de l'entrée | afficher les touches | Réglages Système › Confidentialité et sécurité |
| Enregistrement de l'écran | loupe, captures, titre des fenêtres dans l'historique | idem (quittez et rouvrez l'app ensuite) |
| Automatisation (navigateur) | adresse de l'onglet actif, pour les projets | demandée une fois par navigateur |
| Micro | dictée et réunions | demandé à la première dictée |
| Accessibilité | coller la dictée, ranger les fenêtres, raccourcis de texte, télécommande | Réglages Système › Confidentialité et sécurité |
| Caméra | bulle de la caméra pendant un enregistrement vidéo (facultatif) | demandée à la première utilisation |
| Calendrier (facultatif) | « Mon agenda », fiche avant un rendez-vous, rendez-vous créés depuis le lanceur | demandé à la première ouverture de l'agenda |
| Notifications (facultatif) | rappels des tâches, mises à jour | demandé dès qu'une tâche a une heure |
| Reconnaissance vocale | modèle « Apple · Dictée » seulement | demandée à la première utilisation |
| Accès complet au disque (facultatif) | terminal du lanceur : lire les dossiers protégés comme l'app Terminal | Réglages Système › Confidentialité et sécurité |

Le son des participants d'une réunion et l'écoute du prompteur utilisent l'autorisation « Enregistrement de l'écran ».

L'app demande chaque autorisation au moment où elle en a besoin. Les champs de mot de passe ne sont
jamais affichés : macOS en bloque la lecture.

**Garder les autorisations entre deux compilations** : macOS les associe à la signature de l'app.
Sans certificat, `build.sh` signe « ad hoc » et il faut les réaccorder après chaque recompilation.
Pour l'éviter, créez une fois un certificat local : **Trousseaux d'accès › Assistant de certification ›
Créer un certificat…**, nom `TouchPresent Dev`, type **Signature de code**. `build.sh` l'utilise
automatiquement (ou celui indiqué dans la variable `SIGN_IDENTITY`).

**Publier une release notariée** : avec un compte Apple Developer, installez un certificat
**Developer ID Application** et enregistrez une fois un profil de notarisation
(`xcrun notarytool store-credentials "TouchPresent"`). `./build.sh release` signe alors l'app avec ce
certificat (exécution renforcée, droits dans `Resources/TouchPresent.entitlements`), l'envoie à Apple
et agrafe le ticket. Sans certificat, la release reste signée « ad hoc ».

## Raccourcis

Ce sont les raccourcis par défaut. Chacun se change ou se désactive dans **Réglages › Raccourcis** : cliquez sur le
raccourci, tapez la nouvelle combinaison (⌫ le désactive, Échap annule). L'app refuse une combinaison qui sert déjà à
une autre de ses actions, et affiche partout le raccourci du moment (menu, dock, lanceur, fenêtre d'aide).

| Raccourci | Action |
|---|---|
| `⌃⌥D` | Dessiner sur l'écran (Échap pour arrêter) |
| `⌃⌥X` | Effacer les dessins |
| `⌃⌥R` | Capturer une zone (copiée et épinglée) |
| `⌃⌥P` | Capturer tout l'écran |
| `⌃⌥K` | Afficher / masquer les touches |
| `⌃⌥C` | Surligner le curseur |
| `⌃⌥S` | Projecteur |
| `⌃⌥L` | Loupe |
| `⌃⌥T` | Démarrer / mettre en pause le minuteur |
| `⌃⌥N` | Nouveau post-it |
| `⌃⌥O` | Afficher / masquer les tâches |
| `⌃⌥F` | Démarrer / arrêter une session de concentration |
| `⌃⌥J` | Ma journée (temps, score, apps) |
| `⌃⌥M` | Enregistrer / arrêter une réunion |
| `⌃⌥E` | Prompteur (invisible au partage d'écran) |
| `⌃⌥G` | Mode Démo : préparer l'écran, puis tout remettre |
| `⌥ Espace` (maintenu) | Dicter, relâcher pour coller (modifiable) |

**Pendant le dessin** : `P` crayon · `S` surligneur · `A` laser · `T` texte · `H` flouter · `X` gomme ·
`M` déplacer · `F` flèche · `D` double flèche · `L` ligne · `R` rectangle · `C` cercle · `G` triangle ·
`E` étoile · `B` bulle · `N` pastille · `V` remplir · `W` tableau blanc · `K` tableau noir ·
`1`–`5` couleurs · `⇧` forme régulière · `⌘Z` annuler · `⌫` tout effacer · `⌘S` / `⌘⇧S` captures ·
`Échap` terminer.

**Sur une capture épinglée** : glisser pour la déplacer · double-clic ou `E` annoter (`↩` terminer et copier) ·
`⌘C` copier · `⌘S` enregistrer · clic droit pour copier le texte · `I` demander à l'IA · `Échap` fermer.

## Confidentialité

Leurenn ne se connecte à rien : pas de compte, pas de statistiques.
Les touches affichées ne sont jamais enregistrées. Post-it et tâches sont de simples fichiers dans
le dossier de votre choix.
L'historique reste sur ce Mac (`~/Library/Application Support/Leurenn/Activité`, avec
`Projets.json`) ; seules la synthèse du jour et la facturation, si vous les exportez, vont dans votre
dossier cloud. Les adresses sont gardées sans paramètres (pas de jetons). Les apps ignorées et la
navigation privée de Chrome ne sont jamais détaillées. L'historique détaillé se coupe, le suivi se met
en pause et l'historique s'efface dans les réglages.
La dictée et les réunions sont transcrites sur le Mac : l'audio d'une dictée est effacé aussitôt transcrit,
celui d'une réunion n'est gardé que si l'option est cochée. Le réseau ne sert qu'à télécharger un modèle
à votre demande (Hugging Face), à vérifier les mises à jour (GitHub, désactivable) et à lire les taux de
change de la BCE pour la calculatrice (désactivable). Le moniteur système ne demande votre IP publique
(api.ipify.org) que si vous cliquez dessus. Les bibliothèques sont indexées sur ce Mac ; les
services d'IA ne sont appelés que si vous les activez dans Réglages › IA, et ne reçoivent que des passages
et votre question (un serveur local garde tout chez vous). Une question sur un projet, ou la préparation d'un rendez-vous
par l'IA, envoie aussi des extraits de ses réunions, tâches, post-it et rendez-vous (désactivable). Les discussions sont
gardées sur ce Mac ; chaque message envoie la discussion et ses pièces jointes au modèle choisi. L'offre gratuite de Google AI Studio permet à
Google d'utiliser ces textes pour améliorer ses produits.

## Code

Application AppKit + SwiftUI en Swift, compilée avec `swiftc`. Seule dépendance : le moteur de
transcription transcribe.cpp, fourni compilé dans `Vendor/transcribe.cpp`.

| Fichier | Rôle |
|---|---|
| `AppDelegate.swift`, `AppMover.swift` | icône de la barre des menus, raccourcis globaux, premier lancement, rangement dans Applications |
| `Panel.swift`, `Glass.swift`, `Nacre.swift` | panneau de contrôle, éléments en verre et style Nacre noire |
| `ChatStore.swift`, `ChatWire.swift`, `ChatModel.swift`, `ChatView.swift`, `ChatComposer.swift`, `ChatText.swift`, `ChatReply.swift`, `ChatCreation.swift`, `ChatProjects.swift`, `ChatVoice.swift` | discussions avec l'IA : historique, requêtes, fenêtre, saisie, réponses, créations, projets et voix |
| `Dock.swift`, `Shortcuts.swift` | dock « Îlots » et ses notifications, fenêtre des raccourcis |
| `Library.swift`, `FolderWatcher.swift`, `ImageIndex.swift`, `LinkedPassages.swift`, `Terminal.swift`, `TerminalScreen.swift` | bibliothèques (index local SQLite FTS5, mis à jour quand un fichier change, filtre par date, documents liés par le sens, images lues sur ce Mac), terminal du lanceur et agents de code |
| `DeepAnswer.swift`, `Reranker.swift`, `SearchBench.swift` | modes de réponse Étendu et Expert, reranker, mesure de la recherche |
| `SystemCommands.swift`, `Processes.swift`, `LocalServers.swift` | commandes système, arrêt des processus, serveurs localhost |
| `SystemMonitor.swift`, `MonitorPopover.swift` | moniteur système, dans le lanceur et en bulle depuis le dock |
| `SecureInput.swift` | détecte la saisie sécurisée qui bloque les raccourcis |
| `Slideshow.swift`, `Rehearsal.swift`, `LiveCaptions.swift`, `CaptionTranslation.swift` | diaporama depuis un post-it, coach de répétition, sous-titres en direct et leur traduction |
| `Diagram.swift`, `DataChart.swift`, `SlideFigure.swift` | schémas, graphiques et tableaux, dans les réponses et sur les diapos |
| `ListeningMode.swift`, `Suggestions.swift` | mode écoute : fenêtre, questions entendues, réponses proposées |
| `AnswerMemory.swift` | réponses gardées d'une écoute à l'autre, extraits, choix du modèle (commun avec l'iPhone) |
| `RemoteLink.swift`, `NoteFormat.swift`, `Slides.swift`, `AnswerText.swift`, `TaskInfo.swift`, `TaskEntry.swift`, `ChatTalk.swift`, `AnswerBlocks.swift`, `ChatBranches.swift`, `ChatOrder.swift`, `ChatStyle.swift`, `ClaudeClient.swift`, `CodePaint.swift`, `Creation.swift`, `Phrases.swift`, `VoiceTalk.swift`, `VoiceOrb.swift` | communs avec l'app iPhone : liaison chiffrée, format des post-it et des tâches, dates, projets et phrases des tâches, diapos, texte des réponses, discussions |
| `Ear.swift`, `Hearing.swift`, `VaultFiles.swift`, `NoteSync.swift`, `RehearsalStats.swift` | communs aussi : transcription continue, repérage des questions, documents, fusion des carnets, bilan de répétition |
| `PhoneRoutes.swift`, `PhoneQuestions.swift`, `PhoneNotebook.swift` | ce que le Mac répond à l'iPhone : documents, questions, écoute, carnet |
| `RemoteControl.swift`, `ScreenRecorder.swift`, `ScreenShare.swift` | télécommande iPhone et questions du public, enregistrement vidéo, mode Démo au partage d'écran |
| `PresenterAssist.swift` | diapos qui suivent la voix, coach en direct |
| `VideoStudio.swift`, `SharePage.swift` | zoom automatique, version verticale, chapitres et sous-titres, page de partage |
| `ScreenMemory.swift`, `ScreenAgent.swift` | mémoire de l'écran, « corriger l'erreur à l'écran » avec un agent de code |
| `WindowManager.swift`, `Snippets.swift` | fenêtres au clavier, raccourcis de texte |
| `Claude.swift` | réponses avec sources (Claude ou modèle local), capture → IA (Claude ou Gemini), appels ponctuels à l'IA en ligne |
| `Prompter.swift`, `PrompterAnswers.swift`, `PrompterListener.swift`, `DemoMode.swift` | prompteur invisible au partage d'écran, questions préparées par l'IA et réponses anticipées appuyées sur les bibliothèques, écoute du son de l'ordinateur et questions entendues, mode Démo |
| `AI.swift` | coffre des clés (Trousseau), serveur local compatible OpenAI, embeddings (local, Google AI Studio, Voyage AI), vecteurs locaux et recherche mêlée |
| `Overlay.swift` | fenêtres transparentes (une par écran) et chef d'orchestre |
| `CanvasView.swift`, `Tool.swift`, `Annotation.swift`, `DrawingToolbar.swift` | dessin |
| `AreaSelector.swift`, `PinnedCapture.swift`, `Capture.swift` | captures |
| `KeyMonitor.swift`, `KeystrokeHUD.swift`, `HotKeys.swift`, `ShortcutStore.swift` | touches, raccourcis globaux et leurs réglages |
| `CursorView.swift`, `Effects.swift`, `Magnifier.swift`, `PresentationTimer.swift` | curseur, projecteur, loupe, minuteur |
| `NotesStorage.swift`, `PostIts.swift`, `Todo.swift`, `TodoView.swift`, `TaskReminders.swift`, `LauncherTasks.swift` | post-it, tâches (liste, fenêtre, rappels, lanceur), fichiers Markdown |
| `Activity.swift`, `WindowContext.swift`, `Focus.swift` | suivi du temps, fenêtres et sites, sessions, pauses |
| `Dashboard.swift`, `Projects.swift` | Ma journée, historique, projets et facturation |
| `ProjectLinks.swift`, `ProjectBrief.swift` | ce qui rattache documents, réunions, tâches, post-it et rendez-vous à un projet ; ce que l'IA en lit |
| `Launcher.swift`, `Calculator.swift`, `Clipboard.swift` | lanceur, calculatrice, presse-papiers, raccourcis par app |
| `LauncherFiles.swift`, `FileTool.swift`, `FileWork.swift`, `Awake.swift` | outils de fichiers du lanceur (« / »), leur travail, Mac gardé éveillé |
| `LauncherCustom.swift`, `Quicklinks.swift`, `Emoji.swift`, `Agenda.swift`, `AgendaDraft.swift`, `MeetingPrep.swift` | alias et raccourcis des lignes du lanceur, liens rapides, emoji et symboles, rendez-vous, leur création en toutes lettres et leur fiche |
| `SettingsWindow.swift`, `SettingsSearch.swift`, `SettingsIndex.swift`, `Updater.swift` | fenêtre de réglages, recherche d'une option (liste écrite par `Tools/settings-index.py`), mises à jour et notes de version |
| `Localization.swift`, `DockAutoHide.swift`, `AppFront.swift` | langue de l'interface, masquage automatique du dock, fenêtres au premier plan |
| `Transcription.swift`, `GGUFEngine.swift`, `Dictation.swift`, `DictationLogo.swift`, `Meeting.swift` | modèles et moteurs de transcription, dictée et son logo, réunions |
| `Tools/MakeIcon.swift` | génère l'icône de l'app |
| `Tools/make-dmg.sh`, `Tools/DiskImageLayout.swift` | image disque d'installation : fond, flèche et place des icônes |
| `ClaudeWire.swift`, `Prompts.swift` | communs aussi : modèles et erreurs de l'API Claude, consignes données à l'IA |
| [`iOS/`](iOS/README.md) | app iPhone et app Apple Watch (projet Xcode) |

Le Liquid Glass s'affiche sur macOS 26 et plus ; avant, un flou classique le remplace.

Le style **Nacre noire** habille toute l'app : verre fumé sombre, pièces arrondies séparées
qui se fondent quand elles se touchent. Un filet irisé d'un pixel, dont le reflet court le long du
bord, entoure seulement ce qui est choisi (ligne du lanceur, outil de dessin) ou en cours (dictée,
enregistrement, minuteur). Son éclat se règle dans Réglages › Général › Apparence. Les raccourcis
sont dessinés en touches de Mac noires.

## Crédits des modèles

Les modèles ne sont pas fournis avec l'app : ils se téléchargent depuis Hugging Face (conversions GGUF
de [handy-computer](https://huggingface.co/handy-computer)).
Parakeet Ultra : Moondream, d'après NVIDIA Parakeet TDT 0.6B v3 (CC BY 4.0) ·
Parakeet v3 : NVIDIA (CC BY 4.0) · Cohere Transcribe 2 et Nano : Cohere (Apache 2.0) ·
Whisper : OpenAI (MIT). Le moteur transcribe.cpp et ggml sont sous licence MIT (`Vendor/transcribe.cpp/licenses`).

## Contribuer

Les suggestions et corrections sont les bienvenues : ouvrez une *issue* ou une *pull request*.

## Licence

[MIT](LICENSE) : libre et gratuit, y compris pour un usage commercial.
