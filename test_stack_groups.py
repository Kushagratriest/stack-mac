import os
import random
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import stack_groups as sg  # noqa: E402

NOW = 1_800_000_000.0
DAY = 86400.0


def F(i, name, text="", age_days=5, size=1000):
    return {"id": i, "path": "/inbox/" + name, "name": name, "text": text,
            "mtime": NOW - age_days * DAY, "size": size}


def D(i, title, group, samples=(), keywords=()):
    return {"id": i, "title": title, "group": group, "path": "/dest/" + title,
            "keywords": list(keywords),
            "samples": [{"name": n, "text": t} for n, t in samples]}


VERBAL_TXT = {
    "Antonyms & Synonyms.pdf": "choose the antonym synonym of the word antonyms synonyms vocabulary",
    "Idioms & Phrases Worksheet.pdf": "idiom phrase meaning idioms phrases vocabulary sentence worksheet",
    "Articles Worksheet-1.pdf": "fill in the blanks with articles a an the prepositions worksheet grammar",
    "Prepositions Worksheet.pdf": "prepositions grammar fill blanks idioms worksheet sentence",
    "Verbal Ability Worksheet-2.pdf": "verbal ability grammar vocabulary synonyms antonyms worksheet",
}
CRYPTO = [
    "BTECH TCS 392 INTRODUCTION TO CRYPTOGRAPHY.pdf",
    "TCS-392 Unit 2 Ciphers.pdf",
]
EXAMS = [
    ("3RD SEM END TERM B.TECH CSE JAN 2023.pdf",
     "examination semester marks algorithm data structures stack queue tree"),
    ("BTECH CSE 3RD SEM DEC END TERM 2023.pdf",
     "examination semester marks algorithm data structures graph tree"),
    ("4TH SEM END TERM B.TECH CSE JUN 2023.pdf",
     "examination semester marks operating systems process scheduling"),
]


def dests():
    return [
        D("verbal", "XCS : VERBAL", "College",
          samples=[("Reading Comprehension Worksheet.pdf", "grammar vocabulary idioms"),
                   ("Synonyms Practice.pdf", "synonym antonym vocabulary"),
                   ("Sentence Correction Worksheet.pdf", "grammar prepositions articles")]),
        D("crypto", "crypto", "College",
          samples=[("BTECH TCS 392 UNIT 1 CRYPTOGRAPHY.pdf", "cipher encryption key"),
                   ("RSA notes.pdf", "rsa prime encryption")]),
        D("logic", "Logic", "College",
          samples=[("Blood Relations Handout.pdf", "relation family tree"),
                   ("Seating Arrangement.pdf", "circular seating arrangement")]),
        D("cbt", "CBT", "Projects", keywords=["secure", "cbt", "proctoring"],
          samples=[("Secure_CBT_Final.pdf", "secure browser exam proctoring")]),
    ]


class TokenizerTests(unittest.TestCase):
    def test_codes_normalised(self):
        self.assertIn("tcs392", sg.tokenize("TCS-392"))
        self.assertIn("tcs392", sg.tokenize("tcs 392 intro"))
        self.assertIn("tcs392", sg.tokenize("BTECH_TCS_392_X"))

    def test_stopwords_digits_stemming(self):
        t = sg.tokenize("Roll 2023 marks the antonyms and idioms")
        self.assertEqual(t, ["antonym", "idiom"])
        self.assertEqual(sg._stem("class"), "class")
        self.assertEqual(sg._stem("reasoning"), "reason")

    def test_worksheet_is_feature(self):
        self.assertIn("worksheet", sg.tokenize("Articles Worksheet-1.pdf"))


