"""Keeps the speech worker running only while it is needed.

Starts worker.py on demand and stops it after a period of inactivity, which returns its memory
to the system. Uses only the standard library, so it stays small. Exits when stdin closes.

stdin,  one JSON object per line: {"text": "..."} reads it aloud, or stops if that same text is
        already being read; {"stop": true} stops.
stdout, one JSON object per line: {"state": "ready" | "speaking" | "idle"} or {"error": "..."}
"""
import json
import os
import subprocess
import sys
import threading
import time
from pathlib import Path

HOME = Path(os.environ.get("YOMIKO_HOME") or Path.home() / "Library/Application Support/Yomiko")
WORKER = [sys.executable, str(Path(__file__).resolve().parent / "worker.py")]


def emit(msg):
    try:
        sys.stdout.write(json.dumps(msg, ensure_ascii=False) + "\n")
        sys.stdout.flush()
    except (BrokenPipeError, ValueError):
        pass


def idle_minutes():
    """Minutes of inactivity before the model is unloaded. 0 keeps it loaded."""
    try:
        v = os.environ.get("KOKORO_IDLE_MINUTES")
        if v is None:
            v = json.loads((HOME / "settings.json").read_text("utf-8")).get("idleMinutes", 10)
        return float(v)
    except (OSError, ValueError, TypeError):
        return 10.0


class Keeper:
    def __init__(self, command=WORKER):
        self.command = command
        self.lock = threading.RLock()
        self.proc = None
        self.ready = self.speaking = self.failed = False
        self.pending = None  # latest text received while loading, read once ready
        self.last_used = time.time()

    def start(self):
        self.ready = self.speaking = self.failed = False
        self.last_used = time.time()
        # MallocLargeCache=0 makes macOS return large freed blocks right away.
        self.proc = subprocess.Popen(self.command, stdin=subprocess.PIPE,
                                     stdout=subprocess.PIPE, env={**os.environ, "MallocLargeCache": "0"})
        threading.Thread(target=self.listen, args=(self.proc,), daemon=True).start()

    def send(self, msg):
        try:
            self.proc.stdin.write(json.dumps(msg).encode() + b"\n")
            self.proc.stdin.flush()
        except (OSError, ValueError):
            pass  # the worker has exited; listen() handles it

    def listen(self, proc):
        for line in proc.stdout:
            try:
                msg = json.loads(line)
            except ValueError:
                continue
            with self.lock:
                if proc is not self.proc:
                    return
                self.last_used = time.time()
                if "error" in msg:
                    self.failed = True
                state = msg.get("state")
                if state == "ready":
                    self.ready = True
                    if self.pending is not None:
                        text, self.pending = self.pending, None
                        self.speaking = True
                        self.send({"text": text})
                        continue
                elif state:
                    self.speaking = state == "speaking"
                emit(msg)
        proc.wait()
        with self.lock:
            if proc is self.proc:  # not stopped by release()
                self.proc = self.pending = None
                self.ready = self.speaking = False
                if not self.failed:
                    emit({"error": "worker_exited"})

    def handle(self, msg):
        with self.lock:
            text = str(msg.get("text") or "").strip()
            if msg.get("stop"):
                self.pending = None
                if self.ready:
                    self.send({"stop": True})
                elif self.proc:
                    emit({"state": "idle"})
            elif text:
                self.last_used = time.time()
                if self.proc is None:
                    subprocess.Popen(["/usr/bin/afplay", "/System/Library/Sounds/Tink.aiff"],
                                     stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL)  # audible hint: loading again
                    self.start()
                if self.ready:
                    self.send({"text": text, "restart": bool(msg.get("restart"))})
                else:
                    self.pending = text
                    emit({"state": "speaking"})

    def release(self):
        with self.lock:
            proc, self.proc = self.proc, None
            self.ready = self.speaking = False
        if proc:
            try:
                proc.stdin.close()
            except OSError:
                pass
            try:
                proc.wait(1.2)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()

    def watch(self):
        while True:
            time.sleep(2)
            limit = idle_minutes() * 60
            with self.lock:
                if limit > 0 and self.ready and not self.speaking and time.time() - self.last_used > limit:
                    self.release()


def main():
    keeper = Keeper()
    with keeper.lock:
        keeper.start()
    threading.Thread(target=keeper.watch, daemon=True).start()
    for line in sys.stdin.buffer:
        try:
            keeper.handle(json.loads(line))
        except ValueError:
            pass
    keeper.release()
    os._exit(0)


if __name__ == "__main__":
    main()
