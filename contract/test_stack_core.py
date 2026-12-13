import os
import re
import tempfile
import unittest
from datetime import datetime, timedelta
from pathlib import Path

import stack_core as sc
from stack_core import Store

V1_FILE = """---
id: 4f7aeaf5
from: Claude (for Kush)
to: Antigravity
kind: task
title: Test hand-off
status: question
priority: normal # a comment
created: 2026-12-06T21:54
files: [/tmp/agy_test.txt]
mode: plan
conv: c5a377ab-48f7-4c47-afb1-e5b7bc5bc8e1
run:
---

## What
Create /tmp/agy_test.txt containing hello, then report back

## Thread
- 2026-12-06 21:54 · Claude (for Kush): proposed for Antigravity (needs Kush to accept)
- 2026-12-06 21:54 · Kush: [new] accepted
- 2026-12-06 22:17 · Antigravity: [question] Revised plan:

1. **Pre-check (done):** exists
  2. indented line

Please confirm.
- 2026-12-06 22:27 · Kush: [new] say hello
"""

V1_SIMPLE = """---
id: 7f3a9c1e
from: Kush
to: Naman
kind: study
title: Read chapter 4
status: doing
priority: high
due: 2026-12-12T18:00 # optional
created: 2026-12-06T15:40
project: OffPay
files: [docs/a.md, docs/b.md]
---

## What
Short.

## Why
Because.

## Done when
- [ ] one

## Thread
- 2026-12-06 15:40 · Kush: sent
"""


class Clock:
    def __init__(self, start="2026-12-08T10:00:00"):
        self.t = datetime.fromisoformat(start)

    def __call__(self):
        return self.t

    def advance(self, **kw):
        self.t += timedelta(**kw)


class Base(unittest.TestCase):
    def setUp(self):
        self._td = tempfile.TemporaryDirectory()
        self.addCleanup(self._td.cleanup)
        self.root = Path(self._td.name) / "stack"
        self.clock = Clock()
        self.kush = Store(self.root, "Kush", self.clock)
        self.naman = Store(self.root, "Naman", self.clock)
        self.kclaude = Store(self.root, "Claude (for Kush)", self.clock)
        self.nclaude = Store(self.root, "Claude (for Naman)", self.clock)

    def send(self, store=None, to="Naman", **kw):
        kw.setdefault("kind", "task")
        kw.setdefault("title", "Fix the OTP screen")
        kw.setdefault("what", "Do it")
        return (store or self.kush).send(to, **kw)

    def all_files(self):
        return [p for p in self.root.rglob("*") if p.is_file()]


class TestFormat(unittest.TestCase):
    def test_v1_parses(self):
        m = sc.parse_item(V1_FILE)
        self.assertEqual(m["v"], 1)
        self.assertEqual((m["id"], m["from"], m["to"], m["status"], m["mode"]),
                         ("4f7aeaf5", "Claude (for Kush)", "Antigravity", "question", "plan"))
        self.assertEqual(m["priority"], "normal")
        self.assertEqual(m["files"], ["/tmp/agy_test.txt"])
        self.assertIn("Create /tmp/agy_test.txt", m["sections"]["What"])
        self.assertEqual(len(m["thread"]), 4)
        self.assertIn("2. indented line", m["thread"][2])
        self.assertIsNone(m["claim"])

    def test_v1_roundtrip(self):
        for text in (V1_FILE, V1_SIMPLE):
            a = sc.parse_item(text)
            out = sc.render_item(a)
            b = sc.parse_item(out)
            self.assertEqual(b["v"], 2)  # rewriting upgrades the file
            for k in ("id", "from", "to", "kind", "title", "status", "priority", "due", "created", "project",
                      "files", "mode", "conv", "thread", "sections"):
                self.assertEqual(a.get(k), b.get(k), k)
            self.assertEqual(sc.render_item(b), out)  # stable

    def test_v1_simple_fields(self):
        m = sc.parse_item(V1_SIMPLE)
        self.assertEqual(m["due"], "2026-12-12T18:00")
        self.assertEqual(m["files"], ["docs/a.md", "docs/b.md"])
        self.assertEqual(m["kind"], "study")

    def test_crlf_and_unknown_keys_and_extra_sections(self):
        text = V1_SIMPLE.replace("project: OffPay", "project: OffPay\nfuture_key: hello").replace("\n", "\r\n")
        text = text.replace("## Thread", "## Notes\nextra stuff\n\n## Thread")
        m = sc.parse_item(text)
        out = sc.render_item(m)
        self.assertIn("future_key: hello", out)
        self.assertIn("## Notes\nextra stuff", out)
        self.assertNotIn("\r", out)

    def test_values_with_hash_and_commas_survive(self):
        item = {"id": "aaaaaaaa", "title": "Fix #12 [urgent]", "links": ["https://x.io/a#b", "a, b"],
                "tags": ["x"], "sections": {"What": "w"}, "thread": []}
        back = sc.parse_item(sc.render_item(item))
        self.assertEqual(back["title"], "Fix #12 [urgent]")
        self.assertEqual(back["links"], ["https://x.io/a#b", "a, b"])

    def test_no_front_matter(self):
        self.assertEqual(sc.parse_item("just text"), {})


