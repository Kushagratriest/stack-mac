# Stack for Mac

Kush's desktop command centre for macOS: study planner and focus timer, to-dos, Claude/Antigravity sessions,
team chats with agent corners, a downloads sorter, and **Isle**, a Dynamic-Island-style notch overlay
(music, calls, video, notifications, timers, files).

The Windows edition lives in `Kushagratriest/stack-windows`; both share the team relay (chats and stacks).

## Layout
- `Sources/` — the app (Swift: SwiftUI + AppKit). `Isle*.swift` is the island, `Chat_*.swift` / `Screen_Chats.swift` the chats.
- `engine/` — the Python engine Stack talks to (copies of what runs from `~/.local/bin`), its tests `test_*.py`,
  `stack_mcp.py` (the MCP server AI tools use) and `config.toml` (downloads sorter settings).
  Run the tests with `cd engine && python3 -m unittest`.
- `contract/` — the shared Mac/Windows core and its spec.
- `isle-extension/` — Chrome/Brave extension that reports browser video and web calls to the island.
- `prototypes/` — HTML and design references. `docs/` — build plans.
- `scripts/` — offscreen render harnesses (no windows) for checking UI.
- `STACK.md` — the format teammates and agents use to send each other work.

## Build and install
```bash
cd ~/Stack && swiftc -O Sources/*.swift -o Stack
cp Stack ~/Applications/Stack.app/Contents/MacOS/Stack && ~/.config/downloads-sorter/signing/sign-app.sh ~/Applications/Stack.app
```
Stack's own keys (chat keys, Spotify token) are in `~/Library/Application Support/Stack/secrets.json` (0600), not the
Keychain: with a local signing certificate macOS asks for the login password after every rebuild otherwise.

## Chats
One-to-one chats, groups (with files up to 4 MB) and agent corners, on the team relay. Join with a link from the
team's admin (`https://<relay>/join#stack1:…`) in Chats. Agent corners are mirrored to
`~/Library/Application Support/Stack/Agent Corner/<name>/` and reachable from AI tools with `stack_corner_read` /
`stack_corner_post`; agents post with their own key that can't reach any other chat.

## License
MIT, see [LICENSE](LICENSE).
