import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
import stack_agents  # noqa: E402
from stack_agents import Agents, Pins, chat  # noqa: E402


def _user(uuid, text, ts, **extra):
    return {"type": "user", "uuid": uuid, "timestamp": ts, "message": {"role": "user", "content": text}, **extra}


def _assistant(uuid, ts, text="", tools=()):
    content = ([{"type": "text", "text": text}] if text else []) + [
        {"type": "tool_use", "name": n, "input": inp} for n, inp in tools]
    return {"type": "assistant", "uuid": uuid, "timestamp": ts, "message": {"role": "assistant", "content": content}}


class ChatTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.path = Path(self.tmp.name) / "t.jsonl"
        rows = [
            _user("u0", "<command-name>/clear</command-name>", "2026-12-09T10:00:00Z"),
            _user("u1", "Fix the login bug please", "2026-12-09T10:00:01Z"),
            _assistant("a1", "2026-12-09T10:00:02Z", "On it.",
                       [("Edit", {"file_path": "/x/app.py"}), ("Read", {"file_path": "/x/read_only.py"})]),
            _assistant("a2", "2026-12-09T10:00:03Z", "", [("Write", {"file_path": "/x/new.py"}),
                                                          ("NotebookEdit", {"notebook_path": "/x/nb.ipynb"}),
                                                          ("Edit", {"file_path": "/y/app.py"})]),
            _user("u2", "This session is being continued from a previous conversation. Summary: login fixed.",
                  "2026-12-09T10:00:04Z", isCompactSummary=True),
            _user("u3", "Now add tests", "2026-12-09T10:00:05Z"),
        ]
        self.path.write_text("\n".join(json.dumps(r) for r in rows) + "\n")

    def tearDown(self):
        self.tmp.cleanup()

    def test_extras(self):
        out = chat(str(self.path))
        self.assertEqual(out["first_ask"], "Fix the login bug please")
        # /x/app.py and /y/app.py are different files that share a name: both are listed
        self.assertEqual(out["changed"], ["app.py", "nb.ipynb", "new.py", "app.py"])
        self.assertEqual(out["changed_paths"][0], "/y/app.py")
        self.assertTrue(out["compact_summary"].startswith("This session is being continued"))
        self.assertEqual(out["size"], self.path.stat().st_size)
        self.assertEqual([m["key"] for m in out["messages"]], ["u1", "a1", "u3"])

    def test_first_ask_from_head_when_tail_is_short(self):
        out = chat(str(self.path), tail_bytes=200)
        self.assertEqual(out["first_ask"], "Fix the login bug please")

    def test_key_fallback_and_missing_file(self):
        row = _user(None, "hi", "2026-12-09T10:00:00Z")
        row.pop("uuid")
        self.path.write_text(json.dumps(row) + "\n")
        m = chat(str(self.path))["messages"][0]
        self.assertEqual(m["key"], f"{m['time']}-you")
        self.assertEqual(chat(str(self.path) + ".nope")["compact_summary"], None)


class PinsTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.pins = Pins(Path(self.tmp.name) / "pins.json")

    def tearDown(self):
        self.tmp.cleanup()

    def test_add_list_remove(self):
        self.assertEqual(self.pins.list("s1"), [])
        self.pins.add("s1", "k1", "you", "x" * 1000, 5.0)
        out = self.pins.add("s1", "k1", "you", "again", 6.0)            # duplicate key ignored
        self.assertEqual(len(out), 1)
        self.assertEqual(len(out[0]["text"]), 600)
        self.pins.add("s1", "k2", "claude", "two", 7.0)
        self.assertEqual([p["key"] for p in self.pins.list("s1")], ["k1", "k2"])
        self.assertEqual([p["key"] for p in self.pins.remove("s1", "k1")], ["k2"])
        self.assertEqual(self.pins.remove("s1", "k2"), [])
        self.assertEqual(self.pins.list("s1"), [])


class StackReplyGuardTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.ag = Agents(Path(self.tmp.name) / "agents.json", now=lambda: 1000.0)

    def tearDown(self):
        self.tmp.cleanup()

    def ev(self, name):
        return self.ag.record({"session_id": "s", "hook_event_name": name, "cwd": "/tmp"})["status"]

    def test_reply_run_keeps_status(self):
        self.ev("UserPromptSubmit")
        self.assertEqual(self.ev("Stop"), "waiting")
        with mock.patch.dict(os.environ, {"STACK_REPLY": "1"}):
            self.assertEqual(self.ev("SessionStart"), "waiting")
            self.assertEqual(self.ev("UserPromptSubmit"), "working")
            self.assertEqual(self.ev("Stop"), "waiting")
            self.assertEqual(self.ev("SessionEnd"), "waiting")
        os.environ.pop("STACK_REPLY", None)
        self.assertEqual(self.ev("SessionEnd"), "ended")


class OutboxTest(unittest.TestCase):
    """A message written in Stack waits for the session's Stop hook, and is handed over exactly once."""

    def test_put_take_drop(self):
        import tempfile
        from pathlib import Path
        import stack_agents as sa
        box = sa.Outbox(Path(tempfile.mkdtemp()) / "outbox.json")
        self.assertIsNone(box.take("s1"))
        box.put("s1", "hello", 1.0)
        self.assertEqual(box.all()["s1"]["message"], "hello")
        self.assertEqual(box.take("s1"), "hello")
        self.assertIsNone(box.take("s1"))
        box.put("s2", "x", 2.0)
        box.drop("s2")
        self.assertEqual(box.all(), {})


class PruneTest(unittest.TestCase):
    """Saved chat images and pasted attachments go after 30 days unused; recent ones stay."""

    def test_prune(self):
        import os, tempfile, time
        from pathlib import Path
        import stack_agents as sa
        d = Path(tempfile.mkdtemp())
        old, new = d / "old.png", d / "new.png"
        old.write_bytes(b"x"); new.write_bytes(b"y")
        os.utime(old, (time.time() - 40 * 86400,) * 2)
        saved = (sa.IMAGE_DIR, sa.ATTACH_DIR, sa._last_prune[0])
        sa.IMAGE_DIR, sa.ATTACH_DIR, sa._last_prune[0] = d, d / "none", 0.0
        try:
            self.assertEqual(sa.prune_files(), 1)
            self.assertFalse(old.exists()); self.assertTrue(new.exists())
            self.assertEqual(sa.prune_files(), 0)          # once a day
        finally:
            sa.IMAGE_DIR, sa.ATTACH_DIR, sa._last_prune[0] = saved


