import importlib.util, os, sys, tempfile, unittest
from pathlib import Path
HERE = Path(__file__).parent
spec = importlib.util.spec_from_file_location("stack_team", HERE / "stack_team.py")
st = importlib.util.module_from_spec(spec); spec.loader.exec_module(st)

class AgentHandoff(unittest.TestCase):
    def setUp(self):
        self.d = tempfile.mkdtemp()
        os.environ.pop("STACK_AS", None)
        self.cfg = {"me": "Kush", "members": ["Kush", "Naman"], "folder": self.d, "git_sync": False}
        self.kush = st.Team(dict(self.cfg))
        self.started = []
        st.Team.start_agent = lambda t, s, follow_up=None: self.started.append((s["id"], follow_up)[0] if not follow_up else (s["id"], follow_up)) or True

    def send(self, files=("a.py",), **kw):
        kw.setdefault("mode", "accept-edits")      # plan mode starts by itself (see PlanReviewStartsItself)
        return self.kush.send("antigravity", "Fix totals", "round per line", files=list(files), **kw)

    def as_agent(self):
        os.environ["STACK_AS"] = "Antigravity"
        return st.Team(dict(self.cfg))

    def tearDown(self):
        os.environ.pop("STACK_AS", None)

    def test_send_to_agent_is_proposed_with_mode_and_agent_sender(self):
        x = self.send(mode="accept-edits", model="gemini-4-neon-high")
        s = self.kush.get(x["id"])
        self.assertEqual((s["status"], s["to"], s["from"], s["mode"], s["model"]),
                         ("proposed", "Antigravity", "Claude (for Kush)", "accept-edits", "gemini-4-neon-high"))
        self.assertEqual([p["id"] for p in self.kush.proposed()], [x["id"]])
        self.assertIn(x["id"], [p["id"] for p in self.kush.needs_attention()])

    def test_agent_needs_files_and_valid_mode(self):
        with self.assertRaises(ValueError): self.send(files=())
        with self.assertRaises(ValueError): self.send(mode="fast")

    def test_agent_cannot_see_or_start_before_accept(self):
        x = self.send()
        ag = self.as_agent()
        self.assertEqual(ag.inbox(), [])
        with self.assertRaises(ValueError): ag.reply(x["id"], status="doing")

    def test_accept_then_agent_reports_back(self):
        x = self.send(mode="auto")
        a = self.kush.accept(x["id"])
        self.assertEqual((a["status"], self.started), ("new", [x["id"]]))
        ag = self.as_agent()
        self.assertEqual([s["id"] for s in ag.inbox()], [x["id"]])
        ag.reply(x["id"], status="doing")
        ag.reply(x["id"], "2 files changed, tests pass", status="done")
        os.environ.pop("STACK_AS")
        out = st.Team(dict(self.cfg)).outbox(include_done=True)
        self.assertEqual(out[0]["status"], "done")
        self.assertIn("Antigravity: [done] 2 files changed", out[0]["thread"][-1])

    def test_accept_can_change_mode(self):
        x = self.send(mode="accept-edits")
        self.assertEqual(self.kush.accept(x["id"], mode="auto", model="m1")["mode"], "auto")
        self.assertEqual(self.kush.get(x["id"])["model"], "m1")

    def test_decline(self):
        x = self.send()
        self.assertEqual(self.kush.decline(x["id"])["status"], "declined")
        self.assertEqual(self.started, [])
        with self.assertRaises(ValueError): self.kush.accept(x["id"])

    def test_one_agent_per_file_set(self):
        x = self.send(files=["a.py", "b.py"]); self.kush.accept(x["id"])
        y = self.kush.send("antigravity", "Other", "x", files=["b.py"], mode="auto")
        with self.assertRaises(ValueError): self.kush.accept(y["id"])
        z = self.kush.send("antigravity", "Third", "x", files=["c.py"], mode="auto")
        self.assertEqual(self.kush.accept(z["id"])["status"], "new")

    def test_continue_after_question(self):
        x = self.send(); self.kush.accept(x["id"])
        ag = self.as_agent(); ag.reply(x["id"], "plan: write file", status="question")
        os.environ.pop("STACK_AS")
        with self.assertRaises(ValueError): self.kush.continue_task(x["id"], "")
        c = self.kush.continue_task(x["id"], "Approved, go ahead")
        self.assertEqual(c["status"], "new")
        self.assertEqual(self.started[-1], (x["id"], "Approved, go ahead"))
        self.assertIn("Kush: [new] Approved, go ahead", c["thread"][-1])
        with self.assertRaises(ValueError): self.kush.continue_task(x["id"], "again")  # not waiting

    def test_multiline_reply_kept(self):
        x = self.kush.send("naman", "Hi", "do it")
        r = self.kush.reply(x["id"], "line one\n\n1. step\n2. step", status="question")
        self.assertEqual(r["thread"][-1].split(": ", 1)[1], "[question] line one\n1. step\n2. step")

    def test_handoffs_view_and_conv(self):
        x = self.send(mode="plan", from_session="sess-1")          # plan: accepted on send
        self.kush.set_field(x["id"], "conv", "abc-123")
        h = self.kush.handoffs()
        self.assertEqual((h[0]["id"], h[0]["conv"], h[0]["what"]), (x["id"], "abc-123", "round per line"))
        self.assertEqual(h[0]["messages"][-1]["status"], "new")
        self.assertEqual(h[0]["from_session"], "sess-1")
        self.assertEqual(self.kush.get(x["id"])["status"], "new")

    def test_no_overlapping_runs(self):
        x = self.send(mode="auto"); self.kush.accept(x["id"])
        os.environ["STACK_AS"] = "Antigravity"; st.Team(dict(self.cfg)).reply(x["id"], "ok", status="done")
        os.environ.pop("STACK_AS")
        self.kush.set_field(x["id"], "run", "abc")          # a run is still finishing
        with self.assertRaises(ValueError): self.kush.continue_task(x["id"], "next")
        self.kush.set_field(x["id"], "run", "")
        self.assertEqual(self.kush.continue_task(x["id"], "next")["status"], "new")

    def test_agent_permissions(self):
        plan = st.agent_allow({"mode": "plan", "files": ["/x/a.py"]})
        self.assertIn("read_file(*)", plan); self.assertIn("command(git diff)", plan)
        self.assertFalse(any(p.startswith("write_file") for p in plan))
        edit = st.agent_allow({"mode": "accept-edits", "files": ["/x/a.py", "rel.py"]})
        self.assertIn("write_file(/x/a.py)", edit); self.assertIn("command(pytest)", edit)
        self.assertNotIn("write_file(rel.py)", edit); self.assertNotIn("command(*)", edit)

    def test_teammates_unchanged(self):
        x = self.kush.send("naman", "Hi", "do it")
        self.assertEqual((x["status"], x["from"]), ("new", "Kush"))
        with self.assertRaises(ValueError): self.kush.send("bob", "Hi", "x")

