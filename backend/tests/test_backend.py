import json
import os
import subprocess
import sys
import textwrap
import threading
import time
import unittest
from pathlib import Path

BACKEND = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(BACKEND))

import supervisor
import worker
from worker import split_text, split_with_language

try:
    import numpy as np
except ImportError:  # only the installed app needs it
    np = None


class SplitText(unittest.TestCase):
    def test_sentences(self):
        self.assertEqual(split_text("你好。Hello there. 再见！"), ["你好。Hello there. 再见！"])
        self.assertEqual(split_text("今天天气很好。This is an English sentence. 我们走吧！"),
                         ["今天天气很好。", "This is an English sentence.", "我们走吧！"])

    def test_sentences_are_read_together(self):
        text = "今天的天气很好。我们决定去公园散步。" * 20
        parts = split_text(text)
        self.assertEqual("".join(parts), text)
        self.assertTrue(all(p.endswith("。") for p in parts))
        self.assertGreater(len(parts[2]), 80)
        for a, b in zip(parts, parts[1:]):
            self.assertLessEqual(len(b), max(40, 2 * len(a)))

    def test_lines_without_punctuation_get_a_full_stop(self):
        self.assertEqual(split_text("今天的标题\n这是正文。"), ["今天的标题。这是正文。"])
        self.assertEqual(split_text("The title of it\nThis is the text."), ["The title of it. This is the text."])

    def test_joins_hard_wrapped_lines(self):
        self.assertEqual(split_text("one line that\ncontinues here"), ["one line that continues here"])

    def test_skips_urls_and_bare_punctuation(self):
        self.assertEqual(split_text("https://example.com/a?b=c\n---\n。。。"), [])

    def test_long_text_is_split_without_losing_characters(self):
        text = "字" * 500
        parts = split_text(text)
        self.assertEqual("".join(parts), text)
        self.assertLessEqual(len(parts[0]), 40)
        self.assertLessEqual(max(map(len, parts)), 110)

    def test_language_of_each_sentence(self):
        cases = json.loads((BACKEND.parent / "Tests/language_cases.json").read_text("utf-8"))
        for case in cases:
            found = []
            for _, lang in split_with_language(case["text"]):
                found.append(lang)
            sentences = "".join(l for l, same in zip(found, [False] + [a == b for a, b in zip(found, found[1:])]) if not same)
            expected = "".join(l for i, l in enumerate(case["languages"]) if i == 0 or l != case["languages"][i - 1])
            self.assertEqual(sentences, expected, case["text"])


@unittest.skipUnless(np, "needs numpy")
class Trim(unittest.TestCase):
    def test_silence_around_speech_becomes_the_set_pause(self):
        quiet, speech = np.zeros(worker.RATE, "float32"), np.full(worker.RATE, 0.5, "float32")
        audio = worker.trim(np.concatenate([quiet, speech, quiet]), 0.35)
        self.assertAlmostEqual(len(audio) / worker.RATE, 1.35, delta=0.1)
        self.assertEqual(audio.sum(), speech.sum())

    def test_silent_audio(self):
        self.assertEqual(len(worker.trim(np.zeros(2400, "float32"), 0)), 2400)


class FakeEngine:
    def synth(self, s, lang, cfg):
        yield s


class FakePlayer:
    played = []

    def __init__(self):
        self.closed = threading.Event()

    def write(self, audio):
        self.played.append(audio)

    def drain(self):
        self.closed.wait(0 if self.played[-1] != "wait" else 5)

    def close(self):
        self.closed.set()


