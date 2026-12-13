"""
stack_focus — Focus sessions for any task: count-up time, drift (distraction apps/sites,
manual "I drifted"), breaks, time away from the Mac, and an honest end-of-session log.

Stdlib only. State lives in one JSON file (default ~/.config/downloads-sorter/focus.json).
The Mac app detects drift (front app / browser tab / idle) and reports events here; this
module only does the bookkeeping, so it is easy to test and to reuse on Windows.
"""
from __future__ import annotations

import json
import os
import secrets
import threading
from datetime import datetime, timedelta
from pathlib import Path

DEFAULT_SETTINGS = {
    "apps": ["Instagram", "WhatsApp", "Discord", "Telegram", "Netflix", "Steam", "TV", "Music"],
    "sites": ["youtube.com", "instagram.com", "reddit.com", "x.com", "twitter.com", "netflix.com",
              "primevideo", "hotstar", "manga", "webtoon", "9gag"],
    "watch_tabs": False,        # needs the user's OK (browser automation permission)
    "grace_sec": 20,            # a quick check doesn't count as drift
    "idle_min": 5,
    "shortcut_on": "",          # name of a macOS Shortcut that turns a Focus on
    "shortcut_off": "",
}
KINDS = ("drift", "away", "break")


def _now_dt() -> datetime:
    return datetime.now()


def _iso(d: datetime) -> str:
    return d.strftime("%Y-%m-%dT%H:%M:%S")


def _parse(s: str) -> datetime:
    return datetime.fromisoformat(s)