class PlanReviewStartsItself(unittest.TestCase):
    setUp, tearDown, send = AgentHandoff.setUp, AgentHandoff.tearDown, AgentHandoff.send

    def test_plan_mode_is_accepted_and_started_at_once(self):
        x = self.send(mode="plan")
        self.assertEqual((x["status"], x.get("started"), self.started), ("new", True, [x["id"]]))
        self.assertIn("started by itself", self.kush.get(x["id"])["thread"][-1])
        self.assertEqual(self.kush.proposed(), [])

    def test_default_mode_is_plan_and_starts(self):
        x = self.kush.send("antigravity", "Review", "look", files=["r.py"])
        self.assertEqual((x["mode"], x["status"]), ("plan", "new"))

    def test_other_modes_still_wait(self):
        for m in ("accept-edits", "auto"):
            self.assertEqual(self.send(files=[m + ".py"], mode=m)["status"], "proposed")
        self.assertEqual(self.started, [])

    def test_busy_files_keep_plan_proposed(self):
        a = self.send(files=["a.py"], mode="auto"); self.kush.accept(a["id"])
        x = self.send(files=["a.py"], mode="plan")
        self.assertEqual(x["status"], "proposed")
        self.assertEqual(self.started, [a["id"]])

    def test_from_session_only_on_agent_handoffs(self):
        self.assertIsNone(self.kush.get(self.send(mode="auto")["id"]).get("from_session"))
        self.assertEqual(self.kush.get(self.send(files=["q.py"], mode="auto", from_session="s9")["id"])["from_session"], "s9")
        self.assertIsNone(self.kush.send("naman", "Hi", "x", from_session="s9").get("from_session"))