class TestMigrate(Base):
    def test_migrate_v1_folder(self):
        src = Path(self._td.name) / "v1"
        src.mkdir()
        (src / "2026-12-06-test-hand-off-4f7aeaf5.md").write_text(V1_FILE, encoding="utf-8")
        (src / "2026-12-06-read-chapter-4-7f3a9c1e.md").write_text(V1_SIMPLE, encoding="utf-8")
        (src / "STACK.md").write_text("# spec", encoding="utf-8")
        (src / "junk.md").write_text("no front matter", encoding="utf-8")
        before = {p.name: p.read_bytes() for p in src.iterdir()}
        rep = self.kush.migrate(src)
        self.assertEqual(rep["migrated"], 2)
        self.assertEqual([n for n, _ in rep["skipped"]], ["junk.md"])
        self.assertEqual({p.name: p.read_bytes() for p in src.iterdir()}, before)  # originals untouched
        # question-status agent item -> kind folder of antigravity; doing item -> naman/tasks
        self.assertTrue((self.root / "people/antigravity/tasks/2026-12-06-test-hand-off-4f7aeaf5.md").exists())
        self.assertTrue((self.root / "people/naman/tasks/2026-12-06-read-chapter-4-7f3a9c1e.md").exists())
        got = self.naman.get("7f3a9c1e")
        self.assertEqual(got["v"], 2)  # rewritten file carries the version
        self.assertEqual(got["owner"], "Naman")
        self.assertEqual(got["files"], ["docs/a.md", "docs/b.md"])
        # v1 item works with v2 ops
        self.naman.claim("7f3a9c1e", "Naman")
        self.naman.update("7f3a9c1e", "Naman", status="done", note="finished")
        # Kush (from) can still read the item; Aayush cannot
        self.assertEqual(self.kush.get("7f3a9c1e")["status"], "done")
        with self.assertRaises(sc.NotFound):
            Store(self.root, "Aayush", self.clock).get("7f3a9c1e")
        # idempotent
        rep2 = self.kush.migrate(src)
        self.assertEqual(rep2["migrated"], 0)

    def test_migrate_new_items_land_in_inbox(self):
        src = Path(self._td.name) / "v1"
        src.mkdir()
        (src / "x.md").write_text(V1_SIMPLE.replace("status: doing", "status: new"), encoding="utf-8")
        self.kush.migrate(src)
        self.assertEqual([i["id"] for i in self.naman.inbox()], ["7f3a9c1e"])
        self.assertTrue((self.root / "people/naman/inbox/2026-12-06-read-chapter-4-7f3a9c1e.md").exists())