class Focus:
    def __init__(self, path: Path, now=None):
        self.path = Path(path)
        self.now = now or _now_dt
        self._lock = threading.RLock()
        self.data = self._load()

    # ---------- storage ----------
    def _load(self) -> dict:
        try:
            d = json.loads(self.path.read_text())
        except (OSError, ValueError):
            d = {}
        d.setdefault("settings", {})
        for k, v in DEFAULT_SETTINGS.items():
            d["settings"].setdefault(k, v)
        d.setdefault("active", None)
        d.setdefault("sessions", [])
        return d

    def _save(self) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.path.with_suffix(".tmp")
        tmp.write_text(json.dumps(self.data, indent=1))
        os.replace(tmp, self.path)

    # ---------- settings ----------
    def settings(self) -> dict:
        return dict(self.data["settings"])

    def update_settings(self, **fields) -> dict:
        with self._lock:
            s = self.data["settings"]
            for k, v in fields.items():
                if k not in DEFAULT_SETTINGS:
                    raise ValueError(f"Unknown setting: {k}")
                if k in ("apps", "sites"):
                    if not isinstance(v, list) or not all(isinstance(x, str) for x in v):
                        raise ValueError(f"{k} must be a list of names")
                    v = [x.strip() for x in v if x.strip()][:60]
                elif k == "watch_tabs":
                    v = bool(v)
                elif k == "grace_sec":
                    v = max(0, min(300, int(v)))
                elif k == "idle_min":
                    v = max(1, min(60, int(v)))
                else:
                    v = str(v)[:80]
                s[k] = v
            self._save()
            return dict(s)

    # ---------- session lifecycle ----------
    def start(self, title: str, task_id: str | None = None, unit_id: str | None = None,
              exam_id: str | None = None) -> dict:
        title = (title or "").strip()
        if not title:
            raise ValueError("What are you focusing on?")
        with self._lock:
            if self.data["active"]:
                self._finish(note="", outcome="replaced")
            self.data["active"] = {
                "id": secrets.token_hex(4), "title": title[:140], "task_id": task_id, "unit_id": unit_id,
                "exam_id": exam_id, "start": _iso(self.now()), "spans": [], "open": None,
            }
            self._save()
            return self.view()

    def event(self, kind: str, state: str, label: str = "") -> dict:
        """kind: drift | away | break; state: start | end. Only one span is open at a time;
        a new start closes the previous span first."""
        if kind not in KINDS or state not in ("start", "end"):
            raise ValueError("Bad focus event")
        with self._lock:
            a = self.data["active"]
            if not a:
                return self.view()
            now = _iso(self.now())
            op = a.get("open")
            if state == "start":
                if op and op["kind"] == kind and op.get("label") == label:
                    return self.view()
                if op:
                    self._close_open(a, now)
                a["open"] = {"kind": kind, "label": (label or "")[:60], "start": now}
            else:
                if op and op["kind"] == kind:
                    self._close_open(a, now)
            self._save()
            return self.view()

    def _close_open(self, a: dict, now: str) -> None:
        op = a.get("open")
        if not op:
            return
        secs = max(0, int((_parse(now) - _parse(op["start"])).total_seconds()))
        if secs >= 5 or op["kind"] == "break":
            a["spans"].append({**op, "end": now, "sec": secs})
        a["open"] = None

    def stop(self, note: str = "", away_as: str = "focus", outcome: str = "done") -> dict:
        """away_as: how to count time away from the Mac — 'focus' (paper work) or 'break'."""
        with self._lock:
            if not self.data["active"]:
                raise ValueError("No focus session is running")
            s = self._finish(note=note, outcome=outcome, away_as=away_as)
            self._save()
            return s

    def _finish(self, note: str, outcome: str, away_as: str = "focus") -> dict:
        a = self.data["active"]
        now = _iso(self.now())
        self._close_open(a, now)
        total = int((_parse(now) - _parse(a["start"])).total_seconds())
        drift = sum(x["sec"] for x in a["spans"] if x["kind"] == "drift")
        away = sum(x["sec"] for x in a["spans"] if x["kind"] == "away")
        brk = sum(x["sec"] for x in a["spans"] if x["kind"] == "break")
        if away_as == "break":       # otherwise time away counts as focus (e.g. working on paper)
            brk += away
        focused = max(0, total - drift - brk)
        by_label: dict[str, int] = {}
        for x in a["spans"]:
            if x["kind"] == "drift":
                by_label[x["label"] or "Drifted"] = by_label.get(x["label"] or "Drifted", 0) + x["sec"]
        session = {
            "id": a["id"], "title": a["title"], "task_id": a.get("task_id"), "unit_id": a.get("unit_id"),
            "exam_id": a.get("exam_id"), "start": a["start"], "end": now, "total_sec": total,
            "focused_sec": focused, "drift_sec": drift, "away_sec": away, "away_as": away_as,
            "break_sec": brk, "drift_by": by_label, "note": (note or "")[:500], "outcome": outcome,
        }
        self.data["sessions"].append(session)
        self.data["sessions"] = self.data["sessions"][-2000:]
        self.data["active"] = None
        return session

    def discard(self) -> None:
        with self._lock:
            self.data["active"] = None
            self._save()

    # ---------- views ----------
    def view(self) -> dict:
        a = self.data["active"]
        if not a:
            return {"active": None}
        now = self.now()
        elapsed = int((now - _parse(a["start"])).total_seconds())
        spans = list(a["spans"])
        if a.get("open"):
            op = a["open"]
            spans.append({**op, "sec": int((now - _parse(op["start"])).total_seconds())})
        drift = sum(x["sec"] for x in spans if x["kind"] == "drift")
        away = sum(x["sec"] for x in spans if x["kind"] == "away")
        brk = sum(x["sec"] for x in spans if x["kind"] == "break")
        return {"active": {**{k: a[k] for k in ("id", "title", "task_id", "unit_id", "exam_id", "start")},
                           "elapsed": elapsed, "focused": max(0, elapsed - drift - brk),
                           "drift": drift, "away": away, "break": brk, "open": a.get("open")}}

    def today(self) -> dict:
        day = self.now().strftime("%Y-%m-%d")
        todays = [s for s in self.data["sessions"] if s["start"].startswith(day)]
        return {"focused_sec": sum(s["focused_sec"] for s in todays),
                "drift_sec": sum(s["drift_sec"] for s in todays),
                "sessions": len(todays)}

    def log(self, days: int = 7) -> list[dict]:
        since = self.now() - timedelta(days=days)
        return [s for s in reversed(self.data["sessions"]) if _parse(s["start"]) >= since]

    def state(self) -> dict:
        return {**self.view(), "today": self.today(), "settings": self.settings(), "recent": self.log(7)[:12]}
