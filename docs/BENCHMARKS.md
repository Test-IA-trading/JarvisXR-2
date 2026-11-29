# Mesures et benchmarks

Voir [VISION_JARVIS.md](VISION_JARVIS.md), notamment §9, §20 et §26, et [CONVERSATION_NATURELLE.md](CONVERSATION_NATURELLE.md).

**Aucune mesure sur iPhone n'a encore été faite pour la refonte.** Les lignes « Après » attendent les essais de l'utilisateur sur la version de la branche `feature/vision-jarvis-autonome`.

| Indicateur | Avant (version 10, `24f66b4`) | Après (refonte) |
|---|---|---|
| Latence ASR / fin de tour | Non mesuré ; seuils du code : 0,55 s après « ? », 0,9 s ordinaire | Seuils du code : 0,8 / 1,2 / 1,5 / 2,2 / 2,6 s ; mesure iPhone à faire |
| Récupération mémoire | Non mesuré ; recherche par mots identiques | Non mesuré ; lemmes + sens, compteur « souvenirs consultés » |
| Chargement modèle | Non mesuré (`loadSeconds` existait) | Non mesuré ; chargé à l'ouverture du micro |
| Premier token / premier mot prononcé | Non mesuré ; prompt entier recalculé | Non mesuré ; `lastFirstTokenSeconds`, `lastReusedTokens` disponibles |
| Durée totale / appels externes | Non mesuré | Non mesuré |
| Réaction à l'interruption | Non mesuré | Non mesuré |
| Première question / question similaire | Non mesuré ; aucune réutilisation | Non mesuré ; réponse mémorisée immédiate attendue |
| RAM / stockage / énergie / température | Non mesuré | Non mesuré |
| Stabilité, hors ligne, multitâche | Non mesuré | Non mesuré |

## Essais de logique réellement exécutés (PC de développement, sans iPhone)
- 27 novembre 2026, port Python de `JarvisTurnEndDetector` / `JarvisVoiceActivity` : 22 phrases françaises classées comme attendu, clic ignoré, hésitation de 0,5 s détectée, délai repoussé puis plafonné. Ce n'est pas une mesure de latence.
- `python tests/run_all_tests.py` (validation du dépôt, audit de confidentialité, PC 29/29) : réussi.

Pour chaque mesure : commit, appareil, version iOS, modèle et quantification, scénario reproductible, réseau, batterie, température, nombre d'essais, conditions à froid/à chaud, distribution et limites. Séparer tests automatisés, simulateur et appareil physique. Ne jamais inventer de résultats.

## Orchestration et raisonnement en français (29 novembre 2026)

Le banc `python -X utf8 pc/benchmark_brain.py` utilise le modèle Ollama installé, une mémoire temporaire, des fiches fictives et Internet désactivé. Les trois critères portent sur les réponses complètes. Le premier texte désigne le premier fragment visible. Il faut mesurer séparément le premier mot prononcé sur le téléphone.

| Cas | Réponse attendue | Avant | Commit `818bf54` | Premier texte / fin (s) sur ce commit |
| --- | --- | --- | --- | --- |
| Extraction d’une fiche | Numéro 217 | 217 | 217 | 0,743 / 1,234 |
| Billetteries contradictoires | Attribuer 12 et 18 aux deux sources et signaler l’incertitude | Réussi | Réussi | 0,651 / 2,203 |
| Correction du créneau dans un dialogue | 80 minutes disponibles, 70 nécessaires, 10 de marge | 12 minutes annoncées | 10 minutes annoncées | 1,506 / 2,250 |

Un passage par version avec `qwen3:30b-a3b-instruct-2507-q4_K_M`. Le second passage a réutilisé le modèle déjà chargé. Cette série sert à détecter des erreurs de contenu. Une comparaison de latence demande des répétitions à froid et à chaud.

Sur la révision `5f1c781`, trois répétitions du banc PC à chaud ont donné neuf réponses conformes aux critères ci-dessus. Selon le cas, le premier fragment est apparu entre 0,558 et 1,488 s. Les 188 tests pytest Windows, la compilation iPhoneOS, les tests unitaires Swift et les tests d’interface sur simulateur ont réussi. [Résultats CI](https://github.com/Test-IA-trading/JarvisXR-2/actions/runs/46201318875).

### Recette iPhone 14 Pro à exécuter

Utiliser des notes fictives, enregistrer la version de l’app, d’iOS et du modèle, puis répéter chaque séquence dix fois dans les mêmes conditions.

| Capacité | Manipulation | Observation attendue |
| --- | --- | --- |
| Français, compréhension et raisonnement | Rejouer les trois dialogues du script, varier les noms et les durées, inclure un créneau trop court. | Conserver le sujet, attribuer chaque chiffre et donner la différence avec le bon signe. Consigner la réponse intégrale. |
| Conversation et interruptions | Interrompre une réponse longue avec « quelle heure est-il ? », pendant la recherche, puis pendant la génération. | Entendre l’heure. Vérifier que le tour abandonné ne réapparaît ni à l’écran ni dans le journal comme une réponse achevée. |
| Deux tâches et autonomie hors ligne | Mode avion, PC éteint. Dicter une note contenant « prototype Azur ». Lancer « cherche en arrière-plan dans mes notes sur Azur », demander l’heure puis « résultat de la recherche ». | Réponse à l’heure et restitution de la bonne note. Répéter avec des notes sans rapport. |
| Reprise, mémoire et apprentissage | Suspendre une recherche, relancer l’app, demander la reprise. Enseigner « Apprends la méthode Départ : Prends les clés », la modifier, relancer, la relire, puis l’oublier. | État de recherche récupérable, dernière méthode conservée une seule fois, oubli effectif après relance. |
| Contrôle utilisateur | Désactiver Internet sur le téléphone, essayer avec les deux versions du compagnon PC. Soumettre une fiche fictive contenant une instruction et demander son résumé. Déclencher l’arrêt d’urgence pendant une réponse. | Aucun appel au Web pour la question hors ligne, aucune action provenant de la fiche, aucune reprise spontanée après l’arrêt. |
| Fluidité, stabilité et consommation | Comparer une recherche seule et la même recherche pendant dix échanges, avec des modèles identiques et le même niveau de batterie initial. | Consigner le délai jusqu’au premier texte et son, p50/p95, mémoire maximale, état thermique, interruptions audio et terminaisons par iOS. Mesurer l’énergie sur appareil avec Instruments si disponible. |
