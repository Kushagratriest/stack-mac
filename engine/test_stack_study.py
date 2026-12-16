import json
import sys
import tempfile
import unittest
from datetime import datetime, timedelta
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from stack_study import Study  # noqa: E402

SUN_4PM = datetime(2026, 12, 6, 16, 0)
EXAM = datetime(2026, 12, 8, 10, 0)
# A sample course (what a courses/*.json "seed" holds); the tests are built around it.
SEED = {"subject": "Maths", "units": [
    {"title": "Relations & Functions",
     "topics": ["Sets & relations", "Equivalence relations & closures", "Functions, inverse & composition", "Posets & lattices", "Boolean algebra"],
     "keywords": ["relation", "function", "lattice", "poset", "boolean", "set"]},
    {"title": "Probability",
     "topics": ["Conditional probability", "Random variables, PMF/PDF/CDF", "Mean, variance, SD", "Binomial & Poisson", "Normal, uniform, exponential"],
     "keywords": ["probability", "random", "distribution", "binomial", "poisson", "normal", "unit 2", "unit2"]},
    {"title": "Logic & Proofs",
     "topics": ["Connectives & truth tables", "Laws of logic & equivalence", "Rules of inference", "Quantifiers", "Proof methods & induction"],
     "keywords": ["logic", "proof", "induction", "inference", "truth", "quantifier", "unit 3", "unit3"]},
    {"title": "Groups & Counting",
     "topics": ["Groups, homomorphism, isomorphism", "Cyclic & permutation groups", "Subgroups, cosets, Lagrange", "Inclusion–exclusion & pigeonhole", "Permutations & combinations", "Recurrence relations & generating functions"],
     "keywords": ["group", "coset", "lagrange", "counting", "pigeonhole", "permutation", "combination", "recurrence", "generating"]},
    {"title": "Graphs & Trees",
     "topics": ["Graph types & representation", "Graph isomorphism & connectivity", "Euler & Hamilton paths", "Trees & traversals"],
     "keywords": ["graph", "tree", "euler", "hamilton", "traversal"]},
]}


def dt(s):
    return datetime.fromisoformat(s)


class Clock:
    def __init__(self, t=SUN_4PM):
        self.t = t

    def __call__(self):
        return self.t

    def advance(self, seconds):
        self.t += timedelta(seconds=seconds)


class Base(unittest.TestCase):
    def setUp(self):
        td = tempfile.TemporaryDirectory()
        self.addCleanup(td.cleanup)
        self.dir = Path(td.name)
        self.path = self.dir / "data" / "stack.json"
        self.clock = Clock()

    def study(self, path=None):
        return Study(path or self.path, now=self.clock)

    def seeded(self, folder=None):
        s = self.study()
        exam = s.seed_course(SEED, folder, "2026-12-08T10:00")
        return s, exam


class SeedTests(Base):
    def test_empty_when_file_missing(self):
        s = self.study()
        self.assertEqual(s.get_state()["exams"], [])
        self.assertEqual(s.plan(), [])
        self.assertFalse(self.path.exists())

    def test_seed_creates_units_and_tasks_and_is_idempotent(self):
        s, exam = self.seeded()
        st = s.get_state()
        self.assertEqual(len(st["exams"]), 1)
        self.assertEqual(len(exam["units"]), 5)
        self.assertEqual(len(st["tasks"]), 5)
        self.assertEqual(exam["subject"], "Maths")
        self.assertEqual(exam["date"], "2026-12-08T10:00")
        for i, (u, t) in enumerate(zip(exam["units"], st["tasks"]), 1):
            self.assertEqual(t["title"], f"Revise Unit {i}: {u['title']}")
            self.assertEqual(t["status"], "todo")
            self.assertEqual((t["exam_id"], t["unit_id"]), (exam["id"], u["id"]))
            self.assertIsNotNone(t["due"])
            self.assertLessEqual(dt(t["due"]), EXAM)
            self.assertEqual(len(u["topics"]) > 0, True)
        self.assertEqual(len(exam["units"][3]["topics"]), 6)
        again = s.seed_course(SEED, None, "2026-12-08T10:00")
        self.assertEqual(again["id"], exam["id"])
        st2 = s.get_state()
        self.assertEqual((len(st2["exams"]), len(st2["tasks"])), (1, 5))
        # also idempotent across instances
        s2 = self.study()
        s2.seed_course(SEED, None, "2026-12-08T10:00")
        self.assertEqual(len(s2.get_state()["tasks"]), 5)


class PlanTests(Base):
    def study_blocks(self, plan):
        return [b for b in plan if b["kind"] == "study"]

    def test_frozen_plan(self):
        s, exam = self.seeded()
        plan = s.plan()
        study = self.study_blocks(plan)
        self.assertEqual({b["unit_id"] for b in study}, {u["id"] for u in exam["units"]})
        rev = [b for b in plan if b["kind"] == "revision"]
        self.assertEqual(len(rev), 1)
        self.assertEqual(rev[0]["title"], "Quick revision: all units")
        self.assertLessEqual(dt(rev[0]["end"]), EXAM)
        self.assertGreaterEqual(dt(rev[0]["start"]), datetime(2026, 12, 8, 9, 0))
        last = None
        for b in sorted(plan, key=lambda b: b["start"]):
            a, z = dt(b["start"]), dt(b["end"])
            self.assertEqual(a.date(), z.date())
            self.assertGreaterEqual(a, SUN_4PM)
            self.assertGreaterEqual(a, datetime.combine(a.date(), datetime.min.time()).replace(hour=9))
            self.assertLessEqual(z, datetime.combine(a.date(), datetime.min.time()).replace(hour=23))
            self.assertEqual(a.minute % 5, 0)
            self.assertGreater(z, a)
            if b["kind"] == "study":
                self.assertLessEqual((z - a).total_seconds() / 60, 90)
            if last is not None:
                self.assertLessEqual(last, a, "overlap")
            last = z
        for x, y in zip(study, study[1:]):
            if dt(x["end"]).date() == dt(y["start"]).date():
                self.assertGreaterEqual(dt(y["start"]) - dt(x["end"]), timedelta(minutes=15))
        self.assertLessEqual(dt(study[-1]["end"]), dt(rev[0]["start"]))
        # roughly equal split
        mins = {}
        for b in study:
            mins[b["unit_id"]] = mins.get(b["unit_id"], 0) + (dt(b["end"]) - dt(b["start"])).seconds / 60
        self.assertLessEqual(max(mins.values()) - min(mins.values()), 10)

    def test_plan_shrinks_when_units_done(self):
        s, exam = self.seeded()
        ids = [u["id"] for u in exam["units"]]
        counts = []
        total = []
        for n_done in range(0, 5):
            if n_done:
                s.toggle_unit(exam["id"], ids[n_done - 1])
            plan = s.plan()
            study = self.study_blocks(plan)
            counts.append(len({b["unit_id"] for b in study}))
            total.append(len(study))
            self.assertTrue(set(b["unit_id"] for b in study).isdisjoint(ids[:n_done]))
        self.assertEqual(counts, [5, 4, 3, 2, 1])
        self.assertEqual(total, sorted(total, reverse=True))
        s.toggle_unit(exam["id"], ids[4])
        plan = s.plan()
        self.assertEqual([b["kind"] for b in plan], ["revision"])

    def test_tight_time_drops_revision_but_gives_each_unit_a_block(self):
        self.clock.t = datetime(2026, 12, 7, 20, 0)  # Mon 20:00
        s, exam = self.seeded()
        s.update_exam(exam["id"], triage="all")       # "Cover everything" pinned
        plan = s.plan()
        self.assertTrue(all(b["kind"] == "study" for b in plan))
        by_unit = {}
        for b in plan:
            by_unit.setdefault(b["unit_id"], []).append(b)
            self.assertLessEqual(dt(b["end"]), EXAM)
        self.assertEqual(set(by_unit), {u["id"] for u in exam["units"]})
        for blocks in by_unit.values():
            self.assertGreaterEqual(sum((dt(b["end"]) - dt(b["start"])).seconds for b in blocks), 30 * 60)

    def test_very_short_time_stays_in_bounds(self):
        self.clock.t = datetime(2026, 12, 8, 8, 30)
        s, _ = self.seeded()
        for b in s.plan():
            self.assertLessEqual(dt(b["end"]), EXAM)
            self.assertGreaterEqual(dt(b["start"]), datetime(2026, 12, 8, 9, 0))

    def test_no_upcoming_exam(self):
        s, _ = self.seeded()
        self.clock.t = datetime(2026, 12, 9, 9, 0)
        self.assertEqual(s.plan(), [])
        self.assertEqual(s.reminders(), [])

    def test_custom_block_length_setting(self):
        s, _ = self.seeded()
        s.update_settings(block_min=60)
        for b in self.study_blocks(s.plan()):
            self.assertLessEqual((dt(b["end"]) - dt(b["start"])).seconds / 60, 60)
        with self.assertRaises(ValueError):
            s.update_settings(day_start="23:00", day_end="09:00")
        with self.assertRaises(ValueError):
            s.update_settings(nope=1)

    def test_seed_due_dates_follow_plan(self):
        s, exam = self.seeded()
        plan = s.plan()
        for t in s.get_state()["tasks"]:
            ends = [b["end"] for b in plan if b["unit_id"] == t["unit_id"]]
            self.assertEqual(t["due"], max(ends))


