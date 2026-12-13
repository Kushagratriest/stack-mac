import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import stack_syllabus as S  # noqa: E402

FIXTURE = "/private/tmp/claude-501/s/312708570769/scratchpad/syllabus_ocr.txt"


def _load():
    try:
        with open(FIXTURE, encoding="utf-8") as f:
            return f.read()
    except OSError:
        return None


REAL = _load()
needs_real = unittest.skipIf(REAL is None, "real OCR fixture not available")

TMA_INLINE = """--- page 14
GRAPHIC ERA (DEEMED TO BE UNIVERSITY), DEHRADUN
Subject Code:
TMA 316
Course Title:
Discrete Structures and
Combinatorics
2.
Contact Hours:
10.
Details of the Course:
SL.
NO.
Contents
Contact
Hours
1
Unit 1:
Relations and Functions:
Review of Sets,
11
--- page 15
2
4
Relations - properties, equivalence relation, Lattices as Boolean Algebra
Unit 2:
Probability Theory
Basics of Probability; Distributions: Binomial. Poisson, normal
Unit 3:
Fundamentals of Logic: Basic Connectives and Truth Tables
Unit 4:
Groups: Definitions, cosets, and Lagrange's Theorem
Counting:
Set cardinality and counting, Pigeonhole principle
Unit 5:
Graphs and Trees
Fundamentals of Graphs, Tree properties
Total
9
48
11. Suggested Books:
Kenneth H. Rosen: "Discrete Mathematics"
"""


def titles(units):
    return [u["title"].lower() for u in units]


def make(body, code="TST 100", title="Sample Subject"):
    text = "Subject Code:\n%s\nCourse Title:\n%s\n2.\nContact Hours:\n%s" % (
        code, title, body)
    subs = S.find_subjects(text)
    return text, subs


