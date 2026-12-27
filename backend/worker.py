"""Loads Kokoro-82M and reads text aloud. Started on demand by supervisor.py.

Exits as soon as stdin closes. The JSON-lines protocol is described in supervisor.py.
Run `worker.py --check` to test an installation without playing any sound.
"""
import json
import os
import queue
import re
import subprocess
import sys
import tempfile
import threading
import warnings
from pathlib import Path

HOME = Path(os.environ.get("YOMIKO_HOME") or Path.home() / "Library/Application Support/Yomiko")
os.environ.setdefault("HF_HOME", str(HOME / "huggingface"))
os.environ.setdefault("HF_HUB_OFFLINE", "1")
os.environ.setdefault("HF_HUB_DISABLE_TELEMETRY", "1")
os.environ.setdefault("PYTORCH_ENABLE_MPS_FALLBACK", "1")
warnings.filterwarnings("ignore")

REPO = "hexgrad/Kokoro-82M"
RATE = 24000
MAX_TEXT = 100_000

DEFAULTS = {"chineseVoice": "zf_xiaoni", "englishVoice": "af_heart", "japaneseVoice": "jf_alpha", "speed": 1.0}

OUT = sys.stdout
OUT_LOCK = threading.Lock()


def emit(**msg):
    try:
        with OUT_LOCK:
            print(json.dumps(msg, ensure_ascii=False), file=OUT, flush=True)
    except (BrokenPipeError, ValueError):
        pass


KANA = re.compile(r"[\u3040-\u30fa\u30fc-\u30ff]")
HAN = re.compile(r"[\u3400-\u9fff]")
LATIN = re.compile(r"[A-Za-z][A-Za-z0-9'’.\-]*(?:\s+[A-Za-z][A-Za-z0-9'’.\-]*)*")


def settings():
    values = dict(DEFAULTS)
    try:
        values.update(json.loads((HOME / "settings.json").read_text("utf-8")))
    except FileNotFoundError:
        pass
    except (OSError, ValueError) as e:
        print("settings.json is unreadable, using defaults:", e, file=sys.stderr, flush=True)
    return values


# Marks a sentence without kana as Chinese: words and punctuation that Japanese does not use that way.
CHINESE = re.compile(r"[，我你您她它们們这這很也没沒吗嗎呢吧么麼是]")
# "Title / 題名 / Title": parts of a line that may be in different languages.
SLASH = r"(?<=[^\s\d])\s+[/|]\s+(?=[^\s\d])|\s*[｜]\s*"


def japanese_can_write(char):
    try:
        char.encode("cp932")
        return True
    except UnicodeEncodeError:
        return False


def detect_languages(sentences):
    """One of z, j or a for each sentence. Kept in step with CloudText.swift by Tests/language_cases.json."""
    found = []
    for s in sentences:
        kana, han = len(KANA.findall(s)), HAN.findall(s)
        chinese_only = sum(not japanese_can_write(c) for c in han)  # mostly simplified characters
        if kana and kana > 4 * chinese_only:
            found.append("j")
        elif chinese_only or (han and CHINESE.search(s)):
            found.append("z")
        elif han:
            found.append("han")
        elif len(s) >= 40 or len(re.findall(r"[A-Za-z][\w'’-]*", s)) >= 3:
            found.append("a")
        else:
            found.append("short")
    # Kanji-only lines and short fragments follow the text around them.
    out = []
    for i, lang in enumerate(found):
        if lang in ("han", "short"):
            known = ("z", "j") if lang == "han" else ("z", "j", "a")
            near = [x for x in out[::-1] + found[i + 1:] if x in known]
            if near:
                lang = near[0]
            else:
                lang = "z" if lang == "han" or "han" in found else "a"
        out.append(lang)
    return out


def split_text(text):
    return [piece for piece, _ in split_with_language(text)]


