"""The PC's brain: a large model run by Ollama on this computer (Qwen3 30B by default).

Only localhost is used: Ollama stays closed to the network, and the iPhone reaches the
brain through Jarvis's own server, which checks the pairing code. Answers stream
sentence by sentence; LaTeX and markdown are turned into plain text for the voice."""
from __future__ import annotations

import json
import re
import unicodedata
import time
import urllib.error
import urllib.request
from datetime import datetime

from . import mathsolver, personality

OLLAMA = "http://127.0.0.1:11434"

WEEKDAYS = ["lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche"]
MONTHS = ["janvier", "février", "mars", "avril", "mai", "juin", "juillet", "août", "septembre", "octobre", "novembre", "décembre"]


# (what the user may say, the command it means): pairs, so the brain learns the rewording
# rather than copying an example.
COMMAND_EXAMPLES_PC = [
    ("J'ai envie de voir des vidéos de chats", "mets des vidéos de chats sur YouTube"),
    ("Tu peux me lancer Word ?", "ouvre Word"),
    ("Il me faudrait la recette des crêpes", "cherche sur Internet la recette des crêpes"),
    ("Mets-moi de la musique", "ouvre Spotify"),
    ("Réveille-moi dans 20 minutes", "minuteur 20 minutes"),
    ("N'oublie pas que je dois acheter du pain", "prends une note je dois acheter du pain"),
    ("Dis à mon téléphone que le dîner est prêt", "envoie sur mon téléphone que le dîner est prêt"),
    ("Est-ce que je vais avoir besoin d'un parapluie à Lyon demain ?", "quel temps fait-il à Lyon demain"),
]
COMMAND_EXAMPLES_IPHONE = [
    ("Passe-moi Paul", "appelle Paul"),
    ("Préviens Marie que je serai en retard", "envoie un message à Marie pour lui dire que je serai en retard"),
    ("Les pâtes, c'est 10 minutes", "minuteur pâtes 10 minutes"),
    ("Fais-moi penser à appeler maman demain à 18 h", "rappelle-moi d'appeler maman demain à 18 h"),
    ("J'ai quoi de prévu demain ?", "qu'est-ce que j'ai demain"),
    ("J'ai beaucoup marché aujourd'hui ?", "combien de pas aujourd'hui"),
    ("Fais voir la photo que je viens de prendre", "montre-moi ma dernière photo"),
    ("Il me faut un parapluie demain ?", "quel temps fait-il demain"),
    ("N'oublie pas que je dois acheter du pain", "prends une note je dois acheter du pain"),
    ("Mets des vidéos de chats sur l'ordi", "sur le PC, mets des vidéos de chats sur YouTube"),
]


def _examples(pairs: list[tuple[str, str]]) -> str:
    return " ; ".join(f"« {said} » → COMMANDE: {command}" for said, command in pairs)


COMMAND_RULE = (
    "écris seulement « COMMANDE: » suivi de la demande reformulée simplement, sur une seule ligne, en gardant les mots de "
    "l'utilisateur pour ce qu'il cherche, veut voir ou veut dire. "
)
PC_COMMANDS = (
    "Si la demande est une action que Jarvis PC sait faire, ne réponds pas par une phrase : " + COMMAND_RULE +
    "Exemples : " + _examples(COMMAND_EXAMPLES_PC) + ". "
    "Jarvis PC sait ouvrir une application, un dossier ou un site, chercher sur Internet ou sur YouTube, lancer un minuteur, prendre et "
    "lire des notes, donner la météo et les titres de l'actualité, envoyer un message vers l'iPhone et calculer. "
    "Pour une question ou une conversation, réponds normalement, sans « COMMANDE: »."
)
IPHONE_COMMANDS = (
    "La demande vient de l'iPhone. Si c'est une action que Jarvis sait faire, ne réponds pas par une phrase : " + COMMAND_RULE +
    "Exemples : " + _examples(COMMAND_EXAMPLES_IPHONE) + ". "
    "L'iPhone sait appeler un contact, lui écrire un message ou donner son numéro, lancer des minuteurs, créer des rappels, lire l'agenda, "
    "donner les pas du jour, compter et montrer les photos, donner la météo, les actualités et l'endroit où l'on est, prendre des notes, "
    "et faire agir le PC (« sur le PC, … »). Pour une question ou une conversation, réponds normalement, sans « COMMANDE: »."
)


