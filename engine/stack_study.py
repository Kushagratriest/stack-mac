"""Stack study backend: exams, units, tasks, focus timer, plan, reminders, .ics.

Stdlib only.  All state lives in one JSON file written atomically.  Every public
method returns plain JSON-serialisable data and raises ValueError (short human
message) for bad input; KeyError never escapes.
"""
from __future__ import annotations

import copy
import functools
import hashlib
import json
import math
import os
import re
import secrets
import threading
from collections import deque
from datetime import datetime, timedelta, timezone
from datetime import time as dtime
from pathlib import Path

ISO = "%Y-%m-%dT%H:%M"
ISO_SEC = "%Y-%m-%dT%H:%M:%S"
STATUSES = ("todo", "doing", "done")
TASK_KINDS = ("task", "idea")
REPEAT_EVERY = ("day", "weekday", "week", "month")
MAX_STEPS = 50
MODES = ("focus", "break")
GAP_MIN = 15
MIN_BLOCK = 30
REVISION_TITLE = "Quick revision: all units"
PLAN_MODES = ("auto", "custom")
BLOCK_KINDS = ("study", "revision", "break")
MIN_WEIGHT, MAX_WEIGHT = 0.25, 4.0
_UNSET = object()  # sentinel: "argument not given" (None means "unlink")

DEFAULT_SETTINGS = {
    "focus_min": 25,
    "break_min": 5,
    "day_start": "09:00",
    "day_end": "23:00",
    "block_min": 90,
    "gap_min": GAP_MIN,
    "daily_goal_min": 240,
    "focus_style": "countup",   # countup = open-ended, ends with Done; countdown = focus_min timer
    "unit_need_min": 180,       # rough time one unit needs to be covered properly (triage uses it)
}
# Triage: what the plan aims for when time is short. auto picks from time left vs time needed.
TRIAGE_MODES = ("auto", "all", "every_question", "most_marks")
TRIAGE_EVERY_Q = 0.5     # auto: with at least half the needed time, touch every unit's questions
FOCUS_STYLES = ("countup", "countdown")
EXAM_OVER_AFTER = timedelta(hours=3)      # an exam counts as over this long after it starts
BREAK_OFFER_EXPIRES = timedelta(minutes=15)  # an offered break nobody started goes back to "ready"

# (key, low, high): inclusive whole-number ranges enforced by update_settings
SETTING_RANGES = (("focus_min", 5, 120), ("break_min", 1, 60),
                  ("block_min", 20, 240), ("gap_min", 0, 60), ("daily_goal_min", 30, 720),
                  ("unit_need_min", 30, 600))


# --------------------------------------------------------------------------
# helpers
# --------------------------------------------------------------------------
def _fmt(dt: datetime) -> str:
    return dt.strftime(ISO)


def _parse_dt(value, what="date") -> datetime:
    if not isinstance(value, str) or not value.strip():
        raise ValueError(f"Invalid {what}")
    try:
        dt = datetime.fromisoformat(value.strip())
    except ValueError:
        raise ValueError(f"Invalid {what}") from None
    if dt.tzinfo is not None:
        raise ValueError(f"Invalid {what}: use local time without a timezone")
    return dt.replace(second=0, microsecond=0)


def _parse_hm(value) -> dtime:
    try:
        return datetime.strptime(value, "%H:%M").time()
    except (TypeError, ValueError):
        raise ValueError("Invalid time of day (use HH:MM)") from None


def _text(value, what) -> str:
    if not isinstance(value, str) or not value.strip():
        raise ValueError(f"{what} is required")
    value = value.strip()
    if len(value) > 300:
        raise ValueError(f"{what} is too long")
    return value


def _norm_due(value):
    if value is None or value == "":
        return None
    return _fmt(_parse_dt(value, "due date"))


def _norm_folder(value):
    if value is None or value == "":
        return None
    if not isinstance(value, str):
        raise ValueError("Invalid folder")
    p = os.path.expanduser(value.strip())
    if not os.path.isabs(p):
        raise ValueError("Folder must be an absolute path")
    return os.path.normpath(p)


def _norm_repeat(value):
    """None, or {"every": day|weekday|week|month, "n": 1..52}."""
    if value is None or value == "" or value == {}:
        return None
    if not isinstance(value, dict) or value.get("every") not in REPEAT_EVERY:
        raise ValueError("Repeat must be every day, weekday, week or month")
    n = value.get("n", 1)
    if isinstance(n, bool) or not isinstance(n, int) or not 1 <= n <= 52:
        raise ValueError("Repeat count must be a whole number from 1 to 52")
    return {"every": value["every"], "n": n}


def _advance(dt: datetime, rule: dict) -> datetime:
    """dt moved forward by a repeat rule (weekday = next Mon-Fri, n times)."""
    every, n = rule["every"], rule.get("n", 1)
    if every == "day":
        return dt + timedelta(days=n)
    if every == "week":
        return dt + timedelta(weeks=n)
    if every == "weekday":
        for _ in range(n):
            dt += timedelta(days=1)
            while dt.weekday() >= 5:
                dt += timedelta(days=1)
        return dt
    m = dt.month - 1 + n                     # month: same day, clamped to the month's length
    y, m = dt.year + m // 12, m % 12 + 1
    nxt = datetime(y + (m == 12), m % 12 + 1, 1) - timedelta(days=1)
    return dt.replace(year=y, month=m, day=min(dt.day, nxt.day))


def _flag(value) -> bool:
    if not isinstance(value, bool):
        raise ValueError("Flag must be true or false")
    return value


def _norm_id(value):
    if value is None or value == "":
        return None
    if not isinstance(value, str):
        raise ValueError("Not found")
    return value


def _ceil5(dt: datetime) -> datetime:
    if dt.second or dt.microsecond:
        dt = dt.replace(second=0, microsecond=0) + timedelta(minutes=1)
    return dt + timedelta(minutes=(-dt.minute) % 5)


def _minutes(a: datetime, b: datetime) -> float:
    return (b - a).total_seconds() / 60.0


def _derive_keywords(title: str) -> list:
    out = []
    for w in re.findall(r"[a-z0-9]+", title.lower()):
        if len(w) < 3 or w in ("and", "the", "for"):
            continue
        if len(w) > 3 and w.endswith("s"):
            w = w[:-1]
        if w not in out:
            out.append(w)
    return out


def _sha(*parts) -> str:
    return hashlib.sha1("|".join(parts).encode("utf-8")).hexdigest()[:16]


def _ics_esc(text: str) -> str:
    return (text.replace("\\", "\\\\").replace(";", "\\;").replace(",", "\\,")
            .replace("\r\n", "\\n").replace("\n", "\\n").replace("\r", "\\n"))


def _ics_dt(dt: datetime) -> str:
    return dt.strftime("%Y%m%dT%H%M%S")


def _ics_fold(line: str) -> str:
    if len(line.encode("utf-8")) <= 75:
        return line
    parts, cur, size, limit = [], "", 0, 75
    for ch in line:
        n = len(ch.encode("utf-8"))
        if size + n > limit:
            parts.append(cur)
            cur, size, limit = "", 0, 74  # continuation lines start with a space
        cur += ch
        size += n
    parts.append(cur)
    return "\r\n ".join(parts)


def _synced(fn):
    """Serialise access and roll back in-memory state if a method fails."""
    @functools.wraps(fn)
    def wrapper(self, *args, **kwargs):
        with self._lock:
            snapshot = copy.deepcopy(self._s)
            try:
                return fn(self, *args, **kwargs)
            except BaseException:
                self._s = snapshot
                raise
    return wrapper


