"""Persistent, bounded PC missions for one repository registered on the PC."""
from __future__ import annotations

import ast
import os
import re
import shutil
import sqlite3
import signal
import subprocess
import sys
import threading
import time
from datetime import datetime, timezone
from pathlib import Path
from uuid import UUID


class MissionError(ValueError):
    pass


def now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


class Missions:
    def __init__(self, path: Path, repository: Path, *, validate_jarvis: bool = False):
        self.repository = repository.resolve(strict=True)
        if not self.repository.is_dir():
            raise ValueError("Le projet doit être un dossier Git.")
        self.validation = self.repository / "tests" / "run_all_tests.py" if validate_jarvis else None
        self.logs = path.parent / "validation-jarvis"
        if self.validation is not None and (not self.validation.is_file() or not (self.repository / "ios" / "JarvisXR" / "project.yml").is_file()):
            raise ValueError("La validation autorisée exige une copie de JarvisXR.")
        self.git = shutil.which("git")
        if not self.git:
            raise ValueError("Git doit être installé sur le PC.")
        self.condition = threading.Condition()
        self.closing = False
        self.db = sqlite3.connect(path, check_same_thread=False)
        self.db.row_factory = sqlite3.Row
        with self.db:
            self.db.execute("""CREATE TABLE IF NOT EXISTS mission (
                id TEXT PRIMARY KEY, created TEXT NOT NULL, updated TEXT NOT NULL,
                state TEXT NOT NULL, step INTEGER NOT NULL DEFAULT 0, report TEXT NOT NULL DEFAULT ''
            )""")
            columns = {row["name"] for row in self.db.execute("PRAGMA table_info(mission)")}
            if "kind" not in columns:
                self.db.execute("ALTER TABLE mission ADD COLUMN kind TEXT NOT NULL DEFAULT 'diagnostic'")
            if "announced" not in columns:
                self.db.execute("ALTER TABLE mission ADD COLUMN announced INTEGER NOT NULL DEFAULT 0")
                self.db.execute("UPDATE mission SET announced=1 WHERE state IN (\x27completed\x27,\x27failed\x27,\x27interrupted\x27)")
            self.db.execute("CREATE TABLE IF NOT EXISTS control (id INTEGER PRIMARY KEY, stopped INTEGER NOT NULL)")
            self.db.execute("INSERT OR IGNORE INTO control VALUES (1, 0)")
            self.db.execute("""UPDATE mission SET state='interrupted', updated=?, report=?
                               WHERE state IN ('running','cancelling')""",
                            (now(), "Jarvis PC a redémarré pendant le diagnostic."))
        self.worker = threading.Thread(target=self._work, name="jarvis-missions", daemon=True)
        self.worker.start()

    def close(self):
        with self.condition:
            self.closing = True
            self.condition.notify_all()
        self.worker.join()
        with self.condition:
            self.db.close()

    def snapshot(self) -> dict:
        with self.condition:
            jobs = self.db.execute("SELECT id, created, updated, state, step, report, kind FROM mission ORDER BY rowid DESC LIMIT 30")
            return {"stopped": self._is_stopped(), "can_validate": self.validation is not None,
                    "missions": [dict(row) for row in jobs]}

    def notices(self):
        with self.condition:
            rows = self.db.execute("""SELECT id, kind, state FROM mission WHERE announced=0
                AND state IN ('completed','failed','interrupted') ORDER BY rowid LIMIT 20""")
            return {"notices": [dict(row) for row in rows]}

    def acknowledge(self, ids):
        if not isinstance(ids, list) or not 1 <= len(ids) <= 20 or not all(isinstance(item, str) for item in ids):
            raise MissionError("Identifiants de notification invalides.")
        try:
            keys = [str(UUID(item)) for item in ids]
        except ValueError as error:
            raise MissionError("Identifiants de notification invalides.") from error
        with self.condition, self.db:
            self.db.executemany("""UPDATE mission SET announced=1 WHERE id=?
                AND state IN ('completed','failed','interrupted')""", [(key,) for key in keys])
        return {"ok": True}

    def _is_stopped(self):
        return bool(self.db.execute("SELECT stopped FROM control WHERE id=1").fetchone()[0])

    def change(self, data: dict) -> dict:
        op = data.get("operation")
        allowed = {"start": {"operation", "id"}, "validate": {"operation", "id"}, "cancel": {"operation", "id"}, "stop": {"operation"}, "resume": {"operation"}}
        if not isinstance(op, str) or op not in allowed or set(data) != allowed[op]:
            raise MissionError("Commande de mission inconnue.")
        key = None
        if op in ("start", "validate", "cancel"):
            try:
                key = str(UUID(data["id"]))
            except (TypeError, ValueError, AttributeError) as error:
                raise MissionError("Identifiant de mission invalide.") from error
        with self.condition:
            with self.db:
                if op in ("start", "validate"):
                    kind = "validation" if op == "validate" else "diagnostic"
                    if op == "validate" and self.validation is None:
                        raise MissionError("La suite de tests n’est pas autorisée sur ce PC.")
                    if not self.db.execute("SELECT 1 FROM mission WHERE id=?", (key,)).fetchone():
                        if self._is_stopped():
                            raise MissionError("L’arrêt des missions est actif.")
                        if self.db.execute("SELECT COUNT(*) FROM mission WHERE state IN ('queued','running','cancelling')").fetchone()[0] >= 3:
                            raise MissionError("La file contient déjà trois missions.")
                        stamp = now()
                        self.db.execute("INSERT INTO mission (id, created, updated, state, kind) VALUES (?,?,?,'queued',?)", (key, stamp, stamp, kind))
                elif op == "cancel":
                    self._cancel("id=?", (key,))
                elif op == "stop":
                    self.db.execute("UPDATE control SET stopped=1 WHERE id=1")
                    self._cancel("1=1", ())
                else:
                    self.db.execute("UPDATE control SET stopped=0 WHERE id=1")
                self.db.execute("""DELETE FROM mission WHERE state IN ('completed','failed','cancelled','interrupted')
                    AND id NOT IN (SELECT id FROM mission ORDER BY rowid DESC LIMIT 100)""")
            self.condition.notify_all()
            return self.snapshot()

    def _cancel(self, condition, parameters):
        self.db.execute(f"""UPDATE mission SET updated=?, state=CASE state WHEN 'queued' THEN 'cancelled' ELSE 'cancelling' END
                           WHERE state IN ('queued','running') AND ({condition})""", (now(), *parameters))

    def _stopping(self, key):
        with self.condition:
            state = self.db.execute("SELECT state FROM mission WHERE id=?", (key,)).fetchone()[0]
            return self.closing or state == "cancelling"

    def _git(self, key, *args):
        if self._stopping(key):
            raise InterruptedError
        command = [self.git, "--no-optional-locks", "-c", "core.fsmonitor=false",
                   "-c", "core.untrackedCache=false", *args]
        environment = {key: value for key, value in os.environ.items() if not key.upper().startswith('GIT_')}
        with subprocess.Popen(command, cwd=self.repository, env=environment, stdin=subprocess.DEVNULL,
                              stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as process:
            deadline = time.monotonic() + 10
            try:
                while True:
                    if self._stopping(key):
                        raise InterruptedError
                    if time.monotonic() >= deadline:
                        raise TimeoutError
                    try:
                        output, _ = process.communicate(timeout=0.2)
                    except subprocess.TimeoutExpired:
                        continue
                    if process.returncode:
                        raise RuntimeError("Git a refusé le diagnostic.")
                    return output.decode("utf-8", errors="replace")
            finally:
                if process.poll() is None:
                    process.kill()
                    process.communicate()

    def _progress(self, key, step):
        with self.condition, self.db:
            self.db.execute("UPDATE mission SET step=?, updated=? WHERE id=? AND state='running'", (step, now(), key))

    def _diagnose(self, key):
        root = Path(self._git(key, "rev-parse", "--show-toplevel").strip()).resolve()
        if root != self.repository:
            raise RuntimeError("Le dossier autorisé doit être la racine du dépôt.")
        self._progress(key, 1)
        commit = self._git(key, "rev-parse", "--short", "HEAD").strip()
        self._progress(key, 2)
        changes = self._git(key, "status", "--porcelain=v1", "--untracked-files=normal", "--ignore-submodules=all")
        report = f"Commit {commit}. Entrées modifiées ou non suivies : {len(changes.splitlines())}."
        return report + self._check_python(key)

    def _check_python(self, key):
        working = self._git(key, "ls-files", "-m", "-o", "--exclude-standard", "-z")
        staged = self._git(key, "diff", "--cached", "--name-only", "--diff-filter=AM", "-z")
        candidates = sorted({name for name in (working + staged).split("\0") if name.endswith(".py")})
        checked, findings = 0, []
        for name in candidates[:30]:
            if self._stopping(key):
                raise InterruptedError
            path = (self.repository / name).resolve()
            if not path.is_relative_to(self.repository):
                continue
            try:
                with path.open("rb") as source:
                    data = source.read(256 * 1024 + 1)
                if len(data) > 256 * 1024:
                    continue
                checked += 1
                ast.parse(data, filename=name)
            except (SyntaxError, ValueError, RecursionError) as error:
                if len(findings) < 3:
                    label = "".join(c for c in name if c.isprintable())[:100]
                    findings.append(f"{label}, ligne {getattr(error, 'lineno', None) or 1}")
            except OSError:
                continue
        if findings:
            return f" J’ai relevé des erreurs de syntaxe Python dans {', '.join(findings)}."
        if checked:
            return f" La syntaxe des {checked} fichiers Python vérifiés est correcte."
        return " Aucun fichier Python modifié n’a pu être analysé."

    def _validate(self, key):
        root = Path(self._git(key, "rev-parse", "--show-toplevel").strip()).resolve()
        if root != self.repository or self.validation is None or self.validation.resolve().parent != root / "tests":
            return "failed", "Je ne trouve pas la suite autorisée de JarvisXR."
        commit = self._git(key, "rev-parse", "--short", "HEAD").strip()
        self._progress(key, 1)
        if self._stopping(key):
            raise InterruptedError
        self.logs.mkdir(exist_ok=True)
        log = self.logs / f"{key}.log"
        command = [sys.executable, "-X", "utf8", "-u", str(self.validation)]
        with log.open("wb") as stream, subprocess.Popen(
            command, cwd=root, stdin=subprocess.DEVNULL, stdout=stream, stderr=subprocess.STDOUT,
            start_new_session=os.name != "nt",
        ) as process:
            self._progress(key, 2)
            deadline = time.monotonic() + 180
            while process.poll() is None:
                if self._stopping(key) or time.monotonic() >= deadline:
                    if os.name == "nt":
                        taskkill = Path(os.environ.get("SystemRoot", "C:/Windows")) / "System32" / "taskkill.exe"
                        try:
                            subprocess.run([str(taskkill), "/PID", str(process.pid), "/T", "/F"],
                                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5, check=False)
                        except (OSError, subprocess.SubprocessError):
                            pass
                    else:
                        try:
                            os.killpg(process.pid, signal.SIGKILL)
                        except ProcessLookupError:
                            pass
                    if process.poll() is None:
                        process.kill()
                    if self._stopping(key):
                        raise InterruptedError
                    raise TimeoutError
                time.sleep(0.15)
        children = 0
        failures = []
        with log.open(encoding="utf-8", errors="replace") as stream:
            for line in stream:
                summary = re.search(r"=+\s+(\d+) passed\b", line)
                if summary:
                    children += int(summary[1])
                failure = re.match(r"FAILED ([\w./\\-]+(?:::[\w.-]+)*)", line)
                if failure and len(failures) < 3:
                    failures.append(failure[1])
        prefix = f"Validation JarvisXR sur le PC, commit {commit}. "
        if process.returncode == 0:
            return "completed", prefix + f"{children} tests Python réussis et contrôles du dépôt terminés."
        detail = f" Échecs : {', '.join(failures)}." if failures else ""
        return "failed", prefix + f"La suite s’est arrêtée avec le code {process.returncode}.{detail} Journal disponible sur le PC."

    def _work(self):
        while True:
            with self.condition:
                if self.closing:
                    return
                row = self.db.execute("SELECT id, kind FROM mission WHERE state='queued' ORDER BY rowid LIMIT 1").fetchone()
                if not row or self._is_stopped():
                    self.condition.wait()
                    continue
                key = row["id"]
                with self.db:
                    self.db.execute("UPDATE mission SET state='running', updated=? WHERE id=?", (now(), key))
            try:
                if row["kind"] == "validation":
                    state, report = self._validate(key)
                else:
                    state, report = "completed", self._diagnose(key)
            except InterruptedError:
                state, report = "interrupted", "La mission a été interrompue."
            except (OSError, RuntimeError, subprocess.SubprocessError) as error:
                state, report = "failed", ("La mission a dépassé le délai." if isinstance(error, TimeoutError)
                                            else "Le PC n’a pas pu terminer la mission. Vérifiez le dépôt et les outils locaux.")
            with self.condition, self.db:
                current = self.db.execute("SELECT state FROM mission WHERE id=?", (key,)).fetchone()[0]
                if current == "cancelling":
                    state, report = "cancelled", "Mission arrêtée."
                self.db.execute("""UPDATE mission SET state=?, report=?, updated=?,
                    step=CASE WHEN ?='completed' THEN 3 ELSE step END WHERE id=?""", (state, report, now(), state, key))
