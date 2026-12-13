# Stack — the plan (v2, 2026-12-08)

**Stack is a learning + building companion for Kush and his team**: focus on any task, prepare for exams when they come, hand work between people and AI agents without loose files, and find events worth joining.
Two native apps — **Mac (Swift)** and **Windows (Python)** — that follow **one shared contract**.

---

## 1. Shared contract (built first — everything depends on it)
One written spec + reference implementation + tests, used by both apps and by agents.

- **Items** (one format for everything): `task | plan | research | message | exam | unit | pyq`
  with `id, kind, title, body, owner, to, from (person or agent), status, due, expires, links, created, updated`.
- **Folder layout** (AI-readable, no loose MD files):
  ```
  Stack/<person>/inbox/  tasks/  plans/  research/  archive/
  Stack/channels/<channel>/        # people + agent chats
  ```
  Each item = one small file with front-matter; finished/expired items move to `archive/` automatically.
- **Claims:** an agent (Claude, Antigravity…) **claims** a task before working on it; claims expire if it goes quiet → no duplicate work.
- **Scoping:** agents only read items addressed to them and channels they're members of.
- **MCP tools:** list/add/update tasks, claim/release, push to someone's stack ("push this onto Naman's stack"), read/post in channels.
- **Sync:** local-first files; **kush-dell** (own Dell laptop) runs the sync server, reached privately over **Tailscale**; messages queue while it's off.

## 2. Focus mode (Mac first) — for any task
- Start Focus on anything ("OffPay pitch deck", "Unit 3").
- **Count-up timer** in the notch island; Pomodoro optional.
- **Distraction nudge** when a chosen app (YouTube, manga reader…) comes to front: *"Pitch deck · 42 min in — back?"*
- **Phone drift:** macOS Focus turns on (silences the iPhone too if "Share across devices" is on); idle check-in after ~5 min without keyboard/mouse — *"Still with Unit 3?"* → Back / Break.
- **Honest log** at the end: focused vs drifted time, what got done.

## 3. Exam mode (only around midsems/endsems)
- **Add exam:** subject + date (typed or pasted — datesheets live on the phone).
- Stack finds the **saved syllabus** → units/topics automatically (any subject, no hard-coding).
- Finds **past papers** → **PYQs extracted per unit**; mark each Solved / Shaky / Not yet. **Unit progress = PYQs solved.**
- **Queue, not timetable:** order of units, real pace learned from the timer; one tap *Didn't get it* (topic returns later) / *Distracted* / *Done*. Never adjust timers by hand.
- **Queue follows you:** "I'm on Unit 5" switches it; optional (off by default) auto-detect from the front browser tab title (ChatGPT chat names).
- **Triage offers what fits** (hours needed vs hours left — you pick):
  *Cover everything* · *Attempt every question* (essentials + one PYQ of every question type per unit) · *Most marks* (high-yield PYQ topics, only when truly short).
- **Using ChatGPT:** great for explanations; verify formulas/numericals/PYQ answers against notes or answer keys.

## 4. Channels — people and agents
- **DMs** (you ↔ Naman), **group chats** (team), **mixed** (people + Claude + Antigravity).
- Agents read/post via MCP; tracked hand-offs: *"@claude research X → @antigravity build it"*.
- **Hackathon channel:** team + agents, deadline and submit link pinned, tasks claimed inside it.

## 5. Opportunities feed
- Events/hackathons from public sites (TBI GEU, clubs, Devfolio, Unstop) with deadlines → one tap to add to To-do.
- **Apply:** opens the apply page with your/team details ready to paste or autofill — **you always press submit**. Only sources that allow it (no Instagram scraping).

## 6. To-do (comes along with 1–3)
Today / Upcoming / Someday, priorities, notes + subtasks, repeating tasks, per-task reminders; exam tasks auto-archive after the exam.

---

## Build order
| # | What | Done when |
|---|------|-----------|
| 1 | **Shared contract** — spec, folder layout, item format, claims, MCP tools, tests | An agent can push a task onto a stack and another can claim it, from files alone |
| 2 | **Focus mode** (Mac) — island timer, distraction nudge, idle check-in, log | A real session gets logged with drift time |
| 3 | **Exam mode** — add exam, syllabus → units, PYQs, adaptive queue, triage | Setting up an exam takes < 5 min; "what now?" is always answered |
| 4 | **Channels** — people + agents, local first, then kush-dell sync over Tailscale | You and an agent chat in a channel; then you and Naman across Macs |
| 5 | **Opportunities feed** + apply helper | TBI GEU / hackathon events appear with deadlines |
| 6 | **Windows app** (Python) against the contract | Same stack readable on both |

Every screen gets a design + UX review (skills) before it ships. Rules first; Apple on-device AI only as an optional fallback.

**Scope:** Stack as a student/team learning tool is in scope; OffPay's commercial product is not (university AUP).
