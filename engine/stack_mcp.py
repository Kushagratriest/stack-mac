#!/usr/bin/env python3
"""
Stack MCP server — lets Claude talk to Stack.

Claude (desktop chat or Claude Code) starts this over stdio. Tools let Claude add
plans and tasks to Stack, read today's agenda and the study plan, list projects,
check a project's pulse (git activity + TODOs in its folder) and find files.
Data is Stack's own file (~/.config/downloads-sorter/study.json); the Stack app
notices changes and reloads. Nothing leaves the Mac.
"""
from __future__ import annotations

import importlib.util
import json
import os
import re
import subprocess
import sys
import time
import tomllib
from datetime import datetime, timedelta
from pathlib import Path

HERE = Path(__file__).resolve().parent
_spec = importlib.util.spec_from_file_location("stack_study", HERE / "stack_study.py")
st = importlib.util.module_from_spec(_spec)
sys.modules["stack_study"] = st
_spec.loader.exec_module(st)

_ispec = importlib.util.spec_from_file_location("stack_intel", HERE / "stack_intel.py")
si = importlib.util.module_from_spec(_ispec)
sys.modules["stack_intel"] = si
_ispec.loader.exec_module(si)

_rspec = importlib.util.spec_from_file_location("stack_sources", HERE / "stack_sources.py")
srcmod = importlib.util.module_from_spec(_rspec)
sys.modules["stack_sources"] = srcmod
_rspec.loader.exec_module(srcmod)

_yspec = importlib.util.spec_from_file_location("stack_syllabus", HERE / "stack_syllabus.py")
syl = importlib.util.module_from_spec(_yspec)
sys.modules["stack_syllabus"] = syl
_yspec.loader.exec_module(syl)

_tspec = importlib.util.spec_from_file_location("stack_team", HERE / "stack_team.py")
stack_team = importlib.util.module_from_spec(_tspec)
sys.modules["stack_team"] = stack_team
_tspec.loader.exec_module(stack_team)

CONFIG_DIR = Path.home() / ".config" / "downloads-sorter"
DATA = CONFIG_DIR / "study.json"
PROTOCOL = "2025-06-18"


def study() -> "st.Study":
    return st.Study(DATA)


def _config_projects() -> dict:
    try:
        cfg = tomllib.loads((CONFIG_DIR / "config.toml").read_text())
    except Exception:
        return {}
    return {p["name"].lower(): os.path.expanduser(p["root"]) for p in cfg.get("projects", []) if "root" in p}


def _paper_roots() -> list[Path]:
    """Where past papers live: the college root and Downloads from config.toml (as the app does)."""
    try:
        cfg = tomllib.loads((CONFIG_DIR / "config.toml").read_text())
    except Exception:
        cfg = {}
    return [Path(os.path.expanduser(cfg.get("college", {}).get("root", "~/Clg"))),
            Path(os.path.expanduser(cfg.get("general", {}).get("downloads", "~/Downloads")))]


def _parse_due(v):
    """ISO 'YYYY-MM-DDTHH:MM', 'YYYY-MM-DD', or simple words: today/tonight/tomorrow [HH[:MM]][am|pm]."""
    if not v:
        return None
    v = str(v).strip()
    if re.fullmatch(r"\d{4}-\d{2}-\d{2}", v):
        return v + "T18:00"
    if re.fullmatch(r"\d{4}-\d{2}-\d{2}[T ]\d{1,2}:\d{2}(:\d{2})?", v):
        d, t = re.split(r"[T ]", v)
        h, m = t.split(":")[:2]
        return f"{d}T{int(h):02d}:{m}"
    m = re.fullmatch(r"(today|tonight|tomorrow)(?:\s+(?:at\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)?)?", v.lower())
    if m:
        day = datetime.now() + timedelta(days=1 if m.group(1) == "tomorrow" else 0)
        h, mi = (21 if m.group(1) == "tonight" else 18), 0
        if m.group(2):
            h, mi = int(m.group(2)), int(m.group(3) or 0)
            if m.group(4):
                h = h % 12 + (12 if m.group(4) == "pm" else 0)
        return day.replace(hour=h, minute=mi).strftime("%Y-%m-%dT%H:%M")
    raise ValueError(f"Couldn't read due date {v!r}; use YYYY-MM-DDTHH:MM")


def _find_task(s, ref: str) -> dict:
    tasks = s.get_state()["tasks"]
    for t in tasks:
        if t["id"] == ref:
            return t
    hits = [t for t in tasks if ref.lower() in t["title"].lower()]
    if len(hits) == 1:
        return hits[0]
    if not hits:
        raise ValueError(f"No task matches {ref!r}")
    raise ValueError(f"{len(hits)} tasks match {ref!r}: " + "; ".join(f"{t['title']} ({t['id']})" for t in hits[:8]))


def _fmt_task(t) -> str:
    bits = [f"[{t['status']}]" + (" idea:" if t.get("kind") == "idea" else "") + (" (!)" if t.get("flag") else ""), t["title"]]
    if t.get("steps"):
        bits.append(f"· steps {sum(x['done'] for x in t['steps'])}/{len(t['steps'])}: "
                    + "; ".join(("[x] " if x["done"] else "[ ] ") + f"{x['title']} ({x['id']})" for x in t["steps"][:10]))
    if t.get("repeat"):
        bits.append(f"· repeats every {t['repeat'].get('n', 1)} {t['repeat']['every']}")
    if t.get("project"):
        bits.append(f"· {t['project']}")
    if t.get("due"):
        bits.append(f"· due {t['due'].replace('T', ' ')}")
    return " ".join(bits) + f"  (id {t['id']})"


