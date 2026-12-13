# Isle — Design Specification

Isle turns the MacBook notch into a living surface for what's happening right now: music, timers, calls, files and alerts. It is designed **Mac first**, and every rule here also maps to Windows.

This folder is the source of truth for building the native apps. The interactive prototype in `src/App.tsx` implements every value below and is the reference whenever a document and a picture disagree.

## How to read this

| File | What's inside |
| --- | --- |
| [01-foundations.md](01-foundations.md) | Colour, type, geometry, materials, iconography |
| [02-island-states.md](02-island-states.md) | The state machine, every size, priority rules |
| [03-motion.md](03-motion.md) | Springs, morphing, melt, digits, timing tables |
| [04-activities.md](04-activities.md) | Music, timer, calls (7 providers, 3 sizes), shelf, alerts |
| [05-orbit.md](05-orbit.md) | Orbit, the radial tool dial for files |
| [06-tear-off.md](06-tear-off.md) | Pulling cards off the notch and pinning them |
| [07-platforms-and-code.md](07-platforms-and-code.md) | macOS (SwiftUI/AppKit) and Windows (WinUI 3) implementation, with code |
| [08-roadmap.md](08-roadmap.md) | Accepted next features, rejected ideas, design directions |
| [09-ambient.md](09-ambient.md) | Ambient colour on every card, cover sampling, tool previews, send cards |
| [11-utilities.md](11-utilities.md) | Miniplayer (and DRM-safe PiP), notifications with reply, share sheet, clipboard, downloads |
| [10-hand-off.md](10-hand-off.md) | Multi-select, the dragged stack, stashing on the notch, pulling files into other apps |
| [tokens.json](tokens.json) | Every value in machine-readable form |

## Principles

1. **Hardware first.** The island is the notch. It's pure black, it never draws a border against the bezel, and the camera never moves.
2. **Do less by default.** At rest it is just the camera housing. It grows only when there is something worth seeing, and settles back on its own.
3. **One continuous object.** Nothing pops or cross-fades. The shape always morphs; shared elements fly to their new place; old content blurs away on top of the morph.
4. **Physical motion.** Every size change is a spring with real velocity. Width is bouncier than height, so the island stretches out before it settles.
5. **Small near the camera, big below it.** Compact states live beside the camera in the menu bar. Anything taller detaches into a separate card below the notch.
6. **Content knows its context.** Every card borrows colour from what it shows: music from its cover, calls from the provider and caller, timers and charging as a level. Orbit shows tools for the exact files you're holding.
7. **The notch is a pocket.** It stays put while apps change, so anything you park there can be pulled back down anywhere.

## Canvas used in all specs

All measurements are in design points on a **1194 × 777** reference screen: a 13-inch MacBook Air (M5) at default scaling, measured at 1470 × 956 pt with a 179 × 32 pt notch, scaled by 26/32 so the menu bar is 26. On other Macs, read the notch at launch and scale by `notchHeight / 26`; compact pills are always `notch width + 2 × wing` (see 07).

| Constant | Value | Meaning |
| --- | --- | --- |
| `BAR` | 26 pt | Menu bar height = notch height |
| `NOTCH` | 145 pt | Hardware notch width (179 pt real on the 13-inch M5 Air) |
| `DETACH_GAP` | 10 pt | Space between notch and a detached card |
| `ORBIT_D` | 250 pt | Orbit diameter when fully open |
| `TEAR_Y` / `TEAR_X` | 64 / 150 pt | Pull needed to tear a card free |
