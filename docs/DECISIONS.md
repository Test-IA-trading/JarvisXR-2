# Journal des décisions

## Exigences produit validées
Voir [VISION_JARVIS.md](VISION_JARVIS.md). Intelligence locale orchestratrice, mémoire façon Obsidian, zéro frais supplémentaires, contrôle utilisateur, confidentialité, fluidité et écoute en priorité ; caméra temporairement désactivée lors de la refonte. Voix et esthétique définitives, plafond de stockage et modèle local final restent à déterminer.

## Décisions techniques
Format : date, statut, problème, alternatives, sources, mesures, choix et justification, risques, compatibilité iOS et licences, coûts, tests, conditions de réexamen et rollback. Aucune décision ci-dessous n'est validée sur iPhone tant que [PROGRESS.md](PROGRESS.md) ne le dit pas.

### D1 · Fin de tour de parole (27 novembre 2026, appliquée, à calibrer)
- **Problème** : écoute coupée trop tôt (§2, §10). Code : 0,55 s de silence après un « ? » ou un « . » que le reconnaisseur d'Apple écrit lui-même avant la fin de l'idée ; silence mesuré seulement entre deux textes reçus, pas sur la voix ; un `isFinal` d'Apple terminait la demande.
- **Alternatives** : (a) seuils + activité vocale du micro + reconnaissance recousue ; (b) `SpeechAnalyzer`/`SpeechTranscriber` d'iOS 26 (reconnaissance longue sur l'appareil) ; (c) VAD neuronal (Silero via Core ML) ; (d) classifieur sémantique de fin de tour.
- **Choix** : (a) d'abord : aucune dépendance, aucun téléchargement, réversible, testable sans appareil. (b) est le meilleur candidat suivant pour la compréhension française (lot P1, derrière un réglage, repli sur `SFSpeechRecognizer`) : des retours de la bêta signalent un premier résultat lent, à mesurer sur l'iPhone 14 Pro avant d'en faire le défaut. (c) et (d) seulement si les mesures montrent des coupures restantes.
- **Valeurs** : 0,8 / 1,2 / 1,5 / 2,2 s, 2,6 s après « euh », « attends », « enfin » ; voix encore entendue : jusqu'à +2,5 s ; demande jusqu'à 60 s (12 reconnaissances recousues au plus).
- **Tests** : port Python 22 cas, XCTest `JarvisConversationFlowTests`. **Rollback** : annuler le commit `bbfce0b`. **Réexamen** : dialogues de recette 02, 06, 14 de CONVERSATION_NATURELLE sur l'iPhone (coupures, débuts perdus, délai ressenti).

### D2 · Cerveau iPhone : contexte réutilisé (27 novembre 2026, appliquée, gain à mesurer)
- **Problème** : `llama_memory_clear` à chaque question, environ 900 jetons de règles recalculés avant le premier mot ; un prompt trop long perdait son début (les consignes).
- **Alternatives** : réutilisation du préfixe commun du cache KV (llama.cpp `llama_memory_seq_rm`) ; MLX Swift ; un modèle plus petit ; Apple Foundation Models (exclu : l'iPhone 14 Pro n'a pas Apple Intelligence).
- **Choix** : préfixe réutilisé, règles fixes en tête (`JarvisChatPrompt.staticRules`), préchauffage à l'ouverture du micro (`JarvisLocalBrain.prepare`). Même moteur, aucun coût, repli sûr (effacement complet si la suppression partielle échoue, cas des modèles récurrents).
- **Mesures prévues** : jetons du prompt, jetons réutilisés, délai du premier mot (`JarvisLocalBrain.Measurement`). **Rollback** : annuler `44c870f`.

