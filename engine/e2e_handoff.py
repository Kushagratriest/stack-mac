"""
e2e_handoff — run a trivial task through the real hand-off loop and report what happened.

    python3 e2e_handoff.py            # fresh follow-up and resumed follow-up
    python3 e2e_handoff.py fresh      # just one variant

For each variant: send → accept (starts Antigravity) → wait for its stack_reply → continue →
wait for the second reply. It checks that the agent itself replied through Stack (status done and
the file written), and prints run time, turns and denied tools from agent-runs.jsonl. The test
stacks are deleted afterwards. Uses the real stacks folder and Antigravity; takes a few minutes.
"""
from __future__ import annotations

import importlib.util
import json
import os
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("stack_team", HERE / "stack_team.py")
st = importlib.util.module_from_spec(spec); spec.loader.exec_module(st)
RUNS = st.AGENT_LOG.with_suffix(".jsonl")
TIMEOUT = 300


def wait(team, sid, since_len):
    t0 = time.time()
    while time.time() - t0 < TIMEOUT:
        s = team.get(sid)
        if len(s.get("thread") or []) > since_len and s.get("status") in ("done", "question", "declined") and not s.get("run"):
            return s, time.time() - t0
        time.sleep(5)
    return team.get(sid), time.time() - t0


def runs_for(sid):
    if not RUNS.exists():
        return []
    return [r for r in map(json.loads, RUNS.read_text().splitlines()) if r.get("id") == sid]


def step_report(name, s, secs, f, want):
    agent_lines = [l for l in s["thread"] if " · Antigravity: " in l]
    used_tools = any("[doing]" in l for l in agent_lines)          # only stack_reply can write [doing]
    content = f.read_text().strip() if f.exists() else None
    ok = s["status"] == "done" and content == want
    print(f"  {name}: {s['status']:8} {secs:5.0f}s  stack tools used: {'yes' if used_tools else 'NO'}  "
          f"file: {content!r}  {'PASS' if ok else 'FAIL'}")
    return ok


def variant(team, kind):
    os.environ["STACK_AGENT_RESUME"] = "1" if kind == "resume" else "0"
    f = Path(f"/tmp/stack_e2e_{kind}.txt"); f.unlink(missing_ok=True)
    x = team.send("antigravity", f"[e2e] {kind} follow-up", f"Write the single word one into {f} (create it).",
                  files=[str(f)], mode="accept-edits")
    print(f"{kind}: stack {x['id']}")
    ok = True
    try:
        team.accept(x["id"])
        s, secs = wait(team, x["id"], 2)
        ok &= step_report("first reply ", s, secs, f, "one")
        n = len(s["thread"])
        team.continue_task(x["id"], f"Now replace the file's content with the single word two.")
        s, secs = wait(team, x["id"], n + 1)
        ok &= step_report("second reply", s, secs, f, "two")
        for r in runs_for(x["id"]):
            print(f"    run: {r['secs']}s turns={r['turns']} resumed={r['resumed']} exit={r['exit']} denied={r['denied'] or '-'}")
    finally:
        Path(team.get(x["id"])["path"]).unlink(missing_ok=True)
        f.unlink(missing_ok=True)
    return ok


def main():
    team = st.Team()
    kinds = sys.argv[1:] or ["fresh", "resume"]
    results = {k: variant(team, k) for k in kinds}
    print("\n" + "  ".join(f"{k}: {'PASS' if v else 'FAIL'}" for k, v in results.items()))
    sys.exit(0 if all(results.values()) else 1)


if __name__ == "__main__":
    main()