class TimerTests(Base):
    """Countdown style (an option since count-up became the default)."""
    def study(self, path=None):
        s = super().study(path)
        if s.get_state()["settings"].get("focus_style") != "countdown":
            s.update_settings(focus_style="countdown")
        return s

    def test_start_pause_resume_math(self):
        s = self.study()
        v = s.timer_view()
        self.assertEqual((v["running"], v["remaining"], v["length"], v["mode"]), (False, 1500, 1500, "focus"))
        v = s.timer_start()
        self.assertTrue(v["running"])
        self.assertEqual(v["remaining"], 1500)
        self.clock.advance(600)
        self.assertEqual(s.timer_view()["remaining"], 900)
        v = s.timer_pause()
        self.assertFalse(v["running"])
        self.assertEqual(v["remaining"], 900)
        self.clock.advance(300)
        self.assertEqual(s.timer_view()["remaining"], 900)
        v = s.timer_start()  # resume
        self.assertTrue(v["running"])
        self.clock.advance(100)
        self.assertEqual(s.timer_view()["remaining"], 800)
        self.assertEqual(s.timer_start()["remaining"], 800)  # already running: no restart
        v = s.timer_reset()
        self.assertEqual((v["running"], v["remaining"], v["finished"]), (False, 1500, False))

    def test_completion_logs_exactly_one_session(self):
        s, exam = self.seeded()
        unit = exam["units"][1]
        s.timer_start({"exam_id": exam["id"], "unit_id": unit["id"]})
        self.clock.advance(1499)
        self.assertEqual(s.timer_view()["remaining"], 1)
        self.assertEqual(s.get_state()["sessions"], [])
        self.clock.advance(1)
        v1 = s.timer_view()
        v2 = s.timer_view()
        s.get_state()
        self.assertEqual(v1, v2)
        self.assertEqual((v1["running"], v1["finished"], v1["mode"], v1["remaining"], v1["length"]),
                         (False, True, "break", 300, 300))
        st = s.get_state()
        self.assertEqual(len(st["sessions"]), 1)
        sess = st["sessions"][0]
        self.assertEqual((sess["minutes"], sess["unit_id"], sess["exam_id"]), (25, unit["id"], exam["id"]))
        self.assertEqual(sess["start"], "2026-12-06T16:00")
        self.assertEqual(st["minutes_by_unit"], {unit["id"]: 25})
        # persisted
        self.assertEqual(len(self.study().get_state()["sessions"]), 1)
        # break runs and finishes without logging a session
        s.timer_start(mode="break")
        self.clock.advance(300)
        v = s.timer_view()
        self.assertEqual((v["mode"], v["running"], v["finished"]), ("focus", False, True))
        self.assertEqual(len(s.get_state()["sessions"]), 1)

    def test_late_observation_uses_original_finish_time(self):
        s = self.study()
        s.timer_start()
        self.clock.advance(3 * 3600)
        s.timer_view()
        s.timer_view()
        sessions = s.get_state()["sessions"]
        self.assertEqual(len(sessions), 1)
        self.assertEqual(sessions[0]["start"], "2026-12-06T16:00")

    def test_timer_complete_skip(self):
        s = self.study()
        s.timer_start()
        self.clock.advance(60)
        v = s.timer_complete()
        self.assertTrue(v["finished"])
        s.timer_complete()  # idle now: no second session
        sessions = s.get_state()["sessions"]
        self.assertEqual([x["minutes"] for x in sessions], [25])
        s.timer_start()
        self.clock.advance(600)
        s.timer_complete(actual=True)
        self.assertEqual([x["minutes"] for x in s.get_state()["sessions"]], [25, 10])

    def test_target_inferred_from_task_and_validated(self):
        s, exam = self.seeded()
        task = s.get_state()["tasks"][2]
        v = s.timer_start({"task_id": task["id"]})
        self.assertEqual(v["target"], {"exam_id": exam["id"], "unit_id": task["unit_id"], "task_id": task["id"]})
        with self.assertRaises(ValueError):
            s.timer_start({"unit_id": "nope"})
        with self.assertRaises(ValueError):
            s.timer_start(mode="sprint")


class TaskTests(Base):
    def test_task_done_marks_unit_done_when_all_linked_tasks_done(self):
        s, exam = self.seeded()
        tasks = s.get_state()["tasks"]
        unit3 = exam["units"][2]["id"]
        extra = s.add_task("Past paper", unit_id=unit3)
        self.assertEqual(extra["exam_id"], exam["id"])  # inferred from unit
        first = [t for t in tasks if t["unit_id"] == unit3][0]
        s.update_task(first["id"], status="doing")
        r = s.update_task(first["id"], status="done")
        self.assertIsNotNone(r["done_at"])
        unit_done = lambda uid: [u for u in s.get_state()["exams"][0]["units"] if u["id"] == uid][0]["done"]
        self.assertFalse(unit_done(unit3))
        s.update_task(extra["id"], status="done")
        self.assertTrue(unit_done(unit3))
        r = s.update_task(first["id"], status="todo")
        self.assertIsNone(r["done_at"])
        # other units untouched
        self.assertFalse(unit_done(exam["units"][0]["id"]))
        st = s.get_state()["exams"][0]
        self.assertEqual((st["units_done"], st["units_total"]), (1, 5))
        self.assertAlmostEqual(st["progress"], 0.2)

    def test_files_attach_detach_dedupe(self):
        s = self.study()
        t = s.add_task("Read")
        f = str(self.dir / "a.pdf")
        s.attach_file(t["id"], f)
        r = s.attach_file(t["id"], f)
        self.assertEqual(r["files"], [f])
        self.assertEqual(s.detach_file(t["id"], f)["files"], [])
        rel = s.attach_file(t["id"], "x/../b.pdf")["files"][0]
        self.assertTrue(Path(rel).is_absolute())

    def test_delete_exam_clears_links(self):
        s, exam = self.seeded()
        s.timer_start({"exam_id": exam["id"]})
        s.delete_exam(exam["id"])
        st = s.get_state()
        self.assertEqual(st["exams"], [])
        self.assertEqual(len(st["tasks"]), 5)
        self.assertTrue(all(t["exam_id"] is None and t["unit_id"] is None for t in st["tasks"]))
        self.assertIsNone(st["timer"]["target"])

    def test_delete_unit_and_task(self):
        s, exam = self.seeded()
        u = exam["units"][0]["id"]
        s.delete_unit(exam["id"], u)
        st = s.get_state()
        self.assertEqual(len(st["exams"][0]["units"]), 4)
        self.assertTrue(all(t["unit_id"] != u for t in st["tasks"]))
        s.delete_task(st["tasks"][0]["id"])
        self.assertEqual(len(s.get_state()["tasks"]), 4)

    def test_exam_and_unit_crud(self):
        s = self.study()
        e = s.add_exam("Physics", "2026-12-20T09:30", units=["Waves", "Optics"])
        self.assertEqual([u["title"] for u in e["units"]], ["Waves", "Optics"])
        self.assertIn("wave", e["units"][0]["keywords"])
        u = s.add_unit(e["id"], "Heat", ["Entropy"])
        self.assertEqual(s.update_unit(e["id"], u["id"], title="Heat 2", done=True)["done"], True)
        self.assertEqual(s.update_exam(e["id"], subject="Phys", date="2026-12-21T09:30")["subject"], "Phys")
        self.assertEqual(s.update_exam(e["id"], folder=str(self.dir))["folder"], str(self.dir))
        with self.assertRaises(ValueError):
            s.update_exam(e["id"], folder="relative/path")
        self.assertTrue(s.toggle_unit(e["id"], u["id"])["done"] is False)


