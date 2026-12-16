"""
stack_team — stacks between teammates (see STACK.md for the format).

A stack is one md file with front-matter (id, from, to, kind, title, status,
priority, due, created, project, files) and sections What / Why / Done when /
Thread. Stacks live in a shared folder; how that folder is shared (a git repo,
a synced folder, or a relay server later) is a transport detail — this module
only reads and writes files, and optionally runs git pull/commit/push when the
folder is a git repo and the team config allows it.

Config: ~/.config/downloads-sorter/team.json
  {"me": "<your name>", "members": ["<your name>", "<teammate>", ...],
   "folder": "~/…/.stack", "git_sync": false}
Without a file, "me" is the Mac account's first name and the team is just you.
"""
from __future__ import annotations

import hashlib
import json
import os
import pwd
import re
import secrets
import subprocess
import sys
import time
from datetime import datetime
from pathlib import Path

CONFIG = Path.home() / ".config" / "downloads-sorter" / "team.json"
STATUSES = ("proposed", "new", "seen", "doing", "question", "done", "declined")
REPLIED = ("question", "done", "declined")       # an agent leaves the task in one of these for the human
KINDS = ("task", "plan", "question", "study", "note")
FIELDS = ("id", "from", "to", "kind", "title", "status", "priority", "due", "created", "project", "files", "mode", "model", "conv", "run", "from_session")
# AI coding agents that can receive stacks. Hand-offs to them wait as `proposed`
# until the user accepts (plan-mode ones start at once); accepting wakes the agent through its CLI.
AGENTS = {"antigravity": {"name": "Antigravity", "modes": ("plan", "accept-edits", "auto")}}
AGENT_LOG = Path.home() / ".config" / "downloads-sorter" / "agent-runs.log"


def _mac_first_name() -> str:
    """First word of the Mac account's full name (falls back to the login name)."""
    try:
        full = pwd.getpwuid(os.getuid()).pw_gecos.split(",")[0].strip()
    except (KeyError, OSError):
        full = ""
    return (full.split() or [os.environ.get("USER", "")])[0]


def load_config(path: Path = CONFIG) -> dict:
    try:
        cfg = json.loads(Path(path).read_text())
    except (OSError, ValueError):
        cfg = {}
    cfg.setdefault("me", _mac_first_name())
    cfg.setdefault("members", [cfg["me"]] if cfg["me"] else [])
    cfg.setdefault("folder", str(Path.home() / ".config" / "downloads-sorter" / "team-stacks"))
    cfg.setdefault("git_sync", False)
    return cfg


def _now() -> str:
    return datetime.now().strftime("%Y-%m-%dT%H:%M")


def _slug(s: str) -> str:
    s = re.sub(r"[^a-z0-9]+", "-", s.lower()).strip("-")
    return s[:40] or "stack"


def parse(text: str) -> dict:
    m = re.match(r"^---\n(.*?)\n---\n?(.*)$", text, re.S)
    if not m:
        return {}
    meta = {}
    for line in m.group(1).splitlines():
        if ":" not in line or line.lstrip().startswith("#"):
            continue
        k, v = line.split(":", 1)
        v = re.sub(r"\s+#.*$", "", v).strip()
        if v.startswith("[") and v.endswith("]"):
            v = [x.strip().strip("'\"") for x in v[1:-1].split(",") if x.strip()]
        meta[k.strip()] = v
    body = m.group(2)
    meta["body"] = body
    thread = re.search(r"^## Thread\n(.*)$", body, re.S | re.M)
    items = []
    for l in (thread.group(1).splitlines() if thread else []):
        if re.match(r"^- \d{4}-\d{2}-\d{2} ", l):
            items.append(l[2:].strip())
        elif items:  # continuation of a multi-line reply (indented or not, blank lines kept)
            items[-1] += "\n" + (l[2:] if l.startswith("  ") else l).rstrip()
    meta["thread"] = [t.rstrip() for t in items]
    return meta


def render(meta: dict, sections: dict, thread: list[str]) -> str:
    fm = []
    for k in FIELDS:
        v = meta.get(k)
        if v in (None, "", []):
            continue
        if isinstance(v, list):
            v = "[" + ", ".join(v) + "]"
        fm.append(f"{k}: {v}")
    out = ["---", *fm, "---", ""]
    for name in ("What", "Why", "Done when"):
        val = sections.get(name)
        if not val:
            continue
        out += [f"## {name}", val.strip(), ""]
    out += ["## Thread", *[f"- {t}" for t in thread], ""]
    return "\n".join(out)


