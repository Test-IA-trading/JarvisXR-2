"""Opt-in inference for a single question explicitly designated public."""
from __future__ import annotations

import json
import re
import threading
import time
from urllib.error import HTTPError
from urllib.request import HTTPRedirectHandler, Request, build_opener

from .brain import clean, difficulty, may_be_command, system_prompt
from .personality import is_serious

ENDPOINT = "https://api.groq.com/openai/v1/chat/completions"
PUBLIC = re.compile(r"^\s*question publique\s*:\s*(\S.{0,2999})\s*$", re.IGNORECASE | re.DOTALL)
PUBLIC_PREFIX = re.compile(r"^\s*question publique\s*:", re.IGNORECASE)
MODELS = {"normale": "openai/gpt-oss-20b", "complexe": "openai/gpt-oss-120b"}


class _NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


class GroqBrain:
    def __init__(self, key: str, *, opener=None, clock=time.monotonic):
        self._key = key
        self._open = opener or build_opener(_NoRedirect()).open
        self._clock = clock
        self._lock = threading.Lock()
        self._retry_after = 0.0

    def try_public(self, text: str) -> tuple[str, str] | None:
        match = PUBLIC.fullmatch(text)
        if not match:
            return None
        question = match[1].strip()
        return self.complete(question, level=difficulty(question))

    def complete(self, question: str, *, level: str) -> tuple[str, str] | None:
        model = MODELS.get(level)
        if not model or not self._lock.acquire(blocking=False):
            return None
        try:
            if self._clock() < self._retry_after:
                return None
            return self._ask(question, model, level)
        finally:
            self._lock.release()

    def _ask(self, question, model, level):
        prompt = system_prompt([], level=level, serious=is_serious(question))
        request = Request(ENDPOINT, json.dumps({
            "model": model,
            "messages": [{"role": "system", "content": prompt}, {"role": "user", "content": question}],
            "max_completion_tokens": 768 if level == "complexe" else 384,
            "reasoning_effort": "medium" if level == "complexe" else "low",
            "reasoning_format": "hidden",
        }).encode("utf-8"), headers={"Authorization": f"Bearer {self._key}", "Content-Type": "application/json"})
        try:
            with self._open(request, timeout=6) as response:
                remaining = response.headers.get("x-ratelimit-remaining-requests")
                tokens = response.headers.get("x-ratelimit-remaining-tokens")
                if remaining == "0":
                    self._retry_after = self._clock() + 3600
                elif tokens is not None and tokens.isdigit() and int(tokens) < 1200:
                    self._retry_after = self._clock() + 60
                result = json.loads(response.read(256 * 1024))
            choice = result["choices"][0]
            if choice.get("finish_reason") == "length":
                return None
            raw = choice["message"]["content"]
            if not isinstance(raw, str) or not raw.strip() or may_be_command(raw):
                return None
            answer = clean(raw)
            return (answer, model) if answer and not may_be_command(answer) else None
        except HTTPError as error:
            seconds = error.headers.get("Retry-After", "") if error.headers else ""
            if error.code == 429:
                self._retry_after = self._clock() + (max(1, min(int(seconds), 86400)) if seconds.isdigit() and len(seconds) <= 8 else 60)
            else:
                self._retry_after = self._clock() + 60
            error.close()
            return None
        except (OSError, ValueError, TypeError, KeyError, IndexError):
            self._retry_after = self._clock() + 30
            return None