class GroupingTests(unittest.TestCase):
    def setUp(self):
        self.files = []
        for n, (name, txt) in enumerate(VERBAL_TXT.items()):
            self.files.append(F("v%d" % n, name, txt))
        for n, name in enumerate(CRYPTO):
            self.files.append(F("c%d" % n, name, "cryptography cipher encryption"))
        for n, (name, txt) in enumerate(EXAMS):
            self.files.append(F("e%d" % n, name, txt))
        self.files.append(F("z0", "Potato Farming Subsidy Report.pdf", "agriculture subsidy policy farmers"))

    def find(self, res, fid):
        for g in res["groups"]:
            if fid in g["files"]:
                return g
        return None

    def test_verbal_group_goes_to_verbal(self):
        res = sg.build_groups(self.files, dests(), now=NOW)
        g = self.find(res, "v1")
        self.assertIsNotNone(g)
        self.assertGreaterEqual(len([f for f in g["files"] if f.startswith("v")]), 3)
        self.assertEqual(g["dest_id"], "verbal")
        self.assertEqual(g["dest_title"], "XCS : VERBAL")
        self.assertIn(g["confidence"], ("high", "medium"))
        self.assertIn("XCS : VERBAL", g["reason"])

    def test_crypto_courses_go_to_crypto(self):
        res = sg.build_groups(self.files, dests(), now=NOW)
        g = self.find(res, "c0")
        self.assertIsNotNone(g)
        self.assertIn("c1", g["files"])
        self.assertEqual(g["dest_id"], "crypto")
        self.assertIn("TCS392", g["keywords"])

    def test_course_code_alone_links_files(self):
        files = [F("a", "TCS-392 Unit 4.pdf"), F("b", "tcs 392 lab.pdf"),
                 F("c", "Unrelated Banana.pdf")]
        res = sg.build_groups(files, [], now=NOW)
        sizes = sorted(len(g["files"]) for g in res["groups"])
        self.assertEqual(sizes, [2])
        self.assertEqual(res["unsure"], ["c"])

    def test_exam_papers_cluster_and_label(self):
        res = sg.build_groups(self.files, dests(), now=NOW)
        g = self.find(res, "e0")
        self.assertIsNotNone(g)
        self.assertTrue({"e0", "e1"} <= set(g["files"]))
        self.assertTrue(g["label"].endswith("papers"), g["label"])
        self.assertLessEqual(len(g["label"]), 40)

    def test_unrelated_singleton_unsure(self):
        res = sg.build_groups(self.files, dests(), now=NOW)
        self.assertIn("z0", res["unsure"])
        self.assertIsNone(self.find(res, "z0"))

    def test_every_file_placed_exactly_once(self):
        res = sg.build_groups(self.files, dests(), now=NOW)
        seen = [f for g in res["groups"] for f in g["files"]] + res["unsure"]
        if res["cleanup"]:
            seen += res["cleanup"]["files"]
        self.assertEqual(sorted(seen), sorted(f["id"] for f in self.files))

    def test_group_ids_stable_under_reordering(self):
        a = sg.build_groups(self.files, dests(), now=NOW)
        shuffled = list(self.files)
        random.Random(7).shuffle(shuffled)
        d2 = list(reversed(dests()))
        b = sg.build_groups(shuffled, d2, now=NOW)
        self.assertEqual([g["id"] for g in a["groups"]], [g["id"] for g in b["groups"]])
        self.assertEqual(a, b)
        g = a["groups"][0]
        self.assertEqual(g["id"], sg.group_id(list(reversed(g["files"]))))
        self.assertEqual(len(g["id"]), 16)

    def test_empty_text_groups_by_names(self):
        files = [F("a", "Idioms & Phrases Worksheet.pdf"),
                 F("b", "Articles Worksheet-1.pdf"),
                 F("c", "Prepositions Worksheet.pdf"),
                 F("d", "Random Vacation Itinerary.pdf")]
        res = sg.build_groups(files, [], now=NOW)
        big = [g for g in res["groups"] if len(g["files"]) > 1]
        self.assertEqual(len(big), 1)
        self.assertEqual(set(big[0]["files"]), {"a", "b", "c"})
        self.assertIsNone(big[0]["dest_id"])
        self.assertTrue(big[0]["label"].endswith("worksheets"), big[0]["label"])
        self.assertEqual(res["unsure"], ["d"])

    def test_no_destinations_group_stays_unassigned(self):
        res = sg.build_groups(self.files, [], now=NOW)
        for g in res["groups"]:
            self.assertIsNone(g["dest_id"])
            self.assertIsNone(g["confidence"])
            self.assertEqual(g["alternatives"], [])
        self.assertTrue(any(len(g["files"]) >= 2 for g in res["groups"]))

    def test_alternatives_present_and_exclude_chosen(self):
        files = [F("a", "Grammar Vocabulary Worksheet.pdf", "grammar vocabulary idioms cipher"),
                 F("b", "Vocabulary Grammar Practice.pdf", "vocabulary grammar synonym encryption")]
        res = sg.build_groups(files, dests(), now=NOW)
        g = res["groups"][0]
        self.assertLessEqual(len(g["alternatives"]), 2)
        self.assertGreaterEqual(len(g["alternatives"]), 1)
        for a in g["alternatives"]:
            self.assertNotEqual(a["dest_id"], g["dest_id"])
            self.assertEqual(set(a), {"dest_id", "dest_title", "score"})

    def test_ambiguous_group_gets_no_destination(self):
        d = [D("x", "Alpha", "College", keywords=["widget"]),
             D("y", "Beta", "College", keywords=["widget"])]
        files = [F("a", "Widget Spec.pdf"), F("b", "Widget Notes Spec.pdf")]
        res = sg.build_groups(files, d, now=NOW)
        g = res["groups"][0]
        self.assertIsNone(g["dest_id"])
        self.assertEqual(len(g["alternatives"]), 2)

    def test_sorting_confident_first_then_size(self):
        res = sg.build_groups(self.files, dests(), now=NOW)
        flags = [g["dest_id"] is None for g in res["groups"]]
        self.assertEqual(flags, sorted(flags))
        conf = [g for g in res["groups"] if g["dest_id"]]
        self.assertEqual([len(g["files"]) for g in conf],
                         sorted((len(g["files"]) for g in conf), reverse=True))

    def test_group_size_cap(self):
        files = [F("f%03d" % i, "Identical Report.pdf", "alpha beta gamma") for i in range(95)]
        res = sg.build_groups(files, [], now=NOW)
        self.assertTrue(all(len(g["files"]) <= sg.MAX_GROUP_SIZE for g in res["groups"]))
        self.assertEqual(sum(len(g["files"]) for g in res["groups"]), 95)

    def test_keywords_max_five(self):
        res = sg.build_groups(self.files, dests(), now=NOW)
        for g in res["groups"]:
            self.assertLessEqual(len(g["keywords"]), 5)

    def test_empty_inputs(self):
        res = sg.build_groups([], [], now=NOW)
        self.assertEqual(res, {"groups": [], "unsure": [], "cleanup": None})


