import json
import os
import tempfile
import threading
import unittest
import zipfile
from pathlib import Path

from stack_suggest import Suggester, tokenize

SHEBANG = "#!/opt/homebrew/bin/python3\n"


def touch(p: Path) -> Path:
    p.parent.mkdir(parents=True, exist_ok=True)
    p.touch()
    return p


def make_helper(root: Path, canned: dict, counter: Path | None = None) -> Path:
    """Fake text helper: prints canned text by file name; special names fail/hang."""
    counter = counter or (root / "calls.txt")
    script = root / "fake_helper.py"
    script.write_text(
        SHEBANG
        + "import os, sys, time\n"
        + "CANNED = %r\n" % (canned,)
        + "with open(%r, 'a') as fh:\n    fh.write('x\\n')\n" % (str(counter),)
        + "name = os.path.basename(sys.argv[1])\n"
        + "if name.startswith('slow'):\n    time.sleep(10)\n"
        + "if name.startswith('bad'):\n    sys.exit(3)\n"
        + "print(CANNED.get(name, ''))\n"
    )
    script.chmod(0o755)
    return script


def calls(root: Path) -> int:
    f = root / "calls.txt"
    return len(f.read_text().splitlines()) if f.exists() else 0


class Base(unittest.TestCase):
    def setUp(self):
        self._td = tempfile.TemporaryDirectory()
        self.addCleanup(self._td.cleanup)
        self.root = Path(self._td.name).resolve()
        self.data = self.root / "data"
        self.inbox = self.root / "Inbox"
        self.inbox.mkdir()
        self.dests = self.build_dests()

    def build_dests(self):
        spec = {
            "crypto": ("Crypto", ["BTECH CSE TCS392 INTRO TO CRYPTOGRAPHY.pdf",
                                  "Eulers totient function.pdf", "rsa numerical.pdf"], []),
            "maths": ("Maths", ["TMA-316 DISCRETE STRUCTURES.pdf", "RECURRENCE RELATION.pdf",
                                "probability notes.pdf", "binomial distribution.pdf",
                                "Poisson Process.pdf"], []),
            "verbal": ("XCS : VERBAL", ["Antonyms & Synonyms.pdf",
                                        "Idioms & Phrases Worksheet.pdf"], ["verbal", "antonyms"]),
            "logic": ("Logic", ["TCS-301 LOGIC DESIGN.pdf", "flipflopconversions.pdf"], []),
            "oops": ("OOPS", ["CppAssignment6.docx", "Inheritance Practice Questions (C++).pdf"], []),
            "cbt": ("CBT", ["Secure_CBT_Proposal_Final.pdf"], []),
            "placement": ("Placement", [], []),
        }
        out = []
        for did, (title, files, kw) in spec.items():
            folder = self.root / "Clg" / title.replace(":", "-")
            folder.mkdir(parents=True)
            for f in files:
                touch(folder / f)
            out.append({"id": did, "title": title, "path": str(folder), "keywords": kw})
        return out

    def dest(self, did):
        return next(d for d in self.dests if d["id"] == did)

    def inbox_file(self, name):
        return touch(self.inbox / name)


class TokenizerTests(unittest.TestCase):
    def test_codes_stems_stopwords(self):
        self.assertIn("tcs392", tokenize("TCS-392 notes"))
        self.assertIn("pdcc301", tokenize("PDCC-A 301 Unit 1"))
        self.assertIn("relation", tokenize("RELATIONS"))
        self.assertNotIn("sem", tokenize("3RD SEM END TERM"))
        self.assertNotIn("2023", tokenize("Jan 2023"))
        self.assertEqual(tokenize("CppAssignment6.docx", is_filename=True), ["cpp"])