# What an unattended agent run may do. Reading and looking around is always allowed; writing only the
# task's own files, and only once the task isn't in plan mode (the user chose that mode on Accept).
READ_ONLY_COMMANDS = ("ls", "cat", "head", "tail", "wc", "find", "grep", "rg", "git status", "git diff", "git log", "git show")
TEST_COMMANDS = ("pytest", "python3 -m pytest", "python3 -m unittest", "npm test", "swift test")


def agent_allow(s: dict) -> list[str]:
    allow = ["mcp(stack/*)", "read_file(*)"] + [f"command({c})" for c in READ_ONLY_COMMANDS]
    if (s.get("mode") or "plan") != "plan":
        files = [os.path.expanduser(f) for f in (s.get("files") or []) if os.path.isabs(os.path.expanduser(f))]
        allow += [f"write_file({f})" for f in files] + [f"command({c})" for c in TEST_COMMANDS]
    return allow


class Team:
    def __init__(self, cfg: dict | None = None):
        self.cfg = cfg or load_config()
        self.folder = Path(os.path.expanduser(self.cfg["folder"]))

    @property
    def me(self) -> str:
        # An agent running the Stack MCP sets STACK_AS (e.g. Antigravity).
        return os.environ.get("STACK_AS") or self.cfg.get("me") or ""

    def is_agent(self, name: str) -> bool:
        return (name or "").strip().lower() in AGENTS

    def _mine(self, sender: str) -> bool:
        """I sent it, or an AI sent it on my behalf ("Claude (for <me>)")."""
        sender, me = (sender or "").lower(), self.me.lower()
        return bool(me) and (sender == me or sender.endswith(f"(for {me})"))

    def _member(self, name: str) -> str:
        name = (name or "").strip()
        if name.lower() in AGENTS:
            return AGENTS[name.lower()]["name"]
        for m in self.cfg.get("members", []):
            if m.lower() == name.lower():
                return m
        if not name:
            raise ValueError("Who is it for?")
        if self.cfg.get("members"):
            raise ValueError(f"{name} isn't in the team ({', '.join(self.cfg['members'])})")
        return name

    # ---------- git transport (optional) ----------
    def _git(self, *args) -> bool:
        if not self.cfg.get("git_sync") or not (self.folder / ".git").exists() and not self._in_repo():
            return False
        r = subprocess.run(["git", "-C", str(self.folder), *args], capture_output=True, text=True, timeout=60)
        return r.returncode == 0

    def _in_repo(self) -> bool:
        r = subprocess.run(["git", "-C", str(self.folder), "rev-parse", "--is-inside-work-tree"],
                           capture_output=True, text=True)
        return r.returncode == 0

    def pull(self) -> bool:
        return self._git("pull", "--rebase", "--autostash", "-q")

    def _publish(self, path: Path, message: str) -> None:
        if self._git("add", str(path)):
            self._git("commit", "-q", "-m", message)
            self._git("push", "-q")

    # ---------- stacks ----------
    def all(self) -> list[dict]:
        out = []
        if not self.folder.is_dir():
            return out
        for p in sorted(self.folder.glob("*.md")):
            if p.name.upper() in ("STACK.MD", "README.MD"):
                continue
            try:
                meta = parse(p.read_text(encoding="utf-8"))
            except OSError:
                continue
            if meta.get("id"):
                meta["path"] = str(p)
                out.append(meta)
        return out

    def get(self, ref: str) -> dict:
        hits = [s for s in self.all() if s["id"] == ref or ref.lower() in s.get("title", "").lower()]
        if len(hits) == 1:
            return hits[0]
        if not hits:
            raise ValueError(f"No stack matches {ref!r}")
        raise ValueError(f"{len(hits)} stacks match {ref!r}: " + "; ".join(f"{s['title']} ({s['id']})" for s in hits[:6]))

    def send(self, to: str, title: str, what: str, why: str = "", done_when=None, kind: str = "task",
             due: str | None = None, priority: str = "normal", project: str | None = None, files=None,
             mode: str | None = None, model: str | None = None, sender: str | None = None,
             from_session: str | None = None) -> dict:
        if not self.me:
            raise ValueError("Set your name first (team.json: me)")
        to = self._member(to)
        if kind not in KINDS:
            raise ValueError(f"kind must be one of {', '.join(KINDS)}")
        title = (title or "").strip()[:120]
        if not title or not (what or "").strip():
            raise ValueError("A stack needs a title and a 'what'")
        agent = self.is_agent(to)
        if agent:
            modes = AGENTS[to.lower()]["modes"]
            mode = mode or modes[0]
            if mode not in modes:
                raise ValueError(f"mode must be one of {', '.join(modes)}")
            if not files:
                raise ValueError("Name the files this task touches (one agent per file set)")
            sender = sender or f"Claude (for {self.me})"
        sender = sender or self.me
        sid = secrets.token_hex(4)
        meta = {"id": sid, "from": sender, "to": to, "kind": kind, "title": title,
                "status": "proposed" if agent else "new", "mode": mode if agent else None, "model": model if agent else None,
                "priority": priority if priority in ("low", "normal", "high") else "normal",
                "due": due, "created": _now(), "project": project, "files": list(files or []),
                "from_session": from_session if agent else None}
        dw = done_when or []
        if isinstance(dw, str):
            dw = [l.strip("-• ").strip() for l in dw.splitlines() if l.strip()]
        sections = {"What": what, "Why": why, "Done when": "\n".join(f"- [ ] {d}" for d in dw)}
        thread = [f"{_now().replace('T', ' ')} · {sender}: " + (f"proposed for {to} (needs {self.me} to accept)" if agent else "sent")]
        self.folder.mkdir(parents=True, exist_ok=True)
        self.pull()
        path = self.folder / f"{_now()[:10]}-{_slug(title)}-{sid}.md"
        path.write_text(render(meta, sections, thread), encoding="utf-8")
        self._publish(path, f"stack: {sender} → {to}: {title}")
        meta["path"] = str(path)
        if agent and mode == "plan":
            # Plan mode can't change files (read-only review), so it starts without waiting for the user's OK.
            try:
                return self.accept(sid, note="started by itself (plan mode is read-only)")
            except ValueError:
                pass            # another agent run holds these files: it stays proposed for the user
        return meta

    def reply(self, ref: str, message: str | None = None, status: str | None = None) -> dict:
        if not self.me:
            raise ValueError("Set your name first (team.json: me)")
        self.pull()
        s = self.get(ref)
        if status and status not in STATUSES:
            raise ValueError(f"status must be one of {', '.join(STATUSES)}")
        if s.get("status") == "proposed" and status and status != "declined" and not getattr(self, "_accepting", False):
            raise ValueError(f"“{s['title']}” is waiting for {s['from'].split('(for ')[-1].rstrip(')')} to accept it")
        p = Path(s["path"])
        text = p.read_text(encoding="utf-8")
        if status:
            text = re.sub(r"^status:.*$", f"status: {status}", text, count=1, flags=re.M)
        line = f"- {_now().replace('T', ' ')} · {self.me}: " + (f"[{status}] " if status else "") + "\n  ".join(l.rstrip() for l in (message or "").strip().splitlines() if l.strip())
        text = text.rstrip("\n") + "\n" + line.rstrip() + "\n"
        p.write_text(text, encoding="utf-8")
        self._publish(p, f"stack: {self.me} on {s['title']}" + (f" → {status}" if status else ""))
        return self.get(s["id"])

    def accept(self, ref: str, start: bool = True, mode: str | None = None, model: str | None = None,
               note: str = "accepted") -> dict:
        """User approves a proposed agent hand-off: it becomes `new` and the agent is woken."""
        s = self.get(ref)
        if s.get("status") != "proposed":
            raise ValueError(f"“{s['title']}” is {s.get('status')}, not waiting for approval")
        files = set(s.get("files") or [])
        for o in self.all():
            if o["id"] != s["id"] and self.is_agent(o.get("to", "")) and o.get("status") in ("new", "seen", "doing", "question") \
                    and files & set(o.get("files") or []):
                raise ValueError(f"{o['to']} is already working on these files in “{o['title']}” — finish or decline that first")
        p = Path(s["path"])
        text = p.read_text(encoding="utf-8")
        for k, v in (("mode", mode), ("model", model)):
            if v:
                text = re.sub(rf"^{k}:.*$", f"{k}: {v}", text, count=1, flags=re.M) if re.search(rf"^{k}:", text, re.M) \
                    else re.sub(r"^status:.*$", lambda m: m.group(0) + f"\n{k}: {v}", text, count=1, flags=re.M)
        p.write_text(text, encoding="utf-8")
        self._accepting = True
        try:
            x = self.reply(s["id"], message=note, status="new")
        finally:
            self._accepting = False
        if start:
            x["started"] = self.start_agent(x)
        return x

    def continue_task(self, ref: str, message: str, start: bool = True) -> dict:
        """User answers the agent (approve the plan / change X): back to `new` and the agent is woken again."""
        s = self.get(ref)
        if not self.is_agent(s.get("to", "")):
            raise ValueError("Only agent tasks can be continued")
        if s.get("status") not in ("question", "done"):
            raise ValueError(f"“{s['title']}” is {s.get('status')}; continue it after the agent replies")
        if not (message or "").strip():
            raise ValueError("Say what the agent should do next")
        if s.get("run"):
            raise ValueError(f"{s['to']} is still finishing its last run — try again in a moment")
        self._accepting = True
        try:
            x = self.reply(s["id"], message=message, status="new")
        finally:
            self._accepting = False
        if start:
            x["started"] = self.start_agent(x, follow_up=message.strip())
        return x

    def set_field(self, ref: str, key: str, value: str) -> None:
        p = Path(self.get(ref)["path"])
        text = p.read_text(encoding="utf-8")
        if re.search(rf"^{key}:", text, re.M):
            text = re.sub(rf"^{key}:.*$", f"{key}: {value}", text, count=1, flags=re.M)
        else:
            text = text.replace("\n---\n", f"\n{key}: {value}\n---\n", 1)
        p.write_text(text, encoding="utf-8")

    def open_chat(self, ref: str) -> bool:
        """Open the agent's conversation in Terminal (the user clicked Open chat)."""
        s = self.get(ref)
        agy = Path.home() / ".local/bin/agy"
        if not s.get("conv") or not agy.exists():
            return False
        line = f"{agy} --conversation {s['conv']}"
        if not re.fullmatch(r"[\w/.\- ]+", line):
            return False
        subprocess.Popen(["osascript", "-e", f'tell application "Terminal" to do script "{line}"',
                          "-e", 'tell application "Terminal" to activate'])
        return True

    def handoffs(self) -> list[dict]:
        """Agent tasks I sent, newest first, with the thread split into messages."""
        out = []
        for s in self.all():
            if not (self.is_agent(s.get("to", "")) and self._mine(s.get("from", ""))):
                continue
            msgs = messages(s)
            what = re.search(r"^## What\n(.*?)(?=^## |\Z)", s.get("body", ""), re.S | re.M)
            out.append({k: s.get(k) for k in ("id", "title", "status", "to", "from", "mode", "model", "files", "conv", "run", "created", "from_session")}
                       | {"what": (what.group(1).strip() if what else ""), "messages": msgs})
        return sorted(out, key=lambda x: ({"proposed": 0, "question": 1, "doing": 2, "new": 2}.get(x["status"], 3), x.get("created") or ""),
                      reverse=False)

    def decline(self, ref: str, message: str = "not now") -> dict:
        return self.reply(ref, message=message, status="declined")

    def start_agent(self, s: dict, follow_up: str | None = None) -> bool:
        """Wake the agent in the background (no window). False if its CLI is missing."""
        if s.get("to", "").lower() != "antigravity":
            return False
        agy = next((c for c in (Path.home() / ".local/bin/agy", Path("/opt/homebrew/bin/agy"), Path("/usr/local/bin/agy")) if c.exists()), None)
        if not agy:
            return False
        prompt = (f"You have Stack task {s['id']} (“{s['title']}”). Nobody can answer you in this run, so all "
                  f"communication goes through Stack. Read files with your file-reading tool (not the shell). The only shell "
                  f"commands allowed are plain read-only ones (ls, cat, grep, git status/diff/log), without pipes, `&&` or "
                  f"redirects; anything else is refused. 1) Call stack_inbox to read it. 2) stack_reply status doing. "
                  + ("3) Write your plan (no edits). 4) stack_reply with the plan as the message and status question. "
                     if (s.get("mode") or "plan") == "plan" else
                     "3) Do the work, touching only its files. 4) stack_reply with a short report (what changed, files, "
                     "tests) and status done, or status question if blocked. ")
                  + "Always finish with that stack_reply.")
        if follow_up:
            mode = s.get("mode") or "plan"
            prompt = (f"Stack task {s['id']} (“{s['title']}”) continues. Read it with stack_inbox (the Thread has your "
                      f"earlier reply). Read files with your file-reading tool, not the shell. {self.me} answered: “{follow_up}”. If that is just conversation or a question "
                      f"(e.g. a greeting), answer it briefly with stack_reply status question and stop. Otherwise stack_reply status doing, then "
                      + ("revise the plan (no edits) and stack_reply with it and status question. "
                         if mode == "plan" else
                         "do what was asked, touching only the task's files, then stack_reply with a short report and "
                         "status done (or question if blocked). ")
                      + "Always finish with that stack_reply.")
        # Headless runs can't ask for permission, so allow only Stack's own MCP tools for this run.
        cmd = [str(agy), "-p", prompt, "--mode", s.get("mode") or "plan",
               "--settings", json.dumps({"permissions": {"allow": agent_allow(s)}})]
        if s.get("model"):
            cmd += ["--model", s["model"]]
        # Follow-ups resume the saved conversation (keeps context; e2e_handoff.py: ~30s vs ~42s fresh, Stack
        # tools present). STACK_AGENT_RESUME=0 forces a fresh run that re-reads the thread instead.
        if follow_up and s.get("conv") and os.environ.get("STACK_AGENT_RESUME") != "0":
            cmd += ["--conversation", s["conv"]]
        cmd += ["--output-format", "json"]
        cwd = next((str(Path(os.path.expanduser(f)).parent) for f in (s.get("files") or [])
                    if Path(os.path.expanduser(f)).parent.is_dir() and os.path.isabs(os.path.expanduser(f))), str(Path.home()))
        AGENT_LOG.parent.mkdir(parents=True, exist_ok=True)
        with open(AGENT_LOG, "a") as log:
            log.write(f"\n== {_now()} start {s['id']} {s['title']} (--mode {cmd[4]})\n")
        # A detached watcher runs agy, then posts its last words to the stack if it ended without a reply.
        # The run token marks the task busy until that watcher finishes, so runs never overlap.
        token = secrets.token_hex(3)
        self.set_field(s["id"], "run", token)
        n = len(self.get(s["id"]).get("thread") or [])
        subprocess.Popen([sys.executable, str(Path(__file__).resolve()), "_run", s["id"], cwd, json.dumps(cmd), token, str(n)],
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL,
                         start_new_session=True, env={**os.environ, "STACK_AS": s["to"],
                                                       # Stack runs as an app: put the Python it runs on (3.11+) first,
                                                       # so tools started as "python3" don't get macOS's old 3.9
                                                       "PATH": os.pathsep.join([str(Path(sys.executable).parent), "/opt/homebrew/bin",
                                                                                "/usr/local/bin", os.environ.get("PATH", "/usr/bin:/bin")])})
        return True

    def proposed(self) -> list[dict]:
        """Agent hand-offs waiting for the user's Accept / Not now."""
        return [s for s in self.all() if s.get("status") == "proposed" and self._mine(s.get("from", ""))]

    def inbox(self, include_done: bool = False) -> list[dict]:
        me = self.me.lower()
        xs = [s for s in self.all() if s.get("to", "").lower() == me and s.get("status") != "proposed" and (include_done or s.get("status") not in ("done", "declined"))]
        order = {"new": 0, "question": 1, "doing": 2, "seen": 3}
        return sorted(xs, key=lambda s: (order.get(s.get("status"), 9), s.get("due") or "9", s.get("created", "")))

    def outbox(self, include_done: bool = False) -> list[dict]:
        me = self.me.lower()
        xs = [s for s in self.all() if self._mine(s.get("from", "")) and (include_done or s.get("status") not in ("done", "declined"))]
        return sorted(xs, key=lambda s: s.get("created", ""), reverse=True)

    def needs_attention(self) -> list[dict]:
        """New stacks for me + questions on stacks I sent."""
        me = self.me.lower()
        out = [s for s in self.inbox() if s.get("status") == "new"] + self.proposed()
        for s in self.outbox():
            last = (s.get("thread") or [""])[-1]
            if s.get("status") == "question" and " · " in last and not last.split(" · ", 1)[1].lower().startswith(me):
                out.append(s)
        return out