# --------------------------------------------------------------------------
class Study:
    def __init__(self, path: Path, now=None):
        self.path = Path(path)
        self._now = now or datetime.now
        self._lock = threading.RLock()
        self._s = self._load()

    # ---------------------------------------------------------- persistence
    def _default_timer(self, settings=None) -> dict:
        settings = settings or DEFAULT_SETTINGS
        return {"running": False, "mode": "focus", "started": None,
                "elapsed_before": 0, "length": settings["focus_min"] * 60,
                "target": None, "finished": False}

    def _load(self) -> dict:
        settings = dict(DEFAULT_SETTINGS)
        state = {"exams": [], "tasks": [], "projects": [], "timer": self._default_timer(settings),
                 "sessions": [], "settings": settings, "study_mode": None,
                 "ideas_migrated": True}   # a new file has no old "Idea:" tasks to migrate
        if not self.path.exists():
            return state
        try:
            data = json.loads(self.path.read_text(encoding="utf-8"))
        except OSError:
            raise ValueError("Cannot read data file") from None
        except ValueError:
            raise ValueError("Data file is not valid JSON") from None
        if not isinstance(data, dict):
            raise ValueError("Data file has the wrong shape")
        state["exams"] = data.get("exams", [])
        for e in state["exams"]:  # old files lack the newer fields: use defaults
            if isinstance(e, dict):
                e.setdefault("plan_mode", "auto")
                e.setdefault("custom_blocks", [])
                for u in e.get("units", []):
                    if isinstance(u, dict):
                        u.setdefault("weight", 1.0)
                        u.setdefault("skip", False)
        state["tasks"] = data.get("tasks", [])
        tasks = [t for t in state["tasks"] if isinstance(t, dict)]
        nxt = max((t["order"] for t in tasks if isinstance(t.get("order"), (int, float))), default=0)
        for t in tasks:
            t.setdefault("project", None)
            t.setdefault("notes", "")
            t.setdefault("kind", "task")
            t.setdefault("flag", False)
            t.setdefault("steps", [])
            t.setdefault("repeat", None)
            t.setdefault("from_session", None)
            if not isinstance(t.get("order"), (int, float)):
                nxt += 1
                t["order"] = float(nxt)
        state["ideas_migrated"] = bool(data.get("ideas_migrated"))
        if not state["ideas_migrated"]:      # once: open "Idea: x" tasks become ideas named "x"
            for t in tasks:
                title = t.get("title")
                if (t.get("status") != "done" and isinstance(title, str)
                        and title[:5].lower() == "idea:" and title[5:].strip()):
                    t["title"] = title[5:].strip()
                    t["kind"] = "idea"
                    t["due"] = None
            state["ideas_migrated"] = True
        state["projects"] = data.get("projects", [])
        state["sessions"] = data.get("sessions", [])
        state["settings"] = {**DEFAULT_SETTINGS, **(data.get("settings") or {})}
        state["timer"] = {**self._default_timer(state["settings"]),
                          **(data.get("timer") or {})}
        state["study_mode"] = data.get("study_mode") or None
        return state

    def _save(self) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.path.with_name(self.path.name + ".tmp")
        with open(tmp, "w", encoding="utf-8") as fh:
            json.dump(self._s, fh, indent=2, ensure_ascii=False)
            fh.flush()
            os.fsync(fh.fileno())
        os.replace(tmp, self.path)
        try:
            self._seen_mtime = self.path.stat().st_mtime_ns
        except OSError:
            pass

    # -------------------------------------------------------------- lookups
    def _ids(self) -> set:
        ids = {t["id"] for t in self._s["tasks"]}
        ids.update(st["id"] for t in self._s["tasks"] for st in t.get("steps", []))
        for e in self._s["exams"]:
            ids.add(e["id"])
            ids.update(u["id"] for u in e["units"])
            ids.update(b["id"] for b in e.get("custom_blocks", []))
        return ids

    def _new_id(self) -> str:
        used = self._ids()
        while True:
            i = secrets.token_hex(4)
            if i not in used:
                return i

    def _exam(self, exam_id):
        for e in self._s["exams"]:
            if e["id"] == exam_id:
                return e
        raise ValueError("Not found")

    @staticmethod
    def _unit(exam, unit_id):
        for u in exam["units"]:
            if u["id"] == unit_id:
                return u
        raise ValueError("Not found")

    def _task(self, task_id):
        for t in self._s["tasks"]:
            if t["id"] == task_id:
                return t
        raise ValueError("Not found")

    def _resolve_link(self, exam_id, unit_id):
        """Validate an (exam, unit) pair; infer the exam from the unit if needed."""
        if unit_id is not None and exam_id is None:
            for e in self._s["exams"]:
                if any(u["id"] == unit_id for u in e["units"]):
                    exam_id = e["id"]
                    break
            else:
                raise ValueError("Not found")
        if exam_id is not None:
            exam = self._exam(exam_id)
            if unit_id is not None:
                self._unit(exam, unit_id)
        return exam_id, unit_id

    def _nearest_exam(self):
        now = self._now()
        upcoming = [e for e in self._s["exams"] if _parse_dt(e["date"]) > now]
        return min(upcoming, key=lambda e: e["date"]) if upcoming else None

    def _scrub_timer_target(self, exam_id=None, unit_id=None, task_id=None):
        tgt = self._s["timer"].get("target")
        if tgt and ((exam_id and tgt.get("exam_id") == exam_id)
                    or (unit_id and tgt.get("unit_id") == unit_id)
                    or (task_id and tgt.get("task_id") == task_id)):
            self._s["timer"]["target"] = None

    # ----------------------------------------------------------- settings
    @_synced
    def update_settings(self, **fields) -> dict:
        allowed = set(DEFAULT_SETTINGS)
        for k in fields:
            if k not in allowed:
                raise ValueError(f"Unknown field: {k}")
        new = {**self._s["settings"], **fields}
        # only validate what the caller changes, so an old file holding values
        # outside today's ranges can still have unrelated settings updated
        for k, lo, hi in SETTING_RANGES:
            if k not in fields:
                continue
            v = new[k]
            if isinstance(v, bool) or not isinstance(v, int) or not lo <= v <= hi:
                raise ValueError(f"{k} must be a whole number from {lo} to {hi}")
        if "focus_style" in fields and new["focus_style"] not in FOCUS_STYLES:
            raise ValueError("focus_style must be countup or countdown")
        if "day_start" in fields or "day_end" in fields:
            if _parse_hm(new["day_start"]) >= _parse_hm(new["day_end"]):
                raise ValueError("day_start must be before day_end")
        self._s["settings"] = new
        t = self._s["timer"]
        if not t["running"] and not t["elapsed_before"]:
            t["length"] = self._length_for(t["mode"])
        self._save()
        return dict(new)

    # -------------------------------------------------------------- exams
    def _make_unit(self, title, topics=None, keywords=None) -> dict:
        title = _text(title, "Unit title")
        if topics is None:
            topics = []
        if not isinstance(topics, (list, tuple)):
            raise ValueError("Topics must be a list")
        topics = [_text(t, "Topic") for t in topics]
        return {"id": self._new_id(), "title": title, "topics": topics,
                "done": False, "weight": 1.0, "skip": False,
                "keywords": list(keywords) if keywords is not None
                else _derive_keywords(title)}

    @_synced
    def add_exam(self, subject, date, folder=None, units=None, code=None, sources=None) -> dict:
        subject = _text(subject, "Subject")
        code = re.sub(r"[^A-Za-z0-9]", "", str(code or "")).upper()[:12] or None
        if sources is None:
            sources = []
        if not isinstance(sources, (list, tuple)):
            raise ValueError("Sources must be a list of file paths")
        sources = [self._abs(x) for x in sources if str(x).strip()][:60]
        date = _fmt(_parse_dt(date))
        folder = _norm_folder(folder)
        if units is None:
            units = []
        if not isinstance(units, (list, tuple)):
            raise ValueError("Units must be a list of titles")
        exam = {"id": self._new_id(), "subject": subject, "folder": folder,
                "date": date, "units": [], "plan_mode": "auto",
                "custom_blocks": [], "code": code, "sources": sources}
        self._s["exams"].append(exam)
        for title in units:
            exam["units"].append(self._make_unit(title))
        self._save()
        return copy.deepcopy(exam)

    @_synced
    def update_exam(self, exam_id, **fields) -> dict:
        exam = self._exam(exam_id)
        for k in fields:
            if k not in ("subject", "date", "folder", "triage"):
                raise ValueError(f"Unknown field: {k}")
        new = {}
        if "triage" in fields:
            if fields["triage"] not in TRIAGE_MODES:
                raise ValueError("triage must be auto, all, every_question or most_marks")
            new["triage"] = fields["triage"]
        if "subject" in fields:
            new["subject"] = _text(fields["subject"], "Subject")
        if "date" in fields:
            new["date"] = _fmt(_parse_dt(fields["date"]))
        if "folder" in fields:
            new["folder"] = _norm_folder(fields["folder"])
        exam.update(new)
        self._save()
        return copy.deepcopy(exam)

    @_synced
    def delete_exam(self, exam_id) -> dict:
        exam = self._exam(exam_id)
        self._s["exams"].remove(exam)
        for t in self._s["tasks"]:
            if t["exam_id"] == exam_id:
                t["exam_id"] = None
                t["unit_id"] = None
        self._scrub_timer_target(exam_id=exam_id)
        if self._s.get("study_mode") == exam_id:
            self._s["study_mode"] = None
        self._save()
        return {"deleted": exam_id}

    # ---------------------------------------------------------- study mode
    def _study_mode_exam(self):
        """The exam study mode is on for, or None once that exam is over or gone."""
        eid = self._s.get("study_mode")
        exam = next((e for e in self._s["exams"] if e["id"] == eid), None) if eid else None
        if exam and self._now() < _parse_dt(exam["date"]) + EXAM_OVER_AFTER:
            return exam
        return None

    @_synced
    def set_study_mode(self, exam_id=None) -> dict:
        """Turn study mode on for an exam (the whole app becomes about it), or off with None."""
        if exam_id:
            exam = self._exam(exam_id)
            if self._now() >= _parse_dt(exam["date"]) + EXAM_OVER_AFTER:
                raise ValueError("That exam is over")
            self._s["study_mode"] = exam["id"]
        else:
            self._s["study_mode"] = None
        self._save()
        return {"study_mode": self._s["study_mode"]}

    # ------------------------------------------------- priorities (PYQs / AI)
    @_synced
    def set_unit_intel(self, exam_id, unit_id, priority=None, queue=None, source="pyq") -> dict:
        """How much a unit is worth (0..1) and what to do first in it (a queue of
        topics/questions). Written by the PYQ heuristic or by an AI agent; an AI
        result is never overwritten by the heuristic."""
        exam = self._exam(exam_id)
        unit = self._unit(exam, unit_id)
        if source not in ("pyq", "ai"):
            raise ValueError("source must be pyq or ai")
        if source == "pyq" and unit.get("intel_source") == "ai":
            return copy.deepcopy(unit)
        if priority is not None:
            if isinstance(priority, bool) or not isinstance(priority, (int, float)) or not 0 <= priority <= 1:
                raise ValueError("priority must be between 0 and 1")
            unit["priority"] = round(float(priority), 3)
        if queue is not None:
            if not isinstance(queue, (list, tuple)):
                raise ValueError("queue must be a list")
            unit["queue"] = [_text(q, "Queue item")[:160] for q in queue][:20]
        unit["intel_source"] = source
        self._save()
        return copy.deepcopy(unit)

    # -------------------------------------------------------------- units
    @_synced
    def add_unit(self, exam_id, title, topics=None) -> dict:
        exam = self._exam(exam_id)
        unit = self._make_unit(title, topics)
        exam["units"].append(unit)
        self._save()
        return copy.deepcopy(unit)

    @_synced
    def update_unit(self, exam_id, unit_id, title=None, topics=None, done=None,
                    weight=None, skip=None, keywords=None, target_min=None) -> dict:
        exam = self._exam(exam_id)
        unit = self._unit(exam, unit_id)
        if title is not None:
            title = _text(title, "Unit title")
        if topics is not None:
            if not isinstance(topics, (list, tuple)):
                raise ValueError("Topics must be a list")
            topics = [_text(t, "Topic") for t in topics]
        if target_min is not None:
            if isinstance(target_min, bool) or not isinstance(target_min, (int, float)) or not (target_min == 0 or 15 <= target_min <= 1200):
                raise ValueError("target_min must be 0 (automatic) or 15 to 1200 minutes")
        if keywords is not None:
            if not isinstance(keywords, (list, tuple)):
                raise ValueError("Keywords must be a list")
            keywords = [k for k in (_text(k, "Keyword").lower()[:40] for k in keywords) if k][:20]
        if done is not None and not isinstance(done, bool):
            raise ValueError("done must be true or false")
        if skip is not None and not isinstance(skip, bool):
            raise ValueError("skip must be true or false")
        if weight is not None:
            if (isinstance(weight, bool) or not isinstance(weight, (int, float))
                    or not MIN_WEIGHT <= weight <= MAX_WEIGHT):
                raise ValueError(f"Weight must be between {MIN_WEIGHT:g} and {MAX_WEIGHT:g}")
            weight = float(weight)
        if title is not None:
            unit["title"] = title
        if topics is not None:
            unit["topics"] = topics
        if keywords is not None:
            unit["keywords"] = keywords
        if target_min is not None:
            if target_min:
                unit["target_min"] = int(target_min) // 5 * 5
            else:
                unit.pop("target_min", None)
        if done is not None:
            unit["done"] = done
        old_weight = unit.get("weight", 1.0)
        if weight is not None:
            unit["weight"] = weight
        if skip is not None:
            unit["skip"] = skip
        if weight is not None and weight != old_weight:
            self._custom_follow(exam, unit, more=weight > old_weight)
        if done is True or skip is True:
            self._custom_follow(exam, unit, clear=True)
        self._save()
        return copy.deepcopy(unit)

    def _custom_follow(self, exam, unit, more=None, clear=False):
        """When the plan is the user's own, unit changes adjust only that unit's
        upcoming blocks: done/skip clears them, more/less time adds or removes one
        block at the end. Blocks for other units are never moved."""
        if exam.get("plan_mode") != "custom":
            return
        now = datetime.now()
        mine = sorted((b for b in exam["custom_blocks"] if b.get("unit_id") == unit["id"]), key=lambda b: b["start"])
        upcoming = [b for b in mine if _parse_dt(b["end"]) > now]
        if clear:
            ids = {b["id"] for b in upcoming}
            exam["custom_blocks"] = [b for b in exam["custom_blocks"] if b["id"] not in ids]
            return
        if more is False and upcoming:
            last = upcoming[-1]["id"]
            exam["custom_blocks"] = [b for b in exam["custom_blocks"] if b["id"] != last]
            return
        if more:
            sett = self._s.get("settings", {})
            length = int(sett.get("block_min", 90)); gap = int(sett.get("gap_min", 15))
            start = max(_parse_dt(mine[-1]["end"]) if mine else now, now) + timedelta(minutes=gap)
            for _ in range(12):            # slide forward past anything in the way
                end = start + timedelta(minutes=length)
                try:
                    fields = self._check_block(exam, _fmt(start), _fmt(end), unit["id"], None, "study")
                except ValueError:
                    clash = [b for b in exam["custom_blocks"] if _parse_dt(b["start"]) < end and start < _parse_dt(b["end"])]
                    start = max(_parse_dt(b["end"]) for b in clash) + timedelta(minutes=gap) if clash else start + timedelta(minutes=30)
                    continue
                exam["custom_blocks"].append({"id": self._new_id(), **fields})
                exam["custom_blocks"].sort(key=lambda b: (b["start"], b["end"]))
                return

    @_synced
    def reorder_units(self, exam_id, unit_ids) -> dict:
        """Unit order is the study order; unit_ids must be exactly the exam's ids."""
        exam = self._exam(exam_id)
        have = [u["id"] for u in exam["units"]]
        if (not isinstance(unit_ids, (list, tuple))
                or not all(isinstance(i, str) for i in unit_ids)
                or len(unit_ids) != len(have) or set(unit_ids) != set(have)):
            raise ValueError("Unit list doesn't match")
        by_id = {u["id"]: u for u in exam["units"]}
        exam["units"] = [by_id[i] for i in unit_ids]
        self._save()
        return copy.deepcopy(exam)

    @_synced
    def delete_unit(self, exam_id, unit_id) -> dict:
        exam = self._exam(exam_id)
        unit = self._unit(exam, unit_id)
        exam["units"].remove(unit)
        for b in exam.get("custom_blocks", []):  # keep the block, drop the link
            if b.get("unit_id") == unit_id:
                b["unit_id"] = None
        for t in self._s["tasks"]:
            if t["unit_id"] == unit_id:
                t["unit_id"] = None
        self._scrub_timer_target(unit_id=unit_id)
        self._save()
        return {"deleted": unit_id}

    @_synced
    def toggle_unit(self, exam_id, unit_id) -> dict:
        exam = self._exam(exam_id)
        unit = self._unit(exam, unit_id)
        unit["done"] = not unit["done"]
        if unit["done"]:
            self._custom_follow(exam, unit, clear=True)
        self._save()
        return copy.deepcopy(unit)

    # -------------------------------------------------------------- tasks
    def _maybe_complete_unit(self, task):
        """If every task linked to this task's unit is done, mark the unit done."""
        if not task["unit_id"] or not task["exam_id"]:
            return
        linked = [t for t in self._s["tasks"] if t["unit_id"] == task["unit_id"]]
        if linked and all(t["status"] == "done" for t in linked):
            self._unit(self._exam(task["exam_id"]), task["unit_id"])["done"] = True

    def _next_order(self) -> float:
        return float(max((t.get("order", 0) for t in self._s["tasks"]), default=0) + 1)

    def _make_step(self, title) -> dict:
        return {"id": self._new_id(), "title": _text(title, "Step"), "done": False}

    def _new_task(self, title, due=None, exam_id=None, unit_id=None, status="todo", project=None,
                  notes="", kind="task", flag=False, steps=(), repeat=None, from_session=None,
                  files=(), order=None) -> dict:
        """Build and append a task with every field (callers validate their inputs)."""
        now = _fmt(self._now())
        task = {"id": self._new_id(), "title": title, "status": status,
                "due": None if kind == "idea" else due,
                "exam_id": exam_id, "unit_id": unit_id, "files": list(files),
                "project": project, "notes": notes, "created": now,
                "done_at": now if status == "done" else None,
                "kind": kind, "flag": flag, "order": order if order is not None else self._next_order(),
                "steps": [], "repeat": None if kind == "idea" else repeat,
                "from_session": from_session}
        self._s["tasks"].append(task)
        for st in list(steps)[:MAX_STEPS]:
            task["steps"].append(self._make_step(st))
        return task

    # ---------- projects (OffPay, College, ...) ----------
    def _project_name(self, name):
        """Normalise a project name; creates the project on first use."""
        if name is None or not str(name).strip():
            return None
        name = str(name).strip()[:60]
        for pr in self._s.setdefault("projects", []):
            if pr["name"].lower() == name.lower():
                return pr["name"]
        self._s["projects"].append({"id": self._new_id(), "name": name, "folder": None,
                                    "description": "", "created": _fmt(self._now())})
        return name

    @_synced
    def add_project(self, name, folder=None, description=None) -> dict:
        name = self._project_name(_text(name, "Name"))
        pr = next(p for p in self._s["projects"] if p["name"] == name)
        if folder is not None:
            pr["folder"] = str(folder) or None
        if description is not None:
            pr["description"] = str(description).strip()[:2000]
        self._save()
        return copy.deepcopy(pr)

    @_synced
    def add_plan(self, project, items, title=None, from_session=None) -> dict:
        """A plan (e.g. made with Claude) -> one task per item, all in `project`.
        items: [{"title", "due"?, "notes"?}] or plain strings."""
        if not isinstance(items, list) or not items:
            raise ValueError("A plan needs at least one item")
        name = self._project_name(_text(project, "Project"))
        made = []
        for it in items[:100]:
            if isinstance(it, str):
                it = {"title": it}
            if not isinstance(it, dict):
                raise ValueError("Each item needs a title")
            t = _text(it.get("title"), "Title")
            notes = (it.get("notes") or "").strip()
            if title:
                notes = (f"Plan: {title}\n" + notes).strip()
            task = self._new_task(t, due=_norm_due(it.get("due")), project=name, notes=notes[:4000],
                                  from_session=from_session)
            made.append(copy.deepcopy(task))
        self._save()
        return {"project": name, "tasks": made}

    def projects(self) -> list:
        out = []
        for pr in self._s.get("projects", []):
            ts = [t for t in self._s["tasks"] if t.get("project") == pr["name"]]
            out.append({**pr, "open": sum(t["status"] != "done" for t in ts),
                        "done": sum(t["status"] == "done" for t in ts)})
        return out

    def reload_if_changed(self) -> bool:
        """Pick up edits made by another process (e.g. Claude via the MCP server)."""
        try:
            m = self.path.stat().st_mtime_ns
        except OSError:
            return False
        if getattr(self, "_seen_mtime", None) == m:
            return False
        self._s = self._load()
        self._seen_mtime = m
        return True

    @_synced
    def add_task(self, title, due=None, exam_id=None, unit_id=None, status="todo",
                 project=None, notes=None, kind="task", flag=False, steps=None, repeat=None,
                 from_session=None) -> dict:
        title = _text(title, "Title")
        project = self._project_name(project)
        due = _norm_due(due)
        if status not in STATUSES:
            raise ValueError("Status must be todo, doing or done")
        if kind not in TASK_KINDS:
            raise ValueError("Kind must be task or idea")
        if steps is not None and not isinstance(steps, list):
            raise ValueError("Steps must be a list of titles")
        exam_id, unit_id = self._resolve_link(_norm_id(exam_id), _norm_id(unit_id))
        task = self._new_task(title, due=due, exam_id=exam_id, unit_id=unit_id, status=status,
                              project=project, notes=(notes or "").strip()[:4000], kind=kind,
                              flag=_flag(flag), steps=steps or (), repeat=_norm_repeat(repeat),
                              from_session=str(from_session)[:100] if from_session else None)
        if status == "done":
            self._maybe_complete_unit(task)
        self._save()
        return copy.deepcopy(task)

    @_synced
    def update_task(self, task_id, **fields) -> dict:
        task = self._task(task_id)
        for k in fields:
            if k not in ("title", "due", "status", "exam_id", "unit_id", "project", "notes",
                         "kind", "flag", "repeat", "order"):
                raise ValueError(f"Unknown field: {k}")
        new = {}
        if "kind" in fields:
            if fields["kind"] not in TASK_KINDS:
                raise ValueError("Kind must be task or idea")
            new["kind"] = fields["kind"]
        if "flag" in fields:
            new["flag"] = _flag(fields["flag"])
        if "repeat" in fields:
            new["repeat"] = _norm_repeat(fields["repeat"])
        if "order" in fields:
            o = fields["order"]
            if isinstance(o, bool) or not isinstance(o, (int, float)) or not math.isfinite(o):
                raise ValueError("Order must be a number")
            new["order"] = float(o)
        if "project" in fields:
            new["project"] = self._project_name(fields["project"])
        if "notes" in fields:
            new["notes"] = (fields["notes"] or "").strip()[:4000]
        if "title" in fields:
            new["title"] = _text(fields["title"], "Title")
        if "due" in fields:
            new["due"] = _norm_due(fields["due"])
        if "status" in fields:
            if fields["status"] not in STATUSES:
                raise ValueError("Status must be todo, doing or done")
            new["status"] = fields["status"]
        if "exam_id" in fields or "unit_id" in fields:
            ex = _norm_id(fields["exam_id"]) if "exam_id" in fields else task["exam_id"]
            un = _norm_id(fields["unit_id"]) if "unit_id" in fields else task["unit_id"]
            if "exam_id" in fields and "unit_id" not in fields and ex != task["exam_id"]:
                un = None  # a unit belongs to one exam; moving exams drops it
            new["exam_id"], new["unit_id"] = self._resolve_link(ex, un)
        prev = task["status"]
        task.update(new)
        if task.get("kind") == "idea":           # ideas have no date
            task["due"] = None
            task["repeat"] = None
        nxt = None
        if task["status"] != prev:
            if task["status"] == "done":
                task["done_at"] = _fmt(self._now())
                nxt = self._spawn_repeat(task)
                self._maybe_complete_unit(task)
            else:
                task["done_at"] = None
        self._save()
        out = copy.deepcopy(task)
        if nxt:
            out["next"] = copy.deepcopy(nxt)
        return out

    def _spawn_repeat(self, task):
        """A repeating task just got done: it stays as history, the next one is created."""
        if not task.get("repeat") or any(t["id"] == task.get("next_id") for t in self._s["tasks"]):
            return None
        base = _parse_dt(task["due"]) if task.get("due") else self._now().replace(second=0, microsecond=0)
        nxt = self._new_task(task["title"], due=_fmt(_advance(base, task["repeat"])),
                             exam_id=task.get("exam_id"), unit_id=task.get("unit_id"),
                             project=task.get("project"), notes=task.get("notes", ""),
                             flag=task.get("flag", False), repeat=copy.deepcopy(task["repeat"]),
                             steps=[st["title"] for st in task.get("steps", [])],
                             files=task.get("files", []), order=task.get("order"))
        task["next_id"] = nxt["id"]
        return nxt

    @_synced
    def reorder_tasks(self, ids) -> dict:
        """Manual order: the given tasks get order 1..n in that sequence; others keep theirs."""
        if not isinstance(ids, list) or len(set(map(str, ids))) != len(ids):
            raise ValueError("Give each task id once")
        tasks = [self._task(i) for i in ids]
        for n, t in enumerate(tasks, 1):
            t["order"] = float(n)
        self._save()
        return {"order": [t["id"] for t in tasks]}

    # ---------- steps (subtasks) ----------
    @staticmethod
    def _step(task, step_id):
        for st in task.get("steps", []):
            if st["id"] == step_id:
                return st
        raise ValueError("Not found")

    @_synced
    def add_step(self, task_id, title) -> dict:
        task = self._task(task_id)
        task.setdefault("steps", [])
        if len(task["steps"]) >= MAX_STEPS:
            raise ValueError(f"A task can have at most {MAX_STEPS} steps")
        task["steps"].append(self._make_step(title))
        self._save()
        return copy.deepcopy(task)

    @_synced
    def update_step(self, task_id, step_id, title=None, done=None) -> dict:
        st = self._step(self._task(task_id), step_id)
        if title is not None:
            st["title"] = _text(title, "Step")
        if done is not None:
            st["done"] = _flag(done)
        self._save()
        return copy.deepcopy(self._task(task_id))

    @_synced
    def delete_step(self, task_id, step_id) -> dict:
        task = self._task(task_id)
        task["steps"].remove(self._step(task, step_id))
        self._save()
        return copy.deepcopy(task)

    @_synced
    def delete_task(self, task_id) -> dict:
        task = self._task(task_id)
        self._s["tasks"].remove(task)
        self._scrub_timer_target(task_id=task_id)
        self._save()
        return {"deleted": task_id}

    @staticmethod
    def _abs(path) -> str:
        if not isinstance(path, str) or not path.strip():
            raise ValueError("Path is required")
        return os.path.abspath(os.path.expanduser(path.strip()))

    @_synced
    def attach_file(self, task_id, path) -> dict:
        task = self._task(task_id)
        p = self._abs(path)
        if p not in task["files"]:
            task["files"].append(p)
        self._save()
        return copy.deepcopy(task)

    @_synced
    def detach_file(self, task_id, path) -> dict:
        task = self._task(task_id)
        p = self._abs(path)
        task["files"] = [f for f in task["files"] if f != p]
        self._save()
        return copy.deepcopy(task)

    # -------------------------------------------------------------- timer
    def _elapsed(self, t) -> float:
        e = float(t["elapsed_before"])
        if t["running"] and t["started"]:
            e += max(0.0, (self._now() - datetime.fromisoformat(t["started"])).total_seconds())
        return e

    def _length_for(self, mode: str) -> int:
        st = self._s["settings"]
        if mode == "focus":
            return 0 if st.get("focus_style", "countup") == "countup" else st["focus_min"] * 60
        return st["break_min"] * 60

    def _finish_timer(self, end: datetime, elapsed: float, minutes: int):
        """Log a focus session (if any) and switch to the stopped opposite mode."""
        t = self._s["timer"]
        st = self._s["settings"]
        if t["mode"] == "focus":
            if minutes >= 1:
                tgt = t.get("target") or {}
                self._s["sessions"].append({
                    "exam_id": tgt.get("exam_id"), "unit_id": tgt.get("unit_id"),
                    "task_id": tgt.get("task_id"),
                    "start": _fmt(end - timedelta(seconds=elapsed)),
                    "minutes": minutes})
            mode, length = "break", self._length_for("break")
        else:
            mode, length = "focus", self._length_for("focus")
        self._s["timer"] = {"running": False, "mode": mode, "started": None,
                            "elapsed_before": 0, "length": length, "target": None,
                            "finished": True, "finished_at": self._now().strftime(ISO_SEC)}
        self._save()

    def _check_timer(self):
        t = self._s["timer"]
        if (not t["running"] and t.get("finished") and t["mode"] == "break"
                and (not t.get("finished_at")      # offered before offers were timestamped: long stale
                     or self._now() - datetime.fromisoformat(t["finished_at"]) >= BREAK_OFFER_EXPIRES)):
            self._s["timer"] = {"running": False, "mode": "focus", "started": None, "elapsed_before": 0,
                                "length": self._length_for("focus"), "target": None, "finished": False}
            self._save()
            return
        if t["running"] and t["length"] > 0 and self._elapsed(t) >= t["length"]:
            end = (datetime.fromisoformat(t["started"])
                   + timedelta(seconds=t["length"] - t["elapsed_before"]))
            self._finish_timer(end, t["length"], max(1, int(t["length"] / 60 + 0.5)))

    def _view(self) -> dict:
        t = self._s["timer"]
        elapsed = self._elapsed(t)
        countup = t["length"] == 0
        remaining = 0 if countup else max(0, int(math.ceil(t["length"] - elapsed)))
        return {"running": t["running"], "mode": t["mode"], "remaining": remaining,
                "length": t["length"], "target": copy.deepcopy(t["target"]),
                "finished": bool(t.get("finished")), "countup": countup, "elapsed": int(elapsed)}

    def _norm_target(self, target):
        if target is None:
            return None
        if not isinstance(target, dict):
            raise ValueError("Invalid target")
        for k in target:
            if k not in ("exam_id", "unit_id", "task_id"):
                raise ValueError(f"Unknown target field: {k}")
        ex, un, tk = (_norm_id(target.get(k)) for k in ("exam_id", "unit_id", "task_id"))
        if tk is not None:
            task = self._task(tk)
            ex = ex or task["exam_id"]
            un = un or task["unit_id"]
        ex, un = self._resolve_link(ex, un)
        if ex is None and un is None and tk is None:
            return None
        return {"exam_id": ex, "unit_id": un, "task_id": tk}

    @_synced
    def timer_view(self) -> dict:
        self._check_timer()
        return self._view()

    @_synced
    def timer_start(self, target=None, mode="focus") -> dict:
        if mode not in MODES:
            raise ValueError("Mode must be focus or break")
        tgt = self._norm_target(target) if mode == "focus" else None
        self._check_timer()
        t = self._s["timer"]
        now_s = self._now().strftime(ISO_SEC)
        if t["running"] and t["mode"] == mode:
            if tgt is not None:
                t["target"] = tgt
        elif (not t["running"] and t["mode"] == mode and t["elapsed_before"] > 0
              and not t.get("finished")):
            t.update(running=True, started=now_s)  # resume
            if tgt is not None:
                t["target"] = tgt
        else:
            self._s["timer"] = {"running": True, "mode": mode, "started": now_s,
                                "elapsed_before": 0, "length": self._length_for(mode),
                                "target": tgt, "finished": False}
        self._save()
        return self._view()

    @_synced
    def timer_pause(self) -> dict:
        self._check_timer()
        t = self._s["timer"]
        if t["running"]:
            t["elapsed_before"] = int(self._elapsed(t))
            t.update(running=False, started=None)
            self._save()
        return self._view()

    @_synced
    def timer_reset(self) -> dict:
        """Stop and rewind the current countdown (keeps mode and target)."""
        t = self._s["timer"]
        t.update(running=False, started=None, elapsed_before=0, finished=False,
                 length=self._length_for(t["mode"]))
        self._save()
        return self._view()

    @_synced
    def timer_complete(self, actual=False, minus_sec=0) -> dict:
        """Finish the current timer now (skip).  Logs one session for a focus timer.

        By default the logged minutes are the full timer length (as for a natural
        finish); pass actual=True to log only the time really elapsed.
        """
        self._check_timer()
        t = self._s["timer"]
        if t["running"] or t["elapsed_before"] > 0:
            elapsed = self._elapsed(t) if t["length"] == 0 else min(self._elapsed(t), float(t["length"]))
            if actual or t["length"] == 0:
                # honest minutes: time drifted away (reported by the Mac app) is not study time
                minutes = int(max(0.0, elapsed - max(0, int(minus_sec or 0))) / 60 + 0.5)
            else:
                minutes = max(1, int(t["length"] / 60 + 0.5))
            self._finish_timer(self._now(), elapsed, minutes)
        return self._view()

    # --------------------------------------------------------------- plan
    @staticmethod
    def _weight(u) -> float:
        w = u.get("weight", 1.0)
        if isinstance(w, bool) or not isinstance(w, (int, float)) or not MIN_WEIGHT <= w <= MAX_WEIGHT:
            return 1.0
        return float(w)

    def _auto_plan(self, exam) -> list:
        """The generated plan (raw blocks), whatever the exam's plan_mode."""
        now = self._now()
        end_exam = _parse_dt(exam["date"])
        if end_exam <= now:
            return []
        st = self._s["settings"]
        ds, de = _parse_hm(st["day_start"]), _parse_hm(st["day_end"])
        block_min = st["block_min"]
        gap = st.get("gap_min", GAP_MIN)
        units = [u for u in exam["units"] if not u.get("done") and not u.get("skip")]
        tri = self._triage(exam, units)
        units = [u for u in units if u["id"] not in tri["dropped"]]
        # the order is always the user's queue; short on time, the most-asked units get more of it
        weights = {u["id"]: self._weight(u) * ((0.5 + u.get("priority", 0.5)) if tri["mode"] != "all" else 1)
                   for u in units}
        n = len(units)

        # Revision: last 2 hours before the exam, but never before day_start.
        rev_start = max(end_exam - timedelta(hours=2),
                        datetime.combine(end_exam.date(), ds), _ceil5(now))
        revision = None
        if _minutes(rev_start, end_exam) >= MIN_BLOCK:
            revision = {"exam_id": exam["id"], "unit_id": None, "title": REVISION_TITLE,
                        "start": _fmt(rev_start), "end": _fmt(end_exam), "kind": "revision"}

        def windows(cap):
            out, d = [], now.date()
            while d <= end_exam.date():
                ws = _ceil5(max(datetime.combine(d, ds), now))
                we = min(datetime.combine(d, de), cap)
                if _minutes(ws, we) >= 5:
                    out.append((ws, we))
                d += timedelta(days=1)
            return out

        fixed = {u["id"]: int(u["target_min"]) for u in units if u.get("target_min")}   # hours you set yourself

        def totals_for(per):
            """Minutes per unit: what you set, else weight x per, in 5-min steps, at least MIN_BLOCK."""
            return {u["id"]: fixed.get(u["id"]) or max(MIN_BLOCK, int(per * weights[u["id"]] / 5 + 0.5) * 5)
                    for u in units}

        def sizes_for(total):
            k = math.ceil(total / block_min)
            q = total // 5
            return [(q // k + (1 if i < q % k else 0)) * 5 for i in range(k)]

        def layout(wins, totals):
            queue = deque([u, s] for u in units for s in sizes_for(totals[u["id"]]))
            blocks, wi, cursor = [], 0, None
            while queue:
                u, size = queue.popleft()
                placed = False
                while wi < len(wins):
                    ws, we = wins[wi]
                    start = _ceil5(max(cursor, ws)) if cursor else ws
                    avail = _minutes(start, we)
                    if avail >= size:
                        part = size
                    else:
                        part = int(avail // 5) * 5
                        if part < MIN_BLOCK or size - part < MIN_BLOCK:
                            wi, cursor = wi + 1, None
                            continue
                        queue.appendleft([u, size - part])
                    end = start + timedelta(minutes=part)
                    blocks.append({"exam_id": exam["id"], "unit_id": u["id"],
                                   "title": u["title"], "focus": list(u.get("queue") or [])[:3],
                                   "start": _fmt(start),
                                   "end": _fmt(end), "kind": "study"})
                    cursor = end + timedelta(minutes=gap)
                    placed = True
                    break
                if not placed:
                    return blocks, False
            return blocks, True

        def fit(wins):
            if not wins:
                return None
            total = sum(_minutes(a, b) for a, b in wins)
            free_w = sum(w for uid, w in weights.items() if uid not in fixed)
            per = int(max(0, total - sum(fixed.values())) / free_w // 5 * 5) if free_w else MIN_BLOCK
            while True:
                totals = totals_for(per)
                nblocks = sum(math.ceil(t / block_min) for t in totals.values())
                if sum(totals.values()) + gap * (nblocks - 1) <= total + gap * (len(wins) - 1):
                    blocks, ok = layout(wins, totals)
                    if ok:
                        return blocks
                if per <= MIN_BLOCK or not free_w:
                    return None
                per -= 5

        if n == 0:
            return [revision] if revision else []
        if revision:
            blocks = fit(windows(_parse_dt(revision["start"])))
            if blocks is not None:
                return blocks + [revision]
        wins = windows(end_exam)  # no revision: use all the time left
        blocks = fit(wins)
        if blocks is None:  # too short: at least a 30-min block per unit, as many as fit
            blocks, _ = layout(wins, totals_for(MIN_BLOCK)) if wins else ([], False)
        return blocks

    def _avail_minutes(self, exam) -> int:
        """Study time left before the exam inside the daily hours (minus revision)."""
        now, end = self._now(), _parse_dt(exam["date"]) - timedelta(hours=2)
        st = self._s["settings"]
        ds, de = _parse_hm(st["day_start"]), _parse_hm(st["day_end"])
        total, d = 0.0, now.date()
        while d <= end.date():
            a, b = max(datetime.combine(d, ds), now), min(datetime.combine(d, de), end)
            total += max(0.0, _minutes(a, b))
            d += timedelta(days=1)
        return int(total)

    def _triage(self, exam, units=None) -> dict:
        """Time left vs time needed decides how the plan aims. It never reorders the
        user's queue: all = even time; every_question = every unit, more time for
        most-asked ones (auto picks this when time is short); most_marks = only the
        highest-priority units that fit, and only when pinned (e.g. by an agent)."""
        if units is None:
            units = [u for u in exam["units"] if not u.get("done") and not u.get("skip")]
        need = len(units) * self._s["settings"].get("unit_need_min", 180)
        avail = self._avail_minutes(exam)
        pinned = exam.get("triage", "auto")
        if pinned != "auto":
            mode = pinned
        elif avail >= need:
            mode = "all"
        else:
            mode = "every_question"          # auto never leaves units out on its own
        dropped = []
        if mode == "most_marks" and pinned == "most_marks" and units:
            per = self._s["settings"].get("unit_need_min", 180) * TRIAGE_EVERY_Q
            keep = max(1, int(avail // per))
            ranked = sorted(units, key=lambda u: -u.get("priority", 0.5))
            dropped = [u["id"] for u in ranked[keep:]]
        return {"mode": mode, "pinned": pinned, "need_min": need, "avail_min": avail, "dropped": dropped,
                "source": "ai" if any(u.get("intel_source") == "ai" for u in units)
                else "pyq" if any(u.get("intel_source") == "pyq" for u in units) else None}

    @staticmethod
    def _auto_block_id(b) -> str:
        raw = "|".join((b["exam_id"], b["unit_id"] or "", b["start"]))
        return hashlib.sha1(raw.encode("utf-8")).hexdigest()[:10]

    def _plan_for(self, exam) -> list:
        """Blocks as the student sees them: custom blocks or the auto plan."""
        now = self._now()
        if exam.get("plan_mode") == "custom":
            midnight = datetime.combine(now.date(), dtime.min)
            out = []
            for b in exam.get("custom_blocks", []):
                end = _parse_dt(b["end"])
                if end <= midnight:
                    continue
                out.append({"id": b["id"], "exam_id": exam["id"],
                            "unit_id": b.get("unit_id"), "title": b["title"],
                            "start": b["start"], "end": b["end"],
                            "kind": b.get("kind", "study"), "past": end <= now})
            out.sort(key=lambda b: (b["start"], b["end"], b["id"]))
            return out
        out = []
        for b in self._auto_plan(exam):
            b = dict(b)
            b["id"] = self._auto_block_id(b)
            b["past"] = False
            out.append(b)
        return out

    @_synced
    def plan(self) -> list:
        exam = self._study_mode_exam() or self._nearest_exam()
        return self._plan_for(exam) if exam else []

    # ------------------------------------------------- plan mode / custom plan
    @staticmethod
    def _block(exam, block_id):
        for b in exam["custom_blocks"]:
            if b["id"] == block_id:
                return b
        raise ValueError("Not found")

    def _check_block(self, exam, start, end, unit_id, title, kind, exclude_id=None) -> dict:
        """Validate and normalise block fields (title must already be resolved
        unless None, in which case the unit's title is used)."""
        if kind not in BLOCK_KINDS:
            raise ValueError("Kind must be study, revision or break")
        s, e = _parse_dt(start, "start time"), _parse_dt(end, "end time")
        if s >= e:
            raise ValueError("End must be after start")
        if not 5 <= _minutes(s, e) <= 600:
            raise ValueError("A block must be 5 to 600 minutes long")
        unit = None
        if unit_id is not None:
            try:
                unit = self._unit(exam, unit_id) if isinstance(unit_id, str) else None
            except ValueError:
                unit = None
            if unit is None:
                raise ValueError("Unit not found in this exam")
        if title is None:
            if unit is None:
                raise ValueError("Title is required")
            title = unit["title"]
        else:
            title = _text(title, "Title")
        for o in sorted(exam["custom_blocks"], key=lambda b: b["start"]):
            if o["id"] == exclude_id:
                continue
            os_, oe = _parse_dt(o["start"]), _parse_dt(o["end"])
            if s < oe and os_ < e:  # touching edges are fine
                raise ValueError(f"Overlaps with {o['title']} {os_:%H:%M}–{oe:%H:%M}")
        return {"unit_id": unit_id, "title": title, "start": _fmt(s),
                "end": _fmt(e), "kind": kind}

    @_synced
    def set_plan_mode(self, exam_id, mode) -> dict:
        exam = self._exam(exam_id)
        if mode not in PLAN_MODES:
            raise ValueError("Mode must be auto or custom")
        exam["plan_mode"] = mode
        self._save()
        return copy.deepcopy(exam)

    @_synced
    def copy_auto_to_custom(self, exam_id) -> dict:
        """Snapshot the current auto plan as custom blocks (replacing any)."""
        exam = self._exam(exam_id)
        auto = self._auto_plan(exam)
        exam["custom_blocks"] = []
        for b in auto:
            exam["custom_blocks"].append({
                "id": self._new_id(), "unit_id": b["unit_id"], "title": b["title"],
                "start": b["start"], "end": b["end"], "kind": b["kind"]})
        exam["plan_mode"] = "custom"
        self._save()
        return copy.deepcopy(exam)

    @_synced
    def start_custom_empty(self, exam_id) -> dict:
        exam = self._exam(exam_id)
        exam["custom_blocks"] = []
        exam["plan_mode"] = "custom"
        self._save()
        return copy.deepcopy(exam)

    @_synced
    def reset_to_auto(self, exam_id) -> dict:
        exam = self._exam(exam_id)
        exam["custom_blocks"] = []
        exam["plan_mode"] = "auto"
        self._save()
        return copy.deepcopy(exam)

    @_synced
    def add_block(self, exam_id, start, end, unit_id=None, title=None, kind="study") -> dict:
        exam = self._exam(exam_id)
        unit_id = _norm_id(unit_id)
        if isinstance(title, str) and not title.strip():
            title = None  # blank title: fall back to the unit's title
        fields = self._check_block(exam, start, end, unit_id, title, kind)
        exam["custom_blocks"].append({"id": self._new_id(), **fields})
        exam["custom_blocks"].sort(key=lambda b: (b["start"], b["end"]))
        self._save()
        return copy.deepcopy(exam)

    def _change_block(self, exam, block_id, start=None, end=None, unit_id=_UNSET,
                      title=None, kind=None):
        b = self._block(exam, block_id)
        new_unit = b.get("unit_id") if unit_id is _UNSET else _norm_id(unit_id)
        if title is None:
            title = b["title"]
            old_unit = next((u for u in exam["units"] if u["id"] == b.get("unit_id")), None)
            if (new_unit is not None and new_unit != b.get("unit_id")
                    and old_unit is not None and title == old_unit["title"]):
                title = None  # the title was just the unit's: follow the new unit
        fields = self._check_block(
            exam, b["start"] if start is None else start,
            b["end"] if end is None else end, new_unit, title,
            b["kind"] if kind is None else kind, exclude_id=block_id)
        b.update(fields)
        exam["custom_blocks"].sort(key=lambda x: (x["start"], x["end"]))

    @_synced
    def update_block(self, exam_id, block_id, start=None, end=None, unit_id=_UNSET,
                     title=None, kind=None) -> dict:
        """unit_id=None unlinks the block from its unit; leave it out to keep it."""
        exam = self._exam(exam_id)
        self._change_block(exam, block_id, start, end, unit_id, title, kind)
        self._save()
        return copy.deepcopy(exam)

    @_synced
    def delete_block(self, exam_id, block_id) -> dict:
        exam = self._exam(exam_id)
        exam["custom_blocks"].remove(self._block(exam, block_id))
        self._save()
        return copy.deepcopy(exam)

    @_synced
    def shift_block(self, exam_id, block_id, minutes) -> dict:
        exam = self._exam(exam_id)
        if isinstance(minutes, bool) or not isinstance(minutes, int):
            raise ValueError("Minutes must be a whole number")
        b = self._block(exam, block_id)
        d = timedelta(minutes=minutes)
        self._change_block(exam, block_id, _fmt(_parse_dt(b["start"]) + d),
                           _fmt(_parse_dt(b["end"]) + d))
        self._save()
        return copy.deepcopy(exam)

    # ----------------------------------------------------------- reminders
    @_synced
    def reminders(self, lead_min=5) -> list:
        if isinstance(lead_min, bool) or not isinstance(lead_min, int) or not 0 <= lead_min <= 1440:
            raise ValueError("lead_min must be a whole number of minutes")
        now = self._now()
        out = []
        nearest = self._nearest_exam()
        if nearest:
            subject = nearest["subject"]
            for b in self._plan_for(nearest):
                start = _parse_dt(b["start"])
                if b.get("past") or start <= now:
                    continue
                out.append({
                    "id": _sha(b["exam_id"], b["unit_id"] or "", b["start"]),
                    "title": ("Study: " if b["kind"] == "study" else "") + b["title"],
                    "body": f"{subject}: starts at {start:%H:%M}",
                    "at": _fmt(start - timedelta(minutes=lead_min))})
        for exam in self._s["exams"]:
            e = _parse_dt(exam["date"])
            if e <= now:
                continue
            subj = exam["subject"]
            eve = datetime.combine(e.date() - timedelta(days=1), dtime(21, 0))
            if eve > now:
                out.append({"id": _sha(exam["id"], "eve"),
                            "title": f"{subj} exam tomorrow",
                            "body": f"{subj} exam tomorrow at {e:%H:%M} \u2014 sleep well",
                            "at": _fmt(eve)})
            hour = e - timedelta(minutes=60)
            if hour > now:
                out.append({"id": _sha(exam["id"], "hour"),
                            "title": f"{subj} exam in 1 hour",
                            "body": f"{subj} exam starts at {e:%H:%M}. Good luck!",
                            "at": _fmt(hour)})
        out.sort(key=lambda r: (r["at"], r["id"]))
        return out

    # ----------------------------------------------------------------- ics
    @_synced
    def to_ics(self) -> str:
        stamp = self._now().astimezone(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
        lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Stack//Study//EN",
                 "CALSCALE:GREGORIAN"]

        def event(uid, start, end, summary, desc):
            lines.extend([
                "BEGIN:VEVENT", f"UID:{uid}@stack.local", f"DTSTAMP:{stamp}",
                f"DTSTART:{_ics_dt(start)}", f"DTEND:{_ics_dt(end)}",
                f"SUMMARY:{_ics_esc(summary)}", f"DESCRIPTION:{_ics_esc(desc)}",
                "BEGIN:VALARM", "ACTION:DISPLAY", f"DESCRIPTION:{_ics_esc(summary)}",
                "TRIGGER:-PT10M", "END:VALARM", "END:VEVENT"])

        nearest = self._nearest_exam()
        if nearest:
            for b in self._plan_for(nearest):
                if b.get("past"):
                    continue
                event(_sha(b["exam_id"], b["unit_id"] or "", b["start"]),
                      _parse_dt(b["start"]), _parse_dt(b["end"]),
                      f"{nearest['subject']}: {b['title']}",
                      "Study block planned by Stack")
        for exam in self._s["exams"]:
            e = _parse_dt(exam["date"])
            event(_sha(exam["id"], "exam"), e, e + timedelta(hours=1),
                  f"{exam['subject']} exam", "Exam")
        lines.append("END:VCALENDAR")
        return "".join(_ics_fold(line) + "\r\n" for line in lines)

    # --------------------------------------------------------------- files
    @_synced
    def link_files(self, exam_id) -> dict:
        exam = self._exam(exam_id)
        if not exam["folder"]:
            raise ValueError("No folder set for this exam")
        try:
            with os.scandir(exam["folder"]) as it:
                entries = [(e.name, e.path) for e in it
                           if not e.name.startswith(".") and e.is_file()]
        except FileNotFoundError:
            raise ValueError("Folder not found") from None
        except OSError:
            raise ValueError("Cannot read folder") from None
        entries.sort(key=lambda x: (x[0].casefold(), x[0]))

        compiled = [[(kw, re.compile(r"(?<![^\W_])" + re.escape(kw.lower())))
                     for kw in u["keywords"]] for u in exam["units"]]
        result = {u["id"]: [] for u in exam["units"]}
        result["other"] = []
        for name, path in entries:
            lower = name.lower()
            best_key, best_idx = None, None
            for idx, kws in enumerate(compiled):
                matched = [kw for kw, rx in kws if rx.search(lower)]
                if not matched:
                    continue
                # most hits wins; then the most specific (longest) keyword; then lower unit
                key = (len(matched), max(len(k) for k in matched))
                if best_key is None or key > best_key:
                    best_key, best_idx = key, idx
            bucket = exam["units"][best_idx]["id"] if best_idx is not None else "other"
            result[bucket].append({"path": path, "name": name})
        return result

    # ---------------------------------------------------------------- seed
    @_synced
    def seed_course(self, seed: dict, folder=None, exam_date=None) -> dict:
        """Add an exam from a course file's "seed" ({"subject", "units": [{"title",
        "topics", "keywords"}]}) with a revision task per unit. Idempotent by subject."""
        if not isinstance(seed, dict) or not seed.get("units"):
            raise ValueError("This course has no units to add")
        subject = _text(seed.get("subject"), "Subject")
        folder = _norm_folder(folder)
        date = _fmt(_parse_dt(exam_date, "exam date"))
        for e in self._s["exams"]:
            if e["subject"].strip().casefold() == subject.casefold():
                return copy.deepcopy(e)
        exam = {"id": self._new_id(), "subject": subject, "folder": folder,
                "date": date, "units": [], "plan_mode": "auto",
                "custom_blocks": []}
        self._s["exams"].append(exam)
        for u in seed["units"]:
            exam["units"].append(self._make_unit(u["title"], u.get("topics"), u.get("keywords")))
        last_end = {}
        for b in self._plan_for(exam):
            if b["unit_id"]:
                last_end[b["unit_id"]] = b["end"]
        for i, u in enumerate(exam["units"], 1):
            self._new_task(f"Revise Unit {i}: {u['title']}", due=last_end.get(u["id"]),
                           exam_id=exam["id"], unit_id=u["id"])
        self._save()
        return copy.deepcopy(exam)

    # --------------------------------------------------------------- state
    @_synced
    def get_state(self) -> dict:
        self._check_timer()
        view = self._view()
        now = self._now()
        state = copy.deepcopy(self._s)
        for e in state["exams"]:
            total = len(e["units"])
            done = sum(1 for u in e["units"] if u["done"])
            e["countdown_seconds"] = int((_parse_dt(e["date"]) - now).total_seconds())
            e["over"] = now >= _parse_dt(e["date"]) + EXAM_OVER_AFTER
            e["units_done"] = done
            e["units_total"] = total
            e["progress"] = (done / total) if total else 0.0
            e["units_planned"] = sum(1 for u in e["units"]
                                     if not u["done"] and not u.get("skip"))
            if not e["over"]:
                e["triage_view"] = self._triage(next(x for x in self._s["exams"] if x["id"] == e["id"]))
        minutes = {}
        for s in self._s["sessions"]:
            if s.get("unit_id"):
                minutes[s["unit_id"]] = minutes.get(s["unit_id"], 0) + s["minutes"]
        state["plan"] = self.plan()
        nearest = self._nearest_exam()
        state["plan_mode"] = "custom" if nearest and nearest.get("plan_mode") == "custom" else "auto"
        state["timer_view"] = view
        state["minutes_by_unit"] = minutes
        sm = self._study_mode_exam()             # ends by itself once the exam is over
        state["study_mode"] = sm["id"] if sm else None
        return state


def tasks_digest(tasks, project, limit=5) -> str:
    """Short SessionStart note: open tasks (kind task) in `project`, flagged/soonest first. "" if none."""
    if not project:
        return ""
    mine = [t for t in tasks if isinstance(t, dict) and t.get("status") != "done"
            and t.get("kind", "task") == "task" and (t.get("project") or "").lower() == project.lower()]
    if not mine:
        return ""
    mine.sort(key=lambda t: (not t.get("flag"), t.get("due") or "9999", t.get("order", 0)))
    lines = [f"Open Stack tasks for {project} (if you finish one, mark it done with stack_update_task):"]
    lines += [f"[{t['id']}] {t['title'][:100]}" for t in mine[:limit]]
    return "\n".join(lines)
