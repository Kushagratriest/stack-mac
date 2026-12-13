"""
stack_core - reference implementation of the Stack shared contract, v2 (see CONTRACT.md).

Stdlib only. Plain files in, plain files out: a Mac app (Swift), a Windows app (Python)
and agents (through MCP) all read and write the same layout. This module is the
reference for behaviour; ports must match it, not the other way round.

    store = Store("<root>", me="Claude (for Kush)")
    item = store.send("Naman", "task", "Review the OTP screen", "Look at ...")
"""
from __future__ import annotations

import json
import os
import re
import secrets
import tempfile
from datetime import datetime, timedelta
from pathlib import Path

CONTRACT_VERSION = 2

STATUSES = ("proposed", "new", "seen", "doing", "question", "done", "declined", "archived")  # v1 + archived
KINDS = ("task", "plan", "research", "question", "study", "note")  # v1 + research
KIND_FOLDER = {"task": "tasks", "plan": "plans", "research": "research"}  # others -> tasks
FOLDERS = ("inbox", "tasks", "plans", "research", "archive")
PRIORITIES = ("low", "normal", "high")
KNOWN_AGENTS = {"antigravity": "Antigravity"}  # external agents that have their own folder + need human approval

FIELD_ORDER = ("v", "id", "from", "to", "kind", "title", "status", "priority", "due", "created", "updated",
               "project", "owner", "audience", "expires", "tags", "links", "parent", "files",
               "mode", "model", "conv", "run")
LIST_FIELDS = ("files", "audience", "tags", "links")
CLAIM_KEYS = ("claim_by", "claim_at", "claim_until")
DERIVED = ("body", "thread", "sections", "claim", "path", "folder")  # never written to front-matter
EDITABLE = ("title", "priority", "due", "project", "tags", "links", "audience", "expires", "files", "owner", "parent")
RESTRICTED = ("audience", "owner")  # only the owner or the sender may change these
SECTION_ORDER = ("What", "Why", "Done when")
MAX_CLAIM_MINUTES = 7 * 24 * 60

_ID_RE = re.compile(r"^[0-9a-f]{8}$")
_SLUG_RE = re.compile(r"^[a-z0-9][a-z0-9-]{0,39}$")
_ACTOR_RE = re.compile(r"^(.+?)\s*\(for\s+(.+?)\)\s*$", re.I)
_RESERVED = {"con", "prn", "aux", "nul", *(f"com{i}" for i in range(1, 10)), *(f"lpt{i}" for i in range(1, 10))}


class StackError(ValueError):
    pass


class NotFound(StackError):
    """No such item/channel - also raised when it exists but the reader may not see it."""


class AccessDenied(StackError, PermissionError):
    pass


class ClaimConflict(StackError):
    pass


# ----------------------------------------------------------------------------- names

def split_actor(name: str) -> tuple[str, str]:
    """'Claude (for Kush)' -> ('Claude', 'Kush'); 'Kush' -> ('Kush', 'Kush')."""
    name = (name or "").strip()
    m = _ACTOR_RE.match(name)
    return (m.group(1).strip(), m.group(2).strip()) if m else (name, name)


def person_of(name: str) -> str:
    return split_actor(name)[1]


def is_agent_name(name: str) -> bool:
    base, person = split_actor(name)
    return base != person or base.lower() in KNOWN_AGENTS or base.lower() == "claude"


def reader_ids(name: str) -> set[str]:
    """Identities a reader answers to: full name, bare agent name, and the person it acts for."""
    base, person = split_actor(name)
    return {x.lower() for x in (name.strip(), base, person) if x}


def entry_ids(name: str) -> set[str]:
    """Identities an audience/member entry grants: the entry itself and the person behind it."""
    return {x.lower() for x in ((name or "").strip(), person_of(name)) if x}


def related(a: str, b: str) -> bool:
    """Same actor, or a person and an agent acting for that person."""
    (_, pa), (_, pb) = split_actor(a), split_actor(b)
    a, b = a.strip().lower(), b.strip().lower()
    return a == b or a == pb.lower() or b == pa.lower()