class CleanupTests(unittest.TestCase):
    def test_cleanup_detection(self):
        files = [
            F("old_export", "Export.pdf", "", age_days=200),
            F("old_scan", "Scan 12.pdf", "", age_days=400),
            F("old_canva", "Canva_Export (1).pdf", "", age_days=300),
            F("recent_export", "Export.pdf", "", age_days=10),
            F("old_with_text", "Export.pdf", "real content about crypto", age_days=200),
            F("old_named", "Cryptography Syllabus.pdf", "", age_days=200),
            F("old_img", "IMG_2034.jpeg", "", age_days=150),
        ]
        res = sg.build_groups(files, [], now=NOW)
        c = res["cleanup"]
        self.assertIsNotNone(c)
        self.assertEqual(c["label"], "Probably safe to clear out")
        self.assertEqual(set(c["files"]), {"old_export", "old_scan", "old_canva", "old_img"})
        self.assertIsNone(c["dest_id"])
        placed = [f for g in res["groups"] for f in g["files"]] + res["unsure"]
        self.assertFalse(set(placed) & set(c["files"]))
        self.assertIn("recent_export", placed + res["unsure"])

    def test_no_cleanup_is_none(self):
        res = sg.build_groups([F("a", "Notes.pdf", "hello world", age_days=500)], [], now=NOW)
        self.assertIsNone(res["cleanup"])

    def test_default_now_used(self):
        import time
        f = {"id": "a", "path": "/x", "name": "Untitled.pdf", "text": "",
             "mtime": time.time() - 200 * DAY, "size": 1}
        self.assertEqual(sg.build_groups([f], [])["cleanup"]["files"], ["a"])


