import sys
import tempfile
import unittest
from datetime import datetime, timedelta
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from stack_focus import Focus  # noqa: E402


class Clock:
    def __init__(self):
        self.t = datetime(2026, 12, 8, 10, 0, 0)

    def __call__(self):
        return self.t

    def add(self, **kw):
        self.t += timedelta(**kw)


class FocusTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.clock = Clock()
        self.f = Focus(Path(self.tmp.name) / "focus.json", now=self.clock)

    def tearDown(self):
        self.tmp.cleanup()

    def test_requires_title(self):
        with self.assertRaises(ValueError):
            self.f.start("  ")

    def test_count_up_and_drift_breakdown(self):
        self.f.start("Pitch deck", task_id="t1")
        self.clock.add(minutes=20)
        self.f.event("drift", "start", "YouTube")
        self.clock.add(minutes=4)
        self.f.event("drift", "end", "YouTube")
        self.clock.add(minutes=10)
        self.f.event("drift", "start", "Instagram")
        self.clock.add(minutes=2)
        v = self.f.view()["active"]
        self.assertEqual(v["elapsed"], 36 * 60)
        self.assertEqual(v["drift"], 6 * 60)
        s = self.f.stop(note="slides 1-6")
        self.assertEqual(s["focused_sec"], 30 * 60)
        self.assertEqual(s["drift_by"], {"YouTube": 240, "Instagram": 120})
        self.assertEqual(s["task_id"], "t1")
        self.assertIsNone(self.f.view()["active"])

    def test_away_counts_as_focus_or_break(self):
        self.f.start("Unit 3")
        self.clock.add(minutes=10)
        self.f.event("away", "start")
        self.clock.add(minutes=8)
        self.f.event("away", "end")
        self.clock.add(minutes=2)
        s = self.f.stop(away_as="focus")
        self.assertEqual(s["focused_sec"], 20 * 60)
        self.assertEqual(s["away_sec"], 8 * 60)
        self.f.start("Unit 4")
        self.clock.add(minutes=10)
        self.f.event("away", "start")
        self.clock.add(minutes=8)
        s = self.f.stop(away_as="break")
        self.assertEqual(s["focused_sec"], 10 * 60)
        self.assertEqual(s["break_sec"], 8 * 60)

    def test_breaks_excluded_and_spans_dont_overlap(self):
        self.f.start("Lab record")
        self.clock.add(minutes=5)
        self.f.event("drift", "start", "Discord")
        self.clock.add(minutes=1)
        self.f.event("break", "start")          # closes the drift span first
        self.clock.add(minutes=10)
        self.f.event("break", "end")
        self.clock.add(minutes=4)
        s = self.f.stop()
        self.assertEqual(s["drift_sec"], 60)
        self.assertEqual(s["break_sec"], 600)
        self.assertEqual(s["focused_sec"], 9 * 60)

    def test_tiny_drift_ignored_and_repeat_start_idempotent(self):
        self.f.start("Reading")
        self.f.event("drift", "start", "YouTube")
        self.clock.add(seconds=3)
        self.f.event("drift", "end", "YouTube")
        self.f.event("drift", "start", "X")
        self.f.event("drift", "start", "X")
        self.clock.add(minutes=1)
        s = self.f.stop()
        self.assertEqual(s["drift_by"], {"X": 60})

    def test_new_start_replaces_running_session(self):
        self.f.start("A")
        self.clock.add(minutes=5)
        self.f.start("B")
        self.assertEqual(self.f.data["sessions"][-1]["outcome"], "replaced")
        self.assertEqual(self.f.view()["active"]["title"], "B")

    def test_today_and_log(self):
        self.f.start("A"); self.clock.add(minutes=25); self.f.stop()
        self.f.start("B"); self.clock.add(minutes=15); self.f.stop()
        t = self.f.today()
        self.assertEqual(t["sessions"], 2)
        self.assertEqual(t["focused_sec"], 40 * 60)
        self.assertEqual([s["title"] for s in self.f.log()], ["B", "A"])

    def test_settings_validation_and_persistence(self):
        self.f.update_settings(apps=["YouTube ", "", "Discord"], idle_min=99, watch_tabs=1)
        self.assertEqual(self.f.settings()["apps"], ["YouTube", "Discord"])
        self.assertEqual(self.f.settings()["idle_min"], 60)
        with self.assertRaises(ValueError):
            self.f.update_settings(nope=1)
        f2 = Focus(self.f.path, now=self.clock)
        self.assertTrue(f2.settings()["watch_tabs"])

    def test_stop_without_session(self):
        with self.assertRaises(ValueError):
            self.f.stop()


if __name__ == "__main__":
    unittest.main()