def slugify(s: str, default: str = "item", n: int = 40) -> str:
    s = re.sub(r"[^a-z0-9]+", "-", (s or "").lower()).strip("-")[:n].strip("-")
    return s or default


def person_slug(name: str) -> str:
    s = slugify(person_of(name), "unknown")
    return s + "-x" if s in _RESERVED else s


def _clean_list(x) -> list[str]:
    if x is None:
        return []
    if isinstance(x, str):
        x = [x]
    out: list[str] = []
    for i in x:
        i = str(i).strip()
        if i and i.lower() not in (o.lower() for o in out):
            out.append(i)
    return out


# ----------------------------------------------------------------------------- time

def parse_dt(s) -> datetime:
    if isinstance(s, datetime):
        dt = s
    else:
        s = str(s).strip()
        if len(s) > 10 and s[10] == " ":
            s = s[:10] + "T" + s[11:]
        try:
            dt = datetime.fromisoformat(s[:-1] + "+00:00" if s.endswith("Z") else s)
        except ValueError:
            raise StackError(f"not an ISO date/time: {s!r}") from None
    return dt.astimezone().replace(tzinfo=None) if dt.tzinfo else dt


def _expiry_dt(s) -> datetime:
    """A date-only expiry (2026-12-12) lasts through the end of that day."""
    dt = parse_dt(s)
    return dt + timedelta(days=1) if isinstance(s, str) and len(s.strip()) == 10 else dt


def fmt_min(dt: datetime) -> str:
    return dt.strftime("%Y-%m-%dT%H:%M")


def fmt_sec(dt: datetime) -> str:
    return dt.strftime("%Y-%m-%dT%H:%M:%S")


# ----------------------------------------------------------------------------- file format

def _fmt_scalar(v) -> str:
    v = re.sub(r"\s*[\r\n]+\s*", " ", str(v)).strip()
    return json.dumps(v, ensure_ascii=False) if re.search(r'\s#|^["\[]', v) else v


def _fmt_list(items) -> str:
    out = [json.dumps(i, ensure_ascii=False) if re.search(r'[,\[\]"#]', i) else i for i in map(str, items)]
    return "[" + ", ".join(out) + "]"


def _scan_list(raw: str):
    """Parse '[a, "b, c", d]' (quote-aware). Returns (items, ok). Anything after ']' is ignored."""
    i, items, dec = 1, [], json.JSONDecoder()
    while i < len(raw):
        while i < len(raw) and raw[i] in " \t":
            i += 1
        if i >= len(raw):
            break
        if raw[i] == "]":
            return items, True
        if raw[i] == '"':
            try:
                s, i = dec.raw_decode(raw, i)
            except ValueError:
                return items, False
            items.append(str(s))
        else:
            j = i
            while j < len(raw) and raw[j] not in ",]":
                j += 1
            tok = raw[i:j].strip().strip("'\"")
            if tok:
                items.append(tok)
            i = j
        while i < len(raw) and raw[i] in " \t":
            i += 1
        if i < len(raw) and raw[i] == ",":
            i += 1
    return items, False


def _parse_value(raw: str):
    raw = raw.strip()
    if raw.startswith('"'):
        try:
            s, _ = json.JSONDecoder().raw_decode(raw)
            if isinstance(s, str):
                return s
        except ValueError:
            pass
    if raw.startswith("["):
        items, ok = _scan_list(raw)
        if ok:
            return items
    raw = re.sub(r"\s+#.*$", "", raw).strip()  # v1: trailing "  # comment"
    if raw.startswith("[") and raw.endswith("]"):
        return [x.strip().strip("'\"") for x in raw[1:-1].split(",") if x.strip()]
    return raw


def split_front(text: str):
    """-> (meta dict, body str) or None when there is no front-matter."""
    text = text.replace("\r\n", "\n").lstrip("﻿")
    m = re.match(r"^---\n(.*?)\n---\n?(.*)$", text, re.S)
    if not m:
        return None
    meta: dict = {}
    for line in m.group(1).splitlines():
        if ":" not in line or line.lstrip().startswith("#"):
            continue
        k, v = line.split(":", 1)
        meta[k.strip()] = _parse_value(v)
    return meta, m.group(2)