class TestSendAccept(Base):
    def test_send_inbox_accept(self):
        it = self.send(why="because", done_when=["a", "b"], due="2026-12-12T18:00", tags=["otp"],
                       links=["https://example.com"], priority="high")
        self.assertEqual(len(it["id"]), 8)
        self.assertEqual(it["folder"], "inbox")
        self.assertTrue(Path(it["path"]).parent.as_posix().endswith("people/naman/inbox"))
        self.assertEqual([i["id"] for i in self.naman.inbox()], [it["id"]])
        self.assertEqual(self.kush.inbox(), [])
        acc = self.naman.accept(it["id"], "Naman")
        self.assertEqual(acc["folder"], "tasks")
        self.assertTrue(Path(acc["path"]).parent.as_posix().endswith("people/naman/tasks"))
        self.assertFalse(Path(it["path"]).exists())
        self.assertEqual(self.naman.inbox(), [])
        self.assertIn("accepted", acc["thread"][-1])
        got = self.naman.get(it["id"])
        self.assertEqual((got["priority"], got["tags"], got["due"], got["v"]), ("high", ["otp"], "2026-12-12T18:00", 2))
        self.assertIn("- [ ] a", got["sections"]["Done when"])

    def test_kinds_route_to_folders(self):
        for kind, folder in (("plan", "plans"), ("research", "research"), ("task", "tasks"), ("note", "tasks")):
            it = self.send(kind=kind, title=f"t {kind}")
            self.assertEqual(self.naman.accept(it["id"], "Naman")["folder"], folder)

    def test_agent_accepts_for_person_only(self):
        it = self.send()
        with self.assertRaises(sc.AccessDenied):  # Kush's agent is a reader (sender) but not the recipient
            self.kclaude.accept(it["id"])
        self.assertEqual(self.nclaude.accept(it["id"])["folder"], "tasks")  # Claude (for Naman) accepts Naman's

    def test_agent_sender_convention(self):
        it = self.send(self.kclaude, to="Naman")
        self.assertEqual(it["from"], "Claude (for Kush)")
        self.assertIn(it["id"], [i["id"] for i in self.kush.list()])  # Kush sees his agent's items
        self.assertIn(it["id"], [i["id"] for i in self.naman.inbox()])

    def test_to_claude_normalises(self):
        it = self.send(self.kush, to="@claude")
        self.assertEqual((it["to"], it["owner"]), ("Claude (for Kush)", "Kush"))
        self.assertEqual([i["id"] for i in self.kclaude.inbox()], [it["id"]])

    def test_validation(self):
        with self.assertRaises(sc.StackError):
            self.send(kind="bogus")
        with self.assertRaises(sc.StackError):
            self.send(title="  ")
        with self.assertRaises(sc.StackError):
            self.send(due="next week")
        with self.assertRaises(sc.StackError):
            self.send(parent="deadbeef")
        with self.assertRaises(sc.StackError):
            self.send(priority="urgent")


class TestAudience(Base):
    def test_default_audience_and_hiding(self):
        it = self.send()
        aay = Store(self.root, "Aayush", self.clock)
        self.assertEqual(aay.list(), [])
        with self.assertRaises(sc.NotFound):
            aay.get(it["id"])
        with self.assertRaises(sc.NotFound):
            aay.update(it["id"], "Aayush", note="hi")
        with self.assertRaises(sc.NotFound):
            aay.claim(it["id"], "Aayush")
        for s in (self.kush, self.naman, self.kclaude, self.nclaude):
            self.assertEqual(len(s.list()), 1, s.me)

    def test_agent_of_other_person_hidden(self):
        it = self.send(self.kclaude, to="Naman")  # from Claude (for Kush)
        other = Store(self.root, "Claude (for Aayush)", self.clock)
        self.assertEqual(other.list(), [])
        with self.assertRaises(sc.NotFound):
            other.get(it["id"])

    def test_explicit_audience_adds_readers(self):
        it = self.send(audience=["Chhavi", "Claude (for Chhavi)"])
        self.assertEqual(len(Store(self.root, "Chhavi", self.clock).list()), 1)
        self.assertEqual(len(Store(self.root, "Claude (for Chhavi)", self.clock).list()), 1)
        self.assertEqual(Store(self.root, "Aayush", self.clock).list(), [])
        # participants can never be locked out
        self.assertEqual(len(self.naman.list()), 1)

    def test_bare_agent_name_in_audience(self):
        self.send(audience=["Claude"])
        self.assertEqual(len(Store(self.root, "Claude (for Aayush)", self.clock).list()), 1)

    def test_list_filters(self):
        a = self.send(title="a", kind="plan")
        b = self.send(title="b", kind="task", to="Kush")
        self.naman.accept(a["id"], "Naman")
        self.assertEqual([i["id"] for i in self.kush.list(kind="plan")], [a["id"]])
        self.assertEqual([i["id"] for i in self.kush.list(owner="Kush")], [b["id"]])
        self.assertEqual([i["id"] for i in self.kush.list(status="new", owner="Naman")], [a["id"]])
        self.assertEqual(self.kush.list(status="done"), [])


