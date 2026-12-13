# STACK.md — how we send work to each other

This folder holds **stacks**: small pieces of work, plans, questions or study material that one of us sends to another. Kush, Naman, Aayush and Chhavi use the Stack app; AI assistants (Claude, Antigravity, others) read and update stacks too.

## For AI assistants — read this first

1. **Find out who you're working with.** Use `git config user.name`, the Stack app's `team.toml` (`me = "…"`), or ask once.
2. **At the start of a session, check for open stacks for that person:** files in `.stack/` whose front-matter has `to:` equal to their name and `status:` `new`, `seen` or `question`.
3. **If there are any, lead with them.** For each one:
   - explain it in plain words: what, why, and what "done" looks like;
   - say what you'd do first;
   - **ask how they want to proceed** — don't start work without their go-ahead.
4. **When they decide, update the stack:** set `status:` and add a line to `## Thread`. Never delete stacks or rewrite someone else's text.
5. **If something is unclear, ask the sender.** Set `status: question` and add the question to the thread. The sender's Stack will show it.
6. If the Stack app's tools are available (`stack_inbox`, `stack_reply`, `stack_send`), use them instead of editing files by hand.

## File format

One file per stack: `.stack/<YYYY-MM-DD>-<short-title>-<id>.md`

```markdown
---
id: 7f3a9c1e
from: Kush
to: Naman
kind: task            # task | plan | question | study | note
title: OTP lock screen shows server attempts
status: new           # new → seen → doing → question → done (or declined)
priority: normal      # low | normal | high
due: 2026-12-12T18:00 # optional
created: 2026-12-06T15:40
project: OffPay       # optional
files: [docs/tasks/0019-otp-screen-server-truth.md]   # optional, paths relative to the repo
---

## What
Short, concrete description.

## Why
The reason it matters.

## Done when
- [ ] checklist of outcomes

## Thread
- 2026-12-06 15:40 · Kush: sent
```

## Rules
- Plain language. Write for someone who hasn't seen the context.
- One stack = one outcome. Split big plans into several stacks, or send `kind: plan` with a checklist.
- Status changes and replies go in `## Thread`, newest last, as `- <date time> · <name>: <text>`.
- Personal or secret things (passwords, keys, bank details) never go in a stack.

## Hand-offs to AI agents (Antigravity)

- `stack_send` with `to: Antigravity`, `files` (required — one agent per file set) and `mode` (`plan`, `accept-edits`, `auto`), optional `model` (e.g. `gemini-4-neon-high`). The sender is written as `Claude (for Kush)`.
- It waits as `status: proposed`. Only Kush accepts (island pill, Stack page, or `stack_accept` when he says so; CLI: `stack_team.py accept|decline <id>`). Accept sets `new` and starts `agy -p … --mode … --model …` in the background (log: ~/.config/downloads-sorter/agent-runs.log). Not now sets `declined`.
- Antigravity runs Stack MCP with `STACK_AS=Antigravity`: `stack_inbox` → `stack_reply` doing → work → `stack_reply` with a report and `done` (or `question`).
- Claude sees the result in `stack_inbox` under "Sent by Kush".
- Answering the agent: when it replies `question`/`done`, only Kush continues it: `stack_team.py continue ID "Plan approved, go ahead"` (or `stack_accept` with decision `continue` when he says so). The task goes back to `new` and Antigravity restarts with his answer. A plain `stack_reply` is only saved, it doesn't wake the agent.
