import json
import os
import subprocess
import sys
import textwrap
import time
import unittest
from pathlib import Path

BACKEND = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(BACKEND))

import supervisor
from worker import split_text, split_with_language


class SplitText(unittest.TestCase):
    def test_sentences(self):
        self.assertEqual(split_text("你好。Hello there. 再见！"), ["你好。", "Hello there.", "再见！"])

    def test_joins_hard_wrapped_lines(self):
        self.assertEqual(split_text("one line that\ncontinues here"), ["one line that continues here"])

    def test_skips_urls_and_bare_punctuation(self):
        self.assertEqual(split_text("https://example.com/a?b=c\n---\n。。。"), [])

    def test_long_text_is_split_without_losing_characters(self):
        text = "字" * 500
        parts = split_text(text)
        self.assertEqual("".join(parts), text)
        self.assertLessEqual(len(parts[0]), 30)
        self.assertLessEqual(max(map(len, parts)), 90)

    def test_language_of_each_sentence(self):
        cases = json.loads((BACKEND.parent / "Tests/language_cases.json").read_text("utf-8"))
        for case in cases:
            found = []
            for _, lang in split_with_language(case["text"]):
                found.append(lang)
            sentences = "".join(l for l, same in zip(found, [False] + [a == b for a, b in zip(found, found[1:])]) if not same)
            expected = "".join(l for i, l in enumerate(case["languages"]) if i == 0 or l != case["languages"][i - 1])
            self.assertEqual(sentences, expected, case["text"])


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