class ForkTreeTests(unittest.TestCase):
    """A fork's transcript starts with the history it came from (the original's sessionId on each line)."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.d = Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def write(self, name, ids):
        rows = [{"type": "file-history-snapshot"}] + [
            {"type": "user", "sessionId": sid, "uuid": f"{name}{i}", "message": {"content": "hi"}} for i, sid in enumerate(ids)]
        path = self.d / f"{name}.jsonl"
        path.write_text("\n".join(json.dumps(r) for r in rows) + "\n")
        return str(path)

    def test_original_fork_and_fork_of_fork(self):
        orig = self.write("orig", ["A", "A", "A"])
        fork = self.write("fork", ["A", "A", "B", "B"])
        fork2 = self.write("fork2", ["A", "A", "B", "C", "C", "B"])
        self.assertIsNone(stack_agents.fork_parent(orig, "A"))
        self.assertEqual(stack_agents.fork_parent(fork, "B"), "A")
        self.assertEqual(stack_agents.fork_parent(fork2, "C"), "B")
        self.assertIsNone(stack_agents.fork_parent(str(self.d / "missing.jsonl"), "A"))

    def test_long_history_is_bisected(self):
        path = self.write("big", ["A"] * 3000 + ["B"] * 2000 + ["C"] * 500)
        with mock.patch.object(stack_agents.json, "loads", wraps=json.loads) as loads:
            self.assertEqual(stack_agents._fork_scan(path, "C", window=2048), (True, "B"))
            self.assertLess(loads.call_count, 200)           # not every line
        self.assertEqual(stack_agents.fork_parent(path, "B"), "A")
        self.assertEqual(stack_agents._fork_scan(path, "D"), (False, None))   # own lines not written yet

    def test_cached_on_session_and_listed(self):
        fork = self.write("fork", ["A", "B"])
        ag = Agents(self.d / "agents.json", now=lambda: 1000.0)
        with mock.patch.object(stack_agents, "claude_pid", return_value=4242):
            s = ag.record({"session_id": "B", "hook_event_name": "UserPromptSubmit", "cwd": "/tmp",
                           "prompt": "go", "transcript_path": fork})
        self.assertEqual((s["fork_of"], s["pid"]), ("A", 4242))
        with mock.patch.object(stack_agents, "_fork_scan") as scan:
            ag.record({"session_id": "B", "hook_event_name": "Stop", "cwd": "/tmp"})
            self.assertEqual(ag.sessions()[0]["fork_of"], "A")
            scan.assert_not_called()                      # worked out once

    def test_sessions_fill_in_old_records(self):
        fork = self.write("fork", ["A", "B"])
        path = self.d / "agents.json"
        path.write_text(json.dumps({"sessions": {"B": {"id": "B", "status": "idle", "updated": 1000.0, "transcript": fork},
                                                 "X": {"id": "X", "status": "idle", "updated": 999.0}}}))
        ag = Agents(path, now=lambda: 1000.0)
        self.assertEqual({s["id"]: s["fork_of"] for s in ag.sessions()}, {"B": "A", "X": None})
        self.assertEqual(json.loads(path.read_text())["sessions"]["B"]["fork_of"], "A")

    def test_unwritten_transcript_is_asked_again(self):
        ag = Agents(self.d / "agents.json", now=lambda: 1000.0)
        s = ag.record({"session_id": "N", "hook_event_name": "SessionStart", "cwd": "/tmp",
                       "transcript_path": str(self.d / "later.jsonl")})
        self.assertNotIn("fork_of", s)

    def test_claude_pid_skips_a_shell(self):
        with mock.patch.object(stack_agents.subprocess, "run", return_value=mock.Mock(stdout=" 77 /bin/zsh\n")):
            self.assertEqual(stack_agents.claude_pid(), 77)
        with mock.patch.object(stack_agents.subprocess, "run", return_value=mock.Mock(stdout=" 1 /Users/x/claude\n")):
            self.assertEqual(stack_agents.claude_pid(), os.getppid())


class ChatFoldersTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.fs = stack_agents.ChatFolders(Path(self.tmp.name) / "chat_folders.json")

    def tearDown(self):
        self.tmp.cleanup()

    def test_ops(self):
        self.assertEqual(self.fs.list(), {"folders": [], "assign": {}})
        a = self.fs.create(" Thesis ")
        b = self.fs.create("Ideas")
        self.assertEqual(a["name"], "Thesis")
        with self.assertRaises(ValueError): self.fs.create("  ")
        self.fs.rename(a["id"], "Thesis work")
        with self.assertRaises(ValueError): self.fs.rename("nope", "x")
        key = "/Users/x/proj|Fix login"
        self.fs.move(key, a["id"])
        self.fs.move("/Users/x/proj|Other", b["id"])
        with self.assertRaises(ValueError): self.fs.move(key, "nope")
        self.assertEqual(self.fs.list()["assign"], {key: a["id"], "/Users/x/proj|Other": b["id"]})
        out = self.fs.delete(a["id"])
        self.assertEqual(out, {"folders": [{"id": b["id"], "name": "Ideas"}], "assign": {"/Users/x/proj|Other": b["id"]}})
        self.assertEqual(self.fs.move("/Users/x/proj|Other", None)["assign"], {})   # back to automatic
        self.assertEqual(self.fs.list()["folders"], [{"id": b["id"], "name": "Ideas"}])


if __name__ == "__main__":
    unittest.main()
