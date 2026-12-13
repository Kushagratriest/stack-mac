"""
stack_agents — keep track of Claude Code sessions in Stack.

Fed by Claude Code *hooks* (stack_hook.py): the Claude app runs the hook on
session start, each prompt, when Claude stops, needs attention, or the session
ends. Hooks are plain scripts — no model involved — so tracking costs no tokens.
Stored locally in ~/.config/downloads-sorter/agents.json.
"""
from __future__ import annotations

import fcntl
import json
import os
import re
import secrets
import subprocess
import time
from pathlib import Path

DEFAULT_PATH = Path.home() / ".config" / "downloads-sorter" / "agents.json"
KEEP_DAYS = 7


def _noise(text: str) -> bool:
    """Prompts that are tool plumbing, not something a person typed."""
    return bool(re.search(r"toolu_[A-Za-z0-9]|^/(private|tmp|Users)/|<task-notification|<system-reminder|^\[Request interrupted", text or ""))


def _plain(md: str, limit: int = 220) -> str:
    t = re.sub(r"```.*?```", " ", md or "", flags=re.S)
    t = re.sub(r"`([^`]*)`", r"\1", t)
    t = re.sub(r"\[([^\]]+)\]\([^)]*\)", r"\1", t)
    t = re.sub(r"[*_#>|]+", "", t)
    t = re.sub(r"\s+", " ", t).strip()
    if len(t) <= limit:
        return t
    cut = t[:limit]
    stop = max(cut.rfind(". "), cut.rfind("? "), cut.rfind("! "))
    return cut[:stop + 1] if stop > limit * 0.5 else cut.rstrip() + "…"


def transcript_info(path: str, tail_bytes: int = 400_000) -> dict:
    """Session title (as the app shows it) and Claude's last reply, read from the transcript's tail."""
    out = {}
    try:
        with open(os.path.expanduser(path), "rb") as f:
            f.seek(0, 2)
            size = f.tell()
            f.seek(max(0, size - tail_bytes))
            lines = f.read().decode("utf-8", "replace").splitlines()
    except (OSError, TypeError):
        return out
    for line in reversed(lines):
        if not line.startswith("{"):
            continue
        try:
            d = json.loads(line)
        except ValueError:
            continue
        typ = d.get("type")
        if "title" not in out and typ in ("custom-title", "ai-title", "summary"):
            out["title"] = d.get("customTitle") or d.get("aiTitle") or d.get("title") or d.get("summary") or ""
        if "said" not in out and typ == "assistant":
            parts = (d.get("message") or {}).get("content") or []
            text = " ".join(p.get("text", "") for p in parts if isinstance(p, dict) and p.get("type") == "text").strip()
            if text:
                out["said"] = _plain(text)
                out["said_full"] = _plain(text, 1500)
        if "title" in out and "said" in out:
            break
    return out


_TOOL_WORDS = {"Edit": "Editing", "Write": "Writing", "MultiEdit": "Editing", "Read": "Reading", "Bash": "Running a command",
               "Grep": "Searching", "Glob": "Looking for files", "WebSearch": "Searching the web", "WebFetch": "Reading a web page",
               "Agent": "Working with a helper", "Task": "Working with a helper"}


def _ts(iso: str) -> float:
    try:
        from datetime import datetime
        return datetime.fromisoformat((iso or "").replace("Z", "+00:00")).timestamp()
    except ValueError:
        return 0.0


_EDIT_TOOLS = ("Edit", "Write", "MultiEdit", "NotebookEdit")


STACK_SENT = "The user sent this message from Stack while you were working."    # stack_hook.py's lead line
IMAGE_DIR = Path.home() / ".config" / "downloads-sorter" / "chat_images"


