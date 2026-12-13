import json
import os
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import stack_intel as I  # noqa: E402

OOP = {"subject": "Object Oriented Programming with C++", "code": "TCS307", "units": [
    {"id": "u1", "title": "Classes & Objects", "topics": ["Constructors", "Friend functions"]},
    {"id": "u2", "title": "Virtual functions", "topics": ["Pure virtual functions", "Early and late binding"]},
    {"id": "u3", "title": "Templates", "topics": []}]}


COURSE = {"code": "TMA316", "match": {"codes": ["TMA316"], "subject_words": ["discrete"],
                                     "subjects_without_code": ["maths"]},
          "paper_patterns": [r"tma[\s\-]?316"], "insight": "All {n_end} papers.",
          "knowledge": {"Logic": {"co": ["CO3"], "topics": {"Truth tables": ["truth table"]}}}}


class IntelTests(unittest.TestCase):
    def setUp(self):        # course files come from the user's config dir; use a temp one
        td = tempfile.TemporaryDirectory()
        self.addCleanup(td.cleanup)
        old, I.COURSES_DIR = I.COURSES_DIR, Path(td.name)
        self.addCleanup(setattr, I, "COURSES_DIR", old)
        (Path(td.name) / "tma316.json").write_text(json.dumps(COURSE))
    def test_other_subjects_never_match_discrete_maths_papers(self):
        pats = I.course_patterns(OOP)
        self.assertFalse(any("tma" in p for p in pats))
        self.assertTrue(any("TCS" in p for p in pats))
        self.assertTrue(any("tma" in p for p in I.course_patterns({"subject": "Maths"})))

    def test_knowledge_built_from_units(self):
        kb = I.knowledge(OOP)
        self.assertEqual(list(kb), ["Classes & Objects", "Virtual functions", "Templates"])
        self.assertEqual(I.classify("Explain pure virtual functions with an example. (10 marks)", kb)[0], "Virtual functions")
        self.assertEqual(I.knowledge({"subject": "Discrete Structures"}), COURSE["knowledge"])
        self.assertEqual(I.knowledge({"subject": "Maths", "code": "TMA316"}), COURSE["knowledge"])
        self.assertIsNone(I.course_for({"subject": "Maths", "code": "TCS307"}))
        self.assertEqual(I.Intel._insight(I.course_for({"subject": "Maths"}), 3), "All 3 papers.")

    def test_marks(self):
        self.assertEqual(I.marks_of("Explain friend functions. (5)"), 5)
        self.assertEqual(I.marks_of("Explain friend functions. 10 marks"), 10)
        self.assertIsNone(I.marks_of("Explain friend functions in 2023"))

    def test_priorities_rank_and_queue(self):
        res = {"units": [
            {"key": "A", "unit_id": "u1", "questions": 9, "papers": 4, "marks": 40, "topics": [{"name": "Constructors"}]},
            {"key": "B", "unit_id": "u2", "questions": 2, "papers": 1, "marks": 0, "topics": []},
            {"key": "C", "unit_id": None, "questions": 5, "papers": 2, "marks": 0, "topics": []}],
            "repeats": [{"unit": "A", "text": "Explain constructors", "papers": ["x", "y"]}]}
        pr = I.priorities(res)
        self.assertEqual(pr["u1"]["priority"], 1.0)
        self.assertLess(pr["u2"]["priority"], 0.3)
        self.assertTrue(pr["u1"]["queue"][0].startswith("Repeated 2x"))
        self.assertEqual(I.priorities({"units": []}), {})


class PaperViewTests(unittest.TestCase):
    LABELLED = """--- page 1
Roll No.....
TCS-307
END SEMESTER EXAMINATION, Dec., 2023
Time : Three Hours
Maximum Marks : 100
Note : (i) All questions are compulsory.
(ii) Answer any two sub-questions from (a), (b) and (c).
1. (a) Differentiate Procedural and Object-oriented programming with
examples. (CO1)
(b) How do namespaces help in C++ ? Explain with a program. (CO1)
P. T. O.
--- page 2
(2) TCS-307
(c) Implement a program in C++ to sort strings. (CO1)
2. (a) Explain virtual functions with an example program. (CO2)
(b) Implement a C++ program to overload the > operator. (CO2)
(a) Explain exception handling in C++ with a program. (CO5, CO6)
(b) Discuss the need of STL in C++ with proper examples. ' , • (CO5, CO6) TCS-307
"""
    TABLE = """Note:-
(1). All questions are compulsory.
(i) Answer any two sub questions among a, b & c in each main question
Q1
(a)
(b)
(c)
(20marks)
Discuss basic principles of Object Oriented programing. How are classes different
from structures? Explain with suitable example.
Define scope resolution operator. Write a program to show two different uses.
Explain the advantages of using namespace in C++.
Write a C++ program that demonstrates a nested namespace Math::Algebra with a function add.
(20 marks)
Discuss the purpose of constructors in C++ with an example class Height.
Differentiate between member function and friend function of a class.
Explain virtual destructors and pure virtual functions with proper examples.
"""

    def test_labelled_paper_reads_as_written(self):
        v = I.paper_view(self.LABELLED)
        self.assertEqual(v["code"], "TCS-307")
        self.assertEqual(v["max_marks"], "100")
        self.assertEqual(v["notes"][0], "All questions are compulsory.")
        self.assertEqual([q["n"] for q in v["questions"]], [1, 2, 3])     # "3." lost in the scan
        last = v["questions"][2]["parts"][1]["text"]
        self.assertTrue(last.endswith("proper examples.") , last)
        self.assertEqual([p["label"] for p in v["questions"][0]["parts"]], ["a", "b", "c"])
        c = v["questions"][0]["parts"][2]["text"]
        self.assertTrue(c.startswith("Implement a program") and "CO1" not in c and "P. T. O" not in c)
        self.assertNotIn("\n", v["questions"][0]["parts"][0]["text"])          # wrapped lines joined

    def test_table_paper_split_by_marks_and_merged_to_three(self):
        v = I.paper_view(self.TABLE)
        self.assertEqual([q["marks"] for q in v["questions"]], [20, 20])
        self.assertEqual([len(q["parts"]) for q in v["questions"]], [3, 3])
        self.assertEqual(v["questions"][0]["parts"][0]["label"], "a")
        self.assertIn("nested namespace", v["questions"][0]["parts"][2]["text"])


class BundleTest(unittest.TestCase):
    """A semester bundle (every subject's paper in one PDF): keep only this course's pages, including the
    continuation pages that don't repeat the code."""

    def test_bundle_keeps_course_pages(self):
        text = ("--- page 1\nTCS 302 Data Structures\nQ1 (a) stacks\n"
                "--- page 2\nTCS 307 Object Oriented Programming\nQ1 (a) classes\n"
                "--- page 3\nQ4 (a) virtual functions\n"
                "--- page 4\nTMA 316 Discrete Structures\nQ1 (a) sets\n")
        sec = I.course_section(text, [r"TCS[\s\-]?307"])
        self.assertIn("classes", sec)
        self.assertIn("virtual functions", sec)          # continuation page kept
        self.assertNotIn("stacks", sec)
        self.assertNotIn("sets", sec)

    def test_single_paper_unchanged(self):
        text = "--- page 1\nTCS 307 OOP\nQ1 (a) classes\n--- page 2\nQ2 (a) objects\n"
        self.assertEqual(I.course_section(text, [r"TCS[\s\-]?307"]), text)


if __name__ == "__main__":
    unittest.main()