def _load_mcp():
    spec = importlib.util.spec_from_file_location("stack_mcp", HERE / "stack_mcp.py")
    m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
    return m


class WaitReply(unittest.TestCase):
    """stack_wait_reply on a fake hand-off store: nothing real is sent or started."""
    def setUp(self):
        self.mcp = _load_mcp()
        self.d = tempfile.mkdtemp()
        cfg = {"me": "Kush", "members": ["Kush"], "folder": self.d, "git_sync": False}
        tm = self.mcp.stack_team
        tm.Team.start_agent = lambda t, s, follow_up=None: True
        self.mcp.stack_team.Team = lambda cfg_=None, _T=tm.Team: _T(dict(cfg))
        self.tm = self.mcp.stack_team.Team()
        self.x = self.tm.send("antigravity", "Review totals", "look", files=["a.py"], mode="plan")
        self.sleeps = []
        self.mcp.time.sleep = self.sleeps.append  # never really sleep

    def tearDown(self):
        os.environ.pop("STACK_AS", None)
        import time as _t; self.mcp.time.sleep = _t.sleep

    def test_still_working(self):
        r = self.mcp.t_wait_reply(self.x["id"], wait_seconds=0)
        self.assertTrue(r.startswith("Still working — call stack_wait_reply again"), r)
        self.assertIn("status new", r)

    def test_returns_agent_reply(self):
        os.environ["STACK_AS"] = "Antigravity"
        ag = st.Team({"me": "Kush", "members": ["Kush"], "folder": self.d, "git_sync": False})
        ag.reply(self.x["id"], status="doing")
        ag.reply(self.x["id"], "Looks fine.\nOne nit: rounding.", status="question")
        os.environ.pop("STACK_AS")
        r = self.mcp.t_wait_reply(self.x["id"])
        self.assertIn("Antigravity replied", r); self.assertIn("status question", r)
        self.assertIn("Looks fine.\nOne nit: rounding.", r)
        self.assertEqual(self.sleeps, [])

    def test_polls_until_reply(self):
        def sleep(sec, n=[0]):
            self.sleeps.append(sec); n[0] += 1
            if n[0] == 2:
                os.environ["STACK_AS"] = "Antigravity"
                st.Team({"me": "Kush", "members": ["Kush"], "folder": self.d, "git_sync": False}).reply(self.x["id"], "done: ok", status="done")
                os.environ.pop("STACK_AS")
        self.mcp.time.sleep = sleep
        self.assertIn("done: ok", self.mcp.t_wait_reply(self.x["id"], wait_seconds=55))
        self.assertEqual(len(self.sleeps), 2)
        self.assertLessEqual(max(self.sleeps), 2)

    def test_proposed_returns_at_once(self):
        y = self.tm.send("antigravity", "Edit", "x", files=["b.py"], mode="auto")
        self.assertIn("waiting for Kush to accept", self.mcp.t_wait_reply(y["id"], wait_seconds=55))
        self.assertEqual(self.sleeps, [])

    def test_registered(self):
        self.assertIn("stack_wait_reply", [t["name"] for t in self.mcp.handle({"id": 1, "method": "tools/list"})["result"]["tools"]])

    def test_my_session_by_parent_pid(self):
        p = Path(self.d) / "agents.json"
        self.mcp.AGENTS_JSON = p
        self.assertIsNone(self.mcp._my_session())
        pid = os.getppid()
        p.write_text(__import__("json").dumps({"sessions": {
            "old": {"id": "old", "pid": pid, "status": "ended", "updated": 9},
            "a": {"id": "a", "pid": pid, "status": "working", "updated": 5},
            "b": {"id": "b", "pid": pid + 1, "status": "working", "updated": 8}}}))
        self.assertEqual(self.mcp._my_session(), "a")


if __name__ == "__main__":
    unittest.main()