def command_in(answer: str) -> str | None:
    """The request reworded by the brain when it chose an action (« COMMANDE: ouvre YouTube »), else None."""
    text = answer.strip()
    if not text.upper().startswith("COMMANDE"):
        return None
    rest = text[len("COMMANDE"):].lstrip(" :").strip()
    rest = (rest.splitlines() or [""])[0].strip().strip("«»\"' ").strip()
    return rest or None


def may_be_command(partial: str) -> bool:
    """True while the text written so far could still become « COMMANDE: … » (never spoken)."""
    head = partial.lstrip()[:9].upper()
    return "COMMANDE:".startswith(head) or head.startswith("COMMANDE")


def system_prompt(context: list[str], now: datetime | None = None, extra: str | None = None, level: str = "normale",
                  serious: bool = False) -> str:
    now = now or datetime.now()
    date = f"{WEEKDAYS[now.weekday()]} {now.day} {MONTHS[now.month - 1]} {now.year}, {now:%H:%M}"
    lines = personality.rules(level, serious) + [
        "Réponds toujours en français, comme dans une vraie conversation à voix haute : des phrases complètes, fluides et bien reliées "
        "entre elles, jamais un style télégraphique.",
        "Ta réponse est lue à voix haute : pas de listes, pas de titres, pas de markdown, pas d'émoji. Écris les formules en texte simple, sans LaTeX, par exemple x³/3 + C.",
        "Tu sais faire des mathématiques, de la physique, de la chimie, de l'histoire, du droit, du code et de la culture générale : réponds même aux questions difficiles, en donnant d'abord le résultat puis une courte explication.",
        "Quand des extraits de Wikipédia ou d'autres sites sont fournis, réponds d'après eux, fidèlement, avec tes "
        "mots, en gardant ce sur quoi ils s'accordent et sans rien ajouter dont tu n'es pas certain. Sinon, pour un fait récent ou qui change souvent, dis que tu ne peux pas le vérifier.",
        f"Nous sommes le {date}.",
    ]
    if extra:
        lines.append(extra)
    lines.extend(line for line in context if line)
    return "\n".join(lines)


COMPLEX_MARKERS = (
    "pourquoi", "comment", "explique", "demontre", "prouve", "compare", "difference", "analyse", "resous", "calcule",
    "integrale", "derivee", "equation", "probabilite", "code", "programme", "algorithme", "avantages", "inconvenients",
    "strategie", "plan", "resume", "dissertation", "raisonne", "etape",
)
SIMPLE_STARTS = ("bonjour", "salut", "merci", "ca va", "coucou", "qui es tu", "quelle heure", "quel jour", "bonne nuit", "oui", "non", "d'accord")


def duration_checks(question: str, history: list[dict]) -> list[str]:
    """Exact differences for a corrected time budget, using only user-stated durations."""
    from .mathsolver import numbers_from_words
    from .router import normalize

    def prepared(text):
        return numbers_from_words(normalize(text))

    hours = r"(?P<hours>\d+|une?)\s*(?:heures?\b|h(?![a-z]))"
    remainder = r"(?P<remainder>\d+|demie?|quart)(?:\s*minutes?\b)?"
    duration = rf"(?:{hours}(?:\s*(?:et\s+(?:un\s+)?)?{remainder})?|(?P<minutes>\d+|une?)\s*(?:minutes?|min)\b)"

    def minutes(match):
        values = {"un": 1, "une": 1, "demi": 30, "demie": 30, "quart": 15}
        def number(value):
            if value is None:
                return 0
            return values[value] if value in values else int(value)
        return 60 * number(match["hours"]) + number(match["remainder"]) + number(match["minutes"])

    if not history or "marge" not in prepared(question).split():
        return []
    previous = str(history[-1].get("user", ""))
    # Abstain on ranges, clock times with a colon and fractional numeric inputs.
    if re.search(r"\d\s*[:,.]\s*\d|\b(?:entre|environ|presque|moins|minimum|maximum)\b",
                 question + " " + previous, re.IGNORECASE):
        return []
    request = prepared(question)
    budget = re.search(r"\b(?:j'ai|je dispose de|il me reste)\s+" + duration, request)
    if not budget:
        return []
    before = prepared(previous)
    available = minutes(budget)
    lengths = dict.fromkeys(minutes(match) for match in re.finditer(r"\b" + duration, before)
                            if not re.search(r"\b(?:a|vers|des|depuis|jusqu'a)\s+$", before[:match.start()]))
    return [f"Pour une activité de {length} minutes et un créneau de {available} minutes, "
            f"la différence (créneau moins durée) est de {available - length} minutes." for length in lengths]