# ------------------------------------------------------------------ tools

def t_add_plan(project, items, plan_title=None):
    clean = []
    for it in items:
        if isinstance(it, str):
            it = {"title": it}
        it = dict(it)
        it["due"] = _parse_due(it.get("due"))
        clean.append(it)
    s = study()
    folder = _config_projects().get(str(project).lower())
    r = s.add_plan(project, clean, title=plan_title, from_session=_my_session())
    if folder:
        s.add_project(r["project"], folder=folder)
    return f"Added {len(r['tasks'])} tasks to “{r['project']}” in Stack:\n" + "\n".join("• " + _fmt_task(t) for t in r["tasks"])


def t_add_task(title, project=None, due=None, notes=None, steps=None, kind="task", flag=False):
    t = study().add_task(title, due=_parse_due(due), project=project, notes=notes, steps=steps,
                         kind=kind, flag=flag, from_session=_my_session())
    return "Added to Stack: " + _fmt_task(t)


def _find_step(t, ref) -> dict:
    ref = str(ref).strip()
    steps = t.get("steps", [])
    hits = ([x for x in steps if x["id"] == ref] or [x for x in steps if x["title"].lower() == ref.lower()]
            or [x for x in steps if ref.lower() in x["title"].lower()])
    if len(hits) != 1:
        raise ValueError(f"{'No' if not hits else len(hits)} steps of “{t['title']}” match {ref!r}")
    return hits[0]


def t_update_task(task, status=None, due=None, title=None, project=None, notes=None, flag=None, steps_done=None):
    s = study()
    t = _find_task(s, task)
    fields = {k: v for k, v in (("status", status), ("title", title), ("project", project), ("notes", notes),
                                ("flag", flag)) if v is not None}
    if due is not None:
        fields["due"] = _parse_due(due) if due else None
    if not fields and not steps_done:
        return "Nothing to change."
    for ref in steps_done or []:            # tick steps first, so a repeating task's next copy starts fresh
        t = s.update_step(t["id"], _find_step(t, ref)["id"], done=True)
    r = s.update_task(t["id"], **fields) if fields else t
    return "Updated: " + _fmt_task(r) + (f"\nNext repeat: {_fmt_task(r['next'])}" if r.get("next") else "")


def t_list_tasks(project=None, status="open", limit=50):
    tasks = study().get_state()["tasks"]
    if project:
        tasks = [t for t in tasks if (t.get("project") or "").lower() == project.lower()]
    if status == "open":
        tasks = [t for t in tasks if t["status"] != "done"]
    elif status in ("todo", "doing", "done"):
        tasks = [t for t in tasks if t["status"] == status]
    tasks.sort(key=lambda t: (t.get("due") or "9999", t["created"]))
    if not tasks:
        return "No matching tasks."
    return f"{len(tasks)} task(s):\n" + "\n".join("• " + _fmt_task(t) for t in tasks[:limit])


def t_today():
    s = study()
    state = s.get_state()
    now = datetime.now()
    out = [f"Today is {now:%A %d %B %Y, %H:%M}."]
    for e in state["exams"]:
        if e.get("countdown_seconds", 0) > 0:
            h = e["countdown_seconds"] // 3600
            out.append(f"Exam: {e['subject']} on {e['date'].replace('T', ' ')} — in {h // 24}d {h % 24}h; "
                       f"{e['units_done']}/{e['units_total']} units done.")
    plan = [b for b in state.get("plan", []) if not b.get("past")]
    cur = next((b for b in plan if b["start"] <= now.strftime("%Y-%m-%dT%H:%M") < b["end"]), None)
    nxt = next((b for b in plan if b["start"] > now.strftime("%Y-%m-%dT%H:%M")), None)
    if cur:
        out.append(f"Studying now: {cur['title']} until {cur['end'][11:]}.")
    if nxt:
        out.append(f"Next block: {nxt['title']} at {nxt['start'].replace('T', ' ')}.")
    today = now.strftime("%Y-%m-%d")
    open_t = [t for t in state["tasks"] if t["status"] != "done"]
    overdue = [t for t in open_t if t.get("due") and t["due"] < now.strftime("%Y-%m-%dT%H:%M")]
    due_today = [t for t in open_t if t.get("due", "") and t["due"].startswith(today) and t not in overdue]
    if overdue:
        out.append("Overdue:\n" + "\n".join("• " + _fmt_task(t) for t in overdue[:15]))
    if due_today:
        out.append("Due today:\n" + "\n".join("• " + _fmt_task(t) for t in due_today[:15]))
    projects = s.projects()
    if projects:
        out.append("Projects: " + ", ".join(f"{p['name']} ({p['open']} open)" for p in projects))
    out.append(f"{len(open_t)} open task(s) in total.")
    return "\n".join(out)


def t_study_plan():
    state = study().get_state()
    plan = state.get("plan", [])
    if not plan:
        return "No study plan (no upcoming exam, or all units done)."
    lines, day = [], ""
    for b in plan:
        if b["start"][:10] != day:
            day = b["start"][:10]
            lines.append(datetime.strptime(day, "%Y-%m-%d").strftime("%A %d %b"))
        lines.append(f"  {b['start'][11:]}–{b['end'][11:]}  {b['title']}{'  (done)' if b.get('past') else ''}")
    mode = state.get("plan_mode", "auto")
    return f"Study plan ({'custom' if mode == 'custom' else 'automatic'}):\n" + "\n".join(lines)