def _save_image(b: dict) -> str | None:
    """A pasted image from the transcript, saved once as a file so the app can show it (by content hash)."""
    src = b.get("source") or {}
    data = src.get("data")
    if src.get("type") != "base64" or not data:
        return None
    ext = {"image/png": "png", "image/jpeg": "jpg", "image/gif": "gif", "image/webp": "webp"}.get(src.get("media_type"), "png")
    import base64
    import hashlib
    path = IMAGE_DIR / f"{hashlib.sha1(data[:200_000].encode()).hexdigest()[:20]}.{ext}"
    if path.exists():
        try:
            os.utime(path)                                # "last shown": prune_files keeps what's in use
        except OSError:
            pass
    else:
        try:
            IMAGE_DIR.mkdir(parents=True, exist_ok=True)
            path.write_bytes(base64.b64decode(data))
        except (OSError, ValueError):
            return None
    return str(path)


ATTACH_DIR = Path.home() / ".config" / "downloads-sorter" / "attachments"
_last_prune = [0.0]


def prune_files(days: int = 30, now: float | None = None) -> int:
    """Delete saved chat images and pasted attachments not used for `days` days (at most once a day).
    Images come back by themselves: they're re-saved from the chat the next time it's opened."""
    now = now or time.time()
    if now - _last_prune[0] < 86400:
        return 0
    _last_prune[0] = now
    n = 0
    for d in (IMAGE_DIR, ATTACH_DIR):
        try:
            for f in d.iterdir():
                if f.is_file() and now - f.stat().st_mtime > days * 86400:
                    f.unlink()
                    n += 1
        except OSError:
            pass
    return n


def _entry(d: dict):
    """A transcript line as (who, text, image_paths, tool_uses, via), or None if it isn't part of the chat.
    `via` is "stack" for a message you sent from Stack that its Stop hook handed to Claude."""
    typ = d.get("type")
    if typ not in ("user", "assistant") or d.get("isSidechain"):
        return None
    content = (d.get("message") or {}).get("content")
    if d.get("isMeta"):
        if d.get("rowSource") == "hook" and isinstance(content, str) and STACK_SENT in content:
            return "you", content.split("\n\n", 1)[-1].strip(), [], [], "stack"
        return None
    blocks = [{"type": "text", "text": content}] if isinstance(content, str) else (content or [])
    texts, images, tools = [], [], []
    for b in blocks:
        if not isinstance(b, dict):
            continue
        if b.get("type") == "text":
            texts.append(b.get("text") or "")
        elif b.get("type") == "image":
            images.append(_save_image(b) or "")
        elif b.get("type") == "tool_use":
            tools.append(b)
    text = "\n".join(texts)
    text = re.sub(r"<system-reminder>.*?</system-reminder>", "", text, flags=re.S)
    text = re.sub(r"\[Image[^\]]*\]", "", text)
    text = re.sub(r"<!--\s*reply[^>]*-->\s*", "", text).strip()     # the Claude app's quote markers
    text = re.sub(r"\[([^\]]+)\]\(#[a-z]+_[^)]*\)", r"\1", text)      # in-app links to other sessions: keep the words
    return ("you" if typ == "user" else "claude"), text, images, tools, None


def _next_step(tools: list) -> dict | None:
    """The question and buttons Claude left at the end of its turn (the Claude app's next-step box)."""
    for t in tools:
        if str(t.get("name", "")).endswith("wrap_up"):
            inp = t.get("input") or {}
            labels = [a.get("label") for a in inp.get("actions") or [] if isinstance(a, dict) and a.get("label") and not a.get("action")]
            return {"recap": inp.get("recap") or "", "ask": inp.get("ask") or "", "actions": labels}
    return None


def _skip_user(text: str) -> bool:
    return _noise(text) or text.startswith("This session is being continued") or (text.startswith("<") and not text.startswith("<!--"))


def _json_lines(lines):
    for line in lines:
        if line.startswith("{"):
            try:
                yield json.loads(line)
            except ValueError:
                pass