def parse_item(text: str) -> dict:
    """Parse a v1 or v2 stack file. Returns {} when it has no front-matter."""
    sp = split_front(text)
    if not sp:
        return {}
    meta, body = sp
    meta["v"] = int(meta["v"]) if str(meta.get("v", "")).isdigit() else 1
    for k in LIST_FIELDS:
        if k in meta:
            meta[k] = _clean_list(meta[k])
    claim = {k[6:]: meta.pop(k) for k in CLAIM_KEYS if k in meta}
    meta["claim"] = claim if claim.get("by") else None
    sections: dict[str, str] = {}
    thread_lines: list[str] = []
    cur, buf = None, []

    def flush():
        if cur == "Thread":
            thread_lines.extend(buf)
        elif cur is not None:
            sections[cur] = "\n".join(buf).strip()

    for line in body.split("\n"):
        m = re.match(r"^## (.+?)\s*$", line)
        if m:
            flush()
            cur, buf = m.group(1), []
        else:
            buf.append(line)
    flush()
    items: list[str] = []
    for l in thread_lines:
        if re.match(r"^- \d{4}-\d{2}-\d{2} ", l):
            items.append(l[2:].strip())
        elif items:  # continuation of a multi-line entry
            items[-1] += "\n" + (l[2:] if l.startswith("  ") else l).rstrip()
    meta["thread"] = [t.rstrip() for t in items]
    meta["sections"] = {k: v for k, v in sections.items() if v}
    meta["body"] = body
    return meta


def render_item(item: dict) -> str:
    """Write an item as a v2 file (adds `v: 2`, keeps unknown front-matter keys and extra sections)."""
    item = dict(item)
    item["v"] = 2
    fm: list[str] = []

    def emit(k, v):
        if v in (None, "", [], {}):
            return
        fm.append(f"{k}: {_fmt_list(v) if isinstance(v, list) else _fmt_scalar(v)}")

    for k in FIELD_ORDER:
        emit(k, item.get(k))
    c = item.get("claim")
    if c and c.get("by"):
        for k in ("by", "at", "until"):
            emit("claim_" + k, c.get(k))
    for k in item:  # forward-compat: keep what we don't know
        if k not in FIELD_ORDER and k not in DERIVED and k not in CLAIM_KEYS:
            emit(k, item[k])
    out = ["---", *fm, "---", ""]
    secs = item.get("sections") or {}
    for name in [*SECTION_ORDER, *[s for s in secs if s not in SECTION_ORDER]]:
        if secs.get(name):
            out += [f"## {name}", secs[name].strip(), ""]
    out.append("## Thread")
    for t in item.get("thread") or []:
        first, *rest = t.split("\n")
        out.append("- " + first)
        out += [("  " + l).rstrip() for l in rest]
    out.append("")
    return "\n".join(out)


def atomic_write(path, text: str) -> None:
    """tmp file in the same folder + os.replace; never leaves a half-written file or a stray tmp."""
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix="." + path.name + ".", suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as f:
            f.write(text)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def _line(ts: datetime, actor: str, status: str | None, note: str) -> str:
    note = "\n".join(l.rstrip() for l in (note or "").strip().splitlines() if l.strip())
    return f"{ts:%Y-%m-%d %H:%M} · {actor}: " + (f"[{status}] " if status else "") + note


def parse_mentions(text: str, members: list[str]) -> list[str]:
    """'@naman' / '@claude' -> member names (full name, or bare agent name like 'Claude')."""
    out: list[str] = []
    for tok in re.findall(r"(?<![\w.@])@([A-Za-z][\w-]*)", text or ""):
        for m in members:
            if tok.lower() in (m.lower(), split_actor(m)[0].lower()) and m not in out:
                out.append(m)
    return out


# ----------------------------------------------------------------------------- store