class TestClaims(Base):
    def accepted(self, **kw):
        it = self.send(audience=["Antigravity", "Claude (for Kush)"], **kw)
        return self.naman.accept(it["id"], "Naman")["id"]

    def test_claim_sets_fields_and_status(self):
        i = self.accepted()
        c = self.naman.claim(i, "Naman", minutes=30)
        self.assertEqual(c["claim"]["by"], "Naman")
        self.assertEqual(c["claim"]["until"], "2026-12-08T10:30:00")
        self.assertEqual(c["status"], "doing")
        self.assertIn("claimed until 10:30", c["thread"][-1])
        self.assertEqual(self.kush.get(i)["claim"]["by"], "Naman")

    def test_claim_conflict_and_same_actor_renew(self):
        i = self.accepted()
        self.naman.claim(i, "Naman", 30)
        with self.assertRaises(sc.ClaimConflict):
            self.kush.claim(i, "Kush")
        with self.assertRaises(sc.ClaimConflict):
            self.kclaude.claim(i, "Claude (for Kush)")
        # Naman's own agent may renew (acts for the claimer)
        r = self.nclaude.claim(i, "Claude (for Naman)", 10)
        self.assertEqual(r["claim"]["by"], "Claude (for Naman)")
        self.assertEqual(self.naman.claim(i, "Naman", 5)["claim"]["by"], "Naman")

    def test_claim_expires(self):
        i = self.accepted()
        self.naman.claim(i, "Naman", 30)
        self.clock.advance(minutes=29)
        with self.assertRaises(sc.ClaimConflict):
            self.kush.claim(i, "Kush")
        self.clock.advance(minutes=1)
        self.assertIsNone(self.kush.get(i)["claim"])
        k = self.kush.claim(i, "Kush", 15)
        self.assertEqual(k["claim"]["by"], "Kush")

    def test_force(self):
        i = self.accepted()
        self.naman.claim(i, "Naman", 30)
        k = self.kush.claim(i, "Kush", 15, force=True)
        self.assertEqual(k["claim"]["by"], "Kush")
        self.assertIn("took over from Naman", k["thread"][-1])

    def test_release(self):
        i = self.accepted()
        self.naman.claim(i, "Naman", 30)
        with self.assertRaises(sc.ClaimConflict):
            self.kush.release(i, "Kush")
        r = self.naman.release(i, "Naman")
        self.assertIsNone(r["claim"])
        self.assertEqual(r["status"], "seen")
        self.kush.claim(i, "Kush")  # free again
        self.assertEqual(self.kush.release(i, "Kush", force=True)["claim"], None)
        self.assertIsNone(self.naman.release(i, "Naman")["claim"])  # idempotent

    def test_claim_requires_accept(self):
        it = self.send()
        with self.assertRaises(sc.StackError):
            self.naman.claim(it["id"], "Naman")

    def test_claim_bad_minutes(self):
        i = self.accepted()
        for m in (0, -5, 10 ** 6):
            with self.assertRaises(sc.StackError):
                self.naman.claim(i, "Naman", m)

    def test_others_cannot_change_status_while_claimed_but_may_note(self):
        i = self.accepted()
        self.naman.claim(i, "Naman", 30)
        with self.assertRaises(sc.ClaimConflict):
            self.kush.update(i, "Kush", status="done")
        n = self.kush.update(i, "Kush", note="how is it going?")
        self.assertEqual(n["status"], "doing")
        self.assertIsNotNone(n["claim"])

    def test_claim_roundtrips_on_disk(self):
        i = self.accepted()
        self.naman.claim(i, "Claude (for Naman)", 30)
        text = Path(self.naman.get(i)["path"]).read_text(encoding="utf-8")
        self.assertIn("claim_by: Claude (for Naman)", text)
        self.assertIn("claim_until: 2026-12-08T10:30:00", text)