def chat(path: str, limit: int = 160, tail_bytes: int = 12_000_000, head_bytes: int = 2_000_000) -> dict:
    """The conversation in a session's transcript, as chat messages: what the person typed and what
    Claude wrote (tool calls left out), newest last; plus what Claude is doing right now if it's mid-task,
    the first thing the person asked, files Claude changed, and the latest compaction summary."""
    empty = {"messages": [], "activity": None, "first_ask": None, "changed": [], "changed_paths": [], "compact_summary": None, "size": 0, "next_step": None}
    try:
        with open(os.path.expanduser(path), "rb") as f:
            f.seek(0, 2)
            size = f.tell()
            f.seek(max(0, size - tail_bytes))
            raw = f.read().decode("utf-8", "replace").splitlines()
            head = []
            if size > tail_bytes:                     # the start isn't in the tail: read it for the first ask
                f.seek(0)
                head = f.read(head_bytes).decode("utf-8", "replace").splitlines()[:-1]
    except (OSError, TypeError):
        return empty
    msgs, activity, changed, compact, step = [], None, [], None, None
    for d in _json_lines(raw):
        e = _entry(d)
        if not e:
            continue
        who, text, images, tools, via = e
        if who == "you" and text and not _skip_user(text):
            step = None                                       # you answered: the last next-step box is done
        step = _next_step(tools) or step
        if who == "you" and (d.get("isCompactSummary") or text.startswith("This session is being continued")):
            compact = text
        for t in tools:
            inp = t.get("input") or {}
            full = str(inp.get("file_path") or inp.get("notebook_path") or "")
            if t.get("name") in _EDIT_TOOLS and full:
                if full in changed:
                    changed.remove(full)
                changed.append(full)
        if who == "claude" and tools:
            t = tools[-1]
            inp = t.get("input") or {}
            target = Path(str(inp.get("file_path") or inp.get("path") or "")).name
            activity = (_TOOL_WORDS.get(t.get("name"), "Working") + (f" {target}" if target else "")).strip()
        if who == "claude" and text:
            activity = None
        if not text and not images:
            continue
        if who == "you" and _skip_user(text):
            continue
        time_ = _ts(d.get("timestamp") or "")
        msgs.append({"who": who, "text": text[:6000], "images": len(images), "image_paths": [i for i in images if i],
                     "time": time_, "key": str(d.get("uuid") or f"{time_}-{who}"), "via": via})
    first_ask = None
    for d in _json_lines(head):
        e = _entry(d)
        if e and e[0] == "you" and e[1] and not _skip_user(e[1]) and not d.get("isCompactSummary"):
            first_ask = e[1][:6000]
            break
    if first_ask is None:
        first_ask = next((m["text"] for m in msgs if m["who"] == "you"), None)
    if compact and len(compact) > 2500:
        compact = compact[:2500].rstrip() + "…"
    return {"messages": msgs[-limit:], "activity": activity, "first_ask": first_ask,
            "changed": [Path(c).name for c in changed[::-1][:8]], "changed_paths": changed[::-1][:8],
            "compact_summary": compact, "size": size, "next_step": step}


def _locked_json(path: Path, fn, empty):
    """Read-modify-write a JSON file under an flock (several processes may write at once)."""
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path.with_suffix(".lock"), "w") as lk:
        fcntl.flock(lk, fcntl.LOCK_EX)
        try:
            data = json.loads(path.read_text())
        except (OSError, ValueError):
            data = empty()
        out = fn(data)
        tmp = path.with_suffix(".tmp")
        tmp.write_text(json.dumps(data, indent=1))
        os.replace(tmp, path)
        return out


OUTBOX_PATH = Path.home() / ".config" / "downloads-sorter" / "agent_outbox.json"


class Outbox:
    """Messages written in Stack for a session that's working: {session_id: {message, at}}. The session's own
    Stop hook (stack_hook.py) hands the message to Claude when it finishes its turn, so the reply happens in
    the live chat (in the Claude app's window), not in a background copy."""

    def __init__(self, path: Path = OUTBOX_PATH):
        self.path = Path(path)

    def all(self) -> dict:
        try:
            return dict(json.loads(self.path.read_text()))
        except (OSError, ValueError, TypeError):
            return {}

    def put(self, sid: str, message: str, now: float) -> None:
        def apply(data):
            data[sid] = {"message": message[:20000], "at": now}
        _locked_json(self.path, apply, dict)

    def take(self, sid: str) -> str | None:
        def apply(data):
            return (data.pop(sid, None) or {}).get("message")
        return _locked_json(self.path, apply, dict) if self.path.exists() else None

    def drop(self, sid: str) -> None:
        if self.path.exists():
            _locked_json(self.path, lambda d: d.pop(sid, None), dict)