class Store:
    def __init__(self, root, me: str, clock=None):
        self.root = Path(os.path.expanduser(str(root)))
        self.me = (me or "").strip()
        self.clock = clock or datetime.now

    # ---- plumbing
    def _now(self) -> datetime:
        return self.clock().replace(microsecond=0)

    def _reader(self, reader) -> str:
        r = (reader or self.me or "").strip()
        if not r:
            raise StackError("Say who is acting (Store(root, me=...))")
        return r

    def _norm_to(self, to: str) -> str:
        to = (to or "").strip().lstrip("@").strip()
        if not to:
            raise StackError("Who is it for?")
        if to.lower() == "claude" and self.me:
            return f"Claude (for {person_of(self.me)})"
        return KNOWN_AGENTS.get(to.lower(), to)

    def _paths(self, folders=FOLDERS):
        base = self.root / "people"
        if not base.is_dir():
            return
        for pdir in sorted(p for p in base.iterdir() if p.is_dir()):
            for f in folders:
                d = pdir / f
                if d.is_dir():
                    yield from sorted(d.glob("*.md"))

    def _load(self, path: Path) -> dict | None:
        try:
            item = parse_item(Path(path).read_text(encoding="utf-8"))
        except OSError:
            return None
        if not item.get("id"):
            return None
        item["path"], item["folder"] = str(path), Path(path).parent.name
        item.setdefault("owner", person_of(item.get("to") or item.get("from") or "") or "unassigned")
        c = item.get("claim")
        if c:  # an expired claim does not exist
            try:
                if parse_dt(c["until"]) <= self._now():
                    item["claim"] = None
            except (KeyError, StackError):
                item["claim"] = None
        return item

    def _find(self, id: str) -> dict | None:
        if not _ID_RE.match(str(id)):
            return None
        for p in sorted((self.root / "people").glob(f"*/*/*-{id}.md")):
            if p.parent.name in FOLDERS:
                return self._load(p)
        return None

    def _can_read(self, item: dict, reader: str) -> bool:
        granted: set[str] = set()
        for n in (item.get("from"), item.get("to"), item.get("owner"), *item.get("audience", [])):
            if n:
                granted |= entry_ids(n)
        return bool(reader_ids(reader) & granted)

    def _expired(self, item: dict, now: datetime | None = None) -> bool:
        if not item.get("expires"):
            return False
        try:
            return _expiry_dt(item["expires"]) <= (now or self._now())
        except StackError:
            return False

    def _save(self, item: dict, folder: str | None = None) -> dict:
        """Atomically write the item; move it when its folder or owner changed."""
        folder = folder or item.get("folder") or "inbox"
        old = Path(item["path"]) if item.get("path") else None
        name = old.name if old else f"{item['created'][:10]}-{slugify(item['title'])}-{item['id']}.md"
        dest = self.root / "people" / person_slug(item["owner"]) / folder / name
        text = render_item(item)
        if old and old.exists() and old != dest:
            atomic_write(old, text)
            dest.parent.mkdir(parents=True, exist_ok=True)
            os.replace(old, dest)
        else:
            atomic_write(dest, text)
        item["path"], item["folder"] = str(dest), folder
        return item

    def _touch(self, item: dict, line: str | None = None) -> None:
        item["updated"] = fmt_min(self._now())
        if line:
            item.setdefault("thread", []).append(line)

    def _new_id(self) -> str:
        while True:
            i = secrets.token_hex(4)
            if not self._find(i):
                return i

    # ---- items
    def _create(self, to, kind, title, what, why, done_when, due, priority, audience, expires, tags, links,
                parent, extra, status, first_line) -> dict:
        me = self._reader(None)
        to = self._norm_to(to)
        if kind not in KINDS:
            raise StackError(f"kind must be one of {', '.join(KINDS)}")
        title = re.sub(r"\s+", " ", title or "").strip()[:120]
        if not title or not (what or "").strip():
            raise StackError("An item needs a title and a 'what'")
        if priority not in PRIORITIES:
            raise StackError(f"priority must be one of {', '.join(PRIORITIES)}")
        for v in (due, expires):
            if v:
                parse_dt(v)
        if parent and not self.get(parent):
            raise NotFound(f"No item {parent}")
        if isinstance(done_when, str):
            done_when = [l.strip("-• ").strip() for l in done_when.splitlines() if l.strip()]
        now = self._now()
        item = {"v": 2, "id": self._new_id(), "from": me, "to": to, "kind": kind, "title": title,
                "status": status, "priority": priority, "due": due or None, "created": fmt_min(now),
                "updated": fmt_min(now), "owner": person_of(to), "audience": _clean_list(audience),
                "expires": expires or None, "tags": _clean_list(tags), "links": _clean_list(links),
                "parent": parent or None, "claim": None,
                "sections": {"What": what, "Why": why or "",
                             "Done when": "\n".join(f"- [ ] {d}" for d in done_when or [])}}
        for k in ("project", "files", "mode", "model", "conv"):
            if extra.get(k):
                item[k] = _clean_list(extra[k]) if k == "files" else extra[k]
        bad = set(extra) - {"project", "files", "mode", "model", "conv"}
        if bad:
            raise StackError(f"unknown field(s): {', '.join(sorted(bad))}")
        item["thread"] = [first_line(item, now)]
        return self._save(item, "inbox")

    def send(self, to, kind, title, what, why="", done_when=None, due=None, priority="normal", audience=None,
             expires=None, tags=None, links=None, parent=None, **extra) -> dict:
        """Create an item in the recipient's inbox/. Extra v1 fields: project, files, mode, model, conv."""
        return self._create(to, kind, title, what, why, done_when, due, priority, audience, expires, tags, links,
                            parent, extra, "new", lambda it, now: _line(now, self.me, None, "sent"))

    def get(self, id: str, reader: str | None = None) -> dict:
        reader = self._reader(reader)
        item = self._find(id)
        if not item or not self._can_read(item, reader):
            raise NotFound(f"No item {id}")
        return item

    def _visible(self, reader: str, folders) -> list[dict]:
        now = self._now()
        out = []
        for p in self._paths(folders):
            it = self._load(p)
            if it and self._can_read(it, reader) and not (it["folder"] != "archive" and self._expired(it, now)):
                out.append(it)
        return sorted(out, key=lambda i: (i.get("created", ""), i["id"]))

    def inbox(self, reader: str | None = None) -> list[dict]:
        """Unaccepted items addressed to the reader (or the person it acts for), plus hand-offs
        the reader's person still has to approve (status proposed)."""
        reader = self._reader(reader)
        me_p = person_of(reader).lower()
        out = []
        for it in self._visible(reader, ("inbox",)):
            mine = it["owner"].lower() == me_p
            to_approve = it.get("status") == "proposed" and person_of(it.get("from", "")).lower() == me_p
            if mine or to_approve:
                out.append(it)
        return out

    def list(self, reader: str | None = None, kind=None, status=None, owner=None, include_archived=False) -> list[dict]:
        reader = self._reader(reader)
        folders = FOLDERS if (include_archived or status == "archived") else FOLDERS[:-1]
        return [i for i in self._visible(reader, folders)
                if (not kind or i.get("kind") == kind) and (not status or i.get("status") == status)
                and (not owner or person_of(i["owner"]).lower() == person_of(owner).lower())]

    def children(self, id: str, reader: str | None = None) -> list[dict]:
        return [i for i in self._visible(self._reader(reader), FOLDERS) if i.get("parent") == id]

    def accept(self, id: str, reader: str | None = None) -> dict:
        """Move an inbox item to tasks/plans/research. A `proposed` agent hand-off may only be accepted by
        the human it was proposed on behalf of; everything else by the owner or an agent acting for them."""
        reader = self._reader(reader)
        item = self.get(id, reader)
        if item["folder"] != "inbox":
            return item
        if item.get("status") == "proposed":
            if is_agent_name(reader) or reader.lower() != person_of(item["from"]).lower():
                raise AccessDenied(f"only {person_of(item['from'])} can accept this hand-off")
        elif person_of(reader).lower() != item["owner"].lower() and person_of(reader).lower() != person_of(item["to"]).lower():
            raise AccessDenied("only the recipient (or their agent) can accept")
        new_status = "new" if item.get("status") == "proposed" else None
        if new_status:
            item["status"] = new_status
        self._touch(item, _line(self._now(), reader, new_status, "accepted"))
        return self._save(item, KIND_FOLDER.get(item.get("kind"), "tasks"))

    def claim(self, id: str, by: str, minutes: int = 60, force: bool = False) -> dict:
        item = self.get(id, by)
        if item["folder"] in ("inbox", "archive") or item.get("status") == "proposed":
            raise StackError("Accept the item before claiming it")
        if not 0 < minutes <= MAX_CLAIM_MINUTES:
            raise StackError(f"minutes must be between 1 and {MAX_CLAIM_MINUTES}")
        cur, now = item.get("claim"), self._now()
        forced = ""
        if cur and not related(by, cur["by"]):
            if not force:
                raise ClaimConflict(f"claimed by {cur['by']} until {cur['until']}")
            forced = f" (took over from {cur['by']})"
        until = now + timedelta(minutes=minutes)
        item["claim"] = {"by": by, "at": fmt_sec(now), "until": fmt_sec(until)}
        if item.get("status") in ("new", "seen"):
            item["status"] = "doing"
        self._touch(item, _line(now, by, item["status"], f"claimed until {until:%H:%M}{forced}"))
        return self._save(item)

    def release(self, id: str, by: str, force: bool = False) -> dict:
        item = self.get(id, by)
        cur = item.get("claim")
        if not cur:
            return item
        if not related(by, cur["by"]) and not force:
            raise ClaimConflict(f"claimed by {cur['by']}")
        item["claim"] = None
        if item.get("status") == "doing":
            item["status"] = "seen"
        self._touch(item, _line(self._now(), by, item["status"], "released claim"))
        return self._save(item)

    def update(self, id: str, by: str, status: str | None = None, note: str | None = None, **fields) -> dict:
        item = self.get(id, by)
        if status and status not in STATUSES:
            raise StackError(f"status must be one of {', '.join(STATUSES)}")
        bad = set(fields) - set(EDITABLE)
        if bad:
            raise StackError(f"cannot change: {', '.join(sorted(bad))}")
        if not (status or note or fields):
            raise StackError("Nothing to update")
        cur = item.get("claim")
        if cur and not related(by, cur["by"]) and (status or fields):
            raise ClaimConflict(f"claimed by {cur['by']} until {cur['until']}; you can only add a note")
        if any(k in fields for k in RESTRICTED) and person_of(by).lower() not in (
                item["owner"].lower(), person_of(item["from"]).lower()):
            raise AccessDenied("only the owner or the sender can change owner/audience")
        for k, v in fields.items():
            if k in ("tags", "links", "audience", "files"):
                v = _clean_list(v)
            elif k == "priority":
                if v not in PRIORITIES:
                    raise StackError(f"priority must be one of {', '.join(PRIORITIES)}")
            elif k in ("due", "expires") and v:
                parse_dt(v)
            elif k == "parent" and v and not self.get(v, by):
                raise NotFound(f"No item {v}")
            elif k == "owner" and not (v or "").strip():
                raise StackError("owner cannot be empty")
            elif k == "title":
                v = re.sub(r"\s+", " ", v or "").strip()[:120]
                if not v:
                    raise StackError("title cannot be empty")
            item[k] = v if isinstance(v, list) else (v or None)
        folder = item["folder"]
        if status:
            item["status"] = status
            if status in ("done", "declined", "archived"):
                item["claim"] = None
            if status == "archived":
                folder = "archive"
            elif folder == "archive":
                folder = KIND_FOLDER.get(item.get("kind"), "tasks")
        text = note or (f"updated {', '.join(sorted(fields))}" if fields and not status else "")
        self._touch(item, _line(self._now(), by, status, text))
        return self._save(item, folder)

    def archive_expired(self, now: datetime | None = None) -> int:
        """Move every item whose `expires` has passed to archive/ (status archived). Returns the count.
        Not scoped to a reader: this is housekeeping run by an app, not an agent tool."""
        now = parse_dt(now) if now else self._now()
        n = 0
        for p in list(self._paths(FOLDERS[:-1])):
            it = self._load(p)
            if it and self._expired(it, now):
                it["status"], it["claim"] = "archived", None
                self._touch(it, _line(now, "system", "archived", f"expired {it['expires']}"))
                self._save(it, "archive")
                n += 1
        return n

    def handoff(self, from_item: str, to: str, note: str, kind: str = "task", title: str | None = None) -> dict:
        """Tracked hand-off: a new item (parent = from_item) for `to`; the parent's thread records it.
        Hand-offs to an external agent (Antigravity) start `proposed` until the sender's human accepts."""
        me = self._reader(None)
        parent = self.get(from_item)
        target = self._norm_to(to)
        proposed = target.lower() in KNOWN_AGENTS and person_of(target).lower() != person_of(me).lower()
        who = person_of(me)
        readers = [parent.get("from"), parent.get("to"), parent.get("owner"), *parent.get("audience", [])]
        extra = {k: parent[k] for k in ("project", "files") if parent.get(k)}
        first = (lambda it, now: _line(now, me, "proposed", f"handed off from {parent['id']} to {target} (needs {who} to accept)")) \
            if proposed else (lambda it, now: _line(now, me, None, f"handed off from {parent['id']}"))
        child = self._create(target, kind, title or f"Hand-off: {parent['title']}",
                             f"{note.strip()}\n\nContinues {parent['id']}: {parent['title']}", "", None, None,
                             parent.get("priority", "normal"), _clean_list(readers), None, parent.get("tags"), None,
                             parent["id"], extra, "proposed" if proposed else "new", first)
        parent = self._find(parent["id"])
        self._touch(parent, _line(self._now(), me, None, f"handed off to {target} as {child['id']}"))
        self._save(parent)
        return child

    # ---- channels
    def _chan_dir(self, slug: str) -> Path:
        if not _SLUG_RE.match(slug or "") or slug in _RESERVED:
            raise StackError("channel slug: lowercase letters, digits and '-', max 40")
        return self.root / "channels" / slug

    def _load_channel(self, slug: str) -> dict:
        p = self._chan_dir(slug) / "channel.md"
        try:
            sp = split_front(p.read_text(encoding="utf-8"))
        except OSError:
            sp = None
        if not sp:
            raise NotFound(f"No channel {slug}")
        meta = sp[0]
        meta["members"] = _clean_list(meta.get("members"))
        meta["pinned"] = {"deadline": meta.pop("pinned_deadline", None) or None,
                          "links": _clean_list(meta.pop("pinned_links", None))}
        meta["path"] = str(p)
        return meta

    @staticmethod
    def _is_member(ch: dict, who: str) -> bool:
        granted: set[str] = set()
        for m in ch["members"]:
            granted |= entry_ids(m)
        return bool(reader_ids(who) & granted)

    def _member_channel(self, slug: str, who: str) -> dict:
        try:
            ch = self._load_channel(slug)
        except NotFound:
            ch = None
        if not ch or not self._is_member(ch, who):  # same error for "missing" and "not a member"
            raise AccessDenied(f"{who} is not a member of #{slug}")
        return ch

    def channel_create(self, slug: str, title: str, members, pinned: dict | None = None) -> dict:
        me = self._reader(None)
        d = self._chan_dir(slug)
        if (d / "channel.md").exists():
            raise StackError(f"#{slug} already exists")
        members = _clean_list(members)
        if me.lower() not in (m.lower() for m in members):
            members.insert(0, me)
        pinned = pinned or {}
        if pinned.get("deadline"):
            parse_dt(pinned["deadline"])
        fm = {"v": 2, "slug": slug, "title": (title or slug).strip(), "created": fmt_min(self._now()),
              "created_by": me, "members": members, "pinned_deadline": pinned.get("deadline"),
              "pinned_links": _clean_list(pinned.get("links"))}
        text = "---\n" + "\n".join(f"{k}: {_fmt_list(v) if isinstance(v, list) else _fmt_scalar(v)}"
                                   for k, v in fm.items() if v not in (None, "", [])) + "\n---\n"
        atomic_write(d / "channel.md", text)
        (d / "messages").mkdir(exist_ok=True)
        return self._load_channel(slug)

    def channel_list(self, reader: str | None = None) -> list[dict]:
        reader = self._reader(reader)
        out = []
        base = self.root / "channels"
        for d in sorted(base.iterdir()) if base.is_dir() else []:
            try:
                ch = self._load_channel(d.name)
            except StackError:
                continue
            if self._is_member(ch, reader):
                out.append(ch)
        return out

    def channel_post(self, slug: str, by: str, text: str, mentions=None, reply_to: str | None = None) -> dict:
        ch = self._member_channel(slug, by)
        text = (text or "").strip()
        if not text:
            raise StackError("Empty message")
        mdir = self._chan_dir(slug) / "messages"
        existing = sorted(p.name for p in mdir.glob("*.md")) if mdir.is_dir() else []
        if reply_to and not any(n.endswith(f"-{reply_to}.md") for n in existing):
            raise NotFound(f"No message {reply_to} in #{slug}")
        now = self._now()
        if existing and now.strftime("%Y%m%d-%H%M%S") <= existing[-1][:15]:  # keep local order strict
            now = datetime.strptime(existing[-1][:15], "%Y%m%d-%H%M%S") + timedelta(seconds=1)
        mid = secrets.token_hex(4)
        men = parse_mentions(text, ch["members"])
        for m in _clean_list(mentions):
            m = m.lstrip("@")
            if m not in men:
                men.append(m)
        fm = {"v": 2, "id": mid, "channel": slug, "from": by, "created": fmt_sec(now), "mentions": men,
              "reply_to": reply_to}
        head = "\n".join(f"{k}: {_fmt_list(v) if isinstance(v, list) else _fmt_scalar(v)}"
                         for k, v in fm.items() if v not in (None, "", []))
        atomic_write(mdir / f"{now:%Y%m%d-%H%M%S}-{mid}.md", f"---\n{head}\n---\n\n{text}\n")
        return {**fm, "text": text, "mentions": men}

    def channel_read(self, slug: str, reader: str | None = None, since=None) -> list[dict]:
        reader = self._reader(reader)
        self._member_channel(slug, reader)
        cutoff = parse_dt(since) if since else None
        out = []
        for p in sorted((self._chan_dir(slug) / "messages").glob("*.md")):
            try:
                sp = split_front(p.read_text(encoding="utf-8"))
            except OSError:
                continue
            if not sp or not sp[0].get("id"):
                continue
            m = sp[0]
            m["mentions"], m["text"] = _clean_list(m.get("mentions")), sp[1].strip()
            if cutoff is None or parse_dt(m["created"]) > cutoff:
                out.append(m)
        return out

    # ---- migration
    def migrate(self, src) -> dict:
        return migrate_v1(src, self.root, self.clock)


