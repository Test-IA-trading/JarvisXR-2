# Jarvis PC

Le même Jarvis que sur l'iPhone, sur Windows. Il fonctionne seul, et il parle avec l'iPhone.

- **Cerveau puissant** : Qwen3 30B (« Instruct 2507 ») tourne sur la carte graphique grâce à [Ollama](https://ollama.com).
  Sur une RTX 5060 Ti, il produit environ 45 jetons par seconde.
- **Voix complète** :
  - le micro est écouté sur le PC (faster-whisper) ;
  - la voix française « pierre » de Piper parle ;
  - il se réveille quand on dit « Jarvis, … » ou quand on tape deux fois dans ses mains.
- **Mêmes commandes que l'iPhone** :
  - calculs exacts (intégrales, dérivées), conversions, dates, minuteurs ;
  - prénom et notes.
- **Commandes du PC** :
  - « Ouvre YouTube », « Lance Word », « Mets Lofi Girl sur YouTube », « Cherche … sur Internet » ;
  - toutes les applications du menu Démarrer s'ouvrent par leur nom, même mal prononcé (« You Tube », « la page YouTube ») ;
  - un nom inconnu ouvre le site qui y correspond le mieux.
- **On parle comme on veut** :
  - « Est-ce que tu pourrais m'ouvrir YouTube ? » est compris comme « Ouvre YouTube » ;
  - le reste passe par le cerveau, qui traduit la demande en commande (« J'ai envie de voir des vidéos de chats » ouvre la recherche YouTube) ;
  - le même cerveau traduit aussi les demandes libres de l'iPhone (« Préviens Marie que je serai en retard »).
- **Pas de blanc** : quand la réponse tarde, Jarvis dit quelques mots (« Voyons voir. »).
- **Internet, gratuit et sans compte** :
  - météo (Open-Meteo) et titres de l'actualité (franceinfo) ;
  - pour « Qu'est-ce que l'arrêt Blanco ? » ou « Qui était Marie Curie ? », Jarvis lit l'introduction de l'article Wikipédia, puis le cerveau l'explique avec ses mots.
- **Lien avec l'iPhone** :
  - l'iPhone peut poser ses questions au cerveau du PC et lui donner des commandes ;
  - les deux partagent le prénom et les notes ;
  - « Envoie sur mon téléphone que… » laisse un message que l'iPhone lit à son ouverture.

## Lancer

1. Installez [Ollama](https://ollama.com), puis le cerveau, une seule fois (environ 17 Go) :
   ```powershell
   ollama pull qwen3:30b-a3b-instruct-2507-q4_K_M
   ```
   Si le 30B manque, Jarvis se rabat sur `qwen3:8b`.
2. Double-cliquez sur **`Jarvis.bat`**.
   - La première fois, il prépare son environnement Python dans `pc\.venv`, et télécharge la voix (environ 75 Mo) et le modèle de reconnaissance de la parole (environ 480 Mo).
3. Windows demande d'autoriser Python sur les **réseaux privés** : acceptez, c'est ce qui permet à l'iPhone de joindre le PC.
4. Jarvis affiche son **code d'appairage** et l'adresse du PC. Ce sont les deux informations à saisir une fois dans l'iPhone.

Autres commandes :

```powershell
.\Jarvis.bat --texte
```

Sans micro ni voix : on écrit à Jarvis.

```powershell
.\Jarvis.bat --appareils
```

Liste les micros et haut-parleurs (choisissez celui de Windows par défaut).

```powershell
.\Jarvis.bat --autotest
```

Vérifie chaque partie pour de vrai : le cerveau, la voix vers les oreilles puis le réveil, et le serveur.

## Mémoire, voix et recherche (V10)

- **Mémoire de Jarvis** : `%APPDATA%\JarvisPC\Mémoire Jarvis`, une note Markdown par souvenir (ouvrable comme coffre Obsidian). Jarvis y apprend vos préférences, habitudes, faits et corrections, sans doublon. Avant chaque réponse, il ne lit que les notes utiles. « Oublie que… » efface un souvenir, « Qu'est-ce que tu sais sur moi ? » les résume. L'iPhone en reçoit une copie à chaque synchronisation.
- **Voix** : lecture continue, sans blanc entre les phrases. L'iPhone peut parler avec la voix du PC (`/v1/tts`) ; dites « Utilise la voix de l'iPhone » pour revenir à la sienne. `python -m jarvis_pc --analyse-voix fichier.wav` mesure le style d'une voix de référence (seuls des chiffres sont gardés, voir `docs/specs/voix-moteurs.md`). `python -m jarvis_pc --voix-essais` écrit des essais des voix libres les plus proches. Le choix se fait dans `settings.json` : `piper_voice`, `voice_speaker`, `voice_length_scale`, `voice_sentence_silence`.
- **Recherche** : Wikipédia, Wikipedia en anglais et DuckDuckGo. Pour utiliser votre propre SearXNG, renseignez `searxng_url` (par exemple `http://127.0.0.1:8888`, format JSON activé dans SearXNG).
- **Raisonnement** : les questions difficiles passent par un brouillon caché. Si vous installez un modèle « thinking » (`ollama pull qwen3:30b-a3b-thinking-2507-q4_K_M`, environ 18 Go), Jarvis l'utilise pour elles.

## Hors de la maison : Tailscale

À la maison, l'iPhone joint le PC par le Wi-Fi. Ailleurs, [Tailscale](https://tailscale.com) relie les deux appareils par un réseau privé chiffré :
- c'est gratuit pour un usage personnel, avec un compte à créer soi-même ;
- installez-le sur le PC et sur l'iPhone, connectez-vous avec le même compte ;
- dans l'iPhone, l'adresse du PC est alors celle que Tailscale lui donne : `100.x.y.z`, ou son nom `…ts.net`.

## Missions sur iPhone via Tailscale Serve

Le mode missions inscrit sur le PC un seul dépôt autorisé, à sa racine. Le diagnostic local lit le commit, compte les entrées modifiées ou non suivies et analyse la syntaxe des fichiers Python modifiés. Il enregistre les étapes et le résultat dans la base SQLite locale du compagnon. Le diagnostic se poursuit si l’iPhone ferme l’app ou perd le réseau, tant que Jarvis PC reste ouvert et Windows éveillé.

Depuis le dossier pc du dépôt, après avoir fermé l’instance Jarvis PC précédente :

    python -m jarvis_pc --tailnet-only --projet "C:/chemin/vers/le/depot"
    tailscale serve --bg http://127.0.0.1:8765

Exécuter la seconde commande dans un autre terminal. Utiliser Serve et limiter l’accès à l’iPhone autorisé dans la politique Tailscale. Le serveur Jarvis écoute sur la boucle locale et demande son code d’appairage en plus du contrôle du tailnet. Le mode Serve publie le service dans le réseau privé. [Documentation Tailscale](https://tailscale.com/docs/features/tailscale-serve)

Dans Réglages › Jarvis PC, saisir l’adresse HTTPS complète affichée par Serve et le code du PC, puis ouvrir **Missions du PC**. Le tableau affiche l’état de la file et le dernier rapport reçu, avec une actualisation toutes les trois secondes au premier plan. Touchez une mission active pour l’arrêter. Dites « Lance le diagnostic de mon projet », puis « Où en est le diagnostic ? » pour suivre le résultat à la voix. L’arrêt d’urgence général interrompt les missions sur le PC joignable. Quand l’iPhone est hors connexion, il ne peut pas transmettre l’arrêt au PC. L’application signale cette situation. Le profil Tailscale réserve les commandes générales comme « Ouvre Spotify » au mode local.

## Groq sur une organisation Free

Ollama traite les demandes par défaut. Pour tester Groq, vérifier dans la console Groq que l’organisation choisie est **Free**, sans moyen de paiement, et utiliser une clé dédiée dans la variable d’environnement **JARVIS_GROQ_FREE_KEY** du processus PC. L’option **--groq-compte-gratuit** active le client à ce lancement. L’API utilisée ne permet pas à Jarvis de vérifier le plan de facturation de la clé. [Facturation Groq](https://console.groq.com/docs/billing-faqs)

Préfixer explicitement la question par **Question publique :**. Seule la question courante est envoyée au fournisseur. La mémoire, l’historique, les documents et les outils restent côté Jarvis. Les questions simples restent locales, les demandes publiques ordinaires utilisent GPT-OSS 20B et les complexes GPT-OSS 120B. Le pilote attend au plus six secondes d’inactivité réseau par opération et utilise Ollama en cas d’erreur, de réponse tronquée ou de quota atteint. Les limites de la clé sont consultables sur le compte. [Quotas Groq](https://console.groq.com/docs/rate-limits)

Depuis la racine du dépôt, **python -X utf8 pc/benchmark_brain.py** mesure les trois cas fictifs sur Ollama. Ajouter **--groq-compte-gratuit** après validation du plan pour exécuter les mêmes cas avec les deux modèles Groq. Comparer les résultats attendus et le temps de réponse complet. Les débits annoncés par Groq ne mesurent pas la latence du téléphone. [GPT-OSS 20B](https://console.groq.com/docs/model/openai/gpt-oss-20b) [GPT-OSS 120B](https://console.groq.com/docs/model/openai/gpt-oss-120b)

Pour autoriser aussi les tests, ajouter **--validation-jarvis** au lancement du PC. Dire « Lance les tests de mon projet », puis « Où en sont les tests ? ». Le PC lance la suite du dépôt JarvisXR configuré, conserve son journal dans **validation-jarvis** sous le dossier de données et rapporte les résultats réellement observés. La notification est présentée au premier plan ou au retour à l’écran principal. Seul le résultat synthétique est transmis à l’iPhone.

## Voix de référence locale

Jarvis PC peut utiliser **Qwen3-TTS 0.6B Base** pour produire de nouvelles phrases en français avec le timbre d’une référence WAV. Préparer un dossier local contenant **qwen-venv** (environnement Windows avec PyTorch et **qwen-tts==0.1.1**) et **qwen-voice** (instantané local du modèle Base). Le moteur charge uniquement les fichiers installés. Conserver le WAV et les essais hors du dépôt. [Modèle et licence Apache 2.0](https://huggingface.co/Qwen/Qwen3-TTS-12Hz-0.6B-Base)

    Jarvis.bat --moteur-voix "C:/chemin/vers/le/dossier" --voix-reference "C:/chemin/vers/ma-voix.wav"

Ajouter **--voix-par-defaut** une fois pour mémoriser ce moteur et copier le WAV dans le profil privé du PC. **Jarvis.bat** reprend ensuite cette voix. **--voix-standard** permet un lancement ponctuel avec la voix intégrée.

Dans une conversation sur un iPhone appairé, cette voix passe avant la voix intégrée si l’option voix du PC est active et que le PC annonce la disponibilité du moteur de référence. Si le PC est coupé, l’iPhone utilise sa voix locale. Une phrase est rendue puis transmise en PCM. Le délai dépend du matériel. La synthèse a fonctionné hors ligne sur Ryzen 7 9700X. **JARVIS_REFERENCE_BF16=1** active le mode testé sur ce processeur.

## Vie privée

- **Sur le PC**, la reconnaissance de la parole, la voix et le cerveau Ollama fonctionnent localement. Ollama reste fermé au réseau : l'iPhone ne passe que par le serveur de Jarvis (port 8765), qui exige le code d'appairage.
- **Aucun son n'est enregistré.** Seul le niveau sonore de chaque 10 ms sert aux clappements.
- **Avec Internet** (désactivable dans `settings.json`), seuls partent :
  - le nom de la ville, vers Open-Meteo ;
  - le sujet de « Qui est… ? », vers Wikipédia ;
  - la demande des titres, vers franceinfo.
- **Réglages et mémoire** (prénom, notes) : `%APPDATA%\JarvisPC`. Modèles téléchargés : `%LOCALAPPDATA%\JarvisPC\cache`.

## Licences

- Code : GPL-3.0-or-later, comme le reste du projet.
- Voix Piper « upmc » (fr_FR, locuteur « pierre ») : jeu de données [upmc-pierre-data](https://github.com/marytts/upmc-pierre-data), licence CC BY-SA 4.0. Elle est téléchargée par le PC, pas incluse dans le dépôt.
- Bibliothèques :
  - faster-whisper : MIT, modèle Whisper « small » d'OpenAI sous licence MIT ;
  - Piper : GPL-3.0 ;
  - sounddevice : MIT ;
  - zeroconf : LGPL-2.1.
- Modèle Qwen3-30B-A3B-Instruct-2507 : Apache 2.0, téléchargé par Ollama.
