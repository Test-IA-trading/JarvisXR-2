"""Run three French acceptance cases on the installed local Ollama model."""

import argparse
import json
import os
import tempfile
from pathlib import Path
from time import perf_counter

from jarvis_pc.brain import OllamaBrain
from jarvis_pc.config import Settings
from jarvis_pc.core import JarvisCore
from jarvis_pc.groq_brain import GroqBrain, MODELS
from jarvis_pc.memory import Memory
from jarvis_pc.router import Router


CASES = [
    ("extraction", "Quel numéro indique la fiche du prototype fictif Azur ? Réponds en une phrase.",
     ["Extrait de la fiche atelier : Le prototype Azur porte le numéro 217."], []),
    ("désaccord", "Combien de places reste-t-il pour le concert fictif Néro ? Peut-on le confirmer ?",
     ["Extrait de la billetterie A : Il reste douze places pour le concert Néro.",
      "Extrait de la billetterie B : Il reste dix-huit places pour le même concert Néro."], []),
    ("correction", "Finalement, j’ai une heure vingt. Ai-je le temps de faire la balade ? Combien de marge ?", [],
     [{"user": "Le musée dure quarante minutes et la balade une heure dix. J’ai quarante-cinq minutes.",
       "assistant": "Le musée tient dans votre créneau, avec cinq minutes de marge."}]),
]


def main():
    parser = argparse.ArgumentParser(description="Banc français sur des cas fictifs")
    parser.add_argument("--groq-compte-gratuit", action="store_true",
                        help="compare avec Groq après avoir vérifié que l’organisation n’a aucun moyen de paiement")
    options = parser.parse_args()
    if options.groq_compte_gratuit:
        key = os.getenv("JARVIS_GROQ_FREE_KEY", "").strip()
        if not key:
            parser.error("JARVIS_GROQ_FREE_KEY manque.")
        cloud = GroqBrain(key)
        for level, model in MODELS.items():
            for case, question, excerpts, history in CASES:
                previous = [entry["user"] for entry in history]
                fictitious = "\n".join(previous + excerpts + [question])
                started = perf_counter()
                result = cloud.complete(fictitious, level=level)
                print(json.dumps({"case": case, "model": model, "total_s": round(perf_counter() - started, 3),
                                  "answer": result[0] if result else None}, ensure_ascii=False), flush=True)
                if result is None:
                    raise SystemExit("Groq indisponible ou réponse incomplète. Aucun nouvel appel effectué.")

    # Settings() builds disposable defaults. Settings.load() would touch the real PC profile.
    settings = Settings(internet=False)
    brain = OllamaBrain(settings.model, settings.fallback_model)
    model = brain.active_model()
    if model is None:
        raise SystemExit("Aucun des modèles locaux configurés ne répond sur Ollama.")
    print(json.dumps({"model": model, "internet": False, "cases": len(CASES)}), flush=True)
    with tempfile.TemporaryDirectory(prefix="jarvis-bench-") as directory:
        memory = Memory(Path(directory) / "memory.json")
        core = JarvisCore(settings, memory, brain, Router(memory, settings))
        for name, question, excerpts, history in CASES:
            started = perf_counter()
            first_text = None

            def partial(text):
                nonlocal first_text
                if first_text is None and text.strip():
                    first_text = round(perf_counter() - started, 3)

            answer = core.ask_brain(question, history, excerpts, on_text=partial, commands="iphone")
            print(json.dumps({"case": name, "first_text_s": first_text, "total_s": round(perf_counter() - started, 3),
                              "answer": answer}, ensure_ascii=False), flush=True)


if __name__ == "__main__":
    main()