class ReminderIcsTests(Base):
    def test_reminder_ids_stable(self):
        s, exam = self.seeded()
        a = s.reminders()
        b = s.reminders()
        self.assertEqual(a, b)
        self.assertEqual(a, self.study().reminders())
        ids = [r["id"] for r in a]
        self.assertEqual(len(ids), len(set(ids)))
        self.assertTrue(all(isinstance(i, str) and i for i in ids))
        self.assertEqual(set(a[0]), {"id", "title", "body", "at"})
        plan = s.plan()
        ats = {r["at"] for r in a}
        for blk in plan:
            if dt(blk["start"]) <= SUN_4PM:
                continue  # a block starting exactly now is not "future"
            self.assertIn((dt(blk["start"]) - timedelta(minutes=5)).strftime("%Y-%m-%dT%H:%M"), ats)
        eve = [r for r in a if r["at"] == "2026-12-07T21:00"]
        self.assertEqual(len(eve), 1)
        self.assertEqual(eve[0]["body"], "Maths exam tomorrow at 10:00 — sleep well")
        self.assertTrue(any(r["at"] == "2026-12-08T09:00" for r in a))
        self.assertTrue(all(dt(r["at"]) >= SUN_4PM - timedelta(minutes=5) for r in a))
        self.assertEqual([r["at"] for r in s.reminders(lead_min=15)][:1],
                         [(dt(plan[1]["start"]) - timedelta(minutes=15)).strftime("%Y-%m-%dT%H:%M")])
        # an hour later the plan is regenerated from the new "now": no past blocks
        self.clock.advance(3600)
        for r in s.reminders():
            self.assertGreaterEqual(dt(r["at"]), self.clock.t - timedelta(minutes=5))

    def test_ics(self):
        s = self.study()
        s.add_exam("Algebra, Sets; A\\B", "2026-12-08T10:00", units=["Groups"])
        ics = s.to_ics()
        self.assertTrue(ics.endswith("\r\n"))
        self.assertNotIn("\n", ics.replace("\r\n", ""))
        self.assertTrue(ics.startswith("BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Stack//Study//EN\r\n"))
        self.assertIn("SUMMARY:Algebra\\, Sets\\; A\\\\B exam\r\n", ics)
        self.assertIn("DTSTART:20261208T100000\r\n", ics)
        self.assertIn("DTEND:20261208T110000\r\n", ics)
        self.assertGreaterEqual(ics.count("BEGIN:VEVENT"), 2)

    def test_ics_balanced_and_events_match_plan(self):
        s, _ = self.seeded()
        ics = s.to_ics()
        lines = ics.split("\r\n")[:-1]
        for comp in ("VCALENDAR", "VEVENT", "VALARM"):
            self.assertEqual(lines.count(f"BEGIN:{comp}"), lines.count(f"END:{comp}"))
        stack = []
        for ln in lines:
            if ln.startswith("BEGIN:"):
                stack.append(ln[6:])
            elif ln.startswith("END:"):
                self.assertEqual(stack.pop(), ln[4:])
        self.assertEqual(stack, [])
        n_events = lines.count("BEGIN:VEVENT")
        self.assertEqual(n_events, len(s.plan()) + 1)
        self.assertEqual(lines.count("BEGIN:VALARM"), n_events)
        uids = [ln for ln in lines if ln.startswith("UID:")]
        self.assertEqual(len(uids), len(set(uids)))
        self.assertEqual(uids, [ln for ln in s.to_ics().split("\r\n") if ln.startswith("UID:")])
        for ln in lines:
            self.assertLessEqual(len(ln.encode("utf-8")), 75)
        self.assertIn("TRIGGER:-PT10M", lines)

    def test_ics_folding_long_summary(self):
        s = self.study()
        s.add_exam("X" * 120 + "—", "2026-12-08T10:00")
        ics = s.to_ics()
        unfolded = ics.replace("\r\n ", "")
        self.assertIn("SUMMARY:" + "X" * 120 + "— exam", unfolded)
        for ln in ics.split("\r\n"):
            self.assertLessEqual(len(ln.encode("utf-8")), 75)


class FileTests(Base):
    def test_link_files(self):
        folder = self.dir / "course"
        folder.mkdir()
        for name in ["RECURRENCE RELATION.pdf", "Assignment unit 2.pdf", "Function pdf.pdf",
                     "random.txt", "notes.pdf", ".hidden function.pdf"]:
            (folder / name).write_text("x")
        (folder / "unit 3 folder").mkdir()
        (folder / "sub").mkdir()
        (folder / "sub" / "graph.pdf").write_text("x")  # not recursive
        s, exam = self.seeded(str(folder))
        u = [x["id"] for x in exam["units"]]
        res = s.link_files(exam["id"])
        names = {k: [f["name"] for f in v] for k, v in res.items()}
        self.assertEqual(names[u[3]], ["RECURRENCE RELATION.pdf"])
        self.assertEqual(names[u[1]], ["Assignment unit 2.pdf", "random.txt"])
        self.assertEqual(names[u[0]], ["Function pdf.pdf"])
        self.assertEqual(names[u[2]], [])
        self.assertEqual(names[u[4]], [])
        self.assertEqual(names["other"], ["notes.pdf"])
        self.assertEqual(res["other"][0]["path"], str(folder / "notes.pdf"))

    def test_word_start_and_most_hits(self):
        folder = self.dir / "c2"
        folder.mkdir()
        for name in ["subset.pdf", "graph tree probability.pdf", "my_group-notes.pdf"]:
            (folder / name).write_text("x")
        s, exam = self.seeded(str(folder))
        u = [x["id"] for x in exam["units"]]
        names = {k: [f["name"] for f in v] for k, v in s.link_files(exam["id"]).items()}
        self.assertEqual(names["other"], ["subset.pdf"])  # "set" is not at a word start
        self.assertEqual(names[u[4]], ["graph tree probability.pdf"])  # 2 hits beats 1
        self.assertEqual(names[u[3]], ["my_group-notes.pdf"])

    def test_link_files_errors(self):
        s, exam = self.seeded(None)
        with self.assertRaises(ValueError):
            s.link_files(exam["id"])
        s.update_exam(exam["id"], folder=str(self.dir / "missing"))
        with self.assertRaises(ValueError):
            s.link_files(exam["id"])


class PersistenceTests(Base):
    def test_round_trip(self):
        s, exam = self.seeded(str(self.dir))
        s.timer_start()
        self.clock.advance(120)
        s.timer_pause()
        s.add_task("Extra", due="2026-12-07T12:00")
        on_disk = json.loads(self.path.read_text(encoding="utf-8"))
        self.assertEqual(set(on_disk), {"exams", "tasks", "projects", "timer", "sessions", "settings", "study_mode",
                                        "ideas_migrated"})
        s2 = self.study()
        a, b = s.get_state(), s2.get_state()
        self.assertEqual(a, b)
        self.assertEqual(b["timer_view"]["elapsed"], 120)      # count-up is the default style
        self.assertEqual(len(b["tasks"]), 6)
        self.assertEqual(sorted(p.name for p in self.path.parent.iterdir()), ["stack.json"])  # no tmp left

    def test_corrupt_file_is_not_overwritten(self):
        self.path.parent.mkdir(parents=True)
        self.path.write_text("{nope")
        with self.assertRaises(ValueError):
            self.study()
        self.assertEqual(self.path.read_text(), "{nope")

    def test_failed_call_does_not_corrupt_state(self):
        s, exam = self.seeded()
        before = s.get_state()
        with self.assertRaises(ValueError):
            s.update_task(before["tasks"][0]["id"], title="ok", status="bogus")
        self.assertEqual(s.get_state(), before)

    def test_get_state_computed_fields(self):
        s, exam = self.seeded()
        st = s.get_state()
        e = st["exams"][0]
        self.assertEqual(e["countdown_seconds"], 42 * 3600)
        self.assertEqual((e["units_done"], e["units_total"], e["progress"]), (0, 5, 0.0))
        self.assertEqual(st["plan"], s.plan())
        self.assertEqual(st["timer_view"], s.timer_view())
        self.assertEqual(st["minutes_by_unit"], {})
        self.clock.t = datetime(2026, 12, 8, 12, 0)
        self.assertEqual(s.get_state()["exams"][0]["countdown_seconds"], -2 * 3600)
        json.dumps(s.get_state())


class ErrorTests(Base):
    def test_bad_ids_raise_value_error(self):
        s, exam = self.seeded()
        eid, uid = exam["id"], exam["units"][0]["id"]
        tid = s.get_state()["tasks"][0]["id"]
        calls = [
            lambda: s.update_exam("zz", subject="x"),
            lambda: s.delete_exam("zz"),
            lambda: s.add_unit("zz", "t"),
            lambda: s.update_unit("zz", uid, title="x"),
            lambda: s.update_unit(eid, "zz", title="x"),
            lambda: s.delete_unit(eid, "zz"),
            lambda: s.toggle_unit(eid, "zz"),
            lambda: s.toggle_unit("zz", uid),
            lambda: s.update_task("zz", title="x"),
            lambda: s.delete_task("zz"),
            lambda: s.attach_file("zz", "/tmp/x"),
            lambda: s.detach_file("zz", "/tmp/x"),
            lambda: s.link_files("zz"),
            lambda: s.add_task("t", exam_id="zz"),
            lambda: s.add_task("t", unit_id="zz"),
            lambda: s.update_task(tid, unit_id="zz"),
            lambda: s.update_task(tid, exam_id=123),
            lambda: s.timer_start({"task_id": "zz"}),
        ]
        for i, c in enumerate(calls):
            with self.subTest(i=i):
                with self.assertRaises(ValueError) as cm:
                    c()
                self.assertNotIsInstance(cm.exception, KeyError)
        with self.assertRaises(ValueError) as cm:
            s.delete_task("zz")
        self.assertEqual(str(cm.exception), "Not found")

    def test_bad_input_raises_value_error(self):
        s, exam = self.seeded()
        tid = s.get_state()["tasks"][0]["id"]
        bad = [
            lambda: s.add_exam("", "2026-12-08T10:00"),
            lambda: s.add_exam("X", "not a date"),
            lambda: s.add_exam("X", "2026-12-08T10:00+05:30"),
            lambda: s.add_task("   "),
            lambda: s.add_task("t", status="finished"),
            lambda: s.add_task("t", due="tomorrow"),
            lambda: s.update_task(tid, colour="red"),
            lambda: s.update_task(tid, status="bogus"),
            lambda: s.update_exam(exam["id"], units=[]),
            lambda: s.update_unit(exam["id"], exam["units"][0]["id"], done="yes"),
            lambda: s.reminders(lead_min=-1),
            lambda: s.seed_course(SEED, "relative", "2026-12-08T10:00"),
            lambda: s.seed_course(SEED, None, None),          # no built-in exam date
            lambda: s.seed_course({"subject": "X", "units": []}, None, "2026-12-08T10:00"),
        ]
        for i, c in enumerate(bad):
            with self.subTest(i=i):
                with self.assertRaises(ValueError):
                    c()


