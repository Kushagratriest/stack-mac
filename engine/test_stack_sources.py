import tempfile
import unittest
from datetime import datetime
from pathlib import Path

from stack_sources import Sources

NOW = datetime(2026, 12, 6, 10, 0)


class Base(unittest.TestCase):
    def setUp(self):
        self._td = tempfile.TemporaryDirectory()
        self.addCleanup(self._td.cleanup)
        self.root = Path(self._td.name)
        self.data = self.root / "data"
        self.tasks = self.root / "repo" / "docs" / "tasks"
        self.tasks.mkdir(parents=True)
        self.s = Sources(self.data, now=lambda: NOW)

    def write(self, name, text):
        (self.tasks / name).write_text(text, encoding="utf-8")

    def scan(self):
        return self.s.scan_task_docs(self.tasks, "Proj")

    def by_title(self, items):
        return {i["title"]: i for i in items}


class TaskDocTests(Base):
    def test_frontmatter_done_skipped(self):
        self.write("0001-a.md", "---\nstatus: done\ntitle: A\n---\n# A\n")
        self.assertEqual(self.scan(), [])

    def test_in_progress_included_with_status(self):
        self.write("0002-b.md", "# Thing B\n\nStatus: In progress\n")
        [it] = self.scan()
        self.assertEqual(it["status"], "In progress")
        self.assertEqual(it["kind"], "taskdoc")
        self.assertEqual(it["project"], "Proj")
        self.assertIsNone(it["due"])
        self.assertIsNone(it["source"]["line"])
        self.assertEqual(it["source"]["label"], "docs/tasks/0002-b.md")

    def test_finished_words(self):
        for i, w in enumerate(["Done", "complete", "Completed", "shipped", "merged",
                               "closed", "cancelled", "wontfix", "Won't fix"]):
            self.write(f"x{i}.md", f"# T{i}\n**Status:** {w}\n")
        self.assertEqual(self.scan(), [])

    def test_bold_status_variants(self):
        self.write("a.md", "# A\n- **Status:** in-review (device test)\n")
        self.write("b.md", "# B\n**Status**: todo\n")
        self.write("c.md", "# C\n| Status | blocked on x |\n")
        t = self.by_title(self.scan())
        self.assertTrue(t["A"]["status"].startswith("in-review"))
        self.assertEqual(t["B"]["status"], "todo")
        self.assertEqual(t["C"]["status"], "blocked on x")

    def test_done_with_trailing_note_skipped_despite_working_header(self):
        self.write("0023-p.md", "> Status: WORKING\n> Owner: K\n\n# Task 0023 — Inv\n\n"
                                "- **Status:** done (inventory only)\n")
        self.assertEqual(self.scan(), [])

    def test_blockquote_status_is_fallback(self):
        self.write("a.md", "> Status: WORKING\n\n# A\n")
        [it] = self.scan()
        self.assertEqual(it["status"], "WORKING")

    def test_template_status_options_ignored(self):
        self.write("a.md", "# A\n- **Status:** todo | in-progress | in-review | done | blocked\n")
        [it] = self.scan()
        self.assertIsNone(it["status"])

    def test_template_and_readme_skipped(self):
        self.write("TEMPLATE.md", "# Task <ID>\n")
        self.write("template-x.md", "# t\n")
        self.write("README.md", "# readme\n")
        self.write("readme.md", "# readme\n")
        self.write("notes.txt", "# no\n")
        self.write("real.md", "# Real\n")
        self.assertEqual([i["title"] for i in self.scan()], ["Real"])

    def test_non_recursive(self):
        (self.tasks / "done").mkdir()
        (self.tasks / "done" / "old.md").write_text("# Old\n")
        self.assertEqual(self.scan(), [])

    def test_backlog_checkboxes(self):
        self.write("BACKLOG.md",
                   "# Backlog\n\n- [ ] Fix signing (`a/b.gradle`)\n- [x] Already done\n"
                   "- [ ] **Security:** leak in log\n* [ ] Star bullet\n  - [ ] nested\n"
                   "- plain bullet\n- [X] caps done\n")
        items = self.scan()
        self.assertEqual({i["kind"] for i in items}, {"backlog"})
        titles = sorted(i["title"] for i in items)
        self.assertEqual(titles, ["Fix signing (a/b.gradle)", "Security: leak in log",
                                  "Star bullet", "nested"])
        fs = [i for i in items if i["title"].startswith("Fix")][0]
        self.assertEqual(fs["source"]["line"], 3)
        self.assertEqual(fs["source"]["label"], "docs/tasks/BACKLOG.md")

    def test_backlog_long_item_truncated(self):
        self.write("BACKLOG.md", "- [ ] " + "word " * 100 + "\n")
        [it] = self.scan()
        self.assertLessEqual(len(it["title"]), 140)

    def test_heading_prefix_formats(self):
        self.write("a.md", "# Task 0023 — Payment path inventory\n")
        self.write("b.md", "# Task 0016: OTP login\n")
        self.write("c.md", "# 0042 - Plain id\n")
        self.write("d.md", "# No id heading\n")
        self.write("e.md", "text\n## Second level first\n# Later\n")
        t = self.by_title(self.scan())
        self.assertIn("0023 · Payment path inventory", t)
        self.assertIn("0016 · OTP login", t)
        self.assertIn("0042 · Plain id", t)
        self.assertIn("No id heading", t)
        self.assertIn("Second level first", t)

    def test_stem_fallback(self):
        self.write("0023-payment-path_inventory.md", "no heading here\n")
        self.write("my-notes.md", "")
        t = self.by_title(self.scan())
        self.assertIn("0023 · Payment path inventory", t)
        self.assertIn("My notes", t)

    def test_due_variants(self):
        self.write("a.md", "---\ndue: 2026-12-12\n---\n# A\n")
        self.write("b.md", "# B\n\nDeadline: 12 Dec 2026\n")
        self.write("c.md", "# C\n\nTarget: Dec 15\n")
        self.write("d.md", "# D\n- **Due:** 20/12/2026\n")
        self.write("e.md", "# E\n| Due | 2026-12-31 |\n")
        self.write("f.md", "# F\nDue: sometime\n")
        t = self.by_title(self.scan())
        self.assertEqual(t["A"]["due"], "2026-12-12T18:00")
        self.assertEqual(t["B"]["due"], "2026-12-12T18:00")
        self.assertEqual(t["C"]["due"], "2026-12-15T18:00")
        self.assertEqual(t["D"]["due"], "2026-12-20T18:00")
        self.assertEqual(t["E"]["due"], "2026-12-31T18:00")
        self.assertIsNone(t["F"]["due"])

    def test_frontmatter_title_when_no_heading(self):
        self.write("a.md", "---\ntitle: FM Title\nstatus: open\n---\nbody\n")
        [it] = self.scan()
        self.assertEqual(it["title"], "FM Title")

    def test_odd_files(self):
        self.write("empty.md", "")
        self.write("ws.md", "\n\n   \n")
        (self.tasks / "bin.md").write_bytes(b"\xff\xfe\x00# \x80\n")
        self.write("unterminated.md", "---\nstatus: done\n# no end\n")
        (self.tasks / "dir.md").mkdir()
        items = self.scan()
        # empty, whitespace-only, binary; the unterminated "front-matter" still
        # carries a "status: done" line, so it is skipped as finished
        self.assertEqual(len(items), 3)

    def test_missing_folder(self):
        self.assertEqual(self.s.scan_task_docs(self.root / "nope", "P"), [])

    def test_stable_ids_across_rescans_and_instances(self):
        self.write("a.md", "# A\n")
        self.write("BACKLOG.md", "- [ ] one\n- [ ] two\n")
        ids1 = sorted(i["id"] for i in self.scan())
        ids2 = sorted(i["id"] for i in
                      Sources(self.root / "other", now=lambda: NOW).scan_task_docs(self.tasks, "Q"))
        self.assertEqual(ids1, ids2)
        self.assertEqual(len(set(ids1)), 3)

    def test_item_shape(self):
        self.write("a.md", "# A\n")
        [it] = self.scan()
        self.assertEqual(set(it), {"id", "kind", "title", "due", "project", "source",
                                   "reason", "status"})
        self.assertEqual(set(it["source"]), {"path", "line", "label"})
        self.assertTrue(it["reason"])