class TestUpdate(Base):
    def test_update_appends_thread_status_and_fields(self):
        it = self.send()
        self.naman.accept(it["id"], "Naman")
        self.clock.advance(minutes=5)
        u = self.naman.update(it["id"], "Naman", status="doing", note="started", tags=["a", "b"], priority="low")
        self.assertEqual(u["status"], "doing")
        self.assertEqual(u["tags"], ["a", "b"])
        self.assertEqual(u["priority"], "low")
        self.assertEqual(u["updated"], "2026-12-08T10:05")
        self.assertEqual(u["thread"][-1], "2026-12-08 10:05 · Naman: [doing] started")
        n = self.naman.update(it["id"], "Naman", note="plain note")
        self.assertEqual(n["thread"][-1], "2026-12-08 10:05 · Naman: plain note")
        self.assertEqual(len(n["thread"]), 4)
        self.assertEqual(self.kush.get(it["id"])["thread"], n["thread"])  # persisted

    def test_multiline_note_roundtrips(self):
        it = self.send()
        self.naman.update(it["id"], "Naman", note="line1\nline2")
        self.assertEqual(self.kush.get(it["id"])["thread"][-1].split("\n")[1], "line2")

    def test_validation(self):
        it = self.send()
        with self.assertRaises(sc.StackError):
            self.naman.update(it["id"], "Naman", status="weird")
        with self.assertRaises(sc.StackError):
            self.naman.update(it["id"], "Naman", to="Aayush")
        with self.assertRaises(sc.StackError):
            self.naman.update(it["id"], "Naman")
        with self.assertRaises(sc.StackError):
            self.naman.update(it["id"], "Naman", due="soon")

    def test_audience_change_restricted_and_owner_move(self):
        it = self.send()
        with self.assertRaises(sc.NotFound):
            Store(self.root, "Chhavi", self.clock).update(it["id"], "Chhavi", note="x")
        self.kush.update(it["id"], "Kush", audience=["Chhavi"])
        self.assertEqual(len(Store(self.root, "Chhavi", self.clock).list()), 1)
        # a reader added through audience cannot widen it
        with self.assertRaises(sc.AccessDenied):
            Store(self.root, "Chhavi", self.clock).update(it["id"], "Chhavi", audience=["Aayush"])
        moved = self.kush.update(it["id"], "Kush", owner="Aayush")
        self.assertIn("people/aayush/inbox", moved["path"])
        self.assertFalse((self.root / "people/naman/inbox").exists() and any((self.root / "people/naman/inbox").iterdir()))

    def test_archive_and_unarchive_via_status(self):
        it = self.send()
        self.naman.accept(it["id"], "Naman")
        a = self.naman.update(it["id"], "Naman", status="archived")
        self.assertEqual(a["folder"], "archive")
        self.assertEqual(self.naman.list(), [])
        self.assertEqual(len(self.naman.list(status="archived")), 1)
        b = self.naman.update(it["id"], "Naman", status="doing")
        self.assertEqual(b["folder"], "tasks")


class TestExpiry(Base):
    def test_archive_expired(self):
        a = self.send(title="short", expires="2026-12-08T12:00")
        b = self.send(title="long", expires="2026-12-20")
        c = self.send(title="never")
        self.naman.accept(a["id"], "Naman")
        self.assertEqual(self.kush.archive_expired(), 0)
        self.clock.advance(hours=3)
        self.assertNotIn(a["id"], [i["id"] for i in self.naman.list()])  # hidden immediately
        self.assertEqual(self.kush.archive_expired(), 1)
        self.assertEqual(self.kush.archive_expired(), 0)
        got = self.naman.get(a["id"])
        self.assertEqual((got["folder"], got["status"]), ("archive", "archived"))
        self.assertIn("expired", got["thread"][-1])
        self.assertTrue(Path(got["path"]).parent.as_posix().endswith("people/naman/archive"))
        # explicit now, date-only means end of that day
        self.assertEqual(self.kush.archive_expired(datetime(2026, 12, 20, 23, 0)), 0)
        self.assertEqual(self.kush.archive_expired(datetime(2026, 12, 21, 0, 0)), 1)
        self.assertEqual([i["id"] for i in self.naman.inbox()], [c["id"]])

    def test_expired_inbox_item_not_listed(self):
        self.send(expires="2026-12-08T10:30")
        self.assertEqual(len(self.naman.inbox()), 1)
        self.clock.advance(hours=1)
        self.assertEqual(self.naman.inbox(), [])


