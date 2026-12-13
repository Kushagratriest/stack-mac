#!/usr/bin/env python3
"""
Downloads Sorter — the app window.

Started by ~/Applications/Downloads Sorter.app. Serves a small page on
127.0.0.1 (a random port, with a secret token so no website can talk to it),
opens it in your browser, and quits by itself a few minutes after you close
the tab. Nothing runs in the background while it's closed.
"""

from __future__ import annotations

import fcntl
import hashlib
import importlib.util
import json
import os
import re
import secrets
import subprocess
import sys
import threading
import time
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

HERE = Path(__file__).resolve().parent
_spec = importlib.util.spec_from_file_location("downloads_sorter",
                                               HERE / "downloads_sorter.py")
ds = importlib.util.module_from_spec(_spec)
sys.modules["downloads_sorter"] = ds
_spec.loader.exec_module(ds)

_tmspec = importlib.util.spec_from_file_location("stack_team", HERE / "stack_team.py")
stack_team = importlib.util.module_from_spec(_tmspec)
sys.modules["stack_team"] = stack_team
_tmspec.loader.exec_module(stack_team)
_sspec = importlib.util.spec_from_file_location("stack_study", HERE / "stack_study.py")
st = importlib.util.module_from_spec(_sspec)
sys.modules["stack_study"] = st
_sspec.loader.exec_module(st)

_gspec = importlib.util.spec_from_file_location("stack_suggest", HERE / "stack_suggest.py")
sg = importlib.util.module_from_spec(_gspec)
sys.modules["stack_suggest"] = sg
_gspec.loader.exec_module(sg)

_ispec = importlib.util.spec_from_file_location("stack_intel", HERE / "stack_intel.py")
si = importlib.util.module_from_spec(_ispec)
sys.modules["stack_intel"] = si
_ispec.loader.exec_module(si)

_rspec = importlib.util.spec_from_file_location("stack_sources", HERE / "stack_sources.py")
srcmod = importlib.util.module_from_spec(_rspec)
sys.modules["stack_sources"] = srcmod
_rspec.loader.exec_module(srcmod)

_gspec2 = importlib.util.spec_from_file_location("stack_groups", HERE / "stack_groups.py")
grp = importlib.util.module_from_spec(_gspec2)
sys.modules["stack_groups"] = grp
_gspec2.loader.exec_module(grp)

_fspec = importlib.util.spec_from_file_location("stack_focus", HERE / "stack_focus.py")
fm = importlib.util.module_from_spec(_fspec)
sys.modules["stack_focus"] = fm
_fspec.loader.exec_module(fm)

INSTANCE_FILE = ds.CONFIG_DIR / "app.json"
LABEL = "com.user.downloadsorganizer"
IDLE_EXIT_SECONDS = 180          # browsers slow timers in background tabs
TOKEN = secrets.token_urlsafe(24)

_lock = threading.Lock()
_registry: dict[str, dict] = {}  # id -> item the page may act on
_last_beat = time.time()
_board: dict[str, dict] = {}     # organizer ids -> files / columns
NATIVE = bool(os.environ.get("DS_NATIVE"))


# --------------------------------------------------------------------------
# Data for the page
# --------------------------------------------------------------------------

def _id(*parts: str) -> str:
    return hashlib.sha1("|".join(parts).encode()).hexdigest()[:16]


def agent_loaded() -> bool:
    r = subprocess.run(["launchctl", "print", f"gui/{os.getuid()}/{LABEL}"],
                       capture_output=True)
    return r.returncode == 0


def build_state() -> dict:
    cfg = ds.load_config(ds.CONFIG_PATH)
    sorter = ds.Sorter(cfg)
    state = ds.load_state()
    kept = set(state.get("kept", []))
    reg: dict[str, dict] = {}

    tidy_moves, tidy_identical = sorter.plan_tidy()   # hashes once
    suggestions = []
    for c in sorter.cleanup_candidates(include_tidy=False) + tidy_identical:
        if c.key in kept or not c.path.exists():
            continue
        i = _id("cand", str(c.path))
        reg[i] = {"type": "candidate", "path": c.path, "reason": c.reason,
                  "key": c.key}
        suggestions.append({"id": i, "kind": c.kind, "name": c.path.name, "path": str(c.path),
                            "folder": ds.nice(c.path.parent), "reason": c.reason,
                            "size": c.size, "size_h": ds.human_size(c.size)})

    tidy = []
    for m in tidy_moves:
        i = _id("tidy", str(m["src"]))
        reg[i] = {"type": "tidy", "path": m["src"], "dest": m["dest"],
                  "why": m["why"]}
        tidy.append({"id": i, "name": m["src"].name, "path": str(m["src"]),
                     "from": ds.nice(m["src"].parent), "to": ds.nice(m["dest"]),
                     "why": m["why"]})

    activity = []
    for e in reversed(ds.journal_entries()[-200:]):
        i = _id("journal", str(e["id"]))
        src = Path(e["src"])
        dst = Path(e["dst"]) if e.get("dst") else None
        reg[i] = {"type": "journal", "entry": e, "path": dst or src}
        activity.append({
            "id": i, "t": e["t"], "action": e["action"], "name": src.name,
            # where the file is now (for icons, Open, Show in Finder)
            "path": str(src if (e["action"] == "trash" or e.get("undone") or not dst) else dst),
            "from": ds.nice(src.parent), "to": ds.nice(dst.parent) if dst else None,
            "why": e.get("why", ""), "undone": e.get("undone", False),
            "can_undo": (e["action"] == "move" and not e.get("undone")
                         and dst is not None and dst.exists()),
        })

    with _lock:
        _registry.clear()
        _registry.update(reg)

    return {
        "status": {"agent": agent_loaded(),
                   "paused": bool(cfg["general"].get("paused")),
                   "downloads": ds.nice(sorter.downloads)},
        "suggestions": suggestions,
        "tidy": tidy,
        "activity": activity,
        "settings": {
            "paused": bool(cfg["general"].get("paused")),
            "ask": bool(cfg["cleanup"].get("ask", True)),
            "identical_copies": bool(cfg["cleanup"].get("identical_copies", True)),
            "installer_days": int(cfg["cleanup"].get("installer_days") or 0),
            "extracted_archive_days": int(cfg["cleanup"].get("extracted_archive_days") or 0),
            "college": bool(cfg["college"].get("enabled", True)),
        },
    }


def _items(ids, wanted_type) -> list[dict]:
    with _lock:
        return [_registry[i] for i in ids
                if i in _registry and _registry[i]["type"] == wanted_type]


# --------------------------------------------------------------------------
# Actions (each only touches items the page was shown)
# --------------------------------------------------------------------------

def act_trash(body) -> dict:
    sorter = ds.Sorter(ds.load_config(ds.CONFIG_PATH))
    done = failed = 0
    for item in _items(body.get("ids", []), "candidate"):
        if item["path"].exists() and sorter.trash(item["path"],
                                                  "approved in app: " + item["reason"]):
            done += 1
        else:
            failed += 1
    msg = f"Moved {done} file(s) to the Trash."
    if failed:
        msg += f" {failed} couldn't be moved."
    return {"message": msg}


def act_keep(body) -> dict:
    items = _items(body.get("ids", []), "candidate")
    state = ds.load_state()
    state["kept"] = sorted(set(state.get("kept", [])) | {i["key"] for i in items})
    ds.save_state(state)
    return {"message": f"Keeping {len(items)} file(s); they won't be suggested again."}


def act_tidy(body) -> dict:
    sorter = ds.Sorter(ds.load_config(ds.CONFIG_PATH))
    moved = 0
    for item in _items(body.get("ids", []), "tidy"):
        if item["path"].exists() and sorter.move(item["path"], item["dest"],
                                                 item["why"]):
            moved += 1
    return {"message": f"Re-filed {moved} file(s). You can undo any of them below."}


def act_undo(body) -> dict:
    items = _items([body.get("id")], "journal")
    if not items:
        return {"message": "That entry is gone; refresh and try again."}
    return {"message": ds.undo_entry(items[0]["entry"])}


def act_reveal(body) -> dict:
    with _lock:
        item = _registry.get(body.get("id"))
    if not item:
        return {"message": "Not found."}
    path = item["path"]
    if path.exists():
        subprocess.run(["open", "-R", str(path)])
        return {"message": ""}
    return {"message": "That file isn't there any more."}


def act_open_downloads(body) -> dict:
    subprocess.run(["open", str(ds.expand(ds.load_config(ds.CONFIG_PATH)
                                          ["general"]["downloads"]))])
    return {"message": ""}