def messages(s: dict) -> list[dict]:
    """A stack's thread as messages: {time, date, who, status, text}."""
    out = []
    for line in s.get("thread") or []:
        m = re.match(r"^(\S+ \S+) · ([^:]+): (?:\[(\w+)\] ?)?(.*)$", line, re.S)
        if m:
            out.append({"time": m.group(1)[11:], "date": m.group(1)[:10], "who": m.group(2),
                        "status": m.group(3) or "", "text": m.group(4)})
    return out


def digest(team: Team) -> str:
    """Short text for a Claude session-start hook. Empty when nothing needs attention."""
    items = team.needs_attention()
    if not items:
        return ""
    lines = [f"Stack: {len(items)} item(s) need {team.me}'s attention (see STACK.md for how to handle stacks):"]
    for s in items[:6]:
        if s.get("status") == "proposed":
            lines.append(f"- Waiting for your OK: {s.get('from')} → {s.get('to')}: “{s.get('title')}” (mode {s.get('mode')}, id {s['id']})")
        elif s.get("to", "").lower() == team.me.lower():
            lines.append(f"- New {s.get('kind', 'task')} from {s.get('from')}: “{s.get('title')}” (id {s['id']}, file {s['path']})")
        else:
            lines.append(f"- {s.get('to')} has a question on “{s.get('title')}” (id {s['id']})")
    lines.append("Explain these simply, suggest a first step, and ask how to proceed before doing any work.")
    return "\n".join(lines)