def migrate_v1(src, root, clock=None) -> dict:
    """Copy a v1 flat folder into the v2 layout under `root`. Originals are never touched or deleted.
    Safe to re-run: ids already present in the layout are skipped."""
    src, store = Path(os.path.expanduser(str(src))), Store(root, "migration", clock)
    report = {"migrated": 0, "skipped": [], "written": []}
    for p in sorted(src.glob("*.md")):
        if p.name.upper() in ("STACK.MD", "README.MD"):
            continue
        try:
            item = parse_item(p.read_text(encoding="utf-8"))
        except OSError as e:
            report["skipped"].append((p.name, f"unreadable: {e}"))
            continue
        if not item.get("id"):
            report["skipped"].append((p.name, "no front-matter id"))
            continue
        if not _ID_RE.match(item["id"]) or item.get("kind") not in KINDS and item.get("kind"):
            report["skipped"].append((p.name, "unsupported id or kind"))
            continue
        if store._find(item["id"]):
            report["skipped"].append((p.name, "already migrated"))
            continue
        for k in ("path", "folder"):
            item.pop(k, None)
        item["owner"] = person_of(item.get("to") or item.get("from") or "") or "unassigned"
        item["status"] = item.get("status") or "new"
        item.setdefault("kind", "task")
        item["created"] = item.get("created") or fmt_min(store._now())
        item["title"] = item.get("title") or p.stem
        folder = "inbox" if item["status"] in ("proposed", "new") else KIND_FOLDER.get(item["kind"], "tasks")
        name = p.name if re.match(r"^\d{4}-\d{2}-\d{2}-[a-z0-9-]+-[0-9a-f]{8}\.md$", p.name) \
            else f"{item['created'][:10]}-{slugify(item['title'])}-{item['id']}.md"
        dest = store.root / "people" / person_slug(item["owner"]) / folder / name
        atomic_write(dest, render_item(item))
        report["migrated"] += 1
        report["written"].append(str(dest))
    return report