def act_open_config(body) -> dict:
    subprocess.run(["open", "-t", str(ds.CONFIG_PATH)])
    return {"message": ""}


def act_sort_now(body) -> dict:
    sorter = ds.Sorter(ds.load_config(ds.CONFIG_PATH))
    with open(ds.LOCK_FILE, "w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return {"message": "The sorter is already running; try again in a moment."}
        sorter.sort_new()
    return {"message": f"Sorted {sorter.actions} new file(s)."}


def act_settings(body) -> dict:
    v = body.get("values", {})
    upd: dict[str, dict] = {}

    def days(x):
        return max(0, min(365, int(x)))

    if "paused" in v:
        upd.setdefault("general", {})["paused"] = bool(v["paused"])
    for k in ("ask", "identical_copies"):
        if k in v:
            upd.setdefault("cleanup", {})[k] = bool(v[k])
    for k in ("installer_days", "extracted_archive_days"):
        if k in v:
            upd.setdefault("cleanup", {})[k] = days(v[k])
    if "college" in v:
        upd.setdefault("college", {})["enabled"] = bool(v["college"])
    ds.save_settings(upd)
    return {"message": "Saved."}


# --------------------------------------------------------------------------
# Organizer (board of folders; drag a file onto a column to move it there)
# --------------------------------------------------------------------------

BOARD_INBOX = ("Documents/PDF", "Documents/Word", "Documents/Presentations",
               "Documents/Spreadsheets", "Documents/Text")
BOARD_LIMIT = 40


def _when(ts: float) -> str:
    t = time.localtime(ts)
    if time.strftime("%Y-%m-%d", t) == time.strftime("%Y-%m-%d"):
        return "Today, " + time.strftime("%H:%M", t)
    return time.strftime("%-d %b", t)


def _files_in(folders: list[Path]) -> list[Path]:
    out = []
    for folder in folders:
        if folder.is_dir():
            out += [p for p in folder.iterdir()
                    if p.is_file() and not p.name.startswith(".")]
    return sorted(out, key=lambda p: p.stat().st_mtime, reverse=True)


def build_board() -> dict:
    cfg = ds.load_config(ds.CONFIG_PATH)
    downloads = ds.expand(cfg["general"]["downloads"])
    columns: list[dict] = []
    reg: dict[str, dict] = {}

    def add(group: str, title: str, dest: Path | None, sources: list[Path], hint=""):
        cid = _id("col", group, title)
        files = _files_in(sources)
        reg[cid] = {"type": "column", "dest": dest, "title": title,
                    "folder": sources[0] if sources else dest}
        cards = []
        for f in files[:BOARD_LIMIT]:
            fid = _id("card", str(f))
            reg[fid] = {"type": "card", "path": f}
            cards.append({"id": fid, "name": f.name, "when": _when(f.stat().st_mtime)})
        columns.append({"id": cid, "group": group, "title": title, "hint": hint,
                        "count": len(files), "files": cards})

    add("Downloads", "Inbox", None, [downloads / r for r in BOARD_INBOX],
        "Documents the rules could only sort by type")
    clg = ds.expand(cfg["college"]["root"])
    if clg.is_dir():
        for d in sorted(clg.iterdir(), key=lambda p: p.name.lower()):
            if d.is_dir() and not d.name.startswith((".", "_")):
                add("College", d.name, d, [d])
    for proj in cfg.get("projects", []):
        root = ds.expand(proj["root"])
        if not root.is_dir():
            continue
        dest = root / proj["default"] if proj.get("default") else (
            root / "docs" if (root / "docs").is_dir() else root)
        add("Projects", proj["name"], dest.resolve(), [dest.resolve()])
    college_inbox = downloads / "College"
    if college_inbox.is_dir():
        add("Downloads", "College (unsorted)", college_inbox, [college_inbox])

    with _lock:
        _board.clear()
        _board.update(reg)
    return {"columns": columns}


def act_board_move(body) -> dict:
    with _lock:
        card = _board.get(body.get("file"))
        col = _board.get(body.get("column"))
    if not card or not col or card["type"] != "card" or col["type"] != "column":
        return {"message": "Refresh and try again."}
    src: Path = card["path"]
    if not src.exists():
        return {"message": "That file isn't there any more."}
    sorter = ds.Sorter(ds.load_config(ds.CONFIG_PATH))
    dest = col["dest"] or sorter._by_type(src, ds.ext_of(src)).dest   # Inbox: back to its type folder
    if src.parent.resolve() == Path(dest).resolve():
        return {"message": ""}
    if sorter.move(src, Path(dest), f"moved in Organizer to {col['title']}"):
        return {"message": f"Moved to {col['title']}. You can undo it in Activity."}
    return {"message": "Couldn't move that file."}


def act_board_open(body) -> dict:
    with _lock:
        item = _board.get(body.get("id"))
    if not item:
        return {"message": ""}
    if item["type"] == "card":
        subprocess.run(["open", str(item["path"])])
    else:
        folder = item.get("folder") or item.get("dest")
        if folder and Path(folder).exists():
            subprocess.run(["open", str(folder)])
    return {"message": ""}


# --------------------------------------------------------------------------
# Study planner + to-do (data lives in ~/.config/downloads-sorter/study.json)
# --------------------------------------------------------------------------

_study = None
_study_lock = threading.Lock()
_study_files: set[str] = set()      # files the page may open
STUDY_OPS = {"add_exam", "update_exam", "delete_exam", "add_unit", "update_unit", "delete_unit",
             "toggle_unit", "add_task", "update_task", "delete_task", "attach_file", "detach_file",
             "timer_start", "timer_pause", "timer_reset", "timer_complete",
             "reorder_units", "update_settings", "set_study_mode", "set_plan_mode", "copy_auto_to_custom",
             "start_custom_empty", "reset_to_auto", "add_block", "update_block", "delete_block", "shift_block",
             "add_project", "add_plan", "reorder_tasks", "add_step", "update_step", "delete_step"}


def _study_obj():
    global _study
    if _study is None:
        _study = st.Study(ds.CONFIG_DIR / "study.json")
    return _study


def act_study(body) -> dict:
    op = body.get("op") or "get_state"
    args = body.get("args") or {}
    if not isinstance(args, dict):
        return {"message": "Bad request."}
    s = _study_obj()
    s.reload_if_changed()          # Claude (via the Stack MCP server) may have edited the data
    message = ""
    with _study_lock:
        try:
            if op == "seed":       # args: course (code in a courses/*.json file), date
                course = si.course_for({"code": args.get("course") or ""})
                if not course or not course.get("seed"):
                    raise ValueError("No course file for that code")
                sub = course["seed"].get("folder")
                folder = ds.expand(ds.load_config(ds.CONFIG_PATH)["college"]["root"]) / sub if sub else None
                s.seed_course(course["seed"], str(folder) if folder and folder.is_dir() else None,
                              exam_date=(args.get("date") or "")[:16] or None)
            elif op in STUDY_OPS:
                getattr(s, op)(**args)
            elif op != "get_state":
                return {"message": "Unknown action."}
        except (ValueError, TypeError) as e:
            message = str(e)
        state = s.get_state()
        state["projects"] = s.projects()
        files: dict = {}
        for e in state.get("exams", []):
            if e.get("folder"):
                try:
                    files.update(s.link_files(e["id"]))
                except ValueError:
                    pass
        state["files"] = files
        _study_files.clear()
        _study_files.update(f["path"] for lst in files.values() for f in lst)
        reminders = s.reminders()
    if op in ("timer_start", "timer_pause", "timer_reset", "timer_complete"):
        _keep_awake(state.get("timer_view") or {})
    return {"state": state, "reminders": reminders, "message": message}


# /* ===== KEEP SCREEN AWAKE during a running focus timer (forked session) ===== */
_awake = None


def _keep_awake(tv: dict) -> None:
    """Display stays on while a focus session runs (macOS caffeinate), released on pause/stop/end."""
    global _awake
    if _awake and _awake.poll() is None:
        _awake.terminate()
    _awake = None
    if tv.get("running") and tv.get("mode", "focus") == "focus" and (tv.get("remaining") or 0) > 0:
        _awake = subprocess.Popen(["/usr/bin/caffeinate", "-d", "-i", "-t", str(int(tv["remaining"]) + 30)],
                                  stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def act_study_open(body) -> dict:
    path = str(body.get("path", ""))
    if path not in _study_files or not Path(path).exists():
        return {"message": "That file isn't there any more."}
    subprocess.run(["open", path])
    return {"message": ""}


def act_study_ics(body) -> dict:
    with _study_lock:
        ics = _study_obj().to_ics()
    out = ds.CONFIG_DIR / "Stack study plan.ics"
    out.write_text(ics)
    subprocess.run(["open", "-a", "Calendar", str(out)])
    return {"message": "Opened in Calendar. Confirm there to add your study blocks."}


# --------------------------------------------------------------------------
# Organizer: Inbox list with suggested folders
# --------------------------------------------------------------------------

TEXT_HELPER = HERE / "stack-text"
THUMB_DIR = ds.CONFIG_DIR / "thumbs"
_inbox: dict[str, dict] = {}            # id -> {"path"} / {"dest"}
_suggester = None
_warm_lock = threading.Lock()
_warm_thread = None
TEXT_KINDS = {"pdf", "docx", "pptx", "txt", "md"}


def _sugg():
    global _suggester
    if _suggester is None:
        _suggester = sg.Suggester(ds.CONFIG_DIR / "suggest",
                                  text_helper=TEXT_HELPER if TEXT_HELPER.exists() else None)
    return _suggester


def _destinations(cfg) -> list[dict]:
    downloads = ds.expand(cfg["general"]["downloads"])
    keywords = cfg.get("college", {}).get("keywords", {})
    out = []
    clg = ds.expand(cfg["college"]["root"])
    if clg.is_dir():
        for d in sorted(clg.iterdir(), key=lambda p: p.name.lower()):
            if d.is_dir() and not d.name.startswith((".", "_")):
                out.append({"id": _id("dest", str(d)), "title": d.name, "group": "College",
                            "path": str(d), "keywords": keywords.get(d.name, [])})
    for proj in cfg.get("projects", []):
        root = ds.expand(proj["root"])
        if not root.is_dir():
            continue
        dest = (root / proj["default"] if proj.get("default") else
                (root / "docs" if (root / "docs").is_dir() else root)).resolve()
        out.append({"id": _id("dest", str(dest)), "title": proj["name"], "group": "Projects",
                    "path": str(dest), "keywords": proj.get("keywords", [])})
    # /* ===== ORGANIZER 2 destinations (forked session) ===== */
    seen = {d["path"] for d in out}
    for proj in cfg.get("projects", []):            # project subfolders, e.g. OffPay / Business, OffPay / docs
        root = ds.expand(proj["root"])
        if root.is_dir() and proj["name"].lower() == "offpay":
            skip = ("wt-", "offpay-repo", ".")
            for sub in sorted(root.iterdir()):
                if not sub.is_dir() or sub.name.startswith(skip) or "rchive" in sub.name:
                    continue
                levels = [sub] + sorted(c for c in sub.iterdir() if c.is_dir() and not c.name.startswith(".") and "rchive" not in c.name)
                for d in levels:
                    if str(d) in seen:
                        continue
                    rel = d.relative_to(root).as_posix().replace("/", " / ")
                    out.append({"id": _id("dest", str(d)), "title": f"{proj['name']} / {rel}", "group": proj["name"],
                                "path": str(d), "keywords": proj.get("keywords", []) + d.name.replace("-", " ").split()})
                    seen.add(str(d))
    docs_root = Path.home() / "Documents"
    if docs_root.is_dir():
        for sub in sorted(docs_root.iterdir()):
            if sub.is_dir() and not sub.name.startswith(".") and str(sub) not in seen and str(sub.resolve()) not in seen:
                out.append({"id": _id("dest", str(sub)), "title": sub.name, "group": "Documents", "path": str(sub), "keywords": []})
                seen.add(str(sub))
    for rel, title in (("College", "College inbox"),):
        p = downloads / rel
        if p.is_dir():
            out.append({"id": _id("dest", str(p)), "title": title, "group": "Downloads", "path": str(p), "keywords": []})
    return out


def _start_warm(files: list[Path]) -> None:
    """Read PDFs/docs in the background so suggestions can use their contents."""
    global _warm_thread
    with _warm_lock:
        if _warm_thread and _warm_thread.is_alive():
            return
        todo = [f for f in files if ds.ext_of(f) in TEXT_KINDS and _sugg().cached_text(f) is None]
        if not todo:
            return
        _warm_thread = threading.Thread(target=lambda: _sugg().warm(todo), daemon=True)
        _warm_thread.start()


def build_inbox(view: str | None) -> dict:
    cfg = ds.load_config(ds.CONFIG_PATH)
    downloads = ds.expand(cfg["general"]["downloads"])
    dests = _destinations(cfg)
    inbox_files = _files_in([downloads / r for r in BOARD_INBOX])
    reg: dict[str, dict] = {}
    for d in dests:
        reg[d["id"]] = {"type": "dest", "dest": d}
    if view and view in reg:
        d = reg[view]["dest"]
        files = _files_in([Path(d["path"])])
        vinfo = {"id": view, "title": d["title"], "inbox": False, "path": d["path"]}
    else:
        files = inbox_files
        vinfo = {"id": None, "title": "Inbox", "inbox": True, "path": None}
    files = files[:300]
    s = _sugg()
    out = []
    pending = 0
    for f in files:
        has_text = s.cached_text(f) is not None
        if not has_text and ds.ext_of(f) in TEXT_KINDS:
            pending += 1
        try:
            sugg = s.suggest(f, dests, use_text=has_text, top=3)
        except Exception:
            sugg = []
        fid = _id("file", str(f))
        reg[fid] = {"type": "file", "path": f}
        st = f.stat()
        out.append({"id": fid, "name": f.name, "mtime": st.st_mtime, "when": _when(st.st_mtime),
                    "size_h": ds.human_size(st.st_size), "suggestions": sugg})
    with _lock:
        _inbox.clear()
        _inbox.update(reg)
    _start_warm(files)
    if _warm_thread and _warm_thread.is_alive() and pending == 0:
        pending = 1
    folders = [{"id": d["id"], "title": d["title"], "group": d["group"], "path": ds.nice(Path(d["path"])),
                "count": sum(1 for p in Path(d["path"]).iterdir() if p.is_file() and not p.name.startswith("."))}
               for d in dests]
    return {"view": vinfo, "files": out, "folders": folders, "inbox_count": len(inbox_files),
            "pending_text": pending}


def _do_moves(moves: list[tuple[list[str], str]]) -> dict:
    sorter = ds.Sorter(ds.load_config(ds.CONFIG_PATH))
    moved, last_title = 0, ""
    for ids, dest_id in moves:
        with _lock:
            dest = None if dest_id == "__inbox__" else _inbox.get(dest_id)
            items = [_inbox.get(i) for i in ids]
        if dest_id != "__inbox__" and (not dest or dest["type"] != "dest"):
            continue
        for it in items:
            if not it or it["type"] != "file" or not it["path"].exists():
                continue
            src_p: Path = it["path"]
            if dest_id == "__inbox__":
                target, title = sorter._by_type(src_p, ds.ext_of(src_p)).dest, "Inbox"
            else:
                target, title = Path(dest["dest"]["path"]), dest["dest"]["title"]
            if src_p.parent.resolve() == target.resolve():
                continue
            if sorter.move(src_p, target, f"moved in Organizer to {title}"):
                moved += 1
                last_title = title
                if dest_id != "__inbox__":
                    try:
                        _sugg().record_move(src_p.name, dest_id, str(target))
                    except Exception:
                        pass
    if not moved:
        return {"moved": 0, "message": "Nothing to move."}
    where = last_title if len(moves) == 1 else "their folders"
    return {"moved": moved, "message": f"Moved {plural_s(moved, 'file')} to {where}."}


def plural_s(n, w):
    return f"{n} {w}{'' if n == 1 else 's'}"


def act_inbox(body) -> dict:
    return build_inbox(body.get("view"))


def act_inbox_move(body) -> dict:
    return _do_moves([(list(body.get("files") or []), str(body.get("dest") or ""))])


def act_inbox_move_many(body) -> dict:
    return _do_moves([(list(m.get("files") or []), str(m.get("dest") or "")) for m in body.get("moves") or []])


def act_undo_last(body) -> dict:
    n = max(1, min(200, int(body.get("count") or 1)))
    entries = [e for e in ds.journal_entries() if e["action"] == "move" and not e.get("undone")]
    done = 0
    for e in reversed(entries[-n:]):
        msg = ds.undo_entry(e)
        if msg.startswith("Moved back"):
            done += 1
    return {"message": f"Put back {plural_s(done, 'file')}."}


def _inbox_item(i):
    with _lock:
        return _inbox.get(i)


def act_inbox_open(body) -> dict:
    it = _inbox_item(body.get("id"))
    if it and it["type"] == "file" and it["path"].exists():
        subprocess.run(["open", str(it["path"])])
    return {"message": ""}


def act_inbox_quicklook(body) -> dict:
    it = _inbox_item(body.get("id"))
    if it and it["type"] == "file" and it["path"].exists():
        subprocess.Popen(["qlmanage", "-p", str(it["path"])], stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL, start_new_session=True)
    return {"message": ""}


def act_inbox_open_folder(body) -> dict:
    it = _inbox_item(body.get("view"))
    if it and it["type"] == "dest":
        subprocess.run(["open", it["dest"]["path"]])
    return {"message": ""}


def thumbnail(fid: str) -> bytes | None:
    it = _inbox_item(fid)
    if not it or it["type"] != "file" or not it["path"].exists():
        return None
    p: Path = it["path"]
    st = p.stat()
    key = hashlib.sha1(f"{p}|{st.st_size}|{st.st_mtime}".encode()).hexdigest()[:20]
    THUMB_DIR.mkdir(parents=True, exist_ok=True)
    out = THUMB_DIR / f"{key}.png"
    if not out.exists():
        work = THUMB_DIR / key
        work.mkdir(exist_ok=True)
        try:
            subprocess.run(["qlmanage", "-t", "-s", "96", "-o", str(work), str(p)],
                           capture_output=True, timeout=15)
            made = next(work.glob("*.png"), None)
            if made:
                made.replace(out)
        except Exception:
            pass
        for leftover in work.glob("*"):
            leftover.unlink()
        work.rmdir()
    return out.read_bytes() if out.exists() else None


# --------------------------------------------------------------------------
# Past papers: what the exam actually asks
# --------------------------------------------------------------------------

_intel = None


def _intel_obj():
    global _intel
    if _intel is None:
        cfg = ds.load_config(ds.CONFIG_PATH)
        roots = [ds.expand(cfg["college"]["root"]), ds.expand(cfg["general"]["downloads"])]
        _intel = si.Intel(ds.CONFIG_DIR / "intel", HERE / "stack-text", roots)
    return _intel


def _nearest_exam():
    with _study_lock:
        st_ = _study_obj().get_state()
    exams = st_.get("exams", [])
    ex = ([e for e in exams if e["id"] == st_.get("study_mode")]          # study mode's exam first
          or sorted([e for e in exams if not e.get("over")], key=lambda e: e["date"]))
    return ex[0] if ex else None


def act_intel(body) -> dict:
    ex = _nearest_exam()
    if not ex:
        return {"message": "No upcoming exam."}
    it = _intel_obj()
    it.extra = [Path(x) for x in ex.get("sources") or []]
    return si.json_safe(it.analyze(ex))


def act_paper(body) -> dict:
    """One past paper as data the app shows as a paper (questions, parts, marks). If Stack hasn't
    read the scan yet it starts now and says so (refining: true; the app asks again)."""
    path = Path(str(body.get("path") or ""))
    if not path.is_file():
        return {"message": "That paper isn't on this Mac any more."}
    ex = _nearest_exam()
    reader = _intel_obj().reader
    text = reader.text(path)
    if text is None:
        threading.Thread(target=reader.read, args=(path,), daemon=True).start()
        return {"message": "Stack is reading this paper. It shows here in a minute.", "refining": True}
    if ex:                                   # a combined semester paper: only this course's pages
        sec = si.course_section(text, si.course_patterns(ex))
        text = sec if sec.strip() else text
    return si.paper_view(text, si.knowledge(ex) if ex else None)


def act_intel_tasks(body) -> dict:
    ex = _nearest_exam()
    if not ex:
        return {"message": "No upcoming exam."}
    it = _intel_obj()
    it.extra = [Path(x) for x in ex.get("sources") or []]
    r = si.json_safe(it.analyze(ex))
    n_papers = len([p for p in r["papers"] if p["kind"] != "Assignment"])
    existing = {t["title"] for t in _study_obj().get_state()["tasks"]}
    made = 0
    with _study_lock:
        s = _study_obj()
        if body.get("repeats"):
            for g in r["repeats"]:
                u = next((x for x in r["units"] if x["key"] == g["unit"]), None)
                title = f"Practise repeated Q ({len(g['papers'])}×): {g['text'][:70]}"
                if title in existing:
                    continue
                s.add_task(title, exam_id=ex["id"], unit_id=(u or {}).get("unit_id"))
                made += 1
        else:
            u = next((x for x in r["units"] if x["key"] == body.get("unit")), None)
            if not u:
                return {"message": "Unit not found."}
            pick = [tp for tp in u["topics"] if tp["name"] == body.get("topic")] if body.get("topic") else u["topics"][:4]
            for tp in pick:
                title = f"Practise {tp['name']} — in {len(tp['papers'])}/{n_papers} papers"
                if title in existing:
                    continue
                s.add_task(title, exam_id=ex["id"], unit_id=u.get("unit_id"))
                made += 1
    if body.get("topic"):
        return {"message": "Added to To-do." if made else "Already in To-do."}
    return {"message": f"Added {made} practice task{'s' if made != 1 else ''} to To-do." if made else "Those practice tasks are already in To-do."}


# --------------------------------------------------------------------------
# To-do suggestions: tasks that already exist on the Mac
# --------------------------------------------------------------------------

_sources = None
_last_sugg: dict[str, dict] = {}


def _sources_obj():
    global _sources
    if _sources is None:
        _sources = srcmod.Sources(ds.CONFIG_DIR / "sources")
    return _sources


def _suggest_items() -> list[dict]:
    cfg = ds.load_config(ds.CONFIG_PATH)
    src = _sources_obj()
    items = []
    folders = {}
    for proj in cfg.get("projects", []):
        folders[proj["name"]] = ds.expand(proj["root"])
    with _study_lock:
        for pr in _study_obj().projects():
            if pr.get("folder"):
                folders[pr["name"]] = Path(pr["folder"])
    for name, root in folders.items():
        if not root.is_dir():
            continue
        for d in [root / "docs" / "tasks", *root.glob("*/docs/tasks")]:
            if d.is_dir() and "rchive" not in str(d) and not d.parent.parent.name.startswith("wt-"):
                try:
                    items += src.scan_task_docs(d, name)
                except Exception:
                    pass
    docs = []
    try:
        it = _intel_obj()
        for f in it.candidates():
            txt = it.reader.text(f)
            if txt:
                docs.append({"path": str(f), "name": f.name, "text": txt[:60000]})
    except Exception:
        pass
    downloads = ds.expand(cfg["general"]["downloads"])
    for f in _files_in([downloads / r for r in BOARD_INBOX])[:200]:
        txt = _sugg().cached_text(f)
        if txt:
            docs.append({"path": str(f), "name": f.name, "text": txt})
    academic = re.compile(r"assign|notice|exam|lab|quiz|project|submission|schedule|date ?sheet|viva|practical|tutorial|circular|deadline", re.I)
    docs = [d for d in docs if academic.search(d["name"])]
    try:
        items += src.scan_deadlines(docs)
    except Exception:
        pass
    with _study_lock:
        have = {t["title"].lower() for t in _study_obj().get_state()["tasks"]}
    out = [s for s in src.suggestions(items) if s["title"].lower() not in have]
    return out


def act_todo_suggest(body) -> dict:
    items = _suggest_items()
    _last_sugg.clear()
    _last_sugg.update({s["id"]: s for s in items})
    return {"items": items}


def _accept(sid: str) -> bool:
    s = _last_sugg.get(sid)
    if not s:
        return False
    notes = f"From {s['source']['label']}" + (f" — {s['reason']}" if s.get("reason") else "")
    with _study_lock:
        st_ = _study_obj()
        t = st_.add_task(s["title"][:200], due=s.get("due"), project=s.get("project"), notes=notes)
        if s["source"].get("path") and Path(s["source"]["path"]).exists():
            try:
                st_.attach_file(t["id"], s["source"]["path"])
            except Exception:
                pass
    _sources_obj().accept(sid)
    return True


def act_todo_accept(body) -> dict:
    return {"message": "Added to To-do." if _accept(str(body.get("id"))) else "Refresh and try again."}


def act_todo_accept_many(body) -> dict:
    n = sum(_accept(str(i)) for i in body.get("ids") or [])
    return {"message": f"Added {n} task{'s' if n != 1 else ''} to To-do."}


def act_todo_dismiss(body) -> dict:
    _sources_obj().dismiss(str(body.get("id")))
    return {"message": "Won't suggest that again."}


def act_todo_open_source(body) -> dict:
    with _study_lock:
        t = next((x for x in _study_obj().get_state()["tasks"] if x["id"] == body.get("task_id")), None)
    if t and t.get("files") and Path(t["files"][0]).exists():
        subprocess.run(["open", t["files"][0]])
        return {"message": ""}
    return {"message": "That file isn't there any more."}


# --------------------------------------------------------------------------
# Organizer 2: groups by content, one decision per group
# --------------------------------------------------------------------------

def _text_for(p: Path) -> str:
    t = _sugg().cached_text(p)
    if t:
        return t
    try:
        t = _intel_obj().reader.text(p)
    except Exception:
        t = None
    return t or ""


def act_groups(body) -> dict:
    cfg = ds.load_config(ds.CONFIG_PATH)
    downloads = ds.expand(cfg["general"]["downloads"])
    dests = _destinations(cfg)
    files = _files_in([downloads / r for r in BOARD_INBOX])[:300]
    reg: dict[str, dict] = {}
    fdicts, fmeta = [], {}
    pending = 0
    for f in files:
        fid = _id("file", str(f))
        reg[fid] = {"type": "file", "path": f}
        st_ = f.stat()
        txt = _text_for(f)
        if not txt and ds.ext_of(f) in TEXT_KINDS:
            pending += 1
        fdicts.append({"id": fid, "path": str(f), "name": f.name, "text": txt[:20000], "mtime": st_.st_mtime, "size": st_.st_size})
        fmeta[fid] = {"id": fid, "name": f.name, "when": _when(st_.st_mtime)}
    ddicts = []
    for d in dests:
        reg[d["id"]] = {"type": "dest", "dest": d}
        samples = []
        try:
            for p in sorted(Path(d["path"]).iterdir(), key=lambda p: p.stat().st_mtime, reverse=True)[:60]:
                if p.is_file() and not p.name.startswith("."):
                    stxt = _sugg().cached_text(p) or ""
                    if not stxt and p.suffix.lower() in (".md", ".txt") and p.stat().st_size < 300_000:
                        stxt = p.read_text(errors="ignore")
                    samples.append({"name": p.name, "text": stxt[:4000]})
        except OSError:
            pass
        ddicts.append({**d, "samples": samples})
    with _lock:
        _inbox.clear()
        _inbox.update(reg)
    _start_warm(files)
    if _warm_thread and _warm_thread.is_alive() and pending == 0:
        pending = 1
    res = grp.build_groups(fdicts, ddicts)
    folders = [{"id": d["id"], "title": d["title"], "group": d["group"]} for d in dests]
    return {**res, "files": fmeta, "folders": folders, "pending_text": pending}


def act_groups_newfolder(body) -> dict:
    """A group with no home: make ~/Documents/<name> and move the files there."""
    name = re.sub(r"[/:\\]+", " ", str(body.get("name") or "")).strip()[:60]
    if not name:
        return {"message": "Give the folder a name."}
    parent = Path.home() / "Documents"
    if body.get("parent"):
        it = _inbox_item(body["parent"])
        if it and it["type"] == "dest":
            parent = Path(it["dest"]["path"])
    folder = parent / name
    folder.mkdir(parents=True, exist_ok=True)
    did = _id("dest", str(folder))
    with _lock:
        _inbox[did] = {"type": "dest", "dest": {"id": did, "title": name, "group": "Documents", "path": str(folder), "keywords": []}}
    r = _do_moves([(list(body.get("files") or []), did)])
    if r.get("moved"):
        r["message"] = f"Made {ds.nice(folder)} and moved {plural_s(r['moved'], 'file')} into it."
    return r


# /* ===== SPOTIFY strip (forked session) ===== */
_mspec = importlib.util.spec_from_file_location("stack_music", HERE / "stack_music.py")
stack_music = importlib.util.module_from_spec(_mspec)
sys.modules["stack_music"] = stack_music
_mspec.loader.exec_module(stack_music)
_music = stack_music.Music(ds.CONFIG_DIR / "music")


def act_music(body) -> dict:
    act = body.get("action") or "status"
    s = _music.settings()
    try:
        if act == "enable":
            _music.update(enabled=True)
            return {"enabled": True, "installed": _music.installed(), "track": _music.now_playing(force=True)}
        if act == "disable":
            _music.update(enabled=False)
            return {"enabled": False, "installed": _music.installed(), "track": None}
        if act in ("playpause", "next", "previous") or str(act).startswith("seek:"):
            return {"enabled": True, "installed": True, "track": _music.control(act)}
    except Exception as e:
        msg = str(e)
        if "-1743" in msg or "not allowed" in msg.lower() or "not authori" in msg.lower():
            return {"enabled": s["enabled"], "installed": True, "track": None,
                    "message": "Allow Stack to control Spotify in System Settings › Privacy & Security › Automation."}
        return {"enabled": s["enabled"], "installed": True, "track": None, "message": "Spotify didn't respond."}
    return {"enabled": s["enabled"], "installed": _music.installed(), "running": _music.running(),
            "track": _music.now_playing() if s["enabled"] else None}


# /* ===== CLAUDE SESSIONS via hooks (forked session) ===== */
_aspec = importlib.util.spec_from_file_location("stack_agents", HERE / "stack_agents.py")
stack_agents = importlib.util.module_from_spec(_aspec)
sys.modules["stack_agents"] = stack_agents
_aspec.loader.exec_module(stack_agents)


def _hooks_installed() -> bool:
    try:
        return "stack_hook.py" in (Path.home() / ".claude" / "settings.json").read_text()
    except OSError:
        return False


# ---- Replying to a Claude Code session from Stack -------------------------------------------
# Stack runs Claude Code itself (`claude --resume <id> -p <message>`), so the reply lands in the same
# session. A message sent while the session is working waits and goes out when it finishes.
_replies: dict[str, dict] = {}            # session id -> {state: queued|sending|error, message, mode, error}
_REPLY_MODES = ("plan", "acceptEdits", "default")


def _claude_bin() -> str | None:
    import glob, shutil
    found = [shutil.which("claude"), str(Path.home() / ".local/bin/claude"), str(Path.home() / ".claude/local/claude")]
    found += sorted(glob.glob(str(Path.home() / "Library/Application Support/Claude/claude-code/*/*/claude.app/Contents/MacOS/claude")), reverse=True)
    return next((c for c in found if c and os.access(c, os.X_OK)), None)


_auth_cache: dict = {}


def _claude_ready() -> tuple[bool, str]:
    """Can Stack run Claude Code? (installed and signed in; checked at most once a minute)"""
    if _auth_cache.get("at", 0) > time.time() - 60:
        return _auth_cache["ok"], _auth_cache["why"]
    exe, ok, why = _claude_bin(), False, ""
    if not exe:
        why = "Claude Code isn't installed for Terminal."
    else:
        try:
            r = subprocess.run([exe, "auth", "status"], capture_output=True, text=True, timeout=15)
            ok = bool(json.loads(r.stdout or "{}").get("loggedIn"))
            why = "" if ok else "Sign in to Claude Code once to reply from Stack."
        except (OSError, ValueError, subprocess.TimeoutExpired):
            why = "Couldn't check Claude Code's sign-in."
    _auth_cache.update(at=time.time(), ok=ok, why=why)
    return ok, why


def _send_reply(sid: str, cwd: str):
    job = _replies[sid]
    job["state"] = "sending"
    exe = _claude_bin()
    try:
        env = dict(os.environ, STACK_REPLY="1")     # our hooks then leave the session's idle/ended status alone
        r = subprocess.run([exe, "--resume", sid, "-p", job["message"], "--permission-mode", job["mode"], "--output-format", "json"],
                           cwd=cwd if cwd and Path(cwd).is_dir() else str(Path.home()),
                           capture_output=True, text=True, timeout=3 * 3600, env=env)
        out = json.loads(r.stdout or "{}") if r.stdout.strip().startswith("{") else {}
        if out.get("is_error") or r.returncode != 0:
            job.update(state="error", error=(out.get("result") or r.stderr or "Claude Code stopped.")[:300])
        else:
            _replies.pop(sid, None)
    except (OSError, subprocess.TimeoutExpired) as e:
        job.update(state="error", error=str(e)[:300])


def _start_reply(s: dict):
    threading.Thread(target=_send_reply, args=(s["id"], s.get("cwd") or ""), daemon=True).start()


def act_agent_chat(body) -> dict:
    sid = str(body.get("id") or "")
    s = next((x for x in stack_agents.Agents().sessions() if x["id"] == sid), None)
    if not s:
        return {"message": "That session isn't in the list any more."}
    stack_agents.prune_files()                       # old chat images / attachments (once a day, 30 days unused)
    out = stack_agents.chat(s.get("transcript") or "")
    ok, why = _claude_ready()
    box = stack_agents.Outbox().all().get(sid)
    reply = {"state": "queued", "message": box["message"][:200], "via": "hook"} if box else _replies.get(sid)
    out.update(id=sid, reply=reply, can_reply=ok, reply_hint=why, claude_path=_claude_bin(),
               pins=stack_agents.Pins().list(sid), summary=_summary_state(sid, out.get("size", 0)))
    return out


def act_agent_pin(body) -> dict:
    sid, key = str(body.get("id") or ""), str(body.get("key") or "")
    if not sid or not key:
        return {"message": "Nothing to pin."}
    pins = stack_agents.Pins()
    if body.get("remove"):
        return {"pins": pins.remove(sid, key)}
    return {"pins": pins.add(sid, key, str(body.get("who") or ""), str(body.get("text") or ""), float(body.get("time") or 0))}


# ---- "Catch me up": a short summary of a session, written by Claude Code (haiku, no tools) ----------
_SUMMARY_PATH = ds.CONFIG_DIR / "agent_summaries.json"
_summary_jobs: dict[str, dict] = {}          # session id -> {state: pending|error, error}
_SUMMARY_PROMPT = ("Below is a chat between a person and Claude. In 3 to 5 short plain lines (no markdown, no headings), "
                   "say what the chat was for, what's done, and what's still open or next. Write to the person as 'you'.")


def _summaries() -> dict:
    try:
        return json.loads(_SUMMARY_PATH.read_text())
    except (OSError, ValueError):
        return {}


def _summary_state(sid: str, size: int) -> dict:
    cached, job = _summaries().get(sid) or {}, _summary_jobs.get(sid) or {}
    return {"text": cached.get("text"), "at": cached.get("at"),
            "stale": bool(cached) and cached.get("size") != size,
            "state": job.get("state"), "error": job.get("error")}


def _write_summary(sid: str, transcript: str):
    data = stack_agents.chat(transcript, limit=100_000)
    lines = [("You: " if m["who"] == "you" else "Claude: ") + m["text"] for m in data["messages"]]
    text = "\n\n".join(lines)[-60_000:]
    try:
        r = subprocess.run([_claude_bin(), "-p", "--no-session-persistence", "--model", "haiku", "--tools", ""],
                           input=_SUMMARY_PROMPT + "\n\n" + text, cwd=str(Path.home()), capture_output=True, text=True, timeout=300,
                           env=dict(os.environ, STACK_INTERNAL="1"))     # Stack's own run: not a chat to track
        out = r.stdout.strip()
        if r.returncode != 0 or not out:
            raise OSError((r.stderr or "Claude Code gave no summary.").strip())
        allx = _summaries()
        allx[sid] = {"text": out[:3000], "size": data["size"], "at": time.time()}
        tmp = _SUMMARY_PATH.with_suffix(".tmp")
        tmp.write_text(json.dumps(allx, indent=1))
        os.replace(tmp, _SUMMARY_PATH)
        _summary_jobs.pop(sid, None)
    except (OSError, subprocess.TimeoutExpired) as e:
        _summary_jobs[sid] = {"state": "error", "error": (str(e) or "Couldn't summarise.")[:200]}


def act_agent_summary(body) -> dict:
    sid = str(body.get("id") or "")
    s = next((x for x in stack_agents.Agents().sessions() if x["id"] == sid), None)
    if not s or not s.get("transcript"):
        return {"message": "That session isn't in the list any more."}
    ok, why = _claude_ready()
    if not ok:
        return {"message": why}
    if (_summary_jobs.get(sid) or {}).get("state") != "pending":
        _summary_jobs[sid] = {"state": "pending", "error": None}
        threading.Thread(target=_write_summary, args=(sid, s["transcript"]), daemon=True).start()
    try:
        size = os.path.getsize(os.path.expanduser(s["transcript"]))
    except OSError:
        size = 0
    return {"summary": _summary_state(sid, size)}


def act_agent_reply(body) -> dict:
    """Your message to a Claude Code session, delivered the way that keeps one history:
    - working: waits in the outbox; the session's Stop hook hands it to Claude in the live chat;
    - waiting / open in the Claude app: the app copies it and opens that chat (you paste it there);
    - ended: Stack resumes the session in the background (nothing else shows that chat)."""
    sid, msg = str(body.get("id") or ""), str(body.get("message") or "").strip()
    mode = body.get("mode") if body.get("mode") in _REPLY_MODES else "plan"
    outbox = stack_agents.Outbox()
    if body.get("cancel"):
        outbox.drop(sid)
        if (_replies.get(sid) or {}).get("state") in ("queued", "error"):
            _replies.pop(sid, None)
        return {"reply": None}
    s = next((x for x in stack_agents.Agents().sessions() if x["id"] == sid), None)
    if not s or not msg:
        return {"message": "Nothing to send."}
    status = s.get("status")
    if status == "working":
        outbox.put(sid, msg, time.time())
        return {"reply": {"state": "queued", "message": msg[:200], "via": "hook"}}
    if status in ("waiting", "needs_you", "idle") and not body.get("background"):
        return {"open_in_claude": True}
    ok, why = _claude_ready()
    if not ok:
        return {"message": why}
    if (_replies.get(sid) or {}).get("state") == "sending":
        return {"message": "Still sending your last message.", "reply": _replies[sid]}
    _replies[sid] = {"state": "queued", "message": msg[:20000], "mode": mode}
    _start_reply(s)
    return {"reply": _replies.get(sid)}


def _drain_replies(sessions: list[dict]):
    """Queued messages go out once their session stops working."""
    for s in sessions:
        job = _replies.get(s["id"])
        if job and job["state"] == "queued" and s.get("status") != "working":
            _start_reply(s)


def act_agents(body) -> dict:
    ag = stack_agents.Agents()
    if body.get("forget"):
        ag.forget(sid=str(body["forget"]))
    if body.get("clear_ended"):
        ag.forget(ended=True)
    if body.get("open_claude"):
        sid = str(body.get("session") or "")
        if re.fullmatch(r"[0-9a-fA-F-]{36}", sid):          # the Claude app's own link: opens (imports) that very chat
            subprocess.Popen(["open", f"claude://resume?session={sid}"])
        else:
            subprocess.Popen(["open", "-b", "com.anthropic.claudefordesktop"])
        return {"message": "Opening Claude"}
    sessions = ag.sessions()
    _drain_replies(sessions)
    return {"hooks": _hooks_installed(), "sessions": sessions,
            "replies": {**{k: {"state": "queued", "message": v.get("message", "")[:200], "via": "hook"}
                           for k, v in stack_agents.Outbox().all().items()},
                        **{k: {"state": v["state"], "message": v["message"]} for k, v in _replies.items()}}}


def act_chat_folders(body) -> dict:
    """Folders for chats: {op: list|create|rename|delete|move, name, id, key (cwd|base title), folder (id or null)}."""
    fs = stack_agents.ChatFolders()
    op, extra = body.get("op") or "list", {}
    try:
        if op == "create":
            extra["created"] = fs.create(str(body.get("name") or ""))
        elif op == "rename":
            fs.rename(str(body.get("id") or ""), str(body.get("name") or ""))
        elif op == "delete":
            fs.delete(str(body.get("id") or ""))
        elif op == "move":
            fs.move(str(body.get("key") or ""), body.get("folder") or None)
    except ValueError as e:
        return {**fs.list(), "message": str(e)}
    return {**fs.list(), **extra}


def act_groups_trash(body) -> dict:
    sorter = ds.Sorter(ds.load_config(ds.CONFIG_PATH))
    n = 0
    for fid in body.get("files") or []:
        it = _inbox_item(fid)
        if it and it["type"] == "file" and it["path"].exists() and sorter.trash(it["path"], "cleared in Organizer"):
            n += 1
    return {"message": f"Moved {plural_s(n, 'file')} to the Trash."}



# ===================== FOCUS MODE (sessions for any task) =====================
_focus = None


def _focus_obj():
    global _focus
    if _focus is None:
        _focus = fm.Focus(ds.CONFIG_DIR / "focus.json")
    return _focus


def _run_shortcut(name: str) -> None:
    if name:
        try:
            subprocess.Popen(["shortcuts", "run", name], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                             start_new_session=True)
        except OSError:
            pass


def act_focus(body) -> dict:
    f = _focus_obj()
    op = body.get("op") or "state"
    a = body.get("args") or {}
    msg, extra = "", {}
    try:
        if op == "start":
            f.start(str(a.get("title", "")), task_id=a.get("task_id"), unit_id=a.get("unit_id"), exam_id=a.get("exam_id"))
            _run_shortcut(f.settings().get("shortcut_on", ""))
        elif op == "event":
            f.event(str(a.get("kind")), str(a.get("state")), str(a.get("label") or ""))
        elif op == "stop":
            sess = f.stop(note=str(a.get("note") or ""), away_as=a.get("away_as") or "focus")
            _run_shortcut(f.settings().get("shortcut_off", ""))
            extra["session"] = sess
            if a.get("mark_done") and sess.get("task_id"):
                try:
                    with _study_lock:
                        _study_obj().update_task(sess["task_id"], status="done")
                except (ValueError, TypeError):
                    pass
        elif op == "discard":
            f.discard()
            _run_shortcut(f.settings().get("shortcut_off", ""))
        elif op == "settings":
            f.update_settings(**{k: v for k, v in a.items()})
        elif op != "state":
            return {"message": "Unknown action."}
    except (ValueError, TypeError) as e:
        msg = str(e)
    return {**f.state(), **extra, "message": msg}

def act_focus_amend(body) -> dict:
    f = _focus_obj()
    sid = body.get("id")
    with f._lock:
        for s in reversed(f.data["sessions"]):
            if s["id"] == sid:
                if body.get("away_as") == "break" and s.get("away_as") != "break":
                    s["break_sec"] += s["away_sec"]; s["focused_sec"] = max(0, s["focused_sec"] - s["away_sec"]); s["away_as"] = "break"
                s["note"] = str(body.get("note") or "")[:500]
                f._save()
                if body.get("mark_done") and s.get("task_id"):
                    try:
                        with _study_lock:
                            _study_obj().update_task(s["task_id"], status="done")
                    except (ValueError, TypeError):
                        pass
                return {"session": s, "message": ""}
    return {"message": "That session wasn't found."}



# ===================== EXAM SETUP (any subject: syllabus → units; nothing hard-coded) =====================
SYL_DIR = ds.CONFIG_DIR / "syllabus"
_syl_jobs: dict[str, dict] = {}          # path -> {"state": reading|ready|error, "text": str}
_syl_lock = threading.Lock()


def _syl_cache(path: Path) -> Path:
    st = path.stat()
    key = hashlib.sha1(f"{path}|{st.st_size}|{st.st_mtime}".encode()).hexdigest()[:20]
    return SYL_DIR / f"{key}.txt"


def _syl_read(path: Path) -> None:
    try:
        cache = _syl_cache(path)
        if not cache.exists():
            helper = HERE / "stack-text"
            out = subprocess.run([str(helper), str(path), "400"], capture_output=True, text=True, timeout=900)
            SYL_DIR.mkdir(parents=True, exist_ok=True)
            cache.write_text(out.stdout)
        with _syl_lock:
            _syl_jobs[str(path)] = {"state": "ready"}
    except Exception as e:  # noqa: BLE001 — shown to the user as "couldn't read"
        with _syl_lock:
            _syl_jobs[str(path)] = {"state": "error", "error": str(e)[:200]}


_syl_module = None


def _syl_mod():
    global _syl_module
    if _syl_module is None:
        spec = importlib.util.spec_from_file_location("stack_syllabus", HERE / "stack_syllabus.py")
        _syl_module = importlib.util.module_from_spec(spec); spec.loader.exec_module(_syl_module)
    return _syl_module


def _syl_find() -> list[Path]:
    """Syllabus PDFs anywhere in the home folder (by name), newest first."""
    q = 'kMDItemFSName == "*syllabus*"c && kMDItemContentType == "com.adobe.pdf"'
    try:
        out = subprocess.run(["mdfind", "-onlyin", str(Path.home()), q], capture_output=True, text=True, timeout=10).stdout
    except Exception:
        out = ""
    files = [Path(x) for x in out.splitlines() if "/Library/" not in x and "/.Trash/" not in x]
    files = [f for f in files if f.is_file()]
    return sorted(files, key=lambda f: f.stat().st_mtime, reverse=True)[:8]


def _clg_folder(subject: str, code: str = "") -> str | None:
    """A ~/Clg folder whose name shares a word (or the code's number) with the subject."""
    clg = ds.expand(ds.load_config(ds.CONFIG_PATH)["college"]["root"])
    if not clg.is_dir():
        return None
    words = {w for w in re.split(r"[^a-z0-9]+", subject.lower()) if len(w) > 2}
    words |= {w for w in re.split(r"[^a-z0-9]+", code.lower()) if len(w) > 2}
    ini = "".join(w[0] for w in re.split(r"[^a-z0-9]+", subject.lower()) if len(w) > 2 and w not in ("and", "the", "with"))[:3]
    for d in sorted(clg.iterdir()):
        if not d.is_dir():
            continue
        dw = {w for w in re.split(r"[^a-z0-9]+", d.name.lower()) if len(w) > 2}
        if words & dw or (len(ini) == 3 and re.match(ini + r"s?$", d.name.lower())):
            return str(d)
    return None


_rank_running: set[str] = set()


def _rank_from_pyqs(exam_id: str) -> None:
    """Background, no AI: once the past papers are read, rank the exam's units by
    how often (and for how many marks) they are asked, and queue their topics.
    Never overwrites priorities an AI agent wrote. Checks every 20 s, gives up after ~20 min."""
    try:
        for _ in range(60):
            ex = next((e for e in _study_obj().get_state()["exams"] if e["id"] == exam_id and not e.get("over")), None)
            if not ex:
                return
            it = _intel_obj()
            it.extra = [Path(x) for x in ex.get("sources") or []]
            r = si.json_safe(it.analyze(ex))
            if not r.get("pending"):
                pr = si.priorities(r)
                with _study_lock:
                    s = _study_obj()
                    for uid, v in pr.items():
                        try:
                            s.set_unit_intel(exam_id, uid, priority=v["priority"], queue=v["queue"], source="pyq")
                        except ValueError:
                            pass
                return
            time.sleep(20)
    finally:
        _rank_running.discard(exam_id)


def _start_rank(exam_id: str) -> None:
    if exam_id not in _rank_running:
        _rank_running.add(exam_id)
        threading.Thread(target=_rank_from_pyqs, args=(exam_id,), daemon=True).start()


def act_exam_setup(body) -> dict:
    """The Add exam dialog. scan: code/subject -> subject, units, related files
    (asks again while a syllabus is still being read). create: exam + units,
    then study mode turns on; stack_study's planner builds the plan."""
    op = body.get("op")
    if op == "choose":                    # native picker, several files at once: syllabus and/or past papers
        script = ('set fs to choose file with prompt "Choose your syllabus and past papers" '
                  'of type {"com.adobe.pdf"} with multiple selections allowed\n'
                  'set out to ""\nrepeat with f in fs\nset out to out & POSIX path of f & linefeed\nend repeat\nreturn out')
        try:
            out = subprocess.run(["osascript", "-e", script], capture_output=True, text=True, timeout=600).stdout
        except Exception:
            out = ""
        return {"paths": [x for x in out.splitlines() if x.strip() and Path(x).is_file()]}
    if op == "scan":
        query = str(body.get("query") or "").strip()[:80]
        if not query:
            return {"message": "Type the exam code or subject."}
        syl = _syl_mod()
        pdfs = _syl_find()
        picked = [Path(str(x)) for x in (body.get("paths") or []) if isinstance(x, str)][:40]
        picked = [x for x in picked if x.is_file() and x.suffix.lower() == ".pdf"]
        if body.get("paths") and not picked:
            return {"message": "Those files aren't PDFs on this Mac."}
        # picked syllabi are read first; picked papers/notes join the found files (ticked)
        pick_syl = [x for x in picked if syl.file_kind(x.name) == "Syllabus"]
        pick_other = [x for x in picked if x not in pick_syl]
        pdfs = pick_syl + [x for x in pdfs if x not in pick_syl]
        sources, unread = [], []
        for f in pdfs:
            c = _syl_cache(f)
            if c.exists():
                sources.append((f.name, c.read_text(errors="replace")))
            else:
                unread.append(f)
        if not sources and SYL_DIR.is_dir():    # the PDF moved, but what was read is still saved
            sources = [("Saved syllabus", c.read_text(errors="replace")) for c in sorted(SYL_DIR.glob("*.txt"))]
        r = syl.resolve(sources, query)
        if not r["subject"] and unread:       # only then read new syllabi (OCR is slow and costs battery)
            reading = []
            with _syl_lock:
                for f in unread[:2]:
                    job = _syl_jobs.get(str(f))
                    if not job or job["state"] == "reading":
                        if not job:
                            _syl_jobs[str(f)] = {"state": "reading"}
                            threading.Thread(target=_syl_read, args=(f,), daemon=True).start()
                        reading.append(f.name)
            if reading:
                return {"state": "reading", "reading": reading}
        strip = lambda d: {k: d.get(k) for k in ("code", "title")}  # noqa: E731
        subj = r["subject"]
        title = subj["title"] if subj else query
        code = (subj or {}).get("code") or ""
        folder = _clg_folder(title, code)
        files = [{"path": str(x), "name": x.name, "kind": syl.file_kind(x.name)} for x in pick_other]
        files += [f for f in syl.related_files(query, subj, home=Path.home(), folder=folder)
                  if f["path"] not in {str(x) for x in pick_other}]
        return {"state": "ready", "subject": strip(subj) if subj else None, "units": r["units"],
                "source": r["source"], "candidates": [strip(c) for c in r["candidates"]],
                "searched": [f.name for f in pdfs] or (["saved syllabus"] if sources else []),
                "folder": folder, "folder_h": ds.nice(Path(folder)) if folder else None,
                "files": [{"path": f["path"], "name": f["name"], "kind": f["kind"],
                           "where": ds.nice(Path(f["path"]).parent)} for f in files]}
    if op == "create":
        subject = str(body.get("subject") or body.get("code") or "").strip()
        date = str(body.get("date") or "")[:16]
        if not subject or not date:
            return {"message": "Add the subject and the exam date."}
        code = str(body.get("code") or "")
        folder = body.get("folder") or _clg_folder(subject, code)
        with _study_lock:
            s = _study_obj()
            try:
                ex = s.add_exam(subject, date, folder=folder, code=code or None,
                                sources=[str(x) for x in (body.get("sources") or []) if isinstance(x, str)])
                for u in body.get("units") or []:
                    if isinstance(u, dict) and str(u.get("title", "")).strip():
                        s.add_unit(ex["id"], str(u["title"]).strip()[:120], [str(t)[:90] for t in (u.get("topics") or [])][:20])
                s.set_study_mode(ex["id"])
            except (ValueError, TypeError) as e:
                return {"message": str(e)}
        _start_rank(ex["id"])
        return {"exam_id": ex["id"], "message": f"{subject} added. Plan ready; past papers are being ranked."}
    if op == "rank":                      # "Rank from past papers again"
        _start_rank(str(body.get("exam_id") or ""))
        return {"message": "Ranking units from your past papers…"}
    return {"message": "Unknown action."}

def act_explain(body) -> dict:
    name = Path(str(body.get("name", ""))).name.strip()
    if not name:
        return {"message": "Type a file name."}
    sorter = ds.Sorter(ds.load_config(ds.CONFIG_PATH))
    return {"result": ds.explain(sorter, name)}


def act_handoffs(body) -> dict:
    tm = stack_team.Team()
    sid, op = str(body.get("id") or ""), body.get("op")
    msg = None
    try:
        if op == "accept":
            x = tm.accept(sid, mode=body.get("mode") or None)
            msg = "Antigravity started" if x.get("started") else "Accepted. Antigravity picks it up when opened"
        elif op == "decline":
            tm.decline(sid); msg = "Declined. Claude will see it"
        elif op == "continue":
            tm.continue_task(sid, str(body.get("message") or "")); msg = "Sent. Antigravity is continuing"
        elif op == "open":
            msg = "Opening the chat in Terminal" if tm.open_chat(sid) else "No chat saved for this task yet"
    except ValueError as e:
        msg = str(e)
    return {"handoffs": tm.handoffs() if tm.me else [], "message": msg}


ACTIONS = {
    "handoffs": act_handoffs,
    "trash": act_trash, "keep": act_keep, "tidy": act_tidy, "undo": act_undo,
    "reveal": act_reveal, "open_downloads": act_open_downloads,
    "board_move": act_board_move, "board_open": act_board_open,
    "study": act_study, "study_open": act_study_open, "study_ics": act_study_ics,
    "intel": act_intel, "intel_tasks": act_intel_tasks, "paper": act_paper,
    "groups": act_groups, "groups_trash": act_groups_trash, "groups_newfolder": act_groups_newfolder,
    "music": act_music, "agents": act_agents, "agent_chat": act_agent_chat, "agent_reply": act_agent_reply,
    "agent_pin": act_agent_pin, "chat_folders": act_chat_folders, "agent_summary": act_agent_summary,
    "todo_suggest": act_todo_suggest, "todo_accept": act_todo_accept, "todo_accept_many": act_todo_accept_many,
    "todo_dismiss": act_todo_dismiss, "todo_open_source": act_todo_open_source,
    "inbox": act_inbox, "inbox_move": act_inbox_move, "inbox_move_many": act_inbox_move_many,
    "undo_last": act_undo_last, "inbox_open": act_inbox_open, "inbox_quicklook": act_inbox_quicklook,
    "inbox_open_folder": act_inbox_open_folder, "focus": act_focus, "exam_setup": act_exam_setup, "focus_amend": act_focus_amend,
    "sort_now": act_sort_now, "open_config": act_open_config, "settings": act_settings, "explain": act_explain,
}


# --------------------------------------------------------------------------
# HTTP
# --------------------------------------------------------------------------

class Handler(BaseHTTPRequestHandler):
    server_version = "DownloadsSorter"

    def log_message(self, *args):  # keep quiet
        pass

    def _host_ok(self) -> bool:
        port = self.server.server_address[1]
        return self.headers.get("Host") in (f"127.0.0.1:{port}", f"localhost:{port}")

    def _send(self, code: int, body: bytes, ctype="application/json"):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Security-Policy",
                         "default-src 'self'; img-src 'self' data: https://i.scdn.co; script-src 'unsafe-inline'; "
                         "style-src 'unsafe-inline'; connect-src 'self'")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if not self._host_ok():
            return self._send(403, b"{}")
        url = urlparse(self.path)
        if url.path.startswith("/thumb/") and parse_qs(url.query).get("t", [""])[0] == TOKEN:
            data = thumbnail(url.path.removeprefix("/thumb/"))
            if data is None:
                return self._send(404, b"", "image/png")
            return self._send(200, data, "image/png")
        self._send(403, b"Open Stack from your Applications folder.",
                   "text/plain")

    def do_POST(self):
        global _last_beat
        if not self._host_ok() or self.headers.get("X-Token") != TOKEN:
            return self._send(403, b"{}")
        _last_beat = time.time()
        name = urlparse(self.path).path.removeprefix("/api/")
        length = min(int(self.headers.get("Content-Length") or 0), 1_000_000)
        try:
            body = json.loads(self.rfile.read(length) or b"{}")
            if name == "state":
                out = build_state()
            elif name == "board":
                out = build_board()
            elif name == "heartbeat":
                out = {}
            elif name in ACTIONS:
                out = ACTIONS[name](body)
            else:
                return self._send(404, b"{}")
        except Exception as e:  # show errors in the page instead of hanging
            ds.log.exception("App action %s failed", name)
            out = {"message": f"Something went wrong: {e}"}
        self._send(200, json.dumps(out).encode())


def main() -> None:
    ds.setup_logging()
    native = NATIVE   # started by the Mac app; otherwise a manual/test run
    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    port = server.server_address[1]
    ds._write_json(INSTANCE_FILE, {"pid": os.getpid(), "port": port, "token": TOKEN})
    os.chmod(INSTANCE_FILE, 0o600)

    def watchdog():
        while True:
            time.sleep(15)
            parent_gone = native and os.getppid() == 1
            idle = not native and time.time() - _last_beat > IDLE_EXIT_SECONDS
            if parent_gone or idle:
                server.shutdown()
                return

    threading.Thread(target=watchdog, daemon=True).start()
    url = f"http://127.0.0.1:{port}/?t={TOKEN}"
    print(url, flush=True)   # the Mac app reads this line (port and token for its API calls)
    try:
        server.serve_forever(poll_interval=1.0)
    finally:
        try:
            if json.loads(INSTANCE_FILE.read_text()).get("pid") == os.getpid():
                INSTANCE_FILE.unlink()
        except Exception:
            pass


if __name__ == "__main__":
    main()