def difficulty(question: str) -> str:
    """« simple » (a greeting, a short fact: answered at once, briefly), « complexe »
    (reasoning, maths, code, a comparison: more room and care) or « normale »."""
    folded = unicodedata.normalize("NFD", question.lower().replace("’", "'"))
    text = " ".join("".join(c for c in folded if unicodedata.category(c) != "Mn").replace("-", " ").split())
    words = re.findall(r"[a-z0-9']+", text)
    if any(marker in words or (" " in marker and marker in text) for marker in COMPLEX_MARKERS) or len(words) > 25 or re.search(r"\d+\s*[-+*/^x×÷]\s*\d+", text):
        return "complexe"
    if len(words) <= 6 or text.startswith(SIMPLE_STARTS):
        return "simple"
    return "normale"


TOKENS = {"simple": 120, "normale": 400, "complexe": 900}
# Complex questions: the model reasons in writing first (hidden from screen and voice), then answers.
DRAFT = ("Cette demande demande du raisonnement. Réfléchis d'abord par écrit entre <brouillon> et </brouillon>, en quelques "
         "lignes brèves : les données, les calculs, une vérification. Puis, après </brouillon>, écris seulement la réponse à dire "
         "à voix haute.")


def clean(text: str) -> str:
    """Plain text for screen and voice: no thinking, LaTeX or markdown."""
    for tag in ("think", "brouillon"):
        text = re.sub(rf"(?s)<{tag}>.*?</{tag}>", "", text)
        if f"<{tag}>" in text:
            text = text[: text.index(f"<{tag}>")]
        # The opening tag may still be arriving (« <brou »): nothing is shown before it is complete.
        tail = text.rfind("<")
        if tail != -1 and f"<{tag}>".startswith(text[tail:]):
            text = text[:tail]
    text = mathsolver.plain_math(text)
    for symbol in ("**", "__", "`", "#"):
        text = text.replace(symbol, "")
    lines = []
    for line in text.splitlines():
        line = line.strip()
        for bullet in ("- ", "* ", "• ", "– "):
            if line.startswith(bullet):
                line = line[len(bullet):]
        if line:
            lines.append(line)
    return " ".join(" ".join(lines).split())