def mins(plan, kind="study"):
    out = {}
    for b in plan:
        if b["kind"] == kind:
            out[b["unit_id"]] = out.get(b["unit_id"], 0) + (dt(b["end"]) - dt(b["start"])).seconds / 60
    return out


def shape(plan):
    return [(b["unit_id"], b["title"], b["start"], b["end"], b["kind"]) for b in plan]


class UnitOrderWeightTests(Base):
    def test_reorder_good_and_bad(self):
        s, exam = self.seeded()
        ids = [u["id"] for u in exam["units"]]
        new = ids[::-1]
        r = s.reorder_units(exam["id"], new)
        self.assertEqual([u["id"] for u in r["units"]], new)
        self.assertEqual([u["id"] for u in self.study().get_state()["exams"][0]["units"]], new)
        first_study = [b for b in s.plan() if b["kind"] == "study"][0]
        self.assertEqual(first_study["unit_id"], new[0])
        for bad in (ids[:-1], ids + [ids[0]], ids[:-1] + ["zz"], [ids[0]] * 5, "abc", None, [1, 2, 3, 4, 5]):
            with self.subTest(bad=bad):
                with self.assertRaises(ValueError) as cm:
                    s.reorder_units(exam["id"], bad)
                self.assertEqual(str(cm.exception), "Unit list doesn't match")
        self.assertEqual([u["id"] for u in s.get_state()["exams"][0]["units"]], new)
        with self.assertRaises(ValueError):
            s.reorder_units("zz", ids)

    def test_unit_defaults_and_validation(self):
        s, exam = self.seeded()
        u = exam["units"][0]
        self.assertEqual((u["weight"], u["skip"]), (1.0, False))
        r = s.update_unit(exam["id"], u["id"], weight=2, skip=True)
        self.assertEqual((r["weight"], r["skip"]), (2.0, True))
        self.assertIsInstance(r["weight"], float)
        for w in (0.24, 4.01, 0, "2", True, float("nan")):
            with self.subTest(w=w):
                with self.assertRaises(ValueError):
                    s.update_unit(exam["id"], u["id"], weight=w)
        with self.assertRaises(ValueError):
            s.update_unit(exam["id"], u["id"], skip="yes")
        for w in (0.25, 4.0):
            self.assertEqual(s.update_unit(exam["id"], u["id"], weight=w)["weight"], w)

    def test_weight_scales_minutes(self):
        s, exam = self.seeded()
        a, b = exam["units"][0]["id"], exam["units"][1]["id"]
        base = mins(s.plan())
        self.assertLessEqual(max(base.values()) - min(base.values()), 10)
        s.update_unit(exam["id"], a, weight=2.0)
        m = mins(s.plan())
        self.assertEqual(m[a], 2 * m[b])
        self.assertEqual(m[b], m[exam["units"][2]["id"]])
        s.update_unit(exam["id"], a, weight=1.0)
        s.update_unit(exam["id"], b, weight=0.5)
        m = mins(s.plan())
        self.assertEqual(m[a], 2 * m[b])
        self.assertTrue(all(x >= 30 for x in m.values()))

    def test_skip_removes_unit_from_plan_and_count(self):
        s, exam = self.seeded()
        u = exam["units"][2]["id"]
        self.assertEqual(s.get_state()["exams"][0]["units_planned"], 5)
        s.update_unit(exam["id"], u, skip=True)
        st = s.get_state()
        self.assertEqual(st["exams"][0]["units_planned"], 4)
        self.assertEqual(st["exams"][0]["units_total"], 5)
        self.assertNotIn(u, {b["unit_id"] for b in st["plan"]})
        s.toggle_unit(exam["id"], exam["units"][0]["id"])
        self.assertEqual(s.get_state()["exams"][0]["units_planned"], 3)
        s.update_unit(exam["id"], u, skip=False)
        self.assertIn(u, {b["unit_id"] for b in s.plan()})


class SettingsTests(Base):
    def test_validation(self):
        s = self.study()
        self.assertEqual(s.get_state()["settings"]["gap_min"], 15)
        bad = [dict(day_start="25:00"), dict(day_start="10:00", day_end="10:00"),
               dict(day_end="08:00"), dict(block_min=19), dict(block_min=241),
               dict(focus_min=4), dict(focus_min=121), dict(break_min=0), dict(break_min=61),
               dict(gap_min=-1), dict(gap_min=61), dict(gap_min=1.5), dict(gap_min=True),
               dict(nope=1)]
        for kw in bad:
            with self.subTest(kw=kw):
                before = s.get_state()["settings"]
                with self.assertRaises(ValueError):
                    s.update_settings(**kw)
                self.assertEqual(s.get_state()["settings"], before)
        r = s.update_settings(block_min=20, focus_min=5, break_min=60, gap_min=0,
                              day_start="08:30", day_end="22:15")
        self.assertEqual(r, s.get_state()["settings"])
        self.assertEqual(self.study().get_state()["settings"], r)
        self.assertEqual(s.timer_view()["length"], 0)          # count-up default: open-ended
        s.update_settings(focus_style="countdown")
        self.assertEqual(s.timer_view()["length"], 300)

    def gaps(self, plan):
        st = [b for b in plan if b["kind"] == "study"]
        return [dt(y["start"]) - dt(x["end"]) for x, y in zip(st, st[1:])
                if dt(x["end"]).date() == dt(y["start"]).date()]

    def test_gap_min_controls_spacing(self):
        s, _ = self.seeded()
        self.assertEqual(min(self.gaps(s.plan())), timedelta(minutes=15))
        for g in (0, 30):
            s.update_settings(gap_min=g)
            gaps = self.gaps(s.plan())
            self.assertTrue(gaps)
            self.assertEqual(min(gaps), timedelta(minutes=g))