PINS_PATH = Path.home() / ".config" / "downloads-sorter" / "agent_pins.json"


class Pins:
    """Messages pinned in a session's chat: {session_id: [{key, who, text, time}]}."""

    def __init__(self, path: Path = PINS_PATH):
        self.path = Path(path)

    def list(self, sid: str) -> list[dict]:
        try:
            return list(json.loads(self.path.read_text()).get(sid) or [])
        except (OSError, ValueError, AttributeError):
            return []

    def add(self, sid: str, key: str, who: str, text: str, time_: float = 0) -> list[dict]:
        def apply(data):
            pins = data.setdefault(sid, [])
            if key and not any(p.get("key") == key for p in pins):
                pins.append({"key": key, "who": who, "text": (text or "")[:600], "time": time_})
            return list(pins)
        return _locked_json(self.path, apply, dict)

    def remove(self, sid: str, key: str) -> list[dict]:
        def apply(data):
            pins = [p for p in data.get(sid) or [] if p.get("key") != key]
            if pins:
                data[sid] = pins
            else:
                data.pop(sid, None)
            return pins
        return _locked_json(self.path, apply, dict)


FOLDERS_PATH = Path.home() / ".config" / "downloads-sorter" / "chat_folders.json"


class ChatFolders:
    """Folders the user made for chats: {"folders": [{id, name}], "assign": {thread_key: folder_id}}.
    thread_key is the app's f"{cwd}|{base_title}" (forks share their base title). Automatic folders (by
    project) aren't stored; the app derives them, and an assignment here overrides them."""

    def __init__(self, path: Path = FOLDERS_PATH):
        self.path = Path(path)

    def _locked(self, fn):
        def apply(data):
            data.setdefault("folders", [])
            data.setdefault("assign", {})
            fn(data)
            return {"folders": list(data["folders"]), "assign": dict(data["assign"])}
        return _locked_json(self.path, apply, dict)

    def list(self) -> dict:
        try:
            data = json.loads(self.path.read_text())
        except (OSError, ValueError):
            data = {}
        return {"folders": list(data.get("folders") or []), "assign": dict(data.get("assign") or {})}

    @staticmethod
    def _find(data, fid):
        f = next((f for f in data["folders"] if f["id"] == fid), None)
        if not f:
            raise ValueError("That folder doesn't exist any more")
        return f

    def create(self, name: str) -> dict:
        name = (name or "").strip()[:80]
        if not name:
            raise ValueError("Name the folder")
        folder = {"id": secrets.token_hex(4), "name": name}
        self._locked(lambda d: d["folders"].append(folder))
        return folder

    def rename(self, fid: str, name: str) -> dict:
        name = (name or "").strip()[:80]
        if not name:
            raise ValueError("Name the folder")
        return self._locked(lambda d: self._find(d, fid).update(name=name))

    def delete(self, fid: str) -> dict:
        """Removes the folder and its assignments; the chats themselves are untouched."""
        def apply(d):
            d["folders"] = [f for f in d["folders"] if f["id"] != fid]
            d["assign"] = {k: v for k, v in d["assign"].items() if v != fid}
        return self._locked(apply)

    def move(self, thread_key: str, fid: str | None) -> dict:
        if not thread_key:
            raise ValueError("Which chat?")
        def apply(d):
            if fid:
                self._find(d, fid)
                d["assign"][thread_key] = fid
            else:
                d["assign"].pop(thread_key, None)          # back to its automatic folder
        return self._locked(apply)


