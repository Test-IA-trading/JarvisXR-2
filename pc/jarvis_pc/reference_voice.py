"""Private voice samples stay in a local Qwen3-TTS worker."""
from __future__ import annotations

import base64
import hashlib
import json
import os
import queue
import subprocess
import threading
from pathlib import Path

from . import mathsolver
from .config import data_dir
from .voice import Speaker


PROFILE = "voix-synthese.json"


def stored_reference():
    path = data_dir() / PROFILE
    if not path.is_file():
        return None
    profile = json.loads(path.read_text(encoding="utf-8"))
    return Path(profile["runtime"]), Path(profile["sample"]), profile.get("bf16") is True


def register_reference(runtime: Path, sample: Path, bf16: bool):
    target = data_dir()
    with sample.open("rb") as source:
        audio = source.read(10 * 1024 * 1024 + 1)
    if len(audio) > 10 * 1024 * 1024 or not (audio[:4] == b"RIFF" and audio[8:12] == b"WAVE"):
        raise ValueError("Le fichier de référence doit être un WAV de moins de 10 Mio.")
    saved = target / ("voix-source-" + hashlib.sha256(audio).hexdigest()[:16] + ".wav")
    temporary = saved.with_suffix(".tmp")
    temporary.write_bytes(audio)
    temporary.replace(saved)
    profile = target / PROFILE
    temporary_profile = profile.with_suffix(".tmp")
    temporary_profile.write_text(json.dumps({"runtime": str(runtime.resolve()), "sample": str(saved), "bf16": bf16}),
                                 encoding="utf-8")
    temporary_profile.replace(profile)


class ReferenceSpeaker(Speaker):
    def __init__(self, runtime: Path, model: Path, sample: Path, sentence_silence: float = 0.3, *, bf16: bool = False):
        super().__init__(sentence_silence=sentence_silence)
        self.command = [str(runtime.resolve(strict=True)), "-u", str(Path(__file__).with_name("reference_voice_worker.py")),
                        str(model.resolve(strict=True)), str(sample.resolve(strict=True))]
        self.bf16 = bf16
        self.process = None
        self.responses = None
        self.worker_lock = threading.Lock()

    def _receive(self, timeout):
        try:
            line = self.responses.get(timeout=timeout)
            if not line:
                raise RuntimeError("Le moteur de la voix de référence s’est arrêté.")
            return json.loads(line)
        except queue.Empty as error:
            raise TimeoutError("La synthèse de la voix de référence a dépassé le délai.") from error

    def _start(self):
        if self.process is not None and self.process.poll() is None:
            return
        env = {**os.environ, "HF_HUB_OFFLINE": "1", "TRANSFORMERS_OFFLINE": "1", "PYTHONIOENCODING": "utf-8"}
        if self.bf16:
            env["JARVIS_REFERENCE_BF16"] = "1"
        self.process = subprocess.Popen(self.command, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                        stderr=subprocess.DEVNULL, text=True, encoding="utf-8",
                                        creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        process = self.process
        responses = self.responses = queue.Queue()

        def read():
            try:
                for line in process.stdout:
                    responses.put(line)
            finally:
                process.stdout.close()
                responses.put(None)

        threading.Thread(target=read, daemon=True).start()
        try:
            if self._receive(60).get("ready") is not True:
                raise RuntimeError("La voix de référence n’a pas pu être chargée.")
        except (ValueError, RuntimeError, TimeoutError):
            self._close()
            raise

    def ensure(self):
        with self.worker_lock:
            self._start()

    def synthesize(self, text):
        import numpy as np

        with self.worker_lock:
            self._start()
            try:
                self.process.stdin.write(json.dumps({"text": mathsolver.speakable(text)}, ensure_ascii=False) + "\n")
                self.process.stdin.flush()
                result = self._receive(18)
                if "pcm" not in result:
                    raise RuntimeError("Le moteur a refusé la synthèse.")
                return np.frombuffer(base64.b64decode(result["pcm"], validate=True), dtype="<i2"), result["rate"]
            except (OSError, ValueError, RuntimeError):
                self._close()
                raise

    def _close(self):
        process = self.process
        self.process = None
        if process is not None:
            if process.poll() is None:
                process.kill()
            process.stdin.close()
            process.wait(timeout=5)

    def close(self):
        with self.worker_lock:
            self._close()