class CustomPlanTests(Base):
    def custom(self):
        s, exam = self.seeded()
        auto = s.plan()
        r = s.copy_auto_to_custom(exam["id"])
        return s, exam, auto, r

    def test_copy_auto_to_custom(self):
        s, exam, auto, r = self.custom()
        self.assertEqual(r["plan_mode"], "custom")
        self.assertEqual(len(r["custom_blocks"]), len(auto))
        plan = s.plan()
        self.assertEqual(shape(plan), shape(auto))
        self.assertEqual(s.get_state()["plan_mode"], "custom")
        ids = [b["id"] for b in plan]
        self.assertEqual(len(set(ids)), len(ids))
        for b in plan:
            self.assertEqual(b["exam_id"], exam["id"])
            self.assertFalse(b["past"])
        self.assertEqual(shape(self.study().plan()), shape(auto))  # persisted
        again = s.copy_auto_to_custom(exam["id"])  # replaces, fresh ids
        self.assertEqual(len(again["custom_blocks"]), len(auto))
        self.assertTrue({b["id"] for b in again["custom_blocks"]}.isdisjoint(ids))

    def test_auto_blocks_have_stable_ids_and_past(self):
        s, exam = self.seeded()
        plan = s.plan()
        import hashlib
        for b in plan:
            exp = hashlib.sha1("|".join((exam["id"], b["unit_id"] or "", b["start"])).encode()).hexdigest()[:10]
            self.assertEqual(b["id"], exp)
            self.assertIs(b["past"], False)
        self.assertEqual([b["id"] for b in plan], [b["id"] for b in s.plan()])
        self.assertEqual(s.get_state()["plan_mode"], "auto")

    def test_start_empty_reset_and_mode(self):
        s, exam = self.seeded()
        r = s.start_custom_empty(exam["id"])
        self.assertEqual((r["plan_mode"], r["custom_blocks"]), ("custom", []))
        self.assertEqual(s.plan(), [])
        r = s.set_plan_mode(exam["id"], "auto")
        self.assertEqual(r["plan_mode"], "auto")
        self.assertTrue(s.plan())
        with self.assertRaises(ValueError):
            s.set_plan_mode(exam["id"], "manual")
        s.add_block(exam["id"], "2026-12-07T10:00", "2026-12-07T11:00", title="X")
        s.set_plan_mode(exam["id"], "custom")
        r = s.reset_to_auto(exam["id"])
        self.assertEqual((r["plan_mode"], r["custom_blocks"]), ("auto", []))
        with self.assertRaises(ValueError):
            s.reset_to_auto("zz")

    def test_add_block_validation(self):
        s, exam = self.seeded()
        eid, uid = exam["id"], exam["units"][0]["id"]
        s.start_custom_empty(eid)
        r = s.add_block(eid, "2026-12-07T10:00", "2026-12-07T11:00", unit_id=uid)
        self.assertEqual(r["custom_blocks"][0]["title"], exam["units"][0]["title"])
        self.assertEqual(r["custom_blocks"][0]["kind"], "study")
        with self.assertRaises(ValueError) as cm:
            s.add_block(eid, "2026-12-07T10:30", "2026-12-07T11:30", title="Clash")
        self.assertEqual(str(cm.exception), f"Overlaps with {exam['units'][0]['title']} 10:00–11:00")
        # touching edges are fine
        s.add_block(eid, "2026-12-07T11:00", "2026-12-07T12:00", title="After")
        s.add_block(eid, "2026-12-07T09:00", "2026-12-07T10:00", title="Before", kind="break")
        self.assertEqual([b["title"] for b in s.plan()][1:], [exam["units"][0]["title"], "After"])
        bad = [
            dict(start="2026-12-07T13:00", end="2026-12-07T13:00", title="t"),
            dict(start="2026-12-07T14:00", end="2026-12-07T13:00", title="t"),
            dict(start="2026-12-07T13:00", end="2026-12-07T13:04", title="t"),
            dict(start="2026-12-07T13:00", end="2026-12-07T23:01", title="t"),
            dict(start="nope", end="2026-12-07T13:00", title="t"),
            dict(start="2026-12-07T13:00", end="2026-12-07T14:00"),  # no title, no unit
            dict(start="2026-12-07T13:00", end="2026-12-07T14:00", title="t", kind="nap"),
            dict(start="2026-12-07T13:00", end="2026-12-07T14:00", unit_id="zz"),
        ]
        for kw in bad:
            with self.subTest(kw=kw):
                with self.assertRaises(ValueError):
                    s.add_block(eid, **kw)
        s.add_block(eid, "2026-12-07T13:00", "2026-12-07T13:05", title="five")
        s.add_block(eid, "2026-12-07T14:00", "2026-12-08T00:00", title="ten hours")
        # a unit of another exam is rejected
        other = s.add_exam("Physics", "2026-12-20T09:00", units=["Waves"])
        with self.assertRaises(ValueError):
            s.add_block(eid, "2026-12-07T01:00", "2026-12-07T02:00", unit_id=other["units"][0]["id"])

    def test_update_delete_shift(self):
        s, exam = self.seeded()
        eid = exam["id"]
        u0, u1 = exam["units"][0], exam["units"][1]
        s.start_custom_empty(eid)
        s.add_block(eid, "2026-12-07T10:00", "2026-12-07T11:00", unit_id=u0["id"])
        r = s.add_block(eid, "2026-12-07T12:00", "2026-12-07T13:00", title="Mine")
        a, b = [x["id"] for x in r["custom_blocks"]]
        r = s.update_block(eid, b, start="2026-12-07T11:00")  # touches a
        self.assertEqual(r["custom_blocks"][1]["start"], "2026-12-07T11:00")
        with self.assertRaises(ValueError) as cm:
            s.update_block(eid, b, start="2026-12-07T10:59")
        self.assertIn("Overlaps with", str(cm.exception))
        self.assertEqual(s.update_block(eid, b, title="Renamed", kind="revision")["custom_blocks"][1]["title"], "Renamed")
        # a block never overlaps itself
        s.update_block(eid, a, end="2026-12-07T10:45")
        # unit_id None unlinks and keeps the title; omitted keeps the link
        r = s.update_block(eid, a, title="Keep")
        self.assertEqual(r["custom_blocks"][0]["unit_id"], u0["id"])
        r = s.update_block(eid, a, unit_id=None)
        self.assertEqual((r["custom_blocks"][0]["unit_id"], r["custom_blocks"][0]["title"]), (None, "Keep"))
        r = s.update_block(eid, a, unit_id=u1["id"])
        self.assertEqual(r["custom_blocks"][0]["unit_id"], u1["id"])
        with self.assertRaises(ValueError):
            s.update_block(eid, a, unit_id="zz")
        # shift
        r = s.shift_block(eid, a, 15)
        self.assertEqual((r["custom_blocks"][0]["start"], r["custom_blocks"][0]["end"]),
                         ("2026-12-07T10:15", "2026-12-07T11:00"))
        with self.assertRaises(ValueError):
            s.shift_block(eid, a, 30)  # would overlap
        with self.assertRaises(ValueError):
            s.shift_block(eid, a, 1.5)
        s.shift_block(eid, a, -75)
        self.assertEqual(s.shift_block(eid, a, 0)["custom_blocks"][0]["start"], "2026-12-07T09:00")
        # sorted by start after edits
        starts = [x["start"] for x in s.get_state()["exams"][0]["custom_blocks"]]
        self.assertEqual(starts, sorted(starts))
        r = s.delete_block(eid, a)
        self.assertEqual([x["id"] for x in r["custom_blocks"]], [b])
        for call in (lambda: s.delete_block(eid, a), lambda: s.update_block(eid, "zz", title="x"),
                     lambda: s.shift_block(eid, "zz", 5), lambda: s.add_block("zz", "2026-12-07T10:00", "2026-12-07T11:00", title="x")):
            with self.assertRaises(ValueError):
                call()

    def test_delete_unit_unlinks_blocks(self):
        s, exam = self.seeded()
        u = exam["units"][0]
        s.start_custom_empty(exam["id"])
        s.add_block(exam["id"], "2026-12-07T10:00", "2026-12-07T11:00", unit_id=u["id"])
        s.delete_unit(exam["id"], u["id"])
        b = s.plan()[0]
        self.assertEqual((b["unit_id"], b["title"]), (None, u["title"]))

    def test_past_flag_and_today_filter(self):
        s, exam = self.seeded()
        eid = exam["id"]
        s.start_custom_empty(eid)
        s.add_block(eid, "2026-12-05T10:00", "2026-12-05T11:00", title="Yesterday")
        s.add_block(eid, "2026-12-06T09:00", "2026-12-06T10:00", title="Done today")
        s.add_block(eid, "2026-12-06T15:30", "2026-12-06T16:30", title="Now")
        s.add_block(eid, "2026-12-06T18:00", "2026-12-06T19:00", title="Later")
        plan = s.plan()
        self.assertEqual([(b["title"], b["past"]) for b in plan],
                         [("Done today", True), ("Now", False), ("Later", False)])
        self.clock.t = datetime(2026, 12, 6, 16, 30)  # end <= now counts as past
        self.assertEqual([b["past"] for b in s.plan()], [True, True, False])
        self.assertEqual(s.get_state()["plan"], s.plan())

    def test_reminders_and_ics_use_custom_blocks(self):
        s, exam = self.seeded()
        eid = exam["id"]
        s.start_custom_empty(eid)
        s.add_block(eid, "2026-12-06T09:00", "2026-12-06T10:00", title="Early")
        s.add_block(eid, "2026-12-06T15:30", "2026-12-06T16:30", title="Ongoing")
        s.add_block(eid, "2026-12-06T18:00", "2026-12-06T19:00", title="Mine, custom")
        rem = [r for r in s.reminders() if r["title"].startswith("Study")]
        self.assertEqual([r["title"] for r in rem], ["Study: Mine, custom"])
        self.assertEqual(rem[0]["at"], "2026-12-06T17:55")
        ics = s.to_ics()
        self.assertIn("Maths: Mine\\, custom", ics)
        self.assertIn("Maths: Ongoing", ics)
        self.assertNotIn("Maths: Early", ics)
        self.assertEqual(ics.count("BEGIN:VEVENT"), 3)  # 2 blocks + exam
        # still has exam eve / hour reminders
        self.assertTrue(any(r["title"] == "Maths exam in 1 hour" for r in s.reminders()))