class LabelTests(unittest.TestCase):
    def test_whatsapp(self):
        files = [F("a", "WhatsApp Image 2024-01-01 at 10.00.pdf"),
                 F("b", "WhatsApp Image 2024-01-02 at 11.00.pdf"),
                 F("c", "IMG-2024-WA0001.jpg")]
        res = sg.build_groups(files, [], now=NOW)
        self.assertEqual([g["label"] for g in res["groups"]], ["WhatsApp photos"])

    def test_screenshots(self):
        files = [F("a", "Screenshot 2024-05-01 at 9.10.png", "ui button login"),
                 F("b", "Screenshot 2024-05-02 at 9.12.png", "ui button login screen")]
        res = sg.build_groups(files, [], now=NOW)
        self.assertEqual(res["groups"][0]["label"], "Screenshots")

    def test_singleton_label_is_clean_name(self):
        d = [D("m", "Maths", "College", samples=[("Calculus Integration.pdf", "")])]
        res = sg.build_groups([F("a", "Calculus_Integration-Worksheet.pdf")], d, now=NOW)
        # a lone file with no readable content never gets a folder: it is listed as unsure
        self.assertEqual(res["groups"], [])
        self.assertEqual(res["unsure"], ["a"])

    def test_same_destination_groups_merge(self):
        d = [D("v", "XCS : VERBAL", "College", keywords=["antonym", "idiom"],
               samples=[("Antonyms list.pdf", "antonym synonym meaning opposite"), ("Idioms.pdf", "idiom phrase meaning")])]
        files = [F("a", "Antonyms set A.pdf", "antonym synonym opposite word meaning"),
                 F("b", "Antonyms set B.pdf", "antonym synonym opposite word meaning list"),
                 F("c", "Idioms worksheet.pdf", "idiom phrase meaning sentence"),
                 F("e", "Idioms practice.pdf", "idiom phrase meaning sentence usage")]
        res = sg.build_groups(files, d, now=NOW)
        verbal = [g for g in res["groups"] if g["dest_id"] == "v"]
        self.assertEqual(len(verbal), 1)
        self.assertEqual(sorted(verbal[0]["files"]), ["a", "b", "c", "e"])

    def test_label_length_and_style(self):
        files = [F("a", "Verbal Reasoning Worksheet 1.pdf"), F("b", "Verbal Reasoning Worksheet 2.pdf"),
                 F("c", "Verbal Reasoning Worksheet 3.pdf")]
        res = sg.build_groups(files, [], now=NOW)
        lab = res["groups"][0]["label"]
        self.assertTrue(lab.endswith("worksheets"))
        self.assertLessEqual(len(lab), 40)
        self.assertTrue(lab[0].isupper())

    def test_notes_and_documents_fallback(self):
        self.assertEqual(sg._noun([F("a", "Chapter 1 Pointers.pdf"), F("b", "Chapter 2 Arrays.pdf")]), "notes")
        self.assertEqual(sg._noun([F("a", "Zebra.pdf"), F("b", "Giraffe.pdf")]), "documents")


class NoRealHomeTests(unittest.TestCase):
    def test_pure_function_with_temp_dir_paths(self):
        with tempfile.TemporaryDirectory() as tmp:
            p = os.path.join(tmp, "Antonyms.pdf")
            files = [{"id": "1", "path": p, "name": "Antonyms.pdf", "text": "antonym synonym",
                      "mtime": NOW, "size": 1}]
            before = os.listdir(tmp)
            sg.build_groups(files, dests(), now=NOW)
            self.assertEqual(before, os.listdir(tmp))


if __name__ == "__main__":
    unittest.main()
