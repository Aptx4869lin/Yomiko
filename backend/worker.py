"""Loads Kokoro-82M and reads text aloud. Started on demand by supervisor.py.

Exits as soon as stdin closes. The JSON-lines protocol is described in supervisor.py.
Run `worker.py --check` to test an installation without playing any sound.
"""
import ctypes
import json
import os
import queue
import re
import sys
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
    """Split into pieces with their language, each read in one go so that sentences flow naturally.

    Sound starts once the first piece is ready, so that one is short. Each later piece is at most
    twice as long as the one before, so it is ready before that one has been read.
    """
    text = re.sub(r"https?://\S+", " ", text)
    text = re.sub(r"[ \t\u00a0]+", " ", text.replace("\r", "\n"))
    # Join lines that were hard-wrapped mid-sentence, as in text copied from PDFs.
    text = re.sub(r"(?<=[A-Za-z,;])\n(?=[a-z])", " ", text)
    sentences = [s.strip() for s in re.split(r"(?<=[。！？!?；;…])|(?<=\.)\s+|\n+|" + SLASH, text)]
    sentences = [s for s in sentences if re.search(r"\w", s)]
    out, limit = [], 0
    for s, lang in zip(sentences, detect_languages(sentences)):
        if out and out[-1][1] == lang:
            joined = join(out[-1][0], s)
            if len(joined) <= limit:
                out[-1] = (joined, lang)
                continue
        while s:
            # The model takes about 500 phonemes at a time.
            first, longest = (40, 110) if (HAN.search(s) or KANA.search(s)) else (120, 350)
            limit = min(max(first, 2 * len(out[-1][0])), longest) if out else first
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


def join(a, b):
    """Join two sentences. A line without punctuation, such as a title, gets a full stop."""
    if a[-1].isalnum():
        a += "." if a[-1].isascii() else "。"
    return a + (" " if a[-1].isascii() else "") + b


