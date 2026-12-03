# Suivi de la refonte

Référence : [VISION_JARVIS.md](VISION_JARVIS.md). Chaque entrée distingue ce qui est écrit, ce qui est testé
(tests automatisés, simulateur) et ce qui est vérifié sur l'iPhone. Rien de ce fichier ne vaut validation sur
appareil tant que la ligne « iPhone » ne le dit pas.

## Point de reprise (à lire en premier)

### Voix de référence directement sur iPhone

Le moteur Core ML QwenANE utilise un dossier local contenant les poids compilés Qwen3-TTS 0.6B et les paramètres vocaux exportés séparément. Importer l’archive privée par Fichiers puis placer **Voix de reference** sous **Sur mon iPhone › JARVIS**. La voix locale y devient prioritaire pour les réponses tapées et vocales. En mode avion, faire lire une phrase inédite pour vérifier la synthèse. La compilation et le test matériel restent distincts. [Moteur QwenANE](https://github.com/TinyTrashLabs/gloam-voice-studio/tree/7abbd5ff207fabacf47679dbafb96668f038592a/Sources/QwenANE) [Poids compilés](https://huggingface.co/tinytrashlabs/Qwen3-TTS-0.6B-Base-ANE/tree/551e82a5618b4804a51559bc508fece40d63b6a7)

### Voix par défaut et suite de tests déclenchée à la voix

Le compagnon mémorise le moteur et la référence dans un profil local, après un contrôle de chargement. La voix intégrée prend le relais si le profil devient indisponible. Sur le PC, le propriétaire peut autoriser explicitement l’exécution de la suite JarvisXR. Jarvis l’exécute, conserve le journal local et rapporte les résultats après un lancement à la voix. Le rapport d’achèvement demeure disponible après une déconnexion et l’écran principal le signale au retour.

### 3 décembre 2026 — Voix de référence et diagnostic à la voix

Le compagnon sait générer en français depuis un WAV local avec Qwen3-TTS 0.6B Base. Sur Ryzen 7 9700X, deux phrases inédites ont pris 5,84 et 16,56 s en FP32, puis 3,12 et 8,40 s en BF16. Le PC sert la voix sur le canal audio appairé. Sur iPhone, la voix de référence prend la priorité en conversation quand elle est disponible. La recette vocale sur appareil reste à faire.

Le tableau de bord a été allégé. L’iPhone lance un diagnostic autorisé et lit son état sur demande vocale. Le PC signale maintenant les erreurs de syntaxe des fichiers Python modifiés, avec leur ligne, en analysant le fichier sans l’exécuter. Le correctif automatique d’un projet et la vérification sur navigateurs restent à développer.

### 2 décembre 2026 — Missions PC et routage des questions publiques

Base Claude : d54e557 et préversion 14 (CI 46522321568). La PR 33 reste ouverte. Ses deux spécifications voix et personnalité figurent déjà dans cette branche de départ. Le dernier lot ajoute un diagnostic Git persistant en lecture seule et un tableau de bord iPhone. Voir le [guide du compagnon PC](../pc/README.md) pour le relais HTTPS Tailscale et les réglages Groq.

Banc Ollama réel, Qwen3 30B A3B Instruct 2507 Q4_K_M, corpus français fictif et Internet coupé : 3/3, dont la contradiction entre les deux sources et la marge de 10 minutes. Premier fragment / réponse complète en secondes : 14,974 / 15,401 au premier cas après démarrage, 0,639 / 2,237 au deuxième et 1,494 / 2,132 au troisième. Aucun appel Groq authentifié pendant ce passage.

Fish Audio publie un accès API S2.1 Pro Free distinct du studio gratuit et des modèles facturés. Vérifier les limites sur le compte avant essai. Les poids S2-Pro ont leur propre licence Research. Les chiffres de débit publiés sont des mesures fournisseur sur leur matériel. La comparaison française doit fixer le texte, le niveau de sortie, les conditions à chaud et à froid, puis relever la première trame audio, les pauses et la fluidité. Le style de la référence a été analysé localement avec le moteur existant, sans transfert du fichier. [Offres Fish Audio](https://fish.audio/plan/) [Licence du dépôt Fish Speech](https://github.com/fishaudio/fish-speech/blob/main/LICENSE) [Mesures publiées S2-Pro](https://github.com/fishaudio/fish-speech/releases)

Étapes ouvertes : recette iPhone hors Wi-Fi, notifications après fermeture, reprise d’une conversation entre appareils, délégation encadrée aux agents, recette de la voix v14 et évolution de la mémoire partagée.


La branche `feature/cerveau-orchestration` poursuit le travail depuis `825c68b`. Le premier lot (`818bf54`) relie l’annulation aux opérations du tour, permet une recherche de notes pendant la conversation et la mémorisation de méthodes sur iPhone. Le compagnon PC partage ses recherches simultanées et respecte le réglage Internet du téléphone. Le banc français local et le protocole de recette physique figurent dans [BENCHMARKS.md](BENCHMARKS.md).

### Point de départ du lot précédent

- Branche de travail : `feature/vision-jarvis-autonome`, partie de `feature/jarvis-v10-iphone` (PR nº 35, pile
  nº 5 à nº 35 non fusionnée) avec `develop` fusionné (PR nº 36 : cahier des charges). Aucune branche de
  référence modifiée ; retour en arrière : revenir à `feature/jarvis-v10-iphone` (commit `24f66b4`).
- Pas de compilateur Swift sur le PC de développement : la logique pure est rejouée en Python (ports dans le
  répertoire de travail de Claude), le Swift est relu à la main, puis compilé et testé par la CI macOS
  (`.github/workflows/ios-build.yml`, environ 1 h 30 par exécution).
- Prochaine action : voir « Lots » ci-dessous, premier lot non coché.

## Lots de la refonte (P0 d'abord, §30)
| Lot | Contenu | État |
|---|---|---|
| A · Écoute | Fin de tour plus patiente, ponctuation du reconnaisseur prise avec prudence, voix encore entendue qui repousse la fin, reconnaissance Apple relancée et recousue après un `isFinal` | Écrit, port Python 22/22, XCTest ajoutés ; CI à passer ; iPhone à tester |
| B · Latence du cerveau | Cache KV réutilisé (préfixe commun), règles fixes en tête du prompt, préchauffage à l'ouverture du micro, mesures premier mot / jetons réutilisés | Écrit, XCTest ajoutés ; CI à passer ; gain à mesurer sur iPhone |
| C · Mémoire réelle | Diagnostic Obsidian, mémoire qui répond aux questions sur elle-même, recherche par lemmes et sens, réponses réutilisées, journal des conversations | Écrit, XCTest ajoutés ; CI à passer ; iPhone à tester |
| D · Sécurités | Arrêt d'urgence indépendant, contrôle « zéro frais » des appels réseau, confirmations, réinitialisation complète | Écrit, XCTest ajoutés ; CI à passer ; iPhone à tester |
| E · Caméra | Désactivation temporaire réversible (§22), `JarvisFeatures.cameraEnabled` | Écrit ; CI à passer |
| F · Voix | −2 demi-tons par défaut, « voix plus grave / plus aiguë / normale » | Écrit ; à écouter sur iPhone |
| G · Conversation lot 1 | Parole réellement diffusée (CONVERSATION_NATURELLE, lot 1) : `JarvisSpokenReply`, `noteInterruptedTurn`, `recordAnswer` | Écrit (`0ee67e1`), XCTest ajoutés ; CI 46078976615 en cours |
| H · ASR iOS 26 | `SpeechTranscriber` en option (Réglages › Écoute, désactivé par défaut), repli classique automatique (DECISIONS D8) | Écrit sur `feature/cerveau-orchestration`, XCTest ajoutés ; CI à passer ; comparaison iPhone à faire |
| J · Cerveau local refondu | Faits exacts avant le modèle, réponse directe si seul le calcul est demandé, vérification après, calculatrice `[[CALC:]]`, notes en rapport, références « la deuxième / l'autre », chaleur et batterie, mesures dans Diagnostics (DECISIONS D9) | Première partie verte en CI (`0d598a3`) ; suite écrite, CI à passer ; à essayer sur iPhone |
| I · Modèle local | Cerveau Standard → Qwen3.5 2B, réflexion coupée, réponses à longueur adaptée (DECISIONS D7) | Écrit ; CI à passer ; à essayer sur iPhone |

## Journal
### 1er décembre 2026 — préversion 14
- `v2.0.0-preversion.14` publiée depuis `c0a81e5` (CI 46522321568 verte) : `JarvisXR-v14-c0a81e5-NON-SIGNEE.ipa`, 26 055 264 octets, SHA-256 `fe4c9330…`, téléchargement anonyme vérifié, copie et `LISEZMOI-v14.txt` dans OneDrive. Non essayée sur iPhone.

### 30 novembre 2026 — essai de la préversion 13
- Retour : après l'installation de Qwen3.5 2B, Jarvis n'entend presque plus rien et n'a plus sa voix. Cause la plus probable (lue dans le code, non mesurée) : chargement du modèle à l'ouverture du micro, en concurrence avec la reconnaissance d'Apple, puis remplacement de la voix de Jarvis par celle de l'iPhone après 3 s. Corrigé (DECISIONS D2, D7) : rien de lourd pendant l'écoute, 2 fils de calcul, 8 s de patience pour la voix, choix « Ancien » dans Réglages › Cerveau, écoute iOS 26 rendue à l'écoute classique si elle n'écrit rien après 3 s de parole.
### 29 novembre 2026 — premier essai iPhone de la refonte (préversion 12)
- Retour du propriétaire : **écoute nettement meilleure**, **la mémoire se souvient** ; la voix −2 demi-tons est moins bonne que l'ancienne (rétablie à +1,5) ; **une question répétée ne répondait pas plus vite** : une réponse mémorisée était dite d'un bloc par la voix de Jarvis, synthétisée en entier avant le premier son ; elle est maintenant rendue phrase par phrase, et les questions personnelles sont redites tout de suite pendant 30 min si la mémoire n'a pas changé. Demande : augmenter la capacité de l'IA de l'iPhone (lot I).
- Préversion `v2.0.0-preversion.13` publiée depuis `ecbff16` (CI 46307407223 verte) : `JarvisXR-v13-ecbff16-NON-SIGNEE.ipa`, 26 029 124 octets, SHA-256 `e1762c44…`, téléchargement anonyme vérifié, copie et `LISEZMOI-v13.txt` dans OneDrive. Non essayée sur iPhone.
### 27 novembre 2026 — audit et lots A, B
- Synchronisation : `develop` (f129643) fusionné dans la branche de travail sans conflit ; travaux locaux intacts.
- Audit (code lu, pas d'essai sur appareil) :
  - Écoute coupée trop tôt : seuils de 0,55 s après un « ? » que le reconnaisseur écrit lui-même avant la fin
    de l'idée ; le silence ne tenait compte que des mots écrits, pas de la voix encore entendue ; un `isFinal`
    d'Apple terminait la demande immédiatement.
  - Latence : `llama_memory_clear` à chaque question, donc environ 900 jetons de règles recalculés avant le
    premier mot ; règles variables (humour, longueur) placées avant les règles fixes ; un prompt trop long
    était tronqué par le début (perte des consignes).
  - « Obsidian inaccessible » : la consigne du modèle disait « tu n'as accès ni […] aux données de l'iPhone en
    dehors du contexte » ; la mémoire n'était cherchée que par mots identiques, et seulement pour le modèle
    embarqué ; aucune réponse réutilisée (pas de gain à la répétition) ; aucun journal des conversations.
  - Caméra : aucun traitement visuel actif au repos (lancement seulement à l'ouverture de l'écran Vision),
    mais un accueil Vision au premier lancement et des commandes qui l'ouvrent.
- Tests réellement exécutés : port Python de la fin de tour (22 cas, voix/clic, délais, raccord) : tout passe.
  XCTest écrits, non exécutés localement (CI).
- Problèmes et limites : seuils à calibrer sur l'iPhone ; le gain de latence du lot B n'est pas mesuré.

### 27 novembre 2026 — lots C à F
- Commits : `4275a7a` (mémoire, sécurités), puis caméra, voix et documentation (voir `git log`).
- Tests réellement exécutés : `python tests/run_all_tests.py` réussi (audit de confidentialité, surface produit,
  PC 29/29 dont l'égalité des règles générées Python → Swift). XCTest écrits pour la mémoire, le routeur, la
  réinitialisation, le journal, l'arrêt d'urgence et la garde financière : à exécuter par la CI.
- Non fait : `%APPDATA%\JarvisPC\settings.json` du PC garde `voice_pitch_semitones: 1.5` (lecture hors du dépôt
  bloquée par les réglages de Claude Code) : le passer à `-2.0` pour la même voix grave sur le PC.
- CI : run 46069446198 sur `f903ecf` (lots A à F) **réussi** (validation Python, compilation iPhoneOS, tests
  unitaires et d'interface sur simulateur). Préversion `v2.0.0-preversion.11` publiée depuis ce commit :
  `JarvisXR-v11-f903ecf-NON-SIGNEE.ipa`, 25 978 206 octets, SHA-256 65fcf7f2…, téléchargement anonyme vérifié,
  copie et LISEZMOI-v11.txt dans OneDrive\Desktop\Jarvis\IPA. Lot G poussé ensuite (`0ee67e1`), CI en cours.
- À tester sur iPhone : « Tu as accès à Obsidian ? », « Souviens-toi que… » puis « Tu te souviens de… » après
  redémarrage, une même question générale posée deux fois (la seconde doit être immédiate, provenance à l'écran),
  « arrêt d'urgence » puis « reprends », secousse, « Réinitialise complètement ta mémoire » puis « non », la voix
  installée (« voix plus grave »), une phrase hésitante (« Je voudrais que… euh… tu m'expliques ce mot »).