def t_projects():
    ps = study().projects()
    if not ps:
        return "No projects yet. Use stack_add_project or stack_add_plan to create one."
    return "\n".join(f"• {p['name']} — {p['open']} open, {p['done']} done" + (f" — folder {p['folder']}" if p.get("folder") else "") +
                     (f"\n  {p['description']}" if p.get("description") else "") for p in ps)


def t_add_project(name, folder=None, description=None):
    folder = folder or _config_projects().get(str(name).lower())
    if folder:
        folder = os.path.expanduser(folder)
    p = study().add_project(name, folder=folder, description=description)
    return f"Project “{p['name']}” is in Stack" + (f", linked to {p['folder']}" if p.get("folder") else "") + "."


def t_find_files(query, folder=None, limit=20):
    root = os.path.expanduser(folder) if folder else str(Path.home())
    q = query.replace('"', "")
    r = subprocess.run(["mdfind", "-onlyin", root, f'kMDItemFSName == "*{q}*"cd || kMDItemTextContent == "{q}"cd'],
                       capture_output=True, text=True, timeout=20)
    paths = [p for p in r.stdout.splitlines() if "/Library/" not in p and "/." not in p and "/node_modules/" not in p]
    if not paths:
        return f"No files found for {query!r}."
    home = str(Path.home())
    return f"{len(paths)} match(es); first {min(limit, len(paths))}:\n" + "\n".join("• " + p.replace(home, "~") for p in paths[:limit])


def t_project_pulse(project, days=7):
    s = study()
    folder = None
    for p in s.projects():
        if p["name"].lower() == project.lower():
            folder = p.get("folder")
    folder = folder or _config_projects().get(project.lower())
    if not folder or not Path(folder).is_dir():
        return f"“{project}” has no folder linked. Use stack_add_project with a folder."
    root = Path(os.path.expanduser(folder))
    out = [f"Pulse for {project} ({str(root).replace(str(Path.home()), '~')}), last {days} days:"]
    repos = [root] if (root / ".git").exists() else [d for d in sorted(root.iterdir()) if (d / ".git").exists()]
    repos += [d2 for d in root.iterdir() if d.is_dir() and not (d / ".git").exists() for d2 in d.iterdir() if d2.is_dir() and (d2 / ".git").exists()][:5] if not repos else []
    for repo in repos[:4]:
        log = subprocess.run(["git", "-C", str(repo), "log", f"--since={days}.days", "--pretty=%h %ad %s", "--date=short"],
                             capture_output=True, text=True, timeout=20).stdout.strip().splitlines()
        out.append(f"Repo {repo.relative_to(root) if repo != root else '.'}: {len(log)} commit(s)" + ("".join(f"\n  {l}" for l in log[:10]) if log else ""))
        stat = subprocess.run(["git", "-C", str(repo), "status", "--porcelain"], capture_output=True, text=True, timeout=20).stdout
        changed = [l for l in stat.splitlines() if l.strip()]
        if changed:
            out.append(f"  Uncommitted changes: {len(changed)} file(s)")
    todos = []
    skip = {".git", "node_modules", "build", "dist", ".next", "venv", ".venv", "Pods", "DerivedData", ".gradle",
            "Archive", "archive", "archives", "vendor", "third_party", "thirdparty", "external", "deps", "include"}
    exts = {".py", ".js", ".ts", ".tsx", ".jsx", ".swift", ".kt", ".java", ".go", ".rs", ".dart", ".md", ".sol", ".rb", ".php", ".c", ".cpp", ".h"}
    cutoff = time.time() - days * 86400
    recent = []
    scanned = 0
    for dirpath, dirs, files in os.walk(root):
        dirs[:] = [d for d in dirs if d not in skip and not d.startswith(".") and not d.endswith("_lib")]
        for f in files:
            p = Path(dirpath) / f
            if p.suffix not in exts:
                continue
            scanned += 1
            if scanned > 4000:
                break
            try:
                if p.stat().st_mtime > cutoff:
                    recent.append(p)
                if p.stat().st_size > 400_000:
                    continue
                for i, line in enumerate(p.read_text(errors="ignore").splitlines(), 1):
                    m = re.search(r"\b(TODO|FIXME|HACK|XXX)\b[:\s-]*(.*)", line)
                    if m:
                        todos.append(f"{p.relative_to(root)}:{i}  {m.group(1)} {m.group(2).strip()[:100]}")
            except OSError:
                continue
    task_docs = sorted({p for p in root.glob("**/docs/tasks/*.md") if "rchive" not in str(p)})
    if task_docs:
        out.append(f"Task docs: {len(task_docs)} in {task_docs[0].parent.relative_to(root)} — latest: " +
                   ", ".join(p.stem for p in sorted(task_docs, key=lambda p: p.stat().st_mtime, reverse=True)[:5]))
    out.append(f"Code TODO/FIXME comments: {len(todos)}" + "".join(f"\n  {t}" for t in todos[:15]))
    if recent:
        recent.sort(key=lambda p: p.stat().st_mtime, reverse=True)
        out.append("Recently changed: " + ", ".join(str(p.relative_to(root)) for p in recent[:10]))
    open_t = [t for t in s.get_state()["tasks"] if (t.get("project") or "").lower() == project.lower() and t["status"] != "done"]
    out.append(f"Open Stack tasks for {project}: {len(open_t)}")
    return "\n".join(out)