def _sid_after(f, pos: int, lines: int = 50):
    """sessionId of the first full line at or after byte `pos` that has one (None at the end)."""
    f.seek(pos)
    if pos:
        f.readline()                                      # skip the partial line we landed in
    for _ in range(lines):
        raw = f.readline()
        if not raw:
            return None
        if b'"sessionId"' in raw:
            try:
                sid = json.loads(raw).get("sessionId")
            except ValueError:
                continue
            if sid:
                return sid
    return None


def _fork_scan(transcript_path: str, own_id: str, window: int = 65536):
    """(settled, parent). A fork's file is [copied history: older sessionIds…][own lines…] and the copy can be
    tens of MB, so bisect for where the own lines start, then read that last stretch line by line."""
    try:
        with open(os.path.expanduser(transcript_path), "rb") as f:
            f.seek(0, 2)
            lo, hi = 0, f.tell()
            first = _sid_after(f, 0)
            if first is None:
                return False, None                        # nothing written yet: ask again later
            if first == own_id:
                return True, None                         # starts with its own lines: not a fork
            while hi - lo > window:                       # invariant: the line after lo isn't ours
                mid = (lo + hi) // 2
                sid = _sid_after(f, mid)
                if sid is None or sid == own_id:
                    hi = mid
                else:
                    lo = mid
            f.seek(lo)
            if lo:
                f.readline()
            parent = None
            for raw in f:
                if b'"sessionId"' not in raw:
                    continue
                try:
                    sid = json.loads(raw).get("sessionId")
                except ValueError:
                    continue
                if sid == own_id:
                    return True, parent
                if sid:
                    parent = sid
    except (OSError, TypeError):
        return False, None
    return False, None                                    # no own line yet (fresh fork): ask again later


def fork_parent(transcript_path: str, own_id: str) -> str | None:
    """The session a forked chat came from. A fork's transcript starts with a copy of the history it was
    forked from, whose lines keep the original sessionId; the parent is the last such id before this
    session's own first line (for a fork of a fork that's the middle fork, not the original).
    Reads a few dozen lines, not the whole copy (real forks carry 20–40 MB of history before their own lines)."""
    return _fork_scan(transcript_path, own_id)[1]


_SHELLS = ("sh", "bash", "zsh", "dash")


def claude_pid() -> int:
    """The Claude Code process that ran this hook: our parent, or the shell's parent if a shell ran us."""
    pid = os.getppid()
    try:
        r = subprocess.run(["ps", "-o", "ppid=,comm=", "-p", str(pid)], capture_output=True, text=True, timeout=2)
        ppid, comm = r.stdout.split(None, 1)
        if Path(comm.strip()).name.lstrip("-") in _SHELLS:
            return int(ppid)
    except (OSError, ValueError, subprocess.SubprocessError):
        pass
    return pid


def _title_from(prompt: str) -> str:
    p = re.sub(r"<[^>]+>", " ", prompt or "")          # drop tags like <command-name>
    p = re.sub(r"\s+", " ", p).strip()
    return (p[:90] + "…") if len(p) > 90 else p