def doc(text, name="Assignment 3.pdf", path="/x/Assignment 3.pdf"):
    return [{"path": path, "name": name, "text": text}]


class DeadlineTests(Base):
    def dl(self, text, **kw):
        return self.s.scan_deadlines(doc(text, **kw))

    def one(self, text):
        items = self.dl(text)
        self.assertEqual(len(items), 1, items)
        return items[0]

    def test_numeric_formats(self):
        for txt in ["Submit by 12/12/2026", "Submit by 12-12-26", "Submit by 12.12.2026",
                    "Submit by 2026-12-12"]:
            self.assertEqual(self.one(txt)["due"], "2026-12-12T18:00", txt)

    def test_named_formats(self):
        for txt in ["Submit by 12 Dec 2026", "Submit by Dec 12, 2026",
                    "Submit by 12th December 2026", "Submit by December 12th, 2026",
                    "Last date of submission: 12 December, 2026"]:
            self.assertEqual(self.one(txt)["due"], "2026-12-12T18:00", txt)

    def test_yearless_rolls_forward(self):
        self.assertEqual(self.one("Submit by 12th December")["due"], "2026-12-12T18:00")
        self.assertEqual(self.one("Deadline 12 December")["due"], "2026-12-12T18:00")
        # today (2026-12-06) is on/after
        self.assertEqual(self.one("Due 6 Dec")["due"], "2026-12-06T18:00")
        # earlier in the year -> next year
        self.assertEqual(self.one("Quiz on 3 Feb")["due"], "2027-02-03T18:00")

    def test_old_dates_ignored(self):
        self.assertEqual(self.dl("Submit by 12/12/2023"), [])
        self.assertEqual(self.dl("Submit by 01/08/2026"), [])  # > 14 days ago
        self.assertEqual(len(self.dl("Submit by 25/11/2026")), 1)   # 11 days ago: kept
        self.assertEqual(self.dl("Submit by 20/11/2026"), [])       # 16 days ago

    def test_document_dates_ignored(self):
        text = ("Printed on 01/12/2026\nIssued: 3 Dec 2026\nDate of issue: 03/12/2026\n"
                "Dated 04-12-2026\nEnd Semester Examination Dec 2023\n"
                "Examination December 2026 header\n")
        self.assertEqual(self.dl(text), [])

    def test_doc_date_and_deadline_same_line(self):
        items = self.dl("Issued 2 Dec 2026. Submit by 15 Dec 2026")
        self.assertEqual([i["due"] for i in items], ["2026-12-15T18:00"])

    def test_keyword_title_mapping(self):
        self.assertEqual(self.one("Assignment due 12 Dec 2026")["title"], "Submit Assignment 3")
        self.assertEqual(self.one("Submission deadline: 12 Dec 2026")["title"],
                         "Submit Assignment 3")
        self.assertEqual(self.one("Last date 12 Dec 2026")["title"], "Submit Assignment 3")
        self.assertEqual(self.one("on or before 12 Dec 2026")["title"], "Submit Assignment 3")
        self.assertEqual(self.one("Mid-sem exam on 12 Dec 2026")["title"], "Exam: Assignment 3")
        self.assertEqual(self.one("Viva on 12 Dec 2026")["title"], "Viva: Assignment 3")
        self.assertEqual(self.one("Quiz 12 Dec 2026")["title"], "Quiz: Assignment 3")
        self.assertEqual(self.one("Presentation: 12 Dec 2026")["title"],
                         "Presentation: Assignment 3")

    def test_two_dates_two_keywords(self):
        items = self.dl("Submit report by 12 Dec 2026; viva on 20 Dec 2026")
        t = {i["title"]: i["due"] for i in items}
        self.assertEqual(t, {"Submit Assignment 3": "2026-12-12T18:00",
                             "Viva: Assignment 3": "2026-12-20T18:00"})

    def test_no_keyword_no_item(self):
        self.assertEqual(self.dl("Lecture notes 12 Dec 2026"), [])
        self.assertEqual(self.dl("The latest testing results 12 Dec 2026"), [])

    def test_keyword_on_previous_line(self):
        it = self.one("Submission deadline:\n12 Dec 2026")
        self.assertEqual(it["source"]["line"], 2)

    def test_reason_and_source(self):
        long = "Please submit the signed report by 12 Dec 2026 " + "x" * 200
        it = self.one(long)
        self.assertLessEqual(len(it["reason"].strip("“”")), 80)
        self.assertIn("submit", it["reason"])
        self.assertEqual(it["source"], {"path": "/x/Assignment 3.pdf", "line": 1,
                                        "label": "Assignment 3.pdf"})
        self.assertEqual(it["kind"], "deadline")
        self.assertIsNone(it["project"])
        self.assertIsNone(it["status"])

    def test_stable_ids_and_dedupe(self):
        text = "Submit by 12 Dec 2026\nSubmit by 14 Dec 2026\n"
        a = self.dl(text)
        b = self.dl(text)
        self.assertEqual(len(a), 1)
        self.assertEqual(a[0]["id"], b[0]["id"])
        self.assertEqual(a[0]["due"], "2026-12-12T18:00")
        other = self.dl("Submit by 12 Dec 2026", path="/y/other.pdf", name="other.pdf")
        self.assertNotEqual(other[0]["id"], a[0]["id"])

    def test_odd_input(self):
        self.assertEqual(self.s.scan_deadlines([]), [])
        self.assertEqual(self.s.scan_deadlines(
            [{"path": "p", "name": "n", "text": ""}, {"text": None}, {}, "junk"]), [])
        self.assertEqual(self.dl("Submit by 31/02/2026 and 99/99/9999"), [])
        self.assertEqual(self.dl("Submit by 12 Dec 2026\r\n\x00\x0c garbage �"
                                 )[0]["due"], "2026-12-12T18:00")