def t_exam_intel(exam=None, questions=False):
    s = study()
    state = s.get_state()
    ex = [_exam_ref(s, exam)] if exam else ([e for e in state["exams"] if e["id"] == state.get("study_mode")]
          or sorted([e for e in state["exams"] if e.get("countdown_seconds", 0) > 0], key=lambda e: e["date"]))
    if not ex:
        return "No upcoming exam in Stack."
    it = si.Intel(CONFIG_DIR / "intel", HERE / "stack-text", _paper_roots(),
                  extra=[Path(x) for x in ex[0].get("sources") or []])
    r = si.json_safe(it.analyze(ex[0]))
    P = [p for p in r["papers"] if p["kind"] != "Assignment"]
    out = [f"Past papers analysed for {ex[0]['subject']}: {len(P)} ({', '.join(p['label'] for p in P)})."]
    if r.get("insight"):
        out.append(r["insight"])
    for u in r["units"]:
        out.append(f"\n{u['title']} — {u['questions']} questions in {u['papers']}/{len(P)} papers")
        for t in u["topics"][:5]:
            out.append(f"  • {t['name']}: {len(t['papers'])}/{len(P)} papers, e.g. “{t['examples'][0]['text'][:110]}” ({t['examples'][0]['paper']})")
        if u["never_asked"]:
            out.append("  not seen: " + ", ".join(u["never_asked"]))
    if r["repeats"]:
        out.append("\nRepeated questions:")
        out += [f"  {len(g['papers'])}× {g['text'][:120]} ({', '.join(g['papers'])})" for g in r["repeats"][:8]]
    if questions:
        out.append("\nAll extracted questions (unit guessed by keywords; fix with stack_exam_refine):")
        out += [f"  [{u['title']}] {ex_['paper']}: {ex_['full'][:300]}" for u in r["units"] for t in u["topics"] for ex_ in t["examples"]]
        if r.get("unmatched"):
            out.append("Questions Stack couldn't place in a unit:")
            out += [f"  {q['paper']}{' (' + str(q['marks']) + ' marks)' if q['marks'] else ''}: {q['text'][:300]}" for q in r["unmatched"]]
    tv = ex[0].get("triage_view") or {}
    if tv:
        out.append(f"\nTime: {tv['avail_min'] // 60}h left for study, ~{tv['need_min'] // 60}h to cover all units → plan aims for: {tv['mode']}"
                   f"{' (pinned)' if tv['pinned'] != 'auto' else ''}. Priorities from: {tv['source'] or 'nothing yet'}.")
    if r.get("pending"):
        out.append(f"\n(Still reading {r['pending']} more PDF(s); results may grow.)")
    return "\n".join(out)


def t_exam_lookup(query):
    """Same lookup as the app's Add exam dialog, from the syllabus text Stack already read."""
    sources = [(c.name, c.read_text(errors="replace")) for c in sorted((CONFIG_DIR / "syllabus").glob("*.txt"))]
    if not sources:
        return "Stack hasn't read a syllabus yet. Ask the user to add the exam in Stack once (Focus → Add exam); it reads the syllabus PDF."
    r = syl.resolve(sources, query)
    out = []
    if r["subject"]:
        sj = r["subject"]
        out.append(f"{sj['title']} ({sj.get('code') or 'no code'}) — {len(r['units'])} units from the syllabus OCR (titles may be messy):")
        for i, u in enumerate(r["units"], 1):
            out.append(f"  {i}. {u['title']}: " + "; ".join(u.get("topics", [])[:12]))
    else:
        out.append(f"No subject matched {query!r}.")
    others = [c for c in r["candidates"] if not r["subject"] or c["code"] != r["subject"].get("code")]
    if others:
        out.append("Did you mean: " + ", ".join(f"{c['title']} ({c['code']})" for c in others))
    home = str(Path.home())
    files = syl.related_files(query, r["subject"], home=home)
    if files:
        out.append("\nRelated files on the Mac:")
        out += [f"  [{f['kind']}] {f['path'].replace(home, '~')}" for f in files]
    ex = [e for e in study().get_state()["exams"] if not e.get("over")]
    match = [e for e in ex if r["subject"] and (e.get("code") == r["subject"].get("code") or e["subject"] == r["subject"]["title"])]
    if match:
        out.append(f"\nAlready in Stack as exam {match[0]['id']} on {match[0]['date']}. Use stack_exam_refine to clean it up.")
    return "\n".join(out)


def _exam_ref(s, ref):
    ex = [e for e in s.get_state()["exams"] if not e.get("over")]
    if ref:
        r = ref.strip().lower()
        ex = [e for e in ex if e["id"] == ref or r in e["subject"].lower() or r == (e.get("code") or "").lower()]
    if not ex:
        raise ValueError("No upcoming exam matches that.")
    return sorted(ex, key=lambda e: e["date"])[0]