class SyntheticTests(unittest.TestCase):
    def test_inline_tma316(self):
        subs = S.find_subjects(TMA_INLINE)
        self.assertEqual(len(subs), 1)
        self.assertEqual(subs[0]["code"], "TMA316")
        self.assertEqual(subs[0]["title"], "Discrete Structures and Combinatorics")
        units = S.extract_units(TMA_INLINE, subs[0])
        self.assertEqual(len(units), 5)
        self.assertEqual(units[0]["title"], "Relations and Functions")
        self.assertIn("Relations - properties", units[0]["topics"])
        t2 = units[1]["topics"]
        self.assertIn("Binomial", t2)
        self.assertIn("Poisson", t2)
        # sub-heading "Counting:" kept inside unit 4 as a topic
        self.assertIn("Counting", units[3]["topics"])
        self.assertIn("Pigeonhole principle", units[3]["topics"])
        # nothing from the books list leaks into unit 5
        self.assertFalse(any("Rosen" in t for t in units[4]["topics"]))
        self.assertFalse(any(t.lower() == "total" for u in units for t in u["topics"]))

    def test_roman_numerals(self):
        body = ("Unit I\nBasics\nAlpha, Beta\nUnit II\nSorting\nGamma; Delta\n"
                "UNIT-III\nTrees\nEpsilon\nUnit-lV\nGraphs\nZeta\nUnit - V\nHashing\nEta\nTotal\n45\n")
        text, subs = make(body)
        units = S.extract_units(text, subs[0])
        self.assertEqual([u["title"] for u in units],
                         ["Basics", "Sorting", "Trees", "Graphs", "Hashing"])
        self.assertEqual(units[1]["topics"], ["Gamma", "Delta"])

    def test_module_headings(self):
        body = "Module 1: Intro\nAlpha, Beta\nModule 2.\nSecond Part\nGamma\nModule-3 Third\nDelta\n"
        text, subs = make(body)
        units = S.extract_units(text, subs[0])
        self.assertEqual([u["title"] for u in units], ["Intro", "Second Part", "Third"])

    def test_heading_title_on_next_line_and_junk(self):
        body = ("Unit 1:\nContact Hours\n11\nLinear Algebra\nVectors, Matrices, 12,\n"
                "SL.\nNO.\nx, ab\nUnit 2:\nCalculus\nLimits (epsilon, delta), "
                "Derivatives.\nLimits (epsilon, delta)\n")
        text, subs = make(body)
        units = S.extract_units(text, subs[0])
        self.assertEqual(len(units), 2)
        self.assertEqual(units[0]["title"], "Linear Algebra")
        self.assertEqual(units[0]["topics"], ["Vectors", "Matrices"])
        # commas inside parentheses do not split; trailing period trimmed; dedup
        self.assertEqual(units[1]["topics"],
                         ["Limits (epsilon, delta)", "Derivatives"])

    def test_no_title_falls_back_to_unit_n(self):
        body = "UNIT-I\nGeneration of computers, Memory hierarchy\nUNIT- 2\nFirst C program, loops\n"
        text, subs = make(body)
        units = S.extract_units(text, subs[0])
        self.assertEqual([u["title"] for u in units], ["Unit 1", "Unit 2"])
        self.assertIn("Memory hierarchy", units[0]["topics"])

    def test_caps(self):
        items = ", ".join("topic number %d" % i for i in range(40))
        long = "x" * 200 + " word"
        body = "Unit 1: Big\n%s, %s\n" % (items, long)
        text, subs = make(body)
        u = S.extract_units(text, subs[0])[0]
        self.assertEqual(len(u["topics"]), 20)
        body = "Unit 1: Big\nshort one, %s\n" % ("long words " * 20)
        text, subs = make(body)
        u = S.extract_units(text, subs[0])[0]
        self.assertTrue(all(len(t) <= 90 for t in u["topics"]))

    def test_no_units_returns_empty(self):
        text, subs = make("Experiment 1: Blink LED\nExperiment 2: Timers\nTotal 30\n")
        self.assertEqual(S.extract_units(text, subs[0]), [])
        self.assertEqual(S.extract_units(text, None), [])

    def test_units_are_scoped_to_their_subject(self):
        a, _ = make("Unit 1: Alpha\nA1, A2\nUnit 2: Beta\nB1\n", "AAA 111", "First")
        b, _ = make("Unit 1: Gamma\nG1\n", "BBB 222", "Second")
        text = a + "\n--- page 9\n" + b
        subs = S.find_subjects(text)
        self.assertEqual([s["code"] for s in subs], ["AAA111", "BBB222"])
        self.assertEqual(titles(S.extract_units(text, subs[0])), ["alpha", "beta"])
        self.assertEqual(titles(S.extract_units(text, subs[1])), ["gamma"])

    def test_match_subject(self):
        subs = [
            {"code": "TCS409", "title": "Design and Analysis of Algorithms", "start": 0, "end": 1},
            {"code": "PCS409", "title": "Design and Analysis of Algorithms Lab", "start": 1, "end": 2},
            {"code": "TMA316", "title": "Discrete Structures and Combinatorics", "start": 2, "end": 3},
        ]
        self.assertEqual(S.match_subject(subs, "tcs-409")["code"], "TCS409")
        self.assertEqual(S.match_subject(subs, "PCS 409")["code"], "PCS409")
        self.assertEqual(S.match_subject(subs, "DAA")["code"], "TCS409")
        self.assertEqual(S.match_subject(subs, "daa lab")["code"], "PCS409")
        self.assertEqual(S.match_subject(subs, "DSC")["code"], "TMA316")
        self.assertEqual(S.match_subject(subs, "structures of discrete")["code"], "TMA316")
        self.assertIsNone(S.match_subject(subs, "TCS 999"))
        self.assertIsNone(S.match_subject(subs, "quantum gastronomy"))
        self.assertIsNone(S.match_subject(subs, ""))
        self.assertIsNone(S.match_subject([], "anything"))

    def test_parse_shape(self):
        r = S.parse(TMA_INLINE, "tma 316")
        self.assertEqual(r["subject"]["code"], "TMA316")
        self.assertEqual(len(r["units"]), 5)
        self.assertEqual(r["candidates"][0]["code"], "TMA316")
        r = S.parse(TMA_INLINE, "zzzz")
        self.assertEqual((r["subject"], r["units"], r["candidates"]), (None, [], []))