class PersistenceTests(Base):
    def items(self):
        self.write("a.md", "# A\nDue: 2026-12-20\n")
        self.write("b.md", "# B\nDue: 2026-12-10\n")
        self.write("c.md", "# C\n")
        self.write("d.md", "# A2\n")
        return self.scan()

    def test_sorted_due_then_title_none_last(self):
        out = self.s.suggestions(self.items())
        self.assertEqual([i["title"] for i in out], ["B", "A", "A2", "C"])

    def test_accept_dismiss_filter_and_persist(self):
        items = self.items()
        ids = {i["title"]: i["id"] for i in items}
        self.s.accept(ids["A"])
        self.s.dismiss(ids["B"])
        s2 = Sources(self.data, now=lambda: NOW)
        self.assertEqual([i["title"] for i in s2.suggestions(items)], ["A2", "C"])
        self.assertTrue((self.data / "sources.json").exists())

    def test_reset_restores(self):
        items = self.items()
        sid = items[0]["id"]
        self.s.dismiss(sid)
        self.assertEqual(len(self.s.suggestions(items)), 3)
        self.s.reset(sid)
        self.assertEqual(len(Sources(self.data, now=lambda: NOW).suggestions(items)), 4)

    def test_accept_then_dismiss_moves_and_no_duplicates(self):
        sid = "taskdoc-x"
        self.s.accept(sid)
        self.s.accept(sid)
        self.s.dismiss(sid)
        import json
        st = json.loads((self.data / "sources.json").read_text())
        self.assertEqual(st["accepted"], [])
        self.assertEqual(st["dismissed"], [sid])

    def test_corrupt_state_file_tolerated(self):
        self.data.mkdir()
        (self.data / "sources.json").write_text("{not json")
        items = self.items()
        self.assertEqual(len(self.s.suggestions(items)), 4)
        self.s.accept(items[0]["id"])
        self.assertEqual(len(self.s.suggestions(items)), 3)
        (self.data / "sources.json").write_text('["wrong shape"]')
        self.assertEqual(len(self.s.suggestions(items)), 4)

    def test_suggestions_does_not_mutate_input(self):
        items = self.items()
        before = [dict(i) for i in items]
        self.s.suggestions(items)
        self.assertEqual(items, before)

    def test_deadlines_flow_through_filter(self):
        ds = self.s.scan_deadlines(doc("Submit by 12 Dec 2026"))
        self.s.dismiss(ds[0]["id"])
        self.assertEqual(self.s.suggestions(ds), [])


if __name__ == "__main__":
    unittest.main()
