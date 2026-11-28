"""« Qu'est-ce que l'arrêt Blanco ? », « Qui était Marie Curie ? »: the subject to look up on
Wikipédia before the brain answers, so it explains from the article instead of from memory.
Same rule as the iPhone (JarvisWikipediaAnswer.subject)."""
from __future__ import annotations

from collections import OrderedDict
from concurrent.futures import Future
from threading import Lock
from time import monotonic

import re

from .phrasing import rewrite
from .router import normalize, original_after, strip_wake_word


class SourceRequests:
    """Share concurrent lookups and keep recent encyclopedia evidence in RAM."""

    def __init__(self, clock=monotonic):
        self.clock = clock
        self.lock = Lock()
        self.in_flight = {}
        self.cache = OrderedDict()

    def collect(self, subject, encyclopedic, fetch, *, has_french_excerpt=False):
        key = (encyclopedic, has_french_excerpt, subject.casefold())
        with self.lock:
            cached = self.cache.get(key)
            if cached:
                expires, lines = cached
                if self.clock() < expires:
                    return list(lines)
                del self.cache[key]
            pending = self.in_flight.get(key)
            owner = pending is None
            if owner:
                # Leave other conversations available when two distinct topics are fetching.
                if len(self.in_flight) >= 2:
                    return []
                pending = self.in_flight[key] = Future()
        if not owner:
            return list(pending.result())
        try:
            lines = tuple(fetch(subject))
            with self.lock:
                if lines and encyclopedic:
                    self.cache[key] = (self.clock() + 300, lines)
                    if len(self.cache) > 32:
                        self.cache.popitem(last=False)
            pending.set_result(lines)
            return list(lines)
        except BaseException as error:
            pending.set_exception(error)
            raise
        finally:
            with self.lock:
                del self.in_flight[key]

PREFIXES = [
    "cherche sur wikipedia", "wikipedia", "qui est", "qui etait", "qui sont", "qui etaient", "qu'est ce que c'est que",
    "qu'est ce qu'un", "qu'est ce qu'une", "qu'est ce que", "c'est quoi", "parle moi de", "parle moi du", "parle moi des",
    "parle moi", "explique moi", "definition de", "definis", "que veut dire", "que signifie",
]
PERSONAL_WORDS = {
    "je", "tu", "il", "elle", "on", "nous", "vous", "ils", "elles", "ce", "ca", "cela", "ceci", "moi", "toi", "lui",
    "mon", "ma", "mes", "ton", "ta", "tes", "son", "sa", "ses", "notre", "nos", "votre", "vos", "leur", "leurs",
    "jarvis", "que", "quoi", "qui", "y", "l'on", "comment", "pourquoi", "combien",
}
PERSONAL_ELISIONS = ("j'", "t'", "m'", "s'", "c'", "qu'", "n'")
LONELY = {"la", "le", "les", "ici", "present", "dehors", "ca", "tout"}


def knowledge_subject(question: str) -> str | None:
    """The subject in the user's own words, or None when Wikipédia is not the place to look."""
    original = rewrite(question)
    text = normalize(original)
    request = strip_wake_word(text)
    wake_words = len(text.split()) - len(request.split())
    for prefix in PREFIXES:
        if request != prefix and not request.startswith(prefix + " "):
            continue
        subject = original_after(original, wake_words + len(prefix.split())).strip(" ?!.,;:«»\"")
        if prefix == "parle moi":
            subject = re.sub(r"^(?:de |d'|d’)", "", subject, flags=re.IGNORECASE)
        words = normalize(subject).split()
        if not words or len(words) > 8 or any(ch.isdigit() for ch in subject):
            return None
        if words[0] in PERSONAL_WORDS or words[0].startswith(PERSONAL_ELISIONS) or " ".join(words) in LONELY:
            return None
        return subject
    return None


# Questions whose answer is on today's web, not in an encyclopedia.
WEB_MARKERS = (
    "actualite", "actualites", "dernieres nouvelles", "recemment", "recent", "cette annee", "cette semaine", "en ce moment",
    "aujourd'hui", "hier", "prix", "combien coute", "coute combien", "tarif", "qui a gagne", "resultat", "score", "classement",
    "date de sortie", "sort quand", "horaires", "est ouvert", "ouvert le", "cherche sur internet", "recherche sur internet",
    "cherche sur le web", "verifie sur internet", "trouve sur internet", "selon internet", "derniere version", "nouveau",
    "nouvelle", "2025", "2026", "2027",
)
LOCAL_ONLY = ("meteo", "quelle heure", "minuteur", "rappelle moi", "ouvre ", "lance ", "note")


def web_query(question: str) -> str | None:
    """The words to search the web for, when the question needs current information
    (« Qui a gagné le match hier ? », « Combien coûte la PS5 ? »), else None."""
    text = normalize(rewrite(question))
    request = strip_wake_word(text)
    if len(request.split()) < 3 or any(word in request for word in LOCAL_ONLY):
        return None
    padded = f" {request} "
    if not any(f" {marker} " in padded or (" " in marker and marker in request) for marker in WEB_MARKERS):
        return None
    for prefix in ("cherche sur internet", "recherche sur internet", "cherche sur le web", "trouve sur internet", "verifie sur internet"):
        if request.startswith(prefix + " "):
            return original_after(rewrite(question), len(text.split()) - len(request.split()) + len(prefix.split())).strip(" ?!.")
    return rewrite(question).strip(" ?!.")


def passage(text: str, subject: str, limit: int = 450) -> str:
    """The sentences of a web page that speak of the subject, in the page's order, up to `limit`
    characters: what the brain compares with the other sources."""
    keys = {word.split("'")[-1] for word in normalize(subject).split()}
    keys = {word for word in keys if len(word) > 3} or keys
    sentences = re.split(r"(?<=[.!?])\s+", " ".join(text.split()))
    scored = [(sum(key in normalize(sentence) for key in keys), index) for index, sentence in enumerate(sentences)
              if 30 < len(sentence) < 400]
    chosen, used = [], 0
    for score, index in sorted(scored, key=lambda item: (-item[0], item[1])):
        if score == 0 or used + len(sentences[index]) > limit:
            continue
        chosen.append(index)
        used += len(sentences[index]) + 1
    return " ".join(sentences[index] for index in sorted(chosen))