if __name__ == "__main__":  # used by the island / Stack page: stack_team.py accept|decline <id>
    import sys
    a = sys.argv[1:]
    t = Team()
    if len(a) >= 2 and a[0] in ("accept", "decline", "continue"):
        try:
            x = (t.accept(a[1]) if a[0] == "accept" else t.decline(a[1]) if a[0] == "decline"
                 else t.continue_task(a[1], " ".join(a[2:])))
        except ValueError as e:
            sys.exit(f"Stack: {e}. Run 'stack_team.py proposed' to see waiting ids.")
        print(json.dumps({k: v for k, v in x.items() if k != "body"}))
    elif a[:1] == ["_run"] and len(a) == 6:
        sid, cwd, cmd, token, n0 = a[1], a[2], json.loads(a[3]), a[4], int(a[5])
        t0 = time.time()
        r = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, stdin=subprocess.DEVNULL)
        try:
            res = json.loads((r.stdout or "").strip().splitlines()[-1])
        except (ValueError, IndexError):
            res = {}
        if res:   # Antigravity's JSON result: never show it raw, say what happened in plain words
            out = (res.get("response") or "").strip()
            denied = sorted({d.get("display_name") or d.get("action") or "a tool" for d in res.get("denied_actions") or []})
            if denied:
                out += ("\n\n" if out else "") + (f"It tried to use {', '.join(denied)}, which hand-off runs don't allow "
                        "(only Stack's tools run unattended). Use Open chat to let it, or reply with another way to do it.")
            if not out:
                out = "Antigravity finished without writing a reply."
        else:
            out = (r.stdout or "").strip()
        with open(AGENT_LOG.with_suffix(".jsonl"), "a") as jl:  # one record per run, for e2e checks
            jl.write(json.dumps({"id": sid, "at": _now(), "secs": round(time.time() - t0, 1), "exit": r.returncode,
                                 "resumed": "--conversation" in cmd, "conv": res.get("conversation_id"),
                                 "turns": res.get("num_turns"), "status": res.get("status"),
                                 "denied": [d.get("display_name") or d.get("action") for d in res.get("denied_actions") or []]}) + "\n")
        if res.get("conversation_id"):
            t.set_field(sid, "conv", res["conversation_id"])
        with open(AGENT_LOG, "a") as log:
            log.write(out + ("\n" + r.stderr.strip()[-2000:] if r.returncode else "") + f"\n== exit {r.returncode}\n")
        try:
            x = t.get(sid)
        except ValueError:      # the stack was deleted while the agent ran
            sys.exit(0)
        replied = any(" · " in l and l.split(" · ", 1)[1].startswith(f"{x['to']}: [") and
                      re.search(r"\[(done|question|declined)\]", l) for l in (x.get("thread") or [])[n0:])
        if not replied and x.get("run") == token and x.get("status") not in ("declined",):
            last = out[-4000:] or f"run ended (exit {r.returncode}) without a reply; see agent-runs.log"
            t.reply(sid, last, status="question")
        if t.get(sid).get("run") == token:
            t.set_field(sid, "run", "")
    elif a[:1] == ["proposed"]:
        print(json.dumps([{k: v for k, v in x.items() if k != "body"} for x in t.proposed()]))
    else:
        print('usage: stack_team.py proposed | accept ID | decline ID | continue ID "what to do next"')