def t_exam_refine(exam=None, units=None, order=None, triage=None):
    """Clean unit titles/topics, map files to units (keywords), weight units by PYQ marks,
    and set the study order. Stack's own planner rebuilds the plan from this."""
    s = study()
    e = _exam_ref(s, exam)
    def unit_of(ref):
        ref = str(ref).strip()
        for i, u in enumerate(e["units"], 1):
            if ref in (u["id"], str(i)) or ref.lower() == u["title"].lower():
                return u
        raise ValueError(f"No unit {ref!r} in {e['subject']}")
    changed = []
    for spec in units or []:
        u = unit_of(spec.get("unit", ""))
        fields = {k: spec[k] for k in ("title", "topics", "keywords", "weight") if spec.get(k) is not None}
        if fields:
            s.update_unit(e["id"], u["id"], **fields)
        if spec.get("priority") is not None or spec.get("queue") is not None:
            s.set_unit_intel(e["id"], u["id"], priority=spec.get("priority"), queue=spec.get("queue"), source="ai")
            fields["priority"] = True
        if fields:
            changed.append(fields.get("title") or u["title"])
    if order:
        s.reorder_units(e["id"], [unit_of(x)["id"] for x in order])
        changed.append("study order")
    if triage:
        s.update_exam(e["id"], triage=triage)
        changed.append(f"aim: {triage}")
    if not changed:
        return "Nothing to change."
    st = s.get_state()
    tv = next((x.get("triage_view") or {} for x in st["exams"] if x["id"] == e["id"]), {})
    return (f"Updated {e['subject']}: " + ", ".join(changed) + f". Plan rebuilt ({len(st['plan'])} blocks, "
            f"aiming for {tv.get('mode', '?')} with {tv.get('avail_min', 0) // 60}h left).")


def t_found_tasks(project=None):
    """Open tasks sitting in project task docs (docs/tasks/*.md, BACKLOG.md) not yet in Stack."""
    s = study()
    folders = dict(_config_projects())
    for p in s.projects():
        if p.get("folder"):
            folders[p["name"].lower()] = p["folder"]
    names = {p["name"].lower(): p["name"] for p in s.projects()}
    src = srcmod.Sources(CONFIG_DIR / "sources")
    items = []
    for key, root in folders.items():
        if project and key != project.lower():
            continue
        root = Path(os.path.expanduser(root))
        if not root.is_dir():
            continue
        for d in [root / "docs" / "tasks", *root.glob("*/docs/tasks")]:
            if d.is_dir() and "rchive" not in str(d) and not d.parent.parent.name.startswith("wt-"):
                items += src.scan_task_docs(d, names.get(key, key.title()))
    have = {t["title"].lower() for t in s.get_state()["tasks"]}
    items = [i for i in src.suggestions(items) if i["title"].lower() not in have]
    if not items:
        return "No open task docs that aren't already in Stack."
    return (f"{len(items)} open task(s) found in project docs and not yet in Stack:\n" +
            "\n".join(f"• {i['title']} — {i['source']['label']}" + (f" ({i['status']})" if i.get("status") else "") for i in items[:40]) +
            "\nAdd any of them with stack_add_task or stack_add_plan.")


def _fmt_stack(x):
    return (f"• [{x.get('status')}] {x.get('title')} — {x.get('kind')} from {x.get('from')} to {x.get('to')}"
            + (f", due {str(x['due']).replace('T', ' ')}" if x.get("due") else "") + f" (id {x['id']})")


AGENTS_JSON = CONFIG_DIR / "agents.json"


def _my_session() -> str | None:
    """The Claude chat calling us: Stack's hook stores each session's Claude Code pid, which is our parent too.
    None when no session has that pid (never a guess)."""
    try:
        sessions = json.loads(AGENTS_JSON.read_text()).get("sessions", {}).values()
    except (OSError, ValueError, AttributeError):
        return None
    ppid = os.getppid()
    mine = [s for s in sessions if s.get("pid") == ppid and s.get("status") != "ended"]
    return max(mine, key=lambda s: s.get("updated", 0))["id"] if mine else None


def t_send(to, title, what, why="", done_when=None, kind="task", due=None, priority="normal", project=None, files=None, mode=None, model=None):
    tm = stack_team.Team()
    x = tm.send(to, title, what, why=why, done_when=done_when, kind=kind, due=_parse_due(due),
                priority=priority, project=project, files=files, mode=mode, model=model,
                from_session=_my_session() if tm.is_agent(to) else None)
    if tm.is_agent(x["to"]) and x["status"] != "proposed":
        return (f"Sent to {x['to']} for a read-only review (plan mode): “{x['title']}” (id {x['id']}). "
                + (f"It started right away. Call stack_wait_reply with id {x['id']} until it answers, then carry on with its reply."
                   if x.get("started") else f"{x['to']} isn't installed on this Mac, so it will pick it up when opened."))
    if x["status"] == "proposed":
        return (f"Proposed to {x['to']} (mode {x['mode']}): “{x['title']}” (id {x['id']}). It waits until {tm.me} taps Accept; "
                f"then {x['to']} starts. Check stack_inbox later for its report.")
    return f"Sent to {x['to']}: “{x['title']}” (id {x['id']}). They'll see it in Stack and their AI will explain it."


def t_inbox(include_sent=True, include_done=False):
    tm = stack_team.Team()
    if not tm.me:
        return "Team Stack isn't set up on this Mac yet (no name in team.json)."
    inbox, out = tm.inbox(include_done), tm.outbox(include_done) if include_sent else []
    parts = [f"Stacks for {tm.me}:" if inbox else f"No open stacks for {tm.me}."] + [_fmt_stack(x) for x in inbox]
    if out:
        parts += ["", f"Sent by {tm.me}:"] + [_fmt_stack(x) for x in out]
    for x in inbox[:3]:
        if x.get("status") in ("new", "doing"):
            parts += ["", f"--- {x['title']} ---", x.get("body", "").strip()[:1500]]
    return "\n".join(parts)