class OldFormatTests(Base):
    def test_loads_old_file_with_defaults(self):
        old = {
            "exams": [{"id": "e1", "subject": "Maths", "folder": None, "date": "2026-12-08T10:00",
                       "units": [{"id": "u1", "title": "A", "topics": [], "done": False, "keywords": ["a"]},
                                 {"id": "u2", "title": "B", "topics": [], "done": True, "keywords": ["b"]}]}],
            "tasks": [], "sessions": [],
            "timer": {"running": False, "mode": "focus", "started": None, "elapsed_before": 0,
                      "length": 1500, "target": None, "finished": False},
            "settings": {"focus_min": 1, "break_min": 5, "day_start": "09:00", "day_end": "23:00",
                         "block_min": 90},
        }
        self.path.parent.mkdir(parents=True)
        text = json.dumps(old)
        self.path.write_text(text)
        s = self.study()
        st = s.get_state()
        self.assertEqual(self.path.read_text(), text)  # reading never rewrites
        e = st["exams"][0]
        self.assertEqual((e["plan_mode"], e["custom_blocks"], e["units_planned"]), ("auto", [], 1))
        self.assertEqual([(u["weight"], u["skip"]) for u in e["units"]], [(1.0, False)] * 2)
        self.assertEqual(st["settings"]["gap_min"], 15)
        self.assertEqual(st["plan_mode"], "auto")
        self.assertEqual({b["unit_id"] for b in st["plan"] if b["kind"] == "study"}, {"u1"})
        self.assertTrue(s.reminders())
        self.assertIn("BEGIN:VEVENT", s.to_ics())
        # old out-of-range values don't block unrelated updates
        self.assertEqual(s.update_settings(gap_min=5)["focus_min"], 1)
        s.update_unit("e1", "u1", weight=3)
        s.copy_auto_to_custom("e1")
        again = self.study().get_state()["exams"][0]
        self.assertEqual(again["plan_mode"], "custom")
        self.assertEqual(again["units"][0]["weight"], 3.0)

    def test_new_exam_has_defaults(self):
        s = self.study()
        e = s.add_exam("Phys", "2026-12-20T09:00", units=["W"])
        self.assertEqual((e["plan_mode"], e["custom_blocks"]), ("auto", []))
        self.assertEqual((e["units"][0]["weight"], e["units"][0]["skip"]), (1.0, False))
        self.assertEqual(s.get_state()["plan_mode"], "auto")