### D3 · Mémoire : native, au format Obsidian (27 novembre 2026, appliquée)
- **Diagnostic** « Jarvis dit ne pas avoir accès à Obsidian » : la consigne du modèle disait n'avoir accès à aucune donnée de l'iPhone ; « Qu'est-ce que tu sais sur moi » ignorait les notes apprises ; recherche par mots identiques seulement ; aucune réponse réutilisée.
- **Alternatives** : piloter l'app Obsidian (impossible : bac à sable iOS, aucune API pour une autre app) ; base SQLite FTS5 ; modèle d'embeddings téléchargé (Core ML, ~100 Mo) ; outils NaturalLanguage d'iOS (lemmes, embedding de phrases français, gratuits, hors ligne).
- **Choix** : garder le dossier Markdown « Mémoire Jarvis » (format ouvert, exportable, synchronisé avec le PC) ; recherche lemmes + rareté des mots, sens proche (NLEmbedding) seulement sans mot commun et au-dessus d'un seuil prudent (0,85, à calibrer) ; réponses mémorisées (`kind: reponse`, provenance, date, expiration, vérification), jamais pour ce qui dépend de la personne, du moment ou de la conversation ; journal des conversations par jour, activé par défaut (§8.1), désactivable et effaçable.
- **Risques** : seuil de sens non calibré ; heuristique de réutilisation volontairement prudente (moins de gains, pas d'erreur de contexte). **Réexamen** : mesurer « première question / question semblable » sur l'iPhone ; SQLite FTS5 si la mémoire dépasse quelques milliers de notes. **Rollback** : annuler `4275a7a` (les fichiers Markdown restent lisibles par l'ancienne version, `reponse` est ignoré).

### D4 · Contrôle de l'utilisateur (27 novembre 2026, appliquée)
- Arrêt d'urgence `JarvisEmergencyStop` (phrase reconnue avant tout routage, ou secousse de l'iPhone), garde financière `JarvisCostGuard` (liste d'hôtes gratuits, HTTPS seulement, refus avant envoi), confirmations `JarvisConfirmations` (une minute, phrase de la personne seulement), réinitialisation `JarvisReset`. Indépendants du cerveau : aucune sortie de modèle n'y accède.
- **Limites** : les téléchargements épinglés (modèle, voix) et le PC appairé ne passent pas par la garde (adresses fixes ou réseau local, sans coût) ; une action déjà faite hors de l'iPhone n'est pas annulable.

### D5 · Caméra mise de côté (27 novembre 2026, appliquée, réversible)
- `JarvisFeatures.cameraEnabled = false` : commandes visuelles, cube AR et accueil Vision ne démarrent plus ; le code, le modèle et les preuves visuelles de la CI restent. Audit : aucun traitement visuel n'était actif au repos ; le gain attendu est l'absence de démarrage accidentel, pas une baisse de consommation au repos. Retour : remettre `true`.

### D6 · Voix plus grave (27 novembre 2026, **annulée le 29 novembre** à la demande du propriétaire)
- Essai sur iPhone du 29 novembre : le propriétaire préfère nettement l'ancienne voix. Retour au +1,5 demi-ton (iPhone : nouvelle clé `JarvisXR.localVoicePitch.v2`, qui oublie aussi un −2 réglé à la voix ; PC : `voice_pitch_semitones = 1.5`). Les commandes « voix plus grave / plus aiguë / voix normale » restent, « voix normale » ramène à +1,5. La décision §23 (voix plus grave) cède devant ce choix explicite de l'utilisateur.
- Texte d'origine :
- Voix « pierre » jouée à −2 demi-tons au lieu de +1,5 (même débit), réglable à la voix d'un demi-ton entre −5 et +3 (« voix plus grave », « plus aiguë », « voix normale »). Défaut du PC aligné (`voice_pitch_semitones = -2.0`) ; un `settings.json` du PC existant garde sa valeur.

### D8 · Écoute d'iOS 26 en option (29 novembre 2026, écrite, à comparer sur iPhone)
- **Problème** : compréhension française jugée insuffisante (§2, §10) ; `SFSpeechRecognizer` date d'iOS 10 et coupe ses reconnaissances.
- **Alternatives** : `SpeechAnalyzer` + `SpeechTranscriber` (iOS 26, sur l'appareil, conçu pour la parole longue, modèle géré par iOS) ; `DictationTranscriber` (même famille, mêmes langues qu'iOS 10, repli d'Apple) ; Whisper via whisper.cpp (modèle de plusieurs centaines de Mo, latence et énergie à mesurer).
- **Choix** : `SpeechTranscriber` derrière l'interrupteur « Écoute nouvelle génération (iOS 26) » de Réglages › Écoute, **désactivé par défaut**. Le français est vérifié à l'exécution (`supportedLocales`, `installedLocales`), le modèle d'Apple s'installe à l'activation (`AssetInventory`, gratuit). Les demandes seulement : le réveil « Jarvis » garde la reconnaissance classique. Toute erreur rend le tour à `SFSpeechRecognizer` avec les mots déjà entendus, et la session suivante reste classique jusqu'au relancement. La fin de tour (D1) reste celle de Jarvis.
- **Sources** : session WWDC25 277 (formes d'appel `SpeechTranscriber(locale:transcriptionOptions:reportingOptions:attributeOptions:)`, `SpeechAnalyzer(modules:)`, `start(inputSequence:)`, `bestAvailableAudioFormat(compatibleWith:)`, `AssetInventory.assetInstallationRequest(supporting:)`) ; un fil des forums Apple signale un premier résultat lent pendant la bêta, d'où l'option.
- **Tests** : XCTest d'assemblage des segments, de conversion 48 kHz → 16 kHz et d'aiguillage des tampons ; la reconnaissance elle-même ne s'entend que sur l'iPhone. **Réexamen** : comparer sur les dialogues 02, 06, 14 de CONVERSATION_NATURELLE (mots justes, débuts perdus, délai) ; l'activer par défaut seulement si elle fait mieux. **Rollback** : interrupteur, ou annulation du commit.

### D7 · Modèle local de l'iPhone (29 novembre 2026 : cerveau standard remplacé, à mesurer)
- **Demande** du propriétaire après son essai : augmenter la capacité de l'IA de l'iPhone.
- **Choix** : le cerveau « Standard » devient **Qwen3.5 2B** (Q4_K_M d'Unsloth, 1 280 835 840 octets, SHA-256 `aaf42c8b…`, Apache 2.0), une génération plus récente que Qwen2.5 1.5B ; llama.cpp épinglé `b12262` (10 novembre 2026). Qwen2.5 1.5B reste utilisé là où il est installé tant que le nouveau ne l'est pas ; Réglages propose « Installer le nouveau cerveau ». Qwen3.5 réfléchit à voix basse par défaut : la réponse est demandée après un bloc `<think>` vide (comme son gabarit sans réflexion), sinon le téléphone attendrait une longue réflexion. Longueur de réponse selon la question (160, 256 ou 384 jetons au lieu de 256 fixes).
- **Écarté pour l'instant** : Qwen3.5 4B (2,48 Go en IQ4_XS + ~0,45 Go de travail) dépasse la mémoire qu'iOS laisse à une app sur un iPhone 14 Pro de 6 Go avec la voix chargée ; Gemma 4 E2B (gabarit de conversation différent) ; LFM2.5 1.2B (rapide, licence LFM, moins capable).
- **Risque** : si Qwen3.5 utilise des couches récurrentes, la réutilisation du cache (D2) retombe sur un recalcul complet (repli prévu) : délai du premier mot à mesurer. **Réexamen** : comparer Qwen3.5 2B et Qwen3 4B sur l'iPhone (français, raisonnement, premier mot, mémoire). **Rollback** : la touche « Avancé » ou l'ancien identifiant.
- Texte précédent :
- Catalogue actuel conservé (Qwen2.5 1.5B, Qwen3 4B Instruct 2507 IQ4_XS). Candidats 2026 à mesurer sur l'iPhone 14 Pro (6 Go) : Qwen3.5 4B (meilleure qualité dans les essais publics, 2,7 Go en 4 bits, demande une version plus récente de llama.cpp), Gemma 4 E2B (équilibre), LFM2 1.2B (vitesse). Aucun changement sans mesure de vitesse, mémoire et français sur l'appareil.