class OllamaBrain:
    def __init__(self, model: str, fallback: str | None = None, host: str = OLLAMA, max_tokens: int = 400):
        self.model = model
        self.fallback = fallback
        self.host = host
        self.max_tokens = max_tokens
        self.last_tokens_per_second = 0.0
        self.last_level = "normale"

    def installed_models(self) -> list[str]:
        try:
            with urllib.request.urlopen(self.host + "/api/tags", timeout=3) as response:
                return [m["name"] for m in json.loads(response.read().decode("utf-8")).get("models", [])]
        except (OSError, ValueError, urllib.error.URLError):
            return []

    def active_model(self) -> str | None:
        models = self.installed_models()
        for name in (self.model, self.fallback):
            if name and name in models:
                return name
        return None

    def thinking_model(self) -> str | None:
        """A reasoning model installed next to the main one (« qwen3:30b-a3b-thinking-2507… »), used for hard questions."""
        return next((name for name in self.installed_models() if "thinking" in name), None)

    def ask(self, question: str, history: list[dict] | None = None, context: list[str] | None = None, on_text=None, timeout: float = 300,
            commands: str | None = None) -> str:
        """The answer to `question`; `on_text` receives the cleaned text written so far. With `commands`
        (PC_COMMANDS, IPHONE_COMMANDS), an action comes back as « COMMANDE: … » (see command_in)."""
        model = self.active_model()
        if model is None:
            raise RuntimeError("Le cerveau du PC n'est pas prêt : Ollama ne répond pas, ou le modèle n'est pas installé.")
        # The sources' text goes with the question itself: the brain then keeps to it.
        excerpts = [line for line in context or [] if line.startswith("Extrait de ")]
        others = [line for line in context or [] if line not in excerpts]
        level = difficulty(question)
        self.last_level = level
        serious = personality.is_serious(question)
        thinker = self.thinking_model() if level == "complexe" and not commands else None
        messages = [{"role": "system", "content": system_prompt(others, extra=commands, level=level, serious=serious)}]
        for turn in (history or [])[-6:]:
            if turn.get("user") and turn.get("assistant"):
                messages.append({"role": "user", "content": turn["user"]})
                messages.append({"role": "assistant", "content": turn["assistant"]})
        if level == "complexe" and not commands and not thinker:
            messages[0]["content"] += "\n" + DRAFT
        content = question
        checks = duration_checks(question, history or [])
        if checks:
            content += "\n\nCalculs vérifiés pour les durées évoquées, à appliquer à l’activité demandée :\n" + "\n".join(checks)
        if len(excerpts) == 1:
            content += "\n\n(" + excerpts[0] + ")"
        elif excerpts:
            content += ("\n\n(Sources trouvées sur Internet :\n" + "\n".join(excerpts) +
                        "\nRéponds d'après ce sur quoi ces sources s'accordent, et dis brièvement d'où cela vient, par exemple "
                        "« selon Wikipédia et legifrance.gouv.fr ». Si elles se contredisent, dis-le. N'utilise pas une source "
                        "qui parle d'autre chose.)")
        if commands:
            # After a few exchanges, a model imitates its earlier answers: the rule is repeated here.
            content += "\n\n(Rappel : si c'est une action que Jarvis sait faire, écris seulement « COMMANDE: … ». Sinon, réponds en vouvoyant.)"
        messages.append({"role": "user", "content": content})
        # Facts from the sources are told as they are, without embroidery.
        grounded = bool(excerpts)
        body = json.dumps({
            "model": thinker or model,
            "messages": messages,
            "stream": True,
            "think": bool(thinker),
            "keep_alive": "30m",
            "options": {"temperature": 0.3 if grounded or level == "complexe" else 0.6, "num_ctx": 4096,  # constant: another size makes Ollama reload the model (10 s or more)
                       
                        "num_predict": max(self.max_tokens, TOKENS[level]) if level == "complexe" else min(self.max_tokens, TOKENS[level])},
        }).encode("utf-8")
        request = urllib.request.Request(self.host + "/api/chat", data=body, headers={"Content-Type": "application/json"})
        raw = ""
        started = time.time()
        tokens = 0
        with urllib.request.urlopen(request, timeout=timeout) as response:
            for line in response:
                if not line.strip():
                    continue
                chunk = json.loads(line.decode("utf-8"))
                piece = (chunk.get("message") or {}).get("content", "")
                if piece:
                    raw += piece
                    if on_text:
                        on_text(clean(raw))
                if chunk.get("done"):
                    tokens = chunk.get("eval_count", 0)
                    duration = chunk.get("eval_duration", 0) / 1e9
                    self.last_tokens_per_second = tokens / duration if duration else tokens / max(time.time() - started, 0.001)
                    break
        answer = clean(raw)
        if not answer:
            raise RuntimeError("Le cerveau du PC n'a rien répondu.")
        return answer


class SentenceStreamer:
    """Hands out complete sentences of a growing text, as on the iPhone."""

    def __init__(self):
        self.emitted = 0

    def new_sentences(self, text: str, final: bool) -> list[str]:
        sentences, start = [], self.emitted
        for index in range(self.emitted, len(text)):
            if text[index] in ".!?…" and index + 1 < len(text) and text[index + 1] in " \n":
                sentence = text[start:index + 1].strip()
                if sentence:
                    sentences.append(sentence)
                start = index + 1
        if final:
            rest = text[start:].strip()
            if rest:
                sentences.append(rest)
            start = len(text)
        self.emitted = start
        return sentences