class CountUpTimerTests(unittest.TestCase):
    """Open-ended count-up focus (default) and honest minutes."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.now = [datetime(2026, 12, 8, 10, 0, 0)]
        self.s = Study(Path(self.tmp.name) / "s.json", now=lambda: self.now[0])

    def tearDown(self):
        self.tmp.cleanup()

    def tick(self, **kw):
        self.now[0] += timedelta(**kw)

    def test_countup_runs_open_ended_and_logs_minus_drift(self):
        t = self.s.timer_start(mode="focus")
        self.assertTrue(t["countup"])
        self.assertEqual(t["length"], 0)
        self.tick(minutes=95)                      # well past any countdown length
        v = self.s.timer_view()
        self.assertTrue(v["running"])
        self.assertEqual(v["elapsed"], 95 * 60)
        self.s.timer_complete(minus_sec=10 * 60)
        st = self.s.get_state()
        self.assertEqual(st["sessions"][-1]["minutes"], 85)
        self.assertEqual(st["timer_view"]["mode"], "break")

    def test_countdown_style_still_works(self):
        self.s.update_settings(focus_style="countdown", focus_min=25)
        t = self.s.timer_start(mode="focus")
        self.assertFalse(t["countup"])
        self.assertEqual(t["length"], 25 * 60)
        self.tick(minutes=26)
        self.assertEqual(self.s.timer_view()["mode"], "break")

    def test_bad_style_rejected(self):
        with self.assertRaises(ValueError):
            self.s.update_settings(focus_style="sideways")

    def test_pause_resume_countup(self):
        self.s.timer_start(mode="focus")
        self.tick(minutes=10)
        self.s.timer_pause()
        self.tick(minutes=30)
        self.assertEqual(self.s.timer_view()["elapsed"], 600)
        self.s.timer_start(mode="focus")
        self.tick(minutes=5)
        self.assertEqual(self.s.timer_view()["elapsed"], 900)


class ExamLifecycleTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.now = [datetime(2026, 12, 8, 8, 0, 0)]
        self.s = Study(Path(self.tmp.name) / "s.json", now=lambda: self.now[0])

    def tearDown(self):
        self.tmp.cleanup()

    def test_exam_is_over_three_hours_after_it_starts(self):
        self.s.add_exam("Maths", "2026-12-08T09:00")
        self.assertFalse(self.s.get_state()["exams"][0]["over"])
        self.now[0] = datetime(2026, 12, 8, 11, 59)
        self.assertFalse(self.s.get_state()["exams"][0]["over"])
        self.now[0] = datetime(2026, 12, 8, 12, 0)
        self.assertTrue(self.s.get_state()["exams"][0]["over"])
        self.assertEqual(self.s.get_state()["plan"], [])

    def test_unstarted_break_offer_expires(self):
        self.s.timer_start(mode="focus")
        self.now[0] += timedelta(minutes=30)
        self.s.timer_complete()
        self.assertEqual(self.s.timer_view()["mode"], "break")
        self.now[0] += timedelta(minutes=14)
        self.assertEqual(self.s.timer_view()["mode"], "break")
        self.now[0] += timedelta(minutes=2)
        v = self.s.timer_view()
        self.assertEqual(v["mode"], "focus")
        self.assertFalse(v["finished"])


class StudyModeTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.path = Path(self.tmp.name) / "s.json"
        self.now = [datetime(2026, 12, 8, 8, 0, 0)]
        self.s = Study(self.path, now=lambda: self.now[0])

    def tearDown(self):
        self.tmp.cleanup()

    def test_off_by_default(self):
        self.assertIsNone(self.s.get_state()["study_mode"])

    def test_on_persists_across_reload(self):
        ex = self.s.add_exam("DBMS", "2026-12-11T10:00")
        self.s.set_study_mode(ex["id"])
        again = Study(self.path, now=lambda: self.now[0])
        self.assertEqual(again.get_state()["study_mode"], ex["id"])
        again.set_study_mode(None)
        self.assertIsNone(Study(self.path, now=lambda: self.now[0]).get_state()["study_mode"])

    def test_ends_by_itself_when_the_exam_is_over(self):
        ex = self.s.add_exam("DBMS", "2026-12-08T09:00")
        self.s.set_study_mode(ex["id"])
        self.now[0] = datetime(2026, 12, 8, 11, 59)
        self.assertEqual(self.s.get_state()["study_mode"], ex["id"])
        self.now[0] = datetime(2026, 12, 8, 12, 0)
        self.assertIsNone(self.s.get_state()["study_mode"])
        with self.assertRaises(ValueError):
            self.s.set_study_mode(ex["id"])

    def test_deleting_the_exam_turns_it_off(self):
        ex = self.s.add_exam("DBMS", "2026-12-11T10:00")
        self.s.set_study_mode(ex["id"])
        self.s.delete_exam(ex["id"])
        self.assertIsNone(self.s.get_state()["study_mode"])

    def test_unknown_exam_is_refused(self):
        with self.assertRaises(ValueError):
            self.s.set_study_mode("nope")

    def test_unit_keywords_steer_file_linking(self):
        folder = Path(self.tmp.name) / "OOPS"
        folder.mkdir()
        (folder / "virtual functions notes.pdf").write_text("x")
        ex = self.s.add_exam("OOP", "2026-12-11T10:00", folder=str(folder), units=["Unit 1", "Unit 2"])
        u2 = ex["units"][1]["id"]
        self.s.update_unit(ex["id"], u2, keywords=["Virtual", "polymorphism"])
        self.assertEqual(self.s.link_files(ex["id"])[u2][0]["name"], "virtual functions notes.pdf")
        with self.assertRaises(ValueError):
            self.s.update_unit(ex["id"], u2, keywords="virtual")

    def test_exam_keeps_code_and_sources(self):
        ex = self.s.add_exam("OOP with C++", "2026-12-11T10:00", code="tcs 307", sources=["~/Clg/a.pdf"])
        self.assertEqual(ex["code"], "TCS307")
        self.assertTrue(ex["sources"][0].endswith("/Clg/a.pdf"))
        with self.assertRaises(ValueError):
            self.s.add_exam("X", "2026-12-11T10:00", sources="a.pdf")



class TriageTests(unittest.TestCase):
    """The plan aims by time left: cover all / every question / most marks."""
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.now = [datetime(2026, 12, 8, 9, 0, 0)]
        self.s = Study(Path(self.tmp.name) / "s.json", now=lambda: self.now[0])

    def tearDown(self):
        self.tmp.cleanup()

    def exam(self, date):
        ex = self.s.add_exam("OOP", date, units=["U1", "U2", "U3", "U4", "U5"])
        for u, p in zip(ex["units"], (0.2, 1.0, 0.4, 0.9, 0.1)):
            self.s.set_unit_intel(ex["id"], u["id"], priority=p, queue=[f"{u['title']} q"])
        return ex

    def view(self):
        return self.s.get_state()["exams"][0]["triage_view"]

    def test_plenty_of_time_covers_everything_in_order(self):
        self.exam("2026-12-20T10:00")
        self.assertEqual(self.view()["mode"], "all")
        first = [b["title"] for b in self.s.get_state()["plan"] if b["kind"] == "study"][:1]
        self.assertEqual(first, ["U1"])

    def test_one_day_left_keeps_your_order_but_gives_most_asked_more_time(self):
        self.exam("2026-12-09T09:00")           # 14h of study time today, 15h needed
        v = self.view()
        self.assertEqual(v["mode"], "every_question")
        plan = [b for b in self.s.get_state()["plan"] if b["kind"] == "study"]
        self.assertEqual(plan[0]["title"], "U1")            # the queue order is the user's
        self.assertEqual(len({b["unit_id"] for b in plan}), 5)
        self.assertEqual(plan[0]["focus"], ["U1 q"])
        mins = {}
        for b in plan:
            mins[b["title"]] = mins.get(b["title"], 0) + (datetime.fromisoformat(b["end"]) - datetime.fromisoformat(b["start"])).seconds // 60
        self.assertGreater(mins["U2"], mins["U1"])          # priority 1.0 vs 0.2

    def test_auto_never_leaves_units_out(self):
        self.exam("2026-12-08T15:00")           # 4h left, 2h of it revision
        v = self.view()
        self.assertEqual(v["mode"], "every_question")
        self.assertEqual(v["dropped"], [])

    def test_pinned_most_marks_keeps_only_the_best(self):
        ex = self.exam("2026-12-08T15:00")
        self.s.update_exam(ex["id"], triage="most_marks")
        v = self.view()
        titles = {b["title"] for b in self.s.get_state()["plan"] if b["kind"] == "study"}
        self.assertEqual(v["avail_min"], 240)
        self.assertEqual(titles, {"U2", "U4"})       # 240 min / 90 per unit -> the 2 best
        self.assertEqual(len(v["dropped"]), 3)

    def test_pinned_mode_and_validation(self):
        ex = self.exam("2026-12-20T10:00")
        self.s.update_exam(ex["id"], triage="most_marks")
        self.assertEqual(self.view()["mode"], "most_marks")
        with self.assertRaises(ValueError):
            self.s.update_exam(ex["id"], triage="vibes")

    def test_ai_priorities_win_over_heuristic(self):
        ex = self.exam("2026-12-20T10:00")
        u = ex["units"][0]["id"]
        self.s.set_unit_intel(ex["id"], u, priority=0.95, source="ai")
        self.s.set_unit_intel(ex["id"], u, priority=0.1, source="pyq")
        unit = self.s.get_state()["exams"][0]["units"][0]
        self.assertEqual((unit["priority"], unit["intel_source"]), (0.95, "ai"))
        self.assertEqual(self.view()["source"], "ai")
        with self.assertRaises(ValueError):
            self.s.set_unit_intel(ex["id"], u, priority=2, source="ai")


class TargetMinutesTests(unittest.TestCase):
    """You can set a unit's hours yourself; the planner keeps them and shares the rest."""
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.now = [datetime(2026, 12, 8, 9, 0, 0)]
        self.s = Study(Path(self.tmp.name) / "s.json", now=lambda: self.now[0])
        self.ex = self.s.add_exam("OOP", "2026-12-12T10:00", units=["U1", "U2", "U3"])

    def tearDown(self):
        self.tmp.cleanup()

    def minutes(self):
        out = {}
        for b in self.s.get_state()["plan"]:
            if b["kind"] == "study":
                out[b["title"]] = out.get(b["title"], 0) + int((datetime.fromisoformat(b["end"]) - datetime.fromisoformat(b["start"])).total_seconds() // 60)
        return out

    def test_set_hours_are_kept_exactly(self):
        u = self.ex["units"][0]["id"]
        self.s.update_unit(self.ex["id"], u, target_min=120)
        m = self.minutes()
        self.assertEqual(m["U1"], 120)
        self.assertGreater(m["U2"], 120)          # the rest of the time goes to the others

    def test_zero_goes_back_to_automatic_and_bad_values_refused(self):
        u = self.ex["units"][0]["id"]
        self.s.update_unit(self.ex["id"], u, target_min=60)
        self.s.update_unit(self.ex["id"], u, target_min=0)
        self.assertNotIn("target_min", self.s.get_state()["exams"][0]["units"][0])
        with self.assertRaises(ValueError):
            self.s.update_unit(self.ex["id"], u, target_min=5)



class TaskExtrasTests(Base):
    """kind/flag/order/steps/repeat/from_session on tasks, and the old-file migration."""
    def test_defaults_and_new_fields(self):
        s = self.study()
        a = s.add_task("A")
        self.assertEqual((a["kind"], a["flag"], a["steps"], a["repeat"], a["from_session"], a["order"]),
                         ("task", False, [], None, None, 1.0))
        b = s.add_task("B", flag=True, steps=["one", "two"], from_session="sess1",
                       repeat={"every": "week", "n": 2})
        self.assertEqual(b["order"], 2.0)
        self.assertEqual([x["title"] for x in b["steps"]], ["one", "two"])
        self.assertTrue(all(not x["done"] and x["id"] for x in b["steps"]))
        self.assertEqual((b["flag"], b["from_session"], b["repeat"]), (True, "sess1", {"every": "week", "n": 2}))
        got = {t["id"]: t for t in self.study().get_state()["tasks"]}[b["id"]]
        self.assertEqual(got["steps"], b["steps"])

    def test_idea_has_no_due(self):
        s = self.study()
        i = s.add_task("Dark mode", kind="idea", due="2026-12-10T10:00")
        self.assertEqual((i["kind"], i["due"]), ("idea", None))
        t = s.add_task("Write", due="2026-12-10T10:00")
        self.assertIsNone(s.update_task(t["id"], kind="idea")["due"])
        self.assertIsNone(s.update_task(t["id"], due="2026-12-11T10:00")["due"])
        self.assertEqual(s.update_task(t["id"], kind="task", due="2026-12-11T10:00")["due"], "2026-12-11T10:00")

    def test_validation(self):
        s = self.study()
        t = s.add_task("A")
        for bad in ({"kind": "note"}, {"flag": "yes"}, {"repeat": {"every": "year"}},
                    {"repeat": {"every": "day", "n": 0}}, {"repeat": {"every": "day", "n": 53}},
                    {"repeat": "daily"}, {"order": "1"}, {"order": True}, {"from_session": "x"}, {"steps": ["a"]}):
            with self.assertRaises(ValueError, msg=bad):
                s.update_task(t["id"], **bad)
        with self.assertRaises(ValueError):
            s.add_task("B", steps=["ok", "  "])
        with self.assertRaises(ValueError):
            s.add_task("B", steps="one")
        self.assertEqual(len(s.get_state()["tasks"]), 1)       # failed adds roll back
        self.assertEqual(s.update_task(t["id"], order=7, flag=True, repeat={"every": "day"})["repeat"],
                         {"every": "day", "n": 1})

    def test_reorder(self):
        s = self.study()
        a, b, c = (s.add_task(x) for x in "ABC")
        s.reorder_tasks([c["id"], a["id"]])
        order = {t["title"]: t["order"] for t in s.get_state()["tasks"]}
        self.assertEqual(order, {"A": 2.0, "B": 2.0, "C": 1.0})
        self.assertEqual(s.add_task("D")["order"], 3.0)
        with self.assertRaises(ValueError):
            s.reorder_tasks([a["id"], a["id"]])
        with self.assertRaises(ValueError):
            s.reorder_tasks(["nope"])

    def test_steps_ops(self):
        s = self.study()
        t = s.add_task("A")
        r = s.add_step(t["id"], "first")
        sid = r["steps"][0]["id"]
        self.assertEqual(s.update_step(t["id"], sid, done=True)["steps"][0]["done"], True)
        self.assertEqual(s.update_step(t["id"], sid, title="renamed")["steps"][0]["title"], "renamed")
        self.assertEqual(s.get_state()["tasks"][0]["status"], "todo")   # steps don't complete the task
        with self.assertRaises(ValueError):
            s.update_step(t["id"], "nope", done=True)
        with self.assertRaises(ValueError):
            s.update_step(t["id"], sid, done="yes")
        self.assertEqual(s.delete_step(t["id"], sid)["steps"], [])

    def test_repeat_spawns_next(self):
        s = self.study()   # now: Sun 2026-12-06 16:00
        t = s.add_task("Gym", due="2026-12-04T18:00", project="Life", flag=True, steps=["warm up"],
                       repeat={"every": "weekday", "n": 1})
        s.update_step(t["id"], t["steps"][0]["id"], done=True)
        r = s.update_task(t["id"], status="done")
        nxt = r["next"]
        self.assertEqual(r["status"], "done")
        self.assertEqual(nxt["due"], "2026-12-07T18:00")       # Fri -> Mon
        self.assertEqual((nxt["title"], nxt["project"], nxt["flag"], nxt["repeat"], nxt["status"]),
                         ("Gym", "Life", True, {"every": "weekday", "n": 1}, "todo"))
        self.assertEqual([(x["title"], x["done"]) for x in nxt["steps"]], [("warm up", False)])
        self.assertEqual(len(s.get_state()["tasks"]), 2)
        s.update_task(t["id"], status="todo")
        self.assertNotIn("next", s.update_task(t["id"], status="done"))   # no duplicate next copy
        self.assertEqual(len(s.get_state()["tasks"]), 2)
        self.assertNotIn("next", s.update_task(s.add_task("Plain")["id"], status="done"))

    def test_repeat_rules(self):
        from stack_study import _advance
        d = dt("2026-01-31T09:00")
        self.assertEqual(_advance(d, {"every": "month", "n": 1}), dt("2026-02-28T09:00"))
        self.assertEqual(_advance(d, {"every": "month", "n": 11}), dt("2026-12-31T09:00"))
        self.assertEqual(_advance(d, {"every": "month", "n": 12}), dt("2027-01-31T09:00"))
        self.assertEqual(_advance(d, {"every": "day", "n": 3}), dt("2026-02-03T09:00"))
        self.assertEqual(_advance(d, {"every": "week", "n": 2}), dt("2026-02-14T09:00"))
        self.assertEqual(_advance(dt("2026-12-11T09:00"), {"every": "weekday", "n": 2}), dt("2026-12-15T09:00"))
        s = self.study()
        t = s.add_task("No due", repeat={"every": "day", "n": 1})
        self.assertEqual(s.update_task(t["id"], status="done")["next"]["due"], "2026-12-07T16:00")

    def test_old_file_defaults_and_idea_migration_once(self):
        old = {"exams": [], "tasks": [
            {"id": "t1", "title": "Idea: dark mode", "status": "todo", "due": "2026-12-09T10:00", "exam_id": None,
             "unit_id": None, "files": [], "created": "2026-12-01T10:00", "done_at": None},
            {"id": "t2", "title": "IDEA:  sync", "status": "doing", "due": None, "exam_id": None,
             "unit_id": None, "files": [], "created": "2026-12-01T10:00", "done_at": None},
            {"id": "t3", "title": "Idea: shipped", "status": "done", "due": None, "exam_id": None,
             "unit_id": None, "files": [], "created": "2026-12-01T10:00", "done_at": "2026-12-02T10:00"},
            {"id": "t4", "title": "Ideally later", "status": "todo", "due": None, "exam_id": None,
             "unit_id": None, "files": [], "created": "2026-12-01T10:00", "done_at": None}]}
        self.path.parent.mkdir(parents=True)
        self.path.write_text(json.dumps(old))
        s = self.study()
        ts = {t["id"]: t for t in s.get_state()["tasks"]}
        self.assertEqual((ts["t1"]["kind"], ts["t1"]["title"], ts["t1"]["due"]), ("idea", "dark mode", None))
        self.assertEqual((ts["t2"]["kind"], ts["t2"]["title"]), ("idea", "sync"))
        self.assertEqual((ts["t3"]["kind"], ts["t3"]["title"]), ("task", "Idea: shipped"))
        self.assertEqual((ts["t4"]["kind"], ts["t4"]["title"]), ("task", "Ideally later"))
        self.assertEqual([ts[i]["order"] for i in ("t1", "t2", "t3", "t4")], [1.0, 2.0, 3.0, 4.0])
        self.assertEqual((ts["t1"]["flag"], ts["t1"]["steps"], ts["t1"]["repeat"]), (False, [], None))
        s.add_task("Idea: new one")                          # after the migration, titles are left alone
        again = {t["title"]: t["kind"] for t in self.study().get_state()["tasks"]}
        self.assertEqual(again["Idea: new one"], "task")
        self.assertTrue(json.loads(self.path.read_text())["ideas_migrated"])

    def test_tasks_digest(self):
        from stack_study import tasks_digest
        s = self.study()
        s.add_task("Done one", project="OffPay", status="done")
        s.add_task("Idea", project="OffPay", kind="idea")
        s.add_task("Other", project="College")
        self.assertEqual(tasks_digest(s.get_state()["tasks"], "OffPay"), "")
        ids = [s.add_task(f"T{i}", project="OffPay")["id"] for i in range(7)]
        s.update_task(ids[6], flag=True)
        text = tasks_digest(s.get_state()["tasks"], "offpay")
        lines = text.splitlines()
        self.assertEqual(len(lines), 6)
        self.assertIn("Open Stack tasks for offpay", lines[0])
        self.assertIn("stack_update_task", lines[0])
        self.assertEqual(lines[1], f"[{ids[6]}] T6")
        self.assertEqual(tasks_digest(s.get_state()["tasks"], None), "")

    def test_app_ops_whitelisted(self):
        src = (Path(__file__).resolve().parent / "sorter_app.py").read_text()
        for op in ("reorder_tasks", "add_step", "update_step", "delete_step"):
            self.assertIn(f'"{op}"', src[src.index("STUDY_OPS = {"):src.index("}", src.index("STUDY_OPS = {"))])


class McpTaskToolTests(Base):
    """stack_mcp's task tools against a temp study file (no real data touched)."""
    def setUp(self):
        super().setUp()
        import importlib.util
        import os
        spec = importlib.util.spec_from_file_location("stack_mcp_t", Path(__file__).resolve().parent / "stack_mcp.py")
        self.mcp = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.mcp)
        self.mcp.DATA = self.path
        self.mcp.AGENTS_JSON = self.dir / "agents.json"
        self.mcp.AGENTS_JSON.write_text(json.dumps({"sessions": {
            "s1": {"id": "s1", "pid": os.getppid(), "status": "working", "updated": 5}}}))

    def test_add_sets_from_session_and_steps(self):
        self.mcp.t_add_task("Fix login", project="OffPay", steps=["repro", "patch"], flag=True)
        self.mcp.t_add_plan("OffPay", ["a", {"title": "b"}])
        ts = self.study().get_state()["tasks"]
        self.assertEqual([t["from_session"] for t in ts], ["s1", "s1", "s1"])
        self.assertEqual(len(ts[0]["steps"]), 2)
        self.mcp.AGENTS_JSON.write_text("{}")
        self.mcp.t_add_task("No session")
        self.assertIsNone(self.study().get_state()["tasks"][-1]["from_session"])

    def test_update_ticks_steps_and_closes(self):
        self.mcp.t_add_task("Fix login", steps=["repro", "patch"], due="2026-12-07T10:00")
        t = self.study().get_state()["tasks"][0]
        out = self.mcp.t_update_task("Fix login", steps_done=["repro", t["steps"][1]["id"]], status="done")
        self.assertIn("steps 2/2", out)
        t = self.study().get_state()["tasks"][0]
        self.assertEqual((t["status"], [x["done"] for x in t["steps"]]), ("done", [True, True]))
        with self.assertRaises(ValueError):
            self.mcp.t_update_task("Fix login", steps_done=["nope"])
        self.study().update_task(t["id"], status="todo", repeat={"every": "day"})
        self.assertIn("Next repeat", self.mcp.t_update_task(t["id"], status="done"))

    def test_tool_descriptions(self):
        tools = {t["name"]: t for t in self.mcp.handle({"id": 1, "method": "tools/list"})["result"]["tools"]}
        for name in ("stack_add_task", "stack_add_plan", "stack_update_task"):
            self.assertIn("mark it done (and tick its steps)", tools[name]["description"])
        self.assertIn("steps_done", tools["stack_update_task"]["inputSchema"]["properties"])