def trim(audio, pause):
    """Replace the silence that the model puts around a piece, over a second in Chinese, with a set pause."""
    import numpy as np
    step = RATE // 100
    frames = audio[:len(audio) // step * step].reshape(-1, step)
    level = np.sqrt((frames ** 2).mean(axis=1))
    loud = np.flatnonzero(level > 0.01 * level.max(initial=0))
    if len(loud):
        audio = audio[max(loud[0] - 3, 0) * step:(loud[-1] + 6) * step]
    return np.concatenate([audio, np.zeros(int(pause * RATE), audio.dtype)]).astype(np.float32)


class Cancelled(Exception):
    pass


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
        # Lets a new text or a stop interrupt the model, which can take seconds for a long piece.
        self.cancelled = lambda: False
        for m in model.modules():
            m.register_forward_pre_hook(self._check)

    def _check(self, *_):
        if self.cancelled():
            raise Cancelled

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
        while ps := ps.strip():
            cut = len(ps) if len(ps) <= 500 else ps.rfind(" ", 250, 500) + 1 or 500
            chunk, ps = ps[:cut].strip(), ps[cut:]
            if chunk:
                yield p.infer(self.model, chunk, pack.to(self.model.device), float(cfg["speed"])).audio.cpu().numpy()


class AudioFormat(ctypes.Structure):
    _fields_ = [("rate", ctypes.c_double)] + [(n, ctypes.c_uint32) for n in (
        "format", "flags", "packet_bytes", "packet_frames", "frame_bytes", "channels", "bits", "reserved")]


class AudioBuffer(ctypes.Structure):
    _fields_ = [("capacity", ctypes.c_uint32), ("data", ctypes.c_void_p), ("size", ctypes.c_uint32)]


class Player:
    """Plays pieces back to back through one macOS audio queue. Starting a player for each would add gaps."""
    CALLBACK = ctypes.CFUNCTYPE(None, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p)
    AHEAD = 3  # pieces waiting or playing before write() blocks

    def __init__(self):
        self.lib = ctypes.CDLL("/System/Library/Frameworks/AudioToolbox.framework/AudioToolbox")
        self.changed = threading.Condition()
        self.waiting, self.started, self.closed = 0, False, False
        self.callback = self.CALLBACK(self._played)  # must stay referenced while the queue exists
        self.queue = ctypes.c_void_p()
        # Packed 32-bit float, mono.
        fmt = AudioFormat(RATE, int.from_bytes(b"lpcm", "big"), 1 | 8, 4, 1, 4, 1, 32, 0)
        self._call("AudioQueueNewOutput", ctypes.byref(fmt), self.callback, None, None, None,
                   ctypes.c_uint32(0), ctypes.byref(self.queue))

    def _call(self, name, *args):
        status = getattr(self.lib, name)(*args)
        if status:
            raise OSError(f"{name} failed ({status})")

    def _played(self, _, audio_queue, buffer):
        self.lib.AudioQueueFreeBuffer(ctypes.c_void_p(audio_queue), ctypes.c_void_p(buffer))
        with self.changed:
            self.waiting -= 1
            self.changed.notify_all()

    def write(self, audio):
        """Queue float32 samples. Blocks while enough is queued already."""
        data = audio.tobytes()
        self._wait(self.AHEAD - 1)
        with self.changed:
            if self.closed or not data:
                return
            buffer = ctypes.POINTER(AudioBuffer)()
            self._call("AudioQueueAllocateBuffer", self.queue, ctypes.c_uint32(len(data)), ctypes.byref(buffer))
            ctypes.memmove(buffer.contents.data, data, len(data))
            buffer.contents.size = len(data)
            self._call("AudioQueueEnqueueBuffer", self.queue, buffer, ctypes.c_uint32(0), None)
            self.waiting += 1
            if not self.started:
                self._call("AudioQueueStart", self.queue, None)
                self.started = True

    def _wait(self, most):
        with self.changed:
            self.changed.wait_for(lambda: self.closed or self.waiting <= most)

    def drain(self):
        """Wait until everything has been played."""
        self._wait(0)

    def close(self):
        """Stop at once."""
        with self.changed:
            if self.closed:
                return
            self.closed = True
            self.changed.notify_all()
        # Outside the lock, because this waits for a running callback.
        self.lib.AudioQueueDispose(self.queue, ctypes.c_ubyte(1))


class Speaker:
    def __init__(self, engine, player=Player):
        self.engine, self.new_player = engine, player
        self.lock = threading.Lock()
        self.wake = threading.Condition(self.lock)
        self.gen, self.job, self.current, self.player = 0, None, None, None
        threading.Thread(target=self.run, daemon=True).start()

    def _cancel(self):
        self.gen += 1
        self.job = self.current = None
        if self.player:
            self.player.close()
            self.player = None

    def speak(self, text, restart=False):
        """Read text. The same text again stops it, or starts it over with restart."""
        with self.lock:
            same = self.current == text and not restart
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
            try:
                self.read(gen, text)
            except Cancelled:
                pass
            except Exception as e:
                emit(error=f"{type(e).__name__}: {e}")
            with self.lock:
                if gen == self.gen:
                    self._cancel()
                    emit(state="idle")

    def read(self, gen, text):
        """Make each piece while the ones before it play."""
        self.engine.cancelled = lambda: gen != self.gen
        cfg, player = settings(), None
        try:
            for s, lang in split_with_language(text):
                pause = 0.15 if s[-1] in "，、：,:" or s[-1].isalnum() else 0.35
                for audio in self.engine.synth(s, lang, cfg):
                    with self.lock:
                        if gen != self.gen:
                            return
                        if not player:
                            player = self.player = self.new_player()
                    player.write(trim(audio, pause))
        finally:
            if player:
                player.drain()  # also after an error, so that what was made is heard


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
            speaker.speak(text, bool(msg.get("restart")))


if __name__ == "__main__":
    check() if "--check" in sys.argv else main()