class TestChannels(Base):
    def setUp(self):
        super().setUp()
        self.ch = self.kush.channel_create("offpay", "OffPay team", ["Naman", "Claude (for Kush)"],
                                           pinned={"deadline": "2026-12-20T09:00", "links": ["https://example.com/doc"]})

    def test_create(self):
        self.assertEqual(self.ch["members"][0], "Kush")  # creator added
        self.assertEqual(self.ch["pinned"], {"deadline": "2026-12-20T09:00", "links": ["https://example.com/doc"]})
        with self.assertRaises(sc.StackError):
            self.kush.channel_create("offpay", "dup", ["Naman"])
        for bad in ("../x", "Has Space", "a/b", "", "con"):
            with self.assertRaises(sc.StackError):
                self.kush.channel_create(bad, "t", [])

    def test_membership_enforced(self):
        aay = Store(self.root, "Aayush", self.clock)
        with self.assertRaises(sc.AccessDenied):
            aay.channel_read("offpay", "Aayush")
        with self.assertRaises(sc.AccessDenied):
            aay.channel_post("offpay", "Aayush", "hi")
        with self.assertRaises(sc.AccessDenied):
            aay.channel_read("no-such", "Aayush")  # same error as non-member: no existence leak
        self.assertEqual(aay.channel_list(), [])
        self.assertEqual([c["slug"] for c in self.naman.channel_list()], ["offpay"])
        # agent acting for a member can read; agent for a non-member cannot
        self.assertEqual(self.kclaude.channel_read("offpay", "Claude (for Kush)"), [])
        with self.assertRaises(sc.AccessDenied):
            Store(self.root, "Claude (for Aayush)").channel_read("offpay", "Claude (for Aayush)")

    def test_messages_ordered_mentions_reply(self):
        m1 = self.kush.channel_post("offpay", "Kush", "first, @naman please look and @claude too; mail a@b.com")
        m2 = self.naman.channel_post("offpay", "Naman", "second", reply_to=m1["id"])  # same second
        self.clock.advance(seconds=30)
        m3 = self.kclaude.channel_post("offpay", "Claude (for Kush)", "third @Kush", mentions=["Chhavi"])
        msgs = self.naman.channel_read("offpay", "Naman")
        self.assertEqual([m["id"] for m in msgs], [m1["id"], m2["id"], m3["id"]])
        self.assertEqual(msgs[0]["mentions"], ["Naman", "Claude (for Kush)"])
        self.assertEqual(msgs[1]["reply_to"], m1["id"])
        self.assertEqual(msgs[2]["mentions"], ["Kush", "Chhavi"])
        self.assertEqual(msgs[2]["from"], "Claude (for Kush)")
        self.assertTrue(msgs[0]["text"].startswith("first"))
        since = self.naman.channel_read("offpay", "Naman", since="2026-12-08T10:00:10")
        self.assertEqual([m["id"] for m in since], [m3["id"]])
        names = sorted(p.name for p in (self.root / "channels/offpay/messages").glob("*.md"))
        self.assertTrue(all(re.match(r"^\d{8}-\d{6}-[0-9a-f]{8}\.md$", n) for n in names))
        self.assertEqual(names, sorted(names))

    def test_post_validation(self):
        with self.assertRaises(sc.StackError):
            self.kush.channel_post("offpay", "Kush", "  ")
        with self.assertRaises(sc.NotFound):
            self.kush.channel_post("offpay", "Kush", "x", reply_to="deadbeef")

    def test_parse_mentions(self):
        mem = ["Kush", "Naman", "Claude (for Kush)"]
        self.assertEqual(sc.parse_mentions("@kush hi @NAMAN @nobody x@y.io @claude", mem),
                         ["Kush", "Naman", "Claude (for Kush)"])