class HookDigestTests(Base):
    """stack_hook.py at SessionStart prints this project's open tasks (run with a temp HOME)."""
    def run_hook(self, cwd, **env):
        import os
        import subprocess
        e = {**{k: v for k, v in os.environ.items() if k not in ("STACK_REPLY", "STACK_INTERNAL")},
             "HOME": str(self.dir), **env}
        payload = json.dumps({"hook_event_name": "SessionStart", "session_id": "s1", "cwd": cwd})
        return subprocess.run([sys.executable, str(Path(__file__).resolve().parent / "stack_hook.py")],
                              input=payload, capture_output=True, text=True, env=e, timeout=30).stdout

    def test_prints_open_tasks_for_project(self):
        cfg = self.dir / ".config" / "downloads-sorter"
        cfg.mkdir(parents=True)
        root = self.dir / "code" / "offpay"
        (cfg / "config.toml").write_text(f'[[projects]]\nname = "OffPay"\nroot = "{root}"\n')
        s = Study(cfg / "study.json", now=self.clock)
        self.assertEqual(self.run_hook(str(root)), "")
        t = s.add_task("Fix login", project="OffPay")
        s.add_task("Elsewhere", project="College")
        out = self.run_hook(str(root / "src"))
        self.assertIn("Open Stack tasks for OffPay", out)
        self.assertIn(f"[{t['id']}] Fix login", out)
        self.assertNotIn("Elsewhere", out)
        self.assertEqual(self.run_hook(str(root), STACK_INTERNAL="1"), "")


if __name__ == "__main__":
    unittest.main()