@needs_real
class RealFixtureTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.subs = S.find_subjects(REAL)

    def units_for(self, code):
        s = [x for x in self.subs if x["code"] == code]
        self.assertTrue(s, code)
        return S.extract_units(REAL, s[0])

    def test_many_subjects_found(self):
        self.assertGreater(len(self.subs), 40)
        for s in self.subs:
            self.assertLess(s["start"], s["end"])

    def test_tma316(self):
        units = self.units_for("TMA316")
        self.assertEqual(len(units), 5)
        t = titles(units)
        for i, word in enumerate(["relations", "probability", "logic", "groups", "graphs"]):
            self.assertIn(word, t[i])
        topics2 = " | ".join(units[1]["topics"])
        self.assertTrue("Binomial" in topics2 or "Poisson" in topics2)
        self.assertIn("Counting", units[3]["topics"])
        for u in units:
            self.assertTrue(u["topics"])
            for tp in u["topics"]:
                self.assertFalse(tp.replace(" ", "").isdigit(), tp)
                self.assertNotEqual(tp.lower(), "contact hours")
                self.assertGreaterEqual(len(tp), 3)
                self.assertLessEqual(len(tp), 90)
            self.assertLessEqual(len(u["topics"]), 20)
        # nothing from the "Suggested Books" table
        self.assertFalse(any("Rosen" in tp or "Total" == tp for u in units for tp in u["topics"]))

    def test_tma316_matching(self):
        for q in ("TMA 316", "tma316", "tma-316", "discrete structures", "DSC"):
            m = S.match_subject(self.subs, q)
            self.assertIsNotNone(m, q)
            self.assertEqual(m["code"], "TMA316", q)
        self.assertIsNone(S.match_subject(self.subs, "qwxzv plorb"))

    def test_tcs_c_programming_style(self):
        # TCS 101: UNIT-I / UNIT- 2 / UNIT- III ... with no separate title lines
        units = self.units_for("TCS101")
        self.assertEqual(len(units), 5)
        self.assertIn("Arrays", titles(units)[4].title())
        self.assertTrue(any("Recursion" in tp for tp in units[3]["topics"]))

    def test_tcs_java(self):
        units = self.units_for("TCS408")
        self.assertEqual(len(units), 5)
        t = titles(units)
        self.assertIn("introduction to java", t[0])
        self.assertIn("exception handling", t[2])
        self.assertIn("event handling", t[4])

    def test_roman_hyphen_layout_unit_ocr_l(self):
        # TCS 493 uses "Unit-l", "Unit-ll", "Unit-IlI" and titles on own lines
        units = self.units_for("TCS493")
        self.assertEqual(len(units), 5)
        t = titles(units)
        self.assertIn("basics of cryptography", t[0])
        self.assertIn("symmetric key", t[2])
        self.assertIn("digital signature", t[4])

    def test_title_after_colon_layout(self):
        # TCS 302 / TCS 308 layout; unit 4 heading of TCS 308 is lost by OCR
        units = self.units_for("TCS302")
        self.assertEqual(len(units), 5)
        self.assertIn("queues", titles(units)[1])

    def test_lab_has_no_units(self):
        self.assertEqual(self.units_for("PCS408"), [])

    def test_all_real_output_is_clean(self):
        for s in self.subs:
            units = S.extract_units(REAL, s)
            for u in units:
                self.assertLessEqual(len(u["topics"]), 20)
                self.assertEqual(len(u["topics"]),
                                 len({t.lower() for t in u["topics"]}))
                for tp in u["topics"]:
                    self.assertGreaterEqual(len(tp), 3)
                    self.assertLessEqual(len(tp), 90)
                    self.assertNotRegex(tp, r"^[\d\W]+$")