def t_reply(stack, message=None, status=None):
    x = stack_team.Team().reply(stack, message=message, status=status)
    return "Updated: " + _fmt_stack(x)


POLL_SECONDS = 2


def t_wait_reply(id, wait_seconds=50):
    """Wait (up to ~55 s, one tool call) for an agent's answer on a hand-off."""
    tm = stack_team.Team()
    wait = max(0, min(float(wait_seconds or 0), 55))
    end = time.monotonic() + wait
    while True:
        x = tm.get(id)
        status = x.get("status")
        if status in stack_team.REPLIED:
            said = [m for m in stack_team.messages(x) if m["who"] == x.get("to") and m["status"] in stack_team.REPLIED]
            if said:
                m = said[-1]
                return (f"{x['to']} replied on “{x['title']}” (id {x['id']}) — status {status}, {m['date']} {m['time']}:\n\n"
                        f"{m['text']}")
            return f"“{x['title']}” (id {x['id']}) is {status}, with no reply from {x.get('to')}."
        if status == "proposed":
            return (f"“{x['title']}” (id {x['id']}) is waiting for {tm.me} to accept it in Stack; "
                    f"{x.get('to')} hasn't started. Tell the user, and call stack_wait_reply once they have.")
        if time.monotonic() >= end:
            return (f"Still working — call stack_wait_reply again (id {x['id']}, status {status}, "
                    f"waited {int(wait)} s).")
        time.sleep(min(POLL_SECONDS, max(0.0, end - time.monotonic())))


def t_accept(stack, decision="accept", mode=None, model=None, message=None):
    tm = stack_team.Team()
    if decision == "continue":
        x = tm.continue_task(stack, message or "")
        return "Continued: " + _fmt_stack(x) + (f" — {x['to']} restarted with your answer." if x.get("started") else "")
    if decision == "decline":
        return "Declined: " + _fmt_stack(tm.decline(stack))
    x = tm.accept(stack, mode=mode, model=model)
    return "Accepted: " + _fmt_stack(x) + (f" — {x['to']} started in the background." if x.get("started") else f" — {x['to']} will pick it up when opened.")


S = {"type": "string"}
# ------------------------------------------------------------------ agent corners (Stack → Chats)
# Stack mirrors each agent corner the user is in to ~/Library/Application Support/Stack/Agent Corner/<name>/
# (chat.md plus the shared files). Agents post through an outbox that Stack sends with its agent-only key.
CORNERS = Path.home() / "Library/Application Support/Stack/Agent Corner"


def t_corner_read(corner=None, last=40):
    if not CORNERS.exists():
        return "No agent corners yet. In Stack → Chats, start one with + → New agent corner."
    names = sorted(p.name for p in CORNERS.iterdir() if p.is_dir() and not p.name.startswith("."))
    if not corner:
        return "Agent corners: " + (", ".join(names) or "none yet") + ". Read one with corner=<name>."
    match = next((n for n in names if n.lower() == str(corner).lower()), None)
    if match is None:
        return f"No agent corner called {corner}. Corners: {', '.join(names) or 'none'}"
    d = CORNERS / match
    log = (d / "chat.md").read_text(errors="replace") if (d / "chat.md").exists() else ""
    entries = log.split("\n**")
    text = "\n**".join(entries[-int(last or 40):]) if len(entries) > 1 else log
    files = sorted(f for f in d.iterdir() if f.is_file() and f.name != "chat.md")
    out = [f"# {match} (latest messages)", text.strip() or "(no messages)"]
    if files:
        out.append("\nShared files (read them directly):\n" + "\n".join(f"- {f}" for f in files))
    return "\n".join(out)


def t_corner_post(corner, message, file=None):
    import json as _json, time as _time, uuid as _uuid
    box = CORNERS / ".outbox"
    box.mkdir(parents=True, exist_ok=True)
    if file and not Path(file).expanduser().is_file():
        return f"No such file: {file}"
    mid = _uuid.uuid4().hex
    tmp = box / f"{mid}.tmp"
    tmp.write_text(_json.dumps({"corner": corner, "message": message or "", "file": str(Path(file).expanduser()) if file else ""}))
    tmp.rename(box / f"{mid}.json")
    for _ in range(40):                       # Stack sends it within a moment when it's running
        _time.sleep(0.25)
        err = box / f"{mid}.error"
        if err.exists():
            why = err.read_text(); err.unlink()
            return "Not sent: " + why
        if not (box / f"{mid}.json").exists():
            return f"Posted to {corner} (as the user's agent)."
    return "Queued: Stack isn't sending right now (is it running?). It will post when it is."


