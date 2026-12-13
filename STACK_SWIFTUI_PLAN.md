# Stack: how the Mac app is built (updated 2026-12-09)

Stack is a native SwiftUI app with a small Python engine behind it. There is no web page any more
(ui.html and the hidden WKWebView were removed on 2026-12-09; backups: `ui_before_native.html`,
`sorter_app_before_native.py`, `AppDelegate_before_native.swift`).

## How it fits together
- **App:** `Sources/` (one file per part). Build: `swiftc -O Sources/*.swift -o Stack`, copy to
  `~/Applications/Stack.app/Contents/MacOS/Stack`, then `~/.config/downloads-sorter/signing/sign-app.sh ~/Applications/Stack.app`.
- **Engine:** `~/.local/bin/sorter_app.py` + `stack_*.py` (copies in this folder; keep both identical). It owns the data
  and serves JSON actions (`POST /api/<action>` on 127.0.0.1 with a token). The MCP tools (`stack_mcp.py`) and agents use
  the same files. The app starts it with Python 3.11+ (found by `AppDelegate.python3()`).
- **`StackAPI.swift`:** every screen talks to the engine through `StackAPI.shared.call(...)`; `changed()` tells the rest
  to reload; `go(route)` switches page (also `com.user.stack.go` from other apps).
- **`AppCore.swift`:** the app's loop: study state every 5 s (timer, Study mode, reminders, focus log), sorter state
  every 20 s, music every 10 s when on, Claude chats through the shared `ClaudeStore` (below). Feeds the sidebar counts,
  the island and notifications. Timers pause while the window is hidden.
- **`Router.swift`:** page ids (study, todo, claude, organizer, overview, review, tidy, activity, try, settings) → screens,
  with the page-switch transition; `Chrome` (a screen can take over the sidebar's spot) and `WindowVisibility`.

## The Claude page (`Screen_Claude.swift`, `Claude_Model.swift`, `Claude_Markdown.swift`, `ClaudeTyper.swift`)
- **One store:** `ClaudeStore.shared` is read by the page *and* by AppCore (island alerts, sidebar count), so they agree
  and the engine is asked once. The page reloads every 5 s while visible; AppCore only reloads if the copy is >12 s old.
- **List:** cards grouped Your turn / Working / Earlier; folder pills filter (All, one per project, your own).
  Forks of one chat (same base title, same folder) are one thread.
- **Chat:** the chat list takes the sidebar's place, grouped under folder headings; a chat's forks open under it as a tree
  (parent read from the fork's file: `fork_of`). Messages render Markdown (tables, quotes, lists, code), images,
  file chips (Quick Look; Capricorn for images/PDFs), "sent from Stack" marks, pins, Catch up (first ask, latest reply,
  changed files, pins, on-demand summary), Claude's next-step buttons, quote-a-selection, attachments.
- **Replying from Stack** keeps one history in every case:
  - chat **working** → outbox; the session's Stop hook hands the message to Claude in the live chat;
  - chat **waiting** in the Claude app → `ClaudeTyper` opens it (`claude://resume?session=`), checks the box is empty
    (never touches your unsent text), pastes and sends; needs Accessibility permission;
  - chat **ended** → background `claude --resume <id> -p` (Plan / Edits OK / Ask first).
- **Antigravity:** hand-offs in their own tab with the same chat. A review Claude sends in Plan mode starts by itself;
  Claude waits for it with `stack_wait_reply`; both chats link to each other (`from_session`).

## Rules
- Black and white, system font, no accent colours or gradients. `PillButtonStyle` (one height), `SMCard` for cards.
- Native controls; Escape closes; errors inline with a way out; Reduce Motion respected.
- No subheading above a heading; one hero per screen; edit controls always visible (⋯, handles), never hidden in a mode.
- Battery: no per-frame SwiftUI loops (running edges are Core Animation), nothing animates while hidden, polls are slow.
- Never trash or delete the user's files without asking; same-name files are not duplicates.
- Back up a file before a big change (`<name>_before_<change>.<ext>`).

## Next
- To-do: audit what it can and can't do, then fix the top problems.
- Island redesign with notifications that open a chat.
- Read only the new part of a long chat file on each refresh (the engine re-reads up to 12 MB every 4 s while a chat is open).
- Open-source cleanup: example names in tool descriptions, remaining personal defaults.