class SuggestTests(Base):
    def setUp(self):
        super().setUp()
        self.s = Suggester(self.data)

    def test_crypto_high(self):
        r = self.s.suggest(self.inbox_file("TCS392 unit 4 notes.pdf"), self.dests, use_text=False)
        self.assertEqual(r[0]["dest_id"], "crypto")
        self.assertEqual(r[0]["confidence"], "high")
        self.assertIn("tcs392", r[0]["reason"])
        self.assertEqual(r, sorted(r, key=lambda x: -x["score"]))

    def test_verbal(self):
        r = self.s.suggest(self.inbox_file("Antonyms practice set 2.pdf"), self.dests, use_text=False)
        self.assertEqual(r[0]["dest_id"], "verbal")
        self.assertIn("antonym", r[0]["reason"])

    def test_oops_explicit_sample_names(self):
        dests = [dict(d) for d in self.dests]
        for d in dests:
            if d["id"] == "oops":
                d["sample_names"] = ["Inheritance Practice Questions (C++).pdf"]
            else:
                d["sample_names"] = []
                d["keywords"] = d.get("keywords", []) + ["zzz"]
        r = self.s.suggest(self.inbox_file("Inheritance in C++.pdf"), dests, use_text=False)
        self.assertEqual([x["dest_id"] for x in r], ["oops"])

    def test_no_text_returns_empty(self):
        helper = make_helper(self.root, {})
        s = Suggester(self.data, helper)
        self.assertEqual(s.suggest(self.inbox_file("Export.pdf"), self.dests), [])

    def test_content_text_drives_suggestion(self):
        helper = make_helper(self.root, {
            "Export.pdf": "conditional probability binomial distribution poisson probability"})
        s = Suggester(self.data, helper)
        f = self.inbox_file("Export.pdf")
        r = s.suggest(f, self.dests)
        self.assertEqual(r[0]["dest_id"], "maths")
        self.assertTrue(r[0]["reason"].startswith("Contents mention "))
        self.assertIn("probability", r[0]["reason"])
        # same file, text disabled -> nothing
        self.assertEqual(s.suggest(f, self.dests, use_text=False), [])

    def test_record_move_teaches(self):
        f = self.inbox_file("Missing Number Practice.pdf")
        before = self.s.suggest(f, self.dests, use_text=False)
        self.assertNotIn("placement", [x["dest_id"] for x in before])
        pl = self.dest("placement")
        self.s.record_move("Missing Number Final.pdf", "placement", pl["path"])
        self.s.record_move("Missing Number Final.pdf", "placement", pl["path"])
        r = self.s.suggest(f, self.dests, use_text=False)
        self.assertEqual(r[0]["dest_id"], "placement")
        self.assertEqual(r[0]["reason"], "You filed similar files here")
        self.s.forget(pl["path"])
        after = self.s.suggest(f, self.dests, use_text=False)
        self.assertNotIn("placement", [x["dest_id"] for x in after])

    def test_never_suggests_current_folder(self):
        crypto = self.dest("crypto")
        inside = touch(Path(crypto["path"]) / "TCS392 unit 4 notes.pdf")
        r = self.s.suggest(inside, self.dests, use_text=False)
        self.assertNotIn("crypto", [x["dest_id"] for x in r])

    def test_top_limits(self):
        f = self.inbox_file("TCS392 TCS301 TMA316 probability.pdf")
        r = self.s.suggest(f, self.dests, use_text=False, top=2)
        self.assertEqual(len(r), 2)
        self.assertEqual(self.s.suggest(f, self.dests, use_text=False, top=1)[0]["dest_id"],
                         r[0]["dest_id"])

    def test_listing_skips_hidden_and_dirs(self):
        d = self.dest("placement")
        touch(Path(d["path"]) / ".hidden_zebra.pdf")
        (Path(d["path"]) / "zebra_dir").mkdir()
        f = self.inbox_file("zebra.pdf")
        self.assertEqual(self.s.suggest(f, self.dests, use_text=False), [])

    def test_suggest_many_builds_model_once(self):
        files = [self.inbox_file(n) for n in
                 ("TCS392 a.pdf", "Antonyms b.pdf", "Inheritance c.pdf")]
        count = []
        orig = self.s._build_model

        def counting(d):
            count.append(1)
            return orig(d)

        self.s._build_model = counting
        res = self.s.suggest_many(files, self.dests, use_text=False)
        self.assertEqual(len(count), 1)
        self.assertEqual(set(res), {str(f) for f in files})
        self.assertEqual(res[str(files[0])][0]["dest_id"], "crypto")
        self.s.suggest_many(files, self.dests, use_text=False)
        self.assertEqual(len(count), 1)           # cached by fingerprint
        self.s.record_move("Graph Colouring.pdf", "cbt", self.dest("cbt")["path"])
        self.s.suggest_many(files, self.dests, use_text=False)
        self.assertEqual(len(count), 2)           # learning invalidates