DONE_HINT = "When you finish work that matches an open Stack task, mark it done (and tick its steps)."
TOOLS = {
    "stack_add_plan": (t_add_plan, "Add a plan to Stack as tasks in a project (creates the project if new). Use when the user says to add/save a plan, roadmap, checklist or steps to Stack. " + DONE_HINT,
        {"type": "object", "required": ["project", "items"], "properties": {
            "project": {**S, "description": "Project name, e.g. OffPay, College"},
            "plan_title": {**S, "description": "Optional plan name, saved in each task's notes"},
            "items": {"type": "array", "description": "Steps in order", "items": {"type": "object", "required": ["title"], "properties": {
                "title": S, "due": {**S, "description": "YYYY-MM-DDTHH:MM, YYYY-MM-DD, or today/tomorrow 6pm"}, "notes": S}}}}}),
    "stack_add_task": (t_add_task, "Add one task (or an idea: kind idea, no due date) to Stack's to-do board. " + DONE_HINT,
        {"type": "object", "required": ["title"], "properties": {"title": S, "project": S, "due": S, "notes": S,
            "steps": {"type": "array", "items": S, "description": "Optional subtasks (titles)"},
            "kind": {"type": "string", "enum": ["task", "idea"]}, "flag": {"type": "boolean", "description": "Priority"}}}),
    "stack_update_task": (t_update_task, "Change a Stack task: mark done/doing/todo, tick steps, reschedule, rename, move project, flag. `task` is an id or a unique part of the title. " + DONE_HINT,
        {"type": "object", "required": ["task"], "properties": {"task": S, "status": {"type": "string", "enum": ["todo", "doing", "done"]},
            "due": {**S, "description": "New due date, or empty string to clear"}, "title": S, "project": S, "notes": S,
            "flag": {"type": "boolean"},
            "steps_done": {"type": "array", "items": S, "description": "Step ids or titles to tick as done"}}}),
    "stack_list_tasks": (t_list_tasks, "List Stack tasks, optionally for one project.",
        {"type": "object", "properties": {"project": S, "status": {"type": "string", "enum": ["open", "todo", "doing", "done", "all"]}, "limit": {"type": "integer"}}}),
    "stack_today": (t_today, "What's on the user's plate: exam countdown, current/next study block, overdue and due-today tasks, project counts.", {"type": "object", "properties": {}}),
    "stack_study_plan": (t_study_plan, "The user's study plan blocks for their upcoming exam.", {"type": "object", "properties": {}}),
    "stack_projects": (t_projects, "List projects in Stack with open/done counts.", {"type": "object", "properties": {}}),
    "stack_add_project": (t_add_project, "Create or update a Stack project, optionally linking its folder on the Mac.",
        {"type": "object", "required": ["name"], "properties": {"name": S, "folder": S, "description": S}}),
    "stack_project_pulse": (t_project_pulse, "Health of a project folder: git commits, uncommitted changes, TODO/FIXME comments in code, recently changed files, open Stack tasks.",
        {"type": "object", "required": ["project"], "properties": {"project": S, "days": {"type": "integer"}}}),
    "stack_exam_intel": (t_exam_intel, "What the user's past exam papers actually ask for an exam (default: the one in study mode, else the nearest): per-unit topic frequency, repeated questions, time left and the plan's current aim. With questions=true it also lists every extracted question, including ones Stack couldn't place in a unit — read them, then call stack_exam_refine with priorities and a queue.",
        {"type": "object", "properties": {"exam": S, "questions": {"type": "boolean"}}}),
    "stack_exam_lookup": (t_exam_lookup, "Look up an exam the way Stack's Add exam dialog does: course code or subject (e.g. TCS307, DAA) -> subject, units and topics from the user's syllabus, and related notes / past papers on the Mac. Read-only.",
        {"type": "object", "required": ["query"], "properties": {"query": {**S, "description": "Course code or subject, e.g. TCS307"}}}),
    "stack_exam_refine": (t_exam_refine, "Improve an upcoming exam in Stack after reading its syllabus and past papers (stack_exam_intel questions=true): set each unit's priority and question queue from repeats and marks, clean OCR unit titles/topics, set keywords that map files and PYQs to a unit, weight units (0.25-4, more = more plan time, e.g. by PYQ marks) and set the study order. Stack's planner rebuilds the plan. Units are referenced by number (1-based), id or title.",
        {"type": "object", "properties": {
            "exam": {**S, "description": "Exam id, code or part of the subject; default the nearest exam"},
            "units": {"type": "array", "items": {"type": "object", "required": ["unit"], "properties": {
                "unit": S, "title": S, "topics": {"type": "array", "items": S},
                "keywords": {"type": "array", "items": S, "description": "Words in file names that belong to this unit"},
                "weight": {"type": "number"},
                "priority": {"type": "number", "description": "0-1: how much this unit is worth in the exam (repeats x marks). The plan puts high-priority units first when time is short and drops the lowest in most_marks."},
                "queue": {"type": "array", "items": S, "description": "What to do in this unit, most valuable first: specific PYQs/topics. Shown on the plan blocks."}}}},
            "order": {"type": "array", "items": S, "description": "All units in the new study order"},
            "triage": {"type": "string", "enum": ["auto", "all", "every_question", "most_marks"], "description": "Pin how the plan aims; auto decides from time left"}}}),
    "stack_found_tasks": (t_found_tasks, "Open tasks written in the user's project docs (e.g. OffPay docs/tasks/*.md and BACKLOG.md) that aren't in Stack yet.",
        {"type": "object", "properties": {"project": S}}),
    "stack_send": (t_send, "Send a stack (task, plan, question, study pack or note) to a teammate (names from Stack's team settings) or to an AI agent (Antigravity). A hand-off to Antigravity needs `files` and a `mode` (plan, accept-edits, auto), optional `model` (e.g. gemini-4-neon-high); mode plan (read-only review) starts at once (then use stack_wait_reply); other modes wait as proposed until the user accepts. Write it so someone without context understands: what, why, done-when.",
        {"type": "object", "required": ["to", "title", "what"], "properties": {
            "to": S, "title": S, "what": S, "why": S,
            "done_when": {"type": "array", "items": S}, "kind": {"type": "string", "enum": ["task", "plan", "question", "study", "note"]},
            "due": S, "priority": {"type": "string", "enum": ["low", "normal", "high"]}, "project": S,
            "files": {"type": "array", "items": S, "description": "Files the task touches (required for agents)"},
            "mode": {"type": "string", "enum": ["plan", "accept-edits", "auto"]}, "model": S}}),
    "stack_wait_reply": (t_wait_reply, "Wait for an AI agent's answer on a hand-off you sent (e.g. an Antigravity review). Workflow: after stack_send to Antigravity for a review (mode plan starts right away), call stack_wait_reply with the hand-off id; it waits up to ~50 s. If it says still working, call it again, until it returns the agent's reply (status question, done or declined). Then continue your work with that reply.",
        {"type": "object", "required": ["id"], "properties": {"id": {**S, "description": "The hand-off id stack_send returned"},
            "wait_seconds": {"type": "integer", "description": "How long to wait in this call (default 50, max 55)"}}}),
    "stack_accept": (t_accept, "Only when the user says so in their own words: accept or decline an agent hand-off waiting as proposed (accepting starts the agent), or continue an agent task after its question/done reply with the user's answer in `message` (restarts the agent). Never on your own judgement.",
        {"type": "object", "required": ["stack"], "properties": {"stack": S, "decision": {"type": "string", "enum": ["accept", "decline", "continue"]}, "message": {**S, "description": "For continue: the user's answer, e.g. 'Plan approved, go ahead'"},
            "mode": {"type": "string", "enum": ["plan", "accept-edits", "auto"]}, "model": S}}),
    "stack_inbox": (t_inbox, "Stacks sent to the user by teammates (and ones they sent, with status). New ones include their full text so you can explain them.",
        {"type": "object", "properties": {"include_sent": {"type": "boolean"}, "include_done": {"type": "boolean"}}}),
    "stack_reply": (t_reply, "Reply on a stack and/or change its status (seen, doing, question, done, declined). `stack` is an id or part of the title.",
        {"type": "object", "required": ["stack"], "properties": {"stack": S, "message": S,
            "status": {"type": "string", "enum": ["seen", "doing", "question", "done", "declined"]}}}),
    "stack_corner_read": (t_corner_read, "Read a team agent corner from Stack Chats: the only team chats agents may read. Teammates share specs and .md files there for agents. Without `corner` it lists the corners; with it, the latest messages and the paths of shared files (read those files directly).",
        {"type": "object", "properties": {"corner": {**S, "description": "Corner name, e.g. Hackathon agents"}, "last": {"type": "integer", "description": "How many recent messages (default 40)"}}}),
    "stack_corner_post": (t_corner_post, "Post a message (and optionally one file, e.g. a .md you wrote, 4 MB max) to a team agent corner in Stack Chats. It shows as the user's agent. Only post what the user asked you to share.",
        {"type": "object", "required": ["corner", "message"], "properties": {"corner": S, "message": S, "file": {**S, "description": "Path of a file to attach"}}}),
    "stack_find_files": (t_find_files, "Find files on the user's Mac by name or content (Spotlight).",
        {"type": "object", "required": ["query"], "properties": {"query": S, "folder": {**S, "description": "Limit to a folder, e.g. ~/OffPay"}, "limit": {"type": "integer"}}}),
}