class TestHandoff(Base):
    def test_handoff_links_parent(self):
        r = self.send(self.kclaude, to="Claude (for Kush)", kind="research", title="Research OTP flows",
                      what="find options", files=["docs/otp.md"], project="OffPay")
        r = self.kclaude.accept(r["id"])
        child = self.kclaude.handoff(r["id"], "@antigravity", "Implement option B from the research")
        self.assertEqual(child["parent"], r["id"])
        self.assertEqual(child["to"], "Antigravity")
        self.assertEqual(child["status"], "proposed")
        self.assertEqual(child["files"], ["docs/otp.md"])
        self.assertIn("people/antigravity/inbox", child["path"])
        self.assertIn(r["id"], child["sections"]["What"])
        parent = self.kush.get(r["id"])
        self.assertIn(f"handed off to Antigravity as {child['id']}", parent["thread"][-1])
        self.assertEqual([c["id"] for c in self.kush.children(r["id"])], [child["id"]])
        # Kush sees the pending approval in his inbox; the agent cannot approve it
        self.assertEqual([i["id"] for i in self.kush.inbox()], [child["id"]])
        with self.assertRaises(sc.AccessDenied):
            self.kclaude.accept(child["id"])
        with self.assertRaises(sc.NotFound):  # Naman is not in the audience at all
            self.naman.accept(child["id"], "Naman")
        acc = self.kush.accept(child["id"], "Kush")
        self.assertEqual((acc["status"], acc["folder"]), ("new", "tasks"))
        self.assertIn("people/antigravity/tasks", acc["path"])
        self.assertEqual(self.kush.inbox(), [])
        # still hidden from outsiders
        with self.assertRaises(sc.NotFound):
            Store(self.root, "Aayush", self.clock).get(child["id"])

    def test_handoff_to_person(self):
        t = self.send(self.kush, to="Kush", title="plan work", what="w")
        child = self.kush.handoff(t["id"], "Naman", "please continue", kind="plan", title="Continue")
        self.assertEqual((child["status"], child["kind"], child["title"]), ("new", "plan", "Continue"))
        self.assertIn(child["id"], [i["id"] for i in self.naman.inbox()])
        # Naman can read the child but not the parent (audience is not widened backwards)
        with self.assertRaises(sc.NotFound):
            self.naman.get(t["id"])

    def test_handoff_needs_visible_parent(self):
        t = self.send()
        with self.assertRaises(sc.NotFound):
            Store(self.root, "Aayush", self.clock).handoff(t["id"], "Naman", "x")

    def test_parent_on_send(self):
        p = self.send()
        c = self.send(parent=p["id"], title="sub")
        self.assertEqual(self.kush.get(c["id"])["parent"], p["id"])


class TestFilesystem(Base):
    def test_atomic_write_leaves_no_tmp(self):
        it = self.send()
        self.naman.accept(it["id"], "Naman")
        self.naman.claim(it["id"], "Naman")
        self.kush.channel_create("c1", "C", ["Naman"])
        self.kush.channel_post("c1", "Kush", "hi")
        self.kush.archive_expired()
        self.assertTrue(self.all_files())
        self.assertFalse([p for p in self.all_files() if p.name.endswith(".tmp") or p.name.startswith(".")])

    def test_failed_replace_cleans_tmp(self):
        d = Path(self._td.name) / "w"
        real = os.replace

        def boom(a, b):
            raise OSError("disk says no")

        sc.os.replace = boom
        try:
            with self.assertRaises(OSError):
                sc.atomic_write(d / "x.md", "data")
        finally:
            sc.os.replace = real
        self.assertEqual(list(d.iterdir()), [])
        sc.atomic_write(d / "x.md", "data")
        self.assertEqual((d / "x.md").read_text(), "data")
        self.assertEqual([p.name for p in d.iterdir()], ["x.md"])

    def test_windows_safe_filenames(self):
        bad = 'Fix: "OTP" <screen>? a|b*c/d\\e.'
        self.send(title=bad, to="Naman (the: great)")
        self.send(to="Claude (for Ku:sh)", title="CON")
        self.kush.channel_create("team-1", "t", ["Naman"])
        self.kush.channel_post("team-1", "Kush", "x")
        illegal = re.compile(r'[<>:"/\\|?*\x00-\x1f]')
        for p in self.all_files():
            rel = p.relative_to(self.root)
            for part in rel.parts:
                self.assertFalse(illegal.search(part), part)
                self.assertFalse(part.endswith((".", " ")), part)
                self.assertNotIn(part.split(".")[0].lower(), sc._RESERVED, part)

    def test_person_slug_reserved_and_agents(self):
        self.assertEqual(sc.person_slug("Claude (for Kush)"), "kush")
        self.assertEqual(sc.person_slug("NUL"), "nul-x")
        self.assertEqual(sc.person_slug("../../etc"), "etc")
        self.assertEqual(sc.person_slug("???"), "unknown")

    def test_id_lookup_is_strict(self):
        for bad in ("../x", "*", "ABCDEFGH", "abc", ""):
            with self.assertRaises(sc.NotFound):
                self.kush.get(bad)

    def test_files_are_utf8_lf(self):
        it = self.send(title="Café – हिंदी", what="✓ ok")
        raw = Path(it["path"]).read_bytes()
        self.assertNotIn(b"\r", raw)
        self.assertEqual(self.naman.get(it["id"])["title"], "Café – हिंदी")


if __name__ == "__main__":
    unittest.main()