class ExtractTests(Base):
    def test_cached_once_and_invalidated_by_mtime(self):
        helper = make_helper(self.root, {"a.pdf": "hello cipher world"})
        s = Suggester(self.data, helper)
        f = self.inbox_file("a.pdf")
        self.assertIsNone(s.cached_text(f))
        self.assertEqual(calls(self.root), 0)     # cached_text never runs helper
        self.assertEqual(s.extract_text(f), "hello cipher world")
        self.assertEqual(s.extract_text(f), "hello cipher world")
        self.assertEqual(calls(self.root), 1)
        self.assertEqual(s.cached_text(f), "hello cipher world")
        st = f.stat()
        os.utime(f, ns=(st.st_atime_ns, st.st_mtime_ns + 5_000_000_000))
        self.assertIsNone(s.cached_text(f))
        s.extract_text(f)
        self.assertEqual(calls(self.root), 2)

    def test_timeout_failure_and_missing(self):
        helper = make_helper(self.root, {})
        s = Suggester(self.data, helper, timeout=0.5)
        self.assertEqual(s.extract_text(self.inbox_file("slow.pdf")), "")
        self.assertEqual(s.extract_text(self.inbox_file("bad.pdf")), "")
        self.assertEqual(s.extract_text(self.inbox / "nope.pdf"), "")
        self.assertIsNone(s.cached_text(self.inbox / "slow.pdf"))   # failures not cached
        broken = Suggester(self.data, self.root / "does-not-exist")
        self.assertEqual(broken.extract_text(self.inbox / "slow.pdf"), "")
        self.assertEqual(Suggester(self.data).extract_text(self.inbox / "slow.pdf"), "")

    def test_docx_and_pptx(self):
        s = Suggester(self.data)
        d = self.inbox / "report.docx"
        with zipfile.ZipFile(d, "w") as z:
            z.writestr("word/document.xml",
                       '<w:document><w:p><w:r><w:t>Hash fun</w:t></w:r><w:r><w:t>ctions &amp; MACs</w:t></w:r></w:p>'
                       '<w:p><w:r><w:t>Second para</w:t></w:r></w:p></w:document>')
        self.assertEqual(s.extract_text(d), "Hash functions & MACs Second para")
        p = self.inbox / "deck.pptx"
        with zipfile.ZipFile(p, "w") as z:
            z.writestr("ppt/slides/slide2.xml", "<p><a:p><a:r><a:t>two</a:t></a:r></a:p></p>")
            z.writestr("ppt/slides/slide1.xml", "<p><a:p><a:r><a:t>one</a:t></a:r></a:p></p>")
        self.assertEqual(s.extract_text(p), "one two")
        bad = self.inbox / "broken.docx"
        bad.write_text("not a zip")
        self.assertEqual(s.extract_text(bad), "")

    def test_plain_text_limits(self):
        s = Suggester(self.data)
        t = self.inbox / "n.txt"
        t.write_text("alpha " * 5000, encoding="utf-8")
        out = s.extract_text(t)
        self.assertTrue(out.startswith("alpha"))
        self.assertLessEqual(len(out), 6000)
        h = self.inbox / "p.html"
        h.write_text("<html><b>bold</b> text</html>")
        self.assertEqual(s.extract_text(h), "bold text")

    def test_warm_and_stop_event(self):
        helper = make_helper(self.root, {})
        s = Suggester(self.data, helper)
        files = [self.inbox_file("w%d.pdf" % i) for i in range(3)]
        ev = threading.Event()
        ev.set()
        self.assertEqual(s.warm(files, ev), 0)
        self.assertEqual(calls(self.root), 0)

        class StopAfterOne:
            n = 0

            def is_set(self):
                self.n += 1
                return self.n > 1

        self.assertEqual(s.warm(files, StopAfterOne()), 1)
        self.assertEqual(calls(self.root), 1)
        self.assertEqual(s.warm(files), 2)        # first already cached
        self.assertEqual(s.warm(files), 0)
        self.assertEqual(calls(self.root), 3)

    def test_persistence_across_instances(self):
        helper = make_helper(self.root, {"a.pdf": "persisted words"})
        s1 = Suggester(self.data, helper)
        f = self.inbox_file("a.pdf")
        s1.extract_text(f)
        s1.record_move("a.pdf", "placement", self.dest("placement")["path"])
        self.assertTrue((self.data / "learned.json").exists())
        self.assertTrue((self.data / "textcache.json").exists())
        learned = json.loads((self.data / "learned.json").read_text())
        toks = next(iter(learned.values()))
        self.assertIn("persisted", toks)           # cached text tokens learned too
        s2 = Suggester(self.data, helper)
        self.assertEqual(s2.cached_text(f), "persisted words")
        self.assertEqual(calls(self.root), 1)
        r = s2.suggest(self.inbox_file("persisted.pdf"), self.dests, use_text=False)
        self.assertEqual(r[0]["dest_id"], "placement")

    def test_lazy_data_dir(self):
        Suggester(self.data / "deep" / "dir")
        self.assertFalse((self.data / "deep").exists())


if __name__ == "__main__":
    unittest.main()