def handle(msg):
    mid, method, params = msg.get("id"), msg.get("method"), msg.get("params") or {}
    if method == "initialize":
        return {"jsonrpc": "2.0", "id": mid, "result": {
            "protocolVersion": params.get("protocolVersion", PROTOCOL),
            "capabilities": {"tools": {}},
            "serverInfo": {"name": "stack", "version": "1.0"},
            "instructions": "Stack is the user's Mac organizer and study planner. When the user asks to add a plan, steps or tasks to Stack, call stack_add_plan / stack_add_task. Use stack_today for 'what's on my plate'."}}
    if method == "tools/list":
        return {"jsonrpc": "2.0", "id": mid, "result": {"tools": [
            {"name": n, "description": d, "inputSchema": schema} for n, (_, d, schema) in TOOLS.items()]}}
    if method == "tools/call":
        name, args = params.get("name"), params.get("arguments") or {}
        if name not in TOOLS:
            return {"jsonrpc": "2.0", "id": mid, "error": {"code": -32602, "message": f"Unknown tool {name}"}}
        try:
            text, err = TOOLS[name][0](**args), False
        except (ValueError, TypeError) as e:
            text, err = f"Error: {e}", True
        except Exception as e:
            text, err = f"Stack hit a problem: {e}", True
        return {"jsonrpc": "2.0", "id": mid, "result": {"content": [{"type": "text", "text": text}], "isError": err}}
    if method == "ping":
        return {"jsonrpc": "2.0", "id": mid, "result": {}}
    if mid is None:          # notifications (e.g. notifications/initialized)
        return None
    return {"jsonrpc": "2.0", "id": mid, "error": {"code": -32601, "message": f"Method not found: {method}"}}


def main():
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except ValueError:
            continue
        resp = handle(msg)
        if resp is not None:
            sys.stdout.write(json.dumps(resp) + "\n")
            sys.stdout.flush()


if __name__ == "__main__":
    main()