class Agents:
    def __init__(self, path: Path = DEFAULT_PATH, now=None):
        self.path = Path(path)
        self.now = now or time.time

    # ---- storage with a lock (several sessions may fire hooks at once) ----
    def _locked(self, fn):
        return _locked_json(self.path, fn, lambda: {"sessions": {}})

    def record(self, payload: dict, projects: dict | None = None) -> dict | None:
        """payload = the JSON Claude Code passes to a hook."""
        sid = str(payload.get("session_id") or "")
        event = payload.get("hook_event_name") or ""
        if not sid or not event:
            return None
        if os.environ.get("STACK_INTERNAL"):        # Stack's own background runs (summaries) aren't your chats
            return None
        now = self.now()
        cwd = payload.get("cwd") or ""

        def apply(data):
            s = data["sessions"].setdefault(sid, {"id": sid, "title": "", "cwd": cwd, "started": now,
                                                  "updated": now, "status": "idle", "prompts": 0, "project": None})
            s["updated"] = now
            if cwd:
                s["cwd"] = cwd
            s["project"] = self._project_for(s["cwd"], projects or {})
            stack_reply = bool(os.environ.get("STACK_REPLY"))   # Stack's own headless reply run: the real session lives on
            if event == "SessionStart":
                if not stack_reply:
                    s["status"] = "idle"
            elif event == "UserPromptSubmit":
                s["status"] = "working"
                s["working_since"] = now
                s["prompts"] += 1
                raw = payload.get("prompt", "")
                t = "" if _noise(raw) else _title_from(raw)
                if t and not s["title"]:
                    s["title"] = t
                if t:
                    s["last_prompt"] = t
            elif event == "Stop":
                s["status"] = "waiting"
            elif event == "Notification":
                s["status"] = "needs_you"
                s["note"] = _title_from(payload.get("message", ""))[:120]
            elif event == "SessionEnd":
                if not stack_reply:
                    s["status"] = "ended"
            if payload.get("transcript_path"):
                s["transcript"] = payload["transcript_path"]
            if event in ("Stop", "Notification", "SessionStart") and s.get("transcript"):
                info = transcript_info(s["transcript"])
                if info.get("title"):
                    s["title"] = _title_from(info["title"])
                    s["named"] = True
                if info.get("said"):
                    s["said"] = info["said"]
                    s["said_full"] = info.get("said_full", info["said"])
            if event in ("SessionStart", "UserPromptSubmit") and not stack_reply:
                s["pid"] = claude_pid()                    # stack_mcp finds "the chat that sent this" by it
            if "fork_of" not in s and s.get("transcript"):
                settled, parent = _fork_scan(s["transcript"], sid)
                if settled:
                    s["fork_of"] = parent                     # never changes: worked out once
            if _noise(s.get("title", "")) and not s.get("named"):
                s["title"] = ""
            # prune old ended sessions
            cutoff = now - KEEP_DAYS * 86400
            for k in [k for k, v in data["sessions"].items() if v["updated"] < cutoff]:
                data["sessions"].pop(k)
            return dict(s)

        return self._locked(apply)

    @staticmethod
    def _project_for(cwd: str, projects: dict) -> str | None:
        """projects: {name: root path}; also recognises ~/OffPay-style folders by name."""
        if not cwd:
            return None
        for name, root in projects.items():
            root = os.path.expanduser(root)
            if cwd == root or cwd.startswith(root.rstrip("/") + "/"):
                return name
        if "/scratch-workspaces/" in cwd:
            return "No folder"
        return Path(cwd).name or None

    def set_status(self, sid: str, status: str) -> None:
        def apply(data):
            s = data.get("sessions", {}).get(sid)
            if s:
                s["status"] = status
                s["updated"] = self.now()
                if status == "working":
                    s["working_since"] = self.now()
        self._locked(apply)

    def sessions(self) -> list[dict]:
        try:
            data = json.loads(self.path.read_text())
        except (OSError, ValueError):
            return []
        out = list(data.get("sessions", {}).values())
        found = {}
        for s in out:                                     # sessions recorded before fork_of existed
            if "fork_of" not in s and s.get("transcript"):
                settled, parent = _fork_scan(s["transcript"], s["id"])
                if settled:
                    found[s["id"]] = s["fork_of"] = parent
            s.setdefault("fork_of", None)
        if found:
            def save(d):
                for k, v in found.items():
                    if k in d.get("sessions", {}):
                        d["sessions"][k]["fork_of"] = v
            self._locked(save)
        now = self.now()
        for s in out:
            # a 'working' session silent for 2h probably died without telling us
            if s["status"] == "working" and now - s["updated"] > 7200:
                s["status"] = "stale"
        order = {"needs_you": 0, "working": 1, "waiting": 2, "idle": 3, "stale": 4, "ended": 5}
        out.sort(key=lambda s: (order.get(s["status"], 9), -s["updated"]))
        return out

    def forget(self, sid: str | None = None, ended: bool = False) -> int:
        def apply(data):
            keys = [k for k, v in data["sessions"].items() if (sid and k == sid) or (ended and v["status"] in ("ended", "stale"))]
            for k in keys:
                data["sessions"].pop(k)
            return len(keys)
        return self._locked(apply)