class ResolveTests(unittest.TestCase):
    def test_best_source_wins_and_candidates_merge(self):
        other = "--- page 1\nSubject Code:\nTCS 999\nCourse Title:\nSomething Else\n"
        r = S.resolve([("other.pdf", other), ("syllabus.pdf", TMA_INLINE)], "TMA316")
        self.assertEqual(r["subject"]["code"], "TMA316")
        self.assertEqual(r["source"], "syllabus.pdf")
        self.assertTrue(r["units"])
        self.assertEqual(r["candidates"][0]["source"], "syllabus.pdf")

    def test_nothing_found(self):
        r = S.resolve([("a", TMA_INLINE)], "ZZZ 123 quantum")
        self.assertIsNone(r["subject"])
        self.assertEqual(r["units"], [])
        self.assertIsNone(r["source"])

    def test_no_sources(self):
        self.assertIsNone(S.resolve([], "TMA316")["subject"])


class RelatedFilesTests(unittest.TestCase):
    SUB = {"code": "TCS307", "title": "Object Oriented Programming with C++"}

    def test_kind(self):
        self.assertEqual(S.file_kind("OOPS END TERM 2023.pdf"), "Past paper")
        self.assertEqual(S.file_kind("tcs307 pyq.pdf"), "Past paper")
        self.assertEqual(S.file_kind("Syllabus-2023.pdf"), "Syllabus")
        self.assertEqual(S.file_kind("OOP notes unit 2.pdf"), "Notes")

    def test_word_start_filter_folder_and_order(self):
        import tempfile, time
        with tempfile.TemporaryDirectory() as home:
            def mk(rel):
                full = os.path.join(home, rel)
                os.makedirs(os.path.dirname(full), exist_ok=True)
                open(full, "w").close()
                return full
            loop = mk("code/loop.pdf")              # "oop" inside a word: not related
            notes = mk("a/OOP notes.pdf")
            time.sleep(0.01)
            paper = mk("b/TCS 307 end sem.pdf")
            mk("Clg/OOPS/.hidden/x.pdf")
            inside = mk("Clg/OOPS/lab sheet.docx")
            mk("Clg/OOPS/movie.mkv")                # not a study file type
            syl = mk("c/syllabus tcs307.pdf")       # the syllabus itself is shown elsewhere
            seen = []
            fake = lambda q, root: (seen.append(q), [loop, notes, paper, syl])[1]
            r = S.related_files("TCS307", self.SUB, home=home,
                                folder=os.path.join(home, "Clg/OOPS"), mdfind=fake)
            paths = [f["path"] for f in r]
            self.assertEqual(paths[0], paper)
            self.assertIn(notes, paths)
            self.assertIn(inside, paths)
            self.assertNotIn(loop, paths)
            self.assertNotIn(syl, paths)
            self.assertEqual(len(paths), 3)
            self.assertIn('"*tcs*307*"c', seen[0])


class SplitTitleTests(unittest.TestCase):
    TEXT = ("--- page 30\nName of Department: - Computer Science and Engineering\n2.\n3.\n8.\nData structures with\n"
            "Subject Code:\nTCS 302\nCourse Title:\nC\nContact Hours:\nL:\n")

    def test_title_split_around_the_code_is_joined(self):
        subs = S.find_subjects(self.TEXT)
        self.assertEqual(subs[0]["code"], "TCS302")
        self.assertEqual(subs[0]["title"], "Data structures with C")

    def test_title_pushed_below_the_labels(self):
        text = ("--- page 110\nSubject Code:\nTCS 426\nCourse Title:\nContact Hours:\nL:\n3\nT:\nP:\n"
                "Information Security and\nRisk Management\n3.\nExamination Duration (Hrs):\n")
        self.assertEqual(S.find_subjects(text)[0]["title"], "Information Security and Risk Management")

    def test_ocr_io(self):
        self.assertEqual(S._clean_topic("1/O System Basics and STL"), "I/O System Basics and STL")

    def test_normal_title_is_untouched(self):
        self.assertEqual(S.find_subjects(TMA_INLINE)[0]["title"], "Discrete Structures and Combinatorics")

if __name__ == "__main__":
    unittest.main()
