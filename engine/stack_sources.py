"""Stack sources: find tasks that already exist on the Mac and offer them as
suggestions the user accepts or dismisses.  Standard library only.

Two scanners produce suggestion dicts:
  * Sources.scan_task_docs  - markdown task docs / BACKLOG.md checkboxes
  * Sources.scan_deadlines  - deadlines found in text the caller extracted from
                              documents (PDF text, scans via the caller's OCR)

Accepted / dismissed ids are persisted in <data_dir>/sources.json.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import tempfile
from datetime import date, datetime, timedelta
from pathlib import Path

DEFAULT_TIME = "18:00"
MAX_FILE_BYTES = 2_000_000
MAX_TITLE = 140
MAX_REASON_QUOTE = 80

FINISHED_STATUSES = {
    "done", "complete", "completed", "shipped", "merged", "closed",
    "cancelled", "canceled", "wontfix",
}

# ---------------------------------------------------------------- dates

_MONTHS = {
    "jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6,
    "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12,
}
_MONTH_RE = (
    r"(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|"
    r"aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)"
)
_ORD = r"(?:st|nd|rd|th)?"

# (priority, kind, regex). Lower priority number wins on identical start.
_DATE_PATTERNS = [
    (0, "iso", re.compile(r"(?<![\d/.\-])(\d{4})-(\d{1,2})-(\d{1,2})(?!\d)")),
    (1, "num", re.compile(r"(?<![\d/.\-])(\d{1,2})[/.\-](\d{1,2})[/.\-](\d{4}|\d{2})(?!\d)")),
    (2, "dmy", re.compile(
        r"(?<!\w)(\d{1,2})" + _ORD + r"[ \t]+(?:of[ \t]+)?(" + _MONTH_RE + r")\b\.?"
        r"(?:,?[ \t]*(\d{4})(?!\d))?", re.I)),
    (3, "mdy", re.compile(
        r"\b(" + _MONTH_RE + r")\b\.?[ \t]*(\d{1,2})" + _ORD + r"(?!\d)"
        r"(?:,?[ \t]*(\d{4})(?!\d))?", re.I)),
]


def _mk_date(y: int, m: int, d: int) -> date | None:
    try:
        return date(y, m, d)
    except ValueError:
        return None


def _roll_forward(m: int, d: int, today: date) -> date | None:
    """Next m/d on or after today (tries a few years for Feb 29)."""
    for y in range(today.year, today.year + 5):
        cand = _mk_date(y, m, d)
        if cand is not None and cand >= today:
            return cand
    return None


def find_dates(text: str, today: date) -> list[tuple[int, int, date, bool]]:
    """Return [(start, end, date, had_year)] for non-overlapping dates in text."""
    found = []
    for prio, kind, rx in _DATE_PATTERNS:
        for m in rx.finditer(text):
            g = m.groups()
            had_year = True
            if kind == "iso":
                dt = _mk_date(int(g[0]), int(g[1]), int(g[2]))
            elif kind == "num":
                a, b, y = int(g[0]), int(g[1]), int(g[2])
                if y < 100:
                    y += 2000
                dt = _mk_date(y, b, a)  # day/month/year (Indian style)
                if dt is None and a <= 12 < b:
                    dt = _mk_date(y, a, b)
            else:
                if kind == "dmy":
                    day, mon, yr = int(g[0]), _MONTHS[g[1][:3].lower()], g[2]
                else:
                    mon, day, yr = _MONTHS[g[0][:3].lower()], int(g[1]), g[2]
                if yr:
                    dt = _mk_date(int(yr), mon, day)
                else:
                    had_year = False
                    dt = _roll_forward(mon, day, today)
            if dt is not None:
                found.append((m.start(), m.end(), prio, dt, had_year))
    found.sort(key=lambda t: (t[0], t[2]))
    out, last_end = [], -1
    for s, e, _p, dt, hy in found:
        if s >= last_end:
            out.append((s, e, dt, hy))
            last_end = e
    return out


def _iso(d: date) -> str:
    return f"{d.isoformat()}T{DEFAULT_TIME}"


# ---------------------------------------------------------------- helpers

def _sid(kind: str, path: str, title: str) -> str:
    h = hashlib.sha1(f"{kind}\x00{path}\x00{title}".encode("utf-8", "replace"))
    return f"{kind}-{h.hexdigest()[:16]}"


def _read_text(path: Path) -> str | None:
    try:
        if path.stat().st_size > MAX_FILE_BYTES:
            return None
        return path.read_bytes().decode("utf-8", errors="replace")
    except OSError:
        return None


def _clean_md(s: str) -> str:
    s = re.sub(r"\*\*|__|`", "", s)
    return re.sub(r"\s+", " ", s).strip()


def _truncate(s: str, n: int) -> str:
    return s if len(s) <= n else s[: n - 1].rstrip() + "…"


def _humanise_stem(stem: str) -> str:
    m = re.match(r"^(\d{2,5})[-_ ]+(.*)$", stem)
    prefix, rest = (m.group(1), m.group(2)) if m else ("", stem)
    words = re.sub(r"[-_]+", " ", rest).strip()
    if words:
        words = words[0].upper() + words[1:]
    if prefix and words:
        return f"{prefix} · {words}"
    return prefix or words or stem


def _format_heading(h: str) -> str:
    h = _clean_md(h)
    m = re.match(r"^(?:task\s+)?(\d{2,5})\s*(?:[-—–:.]+)\s*(.+)$", h, re.I)
    if m:
        return f"{m.group(1)} · {m.group(2).strip()}"
    return h


# ---------------------------------------------------------------- task doc parsing

_FM_RE = re.compile(r"\A﻿?---[ \t]*\r?\n(.*?)\r?\n(?:---|\.\.\.)[ \t]*(?:\r?\n|\Z)", re.S)
_STATUS_LINE = re.compile(
    r"^\s*(?:[-*+]\s+)?(?:\*\*|__)?status\s*(?:\*\*|__)?\s*:\s*(?:\*\*|__)?\s*(.+?)\s*$", re.I)
_STATUS_TABLE = re.compile(r"^\s*\|\s*(?:\*\*|__)?status(?:\*\*|__)?\s*\|\s*(.+?)\s*\|?\s*$", re.I)
_DUE_LINE = re.compile(
    r"^[\s>\-*+|_]*(?:\*\*|__)?(?:due(?:\s+date)?|deadline|target(?:\s+date)?)"
    r"(?:\*\*|__)?\s*(?:\*\*|__)?\s*[:|]\s*(?:\*\*|__)?\s*(.*)$", re.I)
_HEADING = re.compile(r"^\s{0,3}#{1,6}\s+(.+?)\s*#*\s*$")
_FM_KV = re.compile(r"^([A-Za-z_][\w \-]*?)\s*:\s*(.*?)\s*$")


def _parse_front_matter(text: str) -> tuple[dict, str]:
    m = _FM_RE.match(text)
    if not m:
        return {}, text
    fm = {}
    for line in m.group(1).splitlines():
        kv = _FM_KV.match(line)
        if kv:
            fm[kv.group(1).strip().lower().replace(" ", "_")] = kv.group(2).strip().strip("'\"")
    return fm, text[m.end():]


def _status_ok(val: str) -> str | None:
    val = _clean_md(val)
    if not val or val.count("|") >= 2:  # template like "todo | in-progress | done"
        return None
    return _truncate(val, 160)


def is_finished_status(status: str | None) -> bool:
    if not status:
        return False
    s = status.strip().lower()
    if re.match(r"^won'?t[\s-]*fix\b", s):
        return True
    m = re.match(r"[a-z]+", s)
    return bool(m and m.group(0) in FINISHED_STATUSES)


def _find_status(fm: dict, body_lines: list[str]) -> str | None:
    if "status" in fm:
        v = _status_ok(fm["status"])
        if v:
            return v
    quoted = None
    for line in body_lines[:80]:
        stripped = line.lstrip()
        if stripped.startswith(">"):
            if quoted is None:
                m = _STATUS_LINE.match(stripped.lstrip("> \t"))
                if m:
                    quoted = _status_ok(m.group(1))
            continue
        m = _STATUS_LINE.match(line) or _STATUS_TABLE.match(line)
        if m:
            v = _status_ok(m.group(1))
            if v:
                return v
    return quoted  # e.g. "> Status: WORKING" doc-level header, lowest priority


def _find_due(fm: dict, body_lines: list[str], today: date) -> str | None:
    cands = []
    for k in ("due", "due_date", "deadline", "target", "target_date"):
        if k in fm:
            cands.append(fm[k])
    for line in body_lines[:80]:
        m = _DUE_LINE.match(line)
        if m:
            cands.append(m.group(1))
    for c in cands:
        ds = find_dates(c, today)
        if ds:
            return _iso(ds[0][2])
    return None


# ---------------------------------------------------------------- deadline parsing

_SUBMIT_KW = re.compile(
    r"\b(?:submi(?:t|ts|tted|ssion|ssions)|due|deadline|last[ \t]+date|"
    r"on[ \t]+or[ \t]+before|before|by)\b", re.I)
_EVENT_KW = re.compile(r"\b(exam(?:ination)?|test|viva(?:[ \t]+voce)?|presentation|quiz)\b", re.I)
_DOCDATE_KW = re.compile(
    r"\b(?:printed|issued|dated|date[ \t]+of[ \t]+issue|issue[ \t]+date|published|"
    r"generated|downloaded|last[ \t]+updated|revised)\b", re.I)
_EVENT_LABEL = {"exam": "Exam", "examination": "Exam", "test": "Test", "viva": "Viva",
                "presentation": "Presentation", "quiz": "Quiz"}
_KW_RANGE = 60


def _gap(s1: int, e1: int, s2: int, e2: int) -> int:
    if s2 >= e1:
        return s2 - e1
    if s1 >= e2:
        return s1 - e2
    return 0


def _nearest(rx: re.Pattern, line: str, s: int, e: int):
    best = None
    for m in rx.finditer(line):
        g = _gap(s, e, m.start(), m.end())
        if best is None or g < best[0]:
            best = (g, m)
    return best


def _keyword_for(line: str, prev: str, s: int, e: int):
    """Return (kind, label, distance) of the best keyword for date span, or None."""
    sub = _nearest(_SUBMIT_KW, line, s, e)
    ev = _nearest(_EVENT_KW, line, s, e)
    best = None
    if sub and sub[0] <= _KW_RANGE:
        best = ("submit", None, sub[0])
    if ev and ev[0] <= _KW_RANGE and (best is None or ev[0] < best[2]):
        label = _EVENT_LABEL[re.sub(r"\s.*", "", ev[1].group(1).lower())]
        best = ("event", label, ev[0])
    if best is None and prev:
        p = prev.rstrip()
        if len(p) <= 100 and p.endswith((":", "-", "–", "—")):
            pe = _EVENT_KW.search(p)
            ps = _SUBMIT_KW.search(p)
            if ps and (not pe or ps.start() < pe.start()):
                best = ("submit", None, _KW_RANGE)
            elif pe:
                best = ("event", _EVENT_LABEL[re.sub(r"\s.*", "", pe.group(1).lower())], _KW_RANGE)
    return best


# ---------------------------------------------------------------- Sources

class Sources:
    def __init__(self, data_dir: Path, now=None):
        self.data_dir = Path(data_dir)
        self._now = now or datetime.now
        self._file = self.data_dir / "sources.json"

    # ---- state
    def _load(self) -> dict:
        try:
            raw = json.loads(self._file.read_text(encoding="utf-8"))
            if not isinstance(raw, dict):
                raise ValueError
        except (OSError, ValueError):
            raw = {}
        acc = raw.get("accepted")
        dis = raw.get("dismissed")
        return {
            "accepted": [x for x in acc if isinstance(x, str)] if isinstance(acc, list) else [],
            "dismissed": [x for x in dis if isinstance(x, str)] if isinstance(dis, list) else [],
        }

    def _save(self, state: dict) -> None:
        self.data_dir.mkdir(parents=True, exist_ok=True)
        fd, tmp = tempfile.mkstemp(dir=self.data_dir, prefix=".sources-", suffix=".tmp")
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                json.dump(state, f, indent=2, sort_keys=True)
            os.replace(tmp, self._file)
        except BaseException:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            raise

    def _mark(self, sid: str, bucket: str | None) -> None:
        state = self._load()
        for k in ("accepted", "dismissed"):
            state[k] = [x for x in state[k] if x != sid]
        if bucket:
            state[bucket].append(sid)
        self._save(state)

    def accept(self, sid: str) -> None:
        self._mark(sid, "accepted")

    def dismiss(self, sid: str) -> None:
        self._mark(sid, "dismissed")

    def reset(self, sid: str) -> None:
        self._mark(sid, None)

    def suggestions(self, items: list[dict]) -> list[dict]:
        state = self._load()
        hidden = set(state["accepted"]) | set(state["dismissed"])
        out = [dict(i) for i in items if i.get("id") not in hidden]
        out.sort(key=lambda i: (i.get("due") is None, i.get("due") or "",
                                (i.get("title") or "").lower()))
        return out

    # ---- task docs
    def scan_task_docs(self, folder: Path, project: str) -> list[dict]:
        folder = Path(folder)
        today = self._now().date()
        try:
            files = sorted((p for p in folder.iterdir()
                            if p.suffix.lower() == ".md" and p.is_file()),
                           key=lambda p: p.name.lower())
        except OSError:
            return []
        out: dict[str, dict] = {}
        for p in files:
            up = p.name.upper()
            if up.startswith("TEMPLATE") or up.startswith("README"):
                continue
            text = _read_text(p)
            if text is None:
                continue
            label = "/".join(x for x in (folder.parent.name, folder.name, p.name) if x)
            if p.stem.upper() == "BACKLOG":
                items = self._scan_backlog(text, p, label, project, today)
            else:
                items = self._scan_one_doc(text, p, label, project, today)
            for it in items:
                out.setdefault(it["id"], it)
        return list(out.values())

    def _scan_one_doc(self, text, p, label, project, today):
        fm, body = _parse_front_matter(text)
        lines = body.splitlines()
        status = _find_status(fm, lines)
        if is_finished_status(status):
            return []
        title = None
        for line in lines:
            m = _HEADING.match(line)
            if m and _clean_md(m.group(1)):
                title = _format_heading(m.group(1))
                break
        if not title and fm.get("title"):
            title = _format_heading(fm["title"])
        if not title:
            title = _humanise_stem(p.stem)
        title = _truncate(title, MAX_TITLE)
        reason = f"Open task doc, status: {status}" if status else "Open task doc (no status found)"
        return [{
            "id": _sid("taskdoc", str(p), title),
            "kind": "taskdoc",
            "title": title,
            "due": _find_due(fm, lines, today),
            "project": project,
            "source": {"path": str(p), "line": None, "label": label},
            "reason": reason,
            "status": status,
        }]

    def _scan_backlog(self, text, p, label, project, today):
        out = []
        for n, line in enumerate(text.splitlines(), 1):
            m = re.match(r"^\s*[-*+]\s+\[ \]\s+(.*\S)\s*$", line)
            if not m:
                continue
            raw = m.group(1)
            title = _truncate(_clean_md(raw), MAX_TITLE)
            if not title:
                continue
            due = None
            dm = re.search(r"\b(?:due|deadline|target)\s*:\s*(.*)$", raw, re.I)
            if dm:
                ds = find_dates(dm.group(1), today)
                if ds:
                    due = _iso(ds[0][2])
            out.append({
                "id": _sid("backlog", str(p), title),
                "kind": "backlog",
                "title": title,
                "due": due,
                "project": project,
                "source": {"path": str(p), "line": n, "label": label},
                "reason": f"Unchecked item in {p.name}",
                "status": None,
            })
        return out

    # ---- deadlines
    def scan_deadlines(self, docs: list[dict]) -> list[dict]:
        today = self._now().date()
        cutoff = today - timedelta(days=14)
        out: dict[str, dict] = {}
        for doc in docs or []:
            if not isinstance(doc, dict):
                continue
            text = doc.get("text") or ""
            path = str(doc.get("path") or "")
            name = str(doc.get("name") or Path(path).name or "document")
            base = os.path.splitext(name)[0] or name
            if not isinstance(text, str):
                continue
            lines = text.splitlines()
            for n, line in enumerate(lines, 1):
                if not line.strip():
                    continue
                prev = lines[n - 2] if n >= 2 else ""
                for s, e, dt, _hy in find_dates(line, today):
                    if dt < cutoff:
                        continue
                    kw = _keyword_for(line, prev, s, e)
                    if kw is None:
                        continue
                    dd = _nearest(_DOCDATE_KW, line, s, e)
                    if dd is not None and dd[0] <= kw[2]:
                        continue  # a document date (printed/issued/...), not a deadline
                    kind, label, _dist = kw
                    title = f"Submit {base}" if kind == "submit" else f"{label}: {base}"
                    quote = _truncate(re.sub(r"\s+", " ", line).strip(), MAX_REASON_QUOTE)
                    item = {
                        "id": _sid("deadline", path, title),
                        "kind": "deadline",
                        "title": title,
                        "due": _iso(dt),
                        "project": None,
                        "source": {"path": path, "line": n, "label": name},
                        "reason": f"“{quote}”",
                        "status": None,
                    }
                    old = out.get(item["id"])
                    if old is None or item["due"] < old["due"]:
                        out[item["id"]] = item
        return list(out.values())
