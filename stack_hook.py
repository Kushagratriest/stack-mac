#!/usr/bin/env python3
"""
Claude Code hook -> Stack. Claude Code runs this (no model, no tokens) on
SessionStart, UserPromptSubmit, Stop, Notification and SessionEnd with a JSON
payload on stdin. It records the session's status for Stack's Claude page.
Prints nothing — except at session start when teammates sent stacks or this project has open Stack tasks, and at Stop when you wrote a message
in Stack while this session was working (it's handed to Claude so the chat carries on). Always exits 0.
"""
import importlib.util
import json
import os
import sys
import tomllib
from pathlib import Path


def print_open_tasks(here, agents_mod, payload, projects):
    """Up to 5 open Stack tasks for this session's project (cwd -> project), only if there are any."""
    try:
        project = agents_mod.Agents._project_for(str(payload.get("cwd") or ""), projects)
        sspec = importlib.util.spec_from_file_location("stack_study", here / "stack_study.py")
        sm = importlib.util.module_from_spec(sspec)
        sspec.loader.exec_module(sm)
        data = Path.home() / ".config/downloads-sorter/study.json"
        text = sm.tasks_digest(sm.Study(data)._s["tasks"], project) if data.exists() else ""
        if text:
            print(text)
    except Exception:
        pass


def main():
    try:
        payload = json.loads(sys.stdin.read() or "{}")
        here = Path(__file__).resolve().parent
        spec = importlib.util.spec_from_file_location("stack_agents", here / "stack_agents.py")
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        projects = {}
        try:
            cfg = tomllib.loads((Path.home() / ".config/downloads-sorter/config.toml").read_text())
            projects = {p["name"]: p["root"] for p in cfg.get("projects", []) if p.get("root")}
            if cfg.get("college", {}).get("root"):
                projects.setdefault("College", cfg["college"]["root"])
        except Exception:
            pass
        mod.Agents().record(payload, projects)
        # Stop: a message you wrote in Stack while Claude worked goes to Claude now, in this same live chat.
        sid = str(payload.get("session_id") or "")
        if payload.get("hook_event_name") == "Stop" and sid and not os.environ.get("STACK_REPLY") and not os.environ.get("STACK_INTERNAL"):
            msg = mod.Outbox().take(sid)
            if msg:
                mod.Agents().set_status(sid, "working")
                print(json.dumps({"decision": "block", "reason":
                    "The user sent this message from Stack while you were working. Treat it as their next message "
                    "and reply to it now:\n\n" + msg}))
                sys.exit(0)
        # Session start: if teammates sent stacks (or asked questions), tell Claude now.
        # Printing only happens when something is waiting, so it costs tokens only then.
        # (not for Stack's own background runs: a reply you sent shouldn't turn into an inbox briefing)
        if payload.get("hook_event_name") == "SessionStart" and not os.environ.get("STACK_REPLY") and not os.environ.get("STACK_INTERNAL"):
            tspec = importlib.util.spec_from_file_location("stack_team", here / "stack_team.py")
            tm = importlib.util.module_from_spec(tspec)
            tspec.loader.exec_module(tm)
            team = tm.Team()
            if team.me:
                text = tm.digest(team)
                if text:
                    print(text)
            print_open_tasks(here, mod, payload, projects)
    except Exception:
        pass
    sys.exit(0)


if __name__ == "__main__":
    main()