def split_with_language(text):
    """Split into short pieces with their language. The first is kept shorter so that sound starts sooner."""
    text = re.sub(r"https?://\S+", " ", text)
    text = re.sub(r"[ \t\u00a0]+", " ", text.replace("\r", "\n"))
    # Join lines that were hard-wrapped mid-sentence, as in text copied from PDFs.
    text = re.sub(r"(?<=[A-Za-z,;])\n(?=[a-z])", " ", text)
    sentences = [s.strip() for s in re.split(r"(?<=[。！？!?；;…])|(?<=\.)\s+|\n+|" + SLASH, text)]
    sentences = [s for s in sentences if re.search(r"\w", s)]
    out = []
    for s, lang in zip(sentences, detect_languages(sentences)):
        while s:
            limit = 90 if (HAN.search(s) or KANA.search(s)) else 260
            if not out:
                limit //= 3
            if len(s) <= limit:
                cut = len(s)
            else:
                marks = [m.end() for m in re.finditer(r"[，、：,:]|\s", s[:limit])]
                strong = [m.end() for m in re.finditer(r"[，、：,:]", s[:limit])]
                good = [m for m in strong if m > limit // 4] or [m for m in marks if m > limit // 4]
                cut = good[-1] if good else limit
            piece, s = s[:cut].strip(), s[cut:].strip()
            if re.search(r"\w", piece):
                out.append((piece, lang))
    return out


class Engine:
    def __init__(self):
        from kokoro import KModel, KPipeline
        import torch
        self.KPipeline = KPipeline
        # The CPU starts 0.2-0.5 s later than the GPU but needs over 1 GB less memory.
        # Set KOKORO_DEVICE=mps to use the GPU.
        dev = os.environ.get("KOKORO_DEVICE") or "cpu"
        load = torch.load
        torch.load = lambda *a, **k: load(*a, **{**k, "mmap": True})  # avoid a full in-memory copy
        try:
            model = KModel(repo_id=REPO).eval()
        finally:
            torch.load = load
        # weight_norm only matters for training; folding it in drops a duplicate set of weights.
        for m in model.modules():
            for name in list(getattr(m, "parametrizations", None) or {}):
                torch.nn.utils.parametrize.remove_parametrizations(m, name)
            if any(type(h).__name__ == "WeightNorm" for h in m._forward_pre_hooks.values()):
                torch.nn.utils.remove_weight_norm(m)
        self.model = model.requires_grad_(False).to(dev)
        self.pipes = {}

    def pipe(self, lang):
        if lang not in self.pipes:
            self.pipes[lang] = self.KPipeline(lang_code=lang, repo_id=REPO, model=self.model)
        return self.pipes[lang]

    def phonemes(self, s, lang):
        if lang != "z":
            return self.pipe(lang).g2p(s)[0] or ""
        # English words inside Chinese get English phonemes but keep the Chinese voice.
        parts, pos = [], 0
        for m in LATIN.finditer(s):
            parts += [("z", s[pos:m.start()]), ("a", m.group())]
            pos = m.end()
        parts.append(("z", s[pos:]))
        return " ".join((self.pipe(l).g2p(t.strip())[0] or "") for l, t in parts if t.strip())

    def synth(self, s, lang, cfg):
        voice = cfg[{"z": "chineseVoice", "a": "englishVoice", "j": "japaneseVoice"}[lang]]
        p = self.pipe(lang)
        pack = p.load_voice(voice)
        ps = self.phonemes(s, lang)
        for i in range(0, len(ps), 500):
            chunk = ps[i:i + 500].strip()
            if chunk:
                yield p.infer(self.model, chunk, pack.to(self.model.device), float(cfg["speed"])).audio.cpu().numpy()


class Speaker:
    def __init__(self, engine, player="/usr/bin/afplay"):
        self.engine, self.player = engine, player
        self.lock = threading.Lock()
        self.wake = threading.Condition(self.lock)
        self.gen, self.job, self.current, self.proc = 0, None, None, None
        self.tmp = tempfile.TemporaryDirectory(prefix="yomiko-")
        threading.Thread(target=self.run, daemon=True).start()

    def _cancel(self):
        self.gen += 1
        self.job = self.current = None
        if self.proc and self.proc.poll() is None:
            self.proc.terminate()

    def speak(self, text):
        with self.lock:
            same = self.current == text
            self._cancel()
            if same:
                return emit(state="idle")
            self.current, self.job = text, (self.gen, text)
            self.wake.notify_all()
            emit(state="speaking")

    def stop(self):
        with self.lock:
            self._cancel()
            emit(state="idle")

    def run(self):
        while True:
            with self.lock:
                while not self.job:
                    self.wake.wait()
                gen, text = self.job
                self.job = None
            q = queue.Queue(maxsize=4)
            t = threading.Thread(target=self.play, args=(gen, q), daemon=True)
            t.start()
            try:
                cfg = settings()
                for s, lang in split_with_language(text):
                    for audio in self.engine.synth(s, lang, cfg):
                        if not self.put(q, gen, audio):
                            break
                    if gen != self.gen:
                        break
            except Exception as e:
                emit(error=f"{type(e).__name__}: {e}")
            self.put(q, gen, None)
            t.join()
            with self.lock:
                if gen == self.gen:
                    self.current = None
                    emit(state="idle")

    def put(self, q, gen, item):
        while gen == self.gen:
            try:
                q.put(item, timeout=0.1)
                return True
            except queue.Full:
                pass
        return False

    def play(self, gen, q):
        import soundfile as sf
        n = 0
        while gen == self.gen:
            try:
                audio = q.get(timeout=0.1)
            except queue.Empty:
                continue
            if audio is None:
                return
            f = Path(self.tmp.name) / f"{gen}-{n}.wav"
            n += 1
            sf.write(f, audio, RATE)
            with self.lock:
                if gen != self.gen:
                    f.unlink()
                    return
                self.proc = proc = subprocess.Popen([self.player, str(f)], stdin=subprocess.DEVNULL)
            proc.wait()
            f.unlink(missing_ok=True)


def protocol_stdout():
    """Keep the real stdout for the protocol and send library output to stderr."""
    global OUT
    OUT = os.fdopen(os.dup(1), "w", encoding="utf-8")
    os.dup2(2, 1)


def check():
    engine, cfg = Engine(), settings()
    for lang, text in (("z", "你好。"), ("a", "Hello."), ("j", "こんにちは。")):
        seconds = sum(len(a) for a in engine.synth(text, lang, cfg)) / RATE
        print(f"{lang}: {seconds:.1f} s of audio")
        assert seconds > 0.2


def main():
    protocol_stdout()
    inbox, box = queue.Queue(), {}

    def read_stdin():
        for line in sys.stdin.buffer:
            try:
                inbox.put(json.loads(line))
            except ValueError:
                pass
        # The parent is gone, even by crashing: stop at once, also while still loading.
        if "speaker" in box:
            with box["speaker"].lock:
                box["speaker"]._cancel()
            box["speaker"].tmp.cleanup()
        os._exit(0)

    threading.Thread(target=read_stdin, daemon=True).start()
    try:
        engine = Engine()
        cfg = settings()
        for s, l in (("你好，朗读已经准备好了。", "z"), ("Ready to read.", "a")):
            for _ in engine.synth(s, l, cfg):
                pass
    except Exception as e:
        emit(error=f"{type(e).__name__}: {e}")
        raise
    speaker = box["speaker"] = Speaker(engine)
    emit(state="ready")
    while True:
        msg = inbox.get()
        if msg.get("stop"):
            speaker.stop()
        elif text := str(msg.get("text", "")).strip()[:MAX_TEXT]:
            speaker.speak(text)


if __name__ == "__main__":
    check() if "--check" in sys.argv else main()