class Reading(unittest.TestCase):
    def setUp(self):
        self.events = []
        for name, value in (("emit", lambda **m: self.events.append(m)), ("trim", lambda audio, pause: audio)):
            self.addCleanup(setattr, worker, name, getattr(worker, name))
            setattr(worker, name, value)
        FakePlayer.played = []
        self.speaker = worker.Speaker(FakeEngine(), FakePlayer)

    def wait(self, condition):
        end = time.time() + 5
        while not condition():
            self.assertLess(time.time(), end, self.events)
            time.sleep(0.01)

    def test_reads_everything_then_idles(self):
        self.speaker.speak("今天天气很好。This is an English sentence.")
        self.wait(lambda: {"state": "idle"} in self.events)
        self.assertEqual(FakePlayer.played, ["今天天气很好。", "This is an English sentence."])
        self.assertEqual(self.events, [{"state": "speaking"}, {"state": "idle"}])

    def test_same_text_again_stops_and_new_text_replaces(self):
        self.speaker.speak("wait")
        self.wait(lambda: FakePlayer.played)
        self.speaker.speak("wait")
        self.assertEqual(self.events[-1], {"state": "idle"})
        self.speaker.speak("wait")
        self.wait(lambda: len(FakePlayer.played) == 2)
        self.speaker.speak("next")
        self.wait(lambda: FakePlayer.played[-1] == "next" and self.events[-1] == {"state": "idle"})
        self.assertFalse(any("error" in e for e in self.events))

    def test_restart_reads_the_same_text_from_the_beginning(self):
        self.speaker.speak("wait")
        self.wait(lambda: FakePlayer.played)
        self.speaker.speak("wait", restart=True)
        self.wait(lambda: len(FakePlayer.played) == 2)
        self.assertEqual(self.events[-1], {"state": "speaking"})


FAKE_WORKER = textwrap.dedent("""
    import json, sys, time
    def emit(m): print(json.dumps(m), flush=True)
    time.sleep(0.3)
    emit({"state": "ready"})
    for line in sys.stdin:
        m = json.loads(line)
        if m.get("text") == "crash": sys.exit(1)
        if "text" in m: emit({"state": "speaking", "echo": m["text"]})
        emit({"state": "idle"})
""")


class Keeper(unittest.TestCase):
    def setUp(self):
        self.events = []
        self.addCleanup(setattr, supervisor, "emit", supervisor.emit)
        supervisor.emit = self.events.append
        real = subprocess.Popen

        def quiet(args, **kwargs):  # no hint sound during tests
            return real(["/usr/bin/true"] if "afplay" in args[0] else args, **kwargs)
        self.addCleanup(setattr, supervisor.subprocess, "Popen", real)
        supervisor.subprocess.Popen = quiet
        self.keeper = supervisor.Keeper([sys.executable, "-c", FAKE_WORKER])
        self.addCleanup(self.keeper.release)

    def wait(self, condition):
        end = time.time() + 5
        while not condition():
            self.assertLess(time.time(), end, self.events)
            time.sleep(0.01)

    def echoes(self):
        return [e["echo"] for e in self.events if "echo" in e]

    def test_text_sent_while_loading_is_read_once_and_latest_wins(self):
        for text in ("first", "second", "second"):
            self.keeper.handle({"text": text})
        self.wait(self.echoes)
        time.sleep(0.1)
        self.assertEqual(self.echoes(), ["second"])

    def test_stop_while_loading_cancels(self):
        self.keeper.handle({"text": "hello"})
        self.keeper.handle({"stop": True})
        self.wait(lambda: self.keeper.ready)
        self.assertEqual(self.echoes(), [])

    def test_released_worker_starts_again_on_demand(self):
        self.keeper.start()
        self.wait(lambda: self.keeper.ready)
        self.keeper.release()
        self.assertIsNone(self.keeper.proc)
        self.keeper.handle({"text": "again"})
        self.wait(self.echoes)
        self.assertFalse(any("error" in e for e in self.events))

    def test_crash_is_reported_and_recovered(self):
        self.keeper.handle({"text": "crash"})
        self.wait(lambda: any("error" in e for e in self.events))
        self.keeper.handle({"text": "back"})
        self.wait(self.echoes)

    def test_process_exits_when_stdin_closes(self):
        env = {**os.environ, "YOMIKO_HOME": "/nonexistent"}
        p = subprocess.Popen([sys.executable, str(BACKEND / "supervisor.py")], stdin=subprocess.PIPE,
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env)
        p.stdin.close()
        self.assertEqual(p.wait(5), 0)


if __name__ == "__main__":
    unittest.main()
