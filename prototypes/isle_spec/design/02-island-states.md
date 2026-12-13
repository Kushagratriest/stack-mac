# 02 · Island States

## State machine

```
            ┌──────────── alert (2.3–3.4 s, then back) ───────────┐
            │                                                    │
  idle ──► compact ──click──► expanded (detached card) ──tear──► pinned
   ▲          │  ▲                 │                              │
   │          │  └── click outside / Esc ─┘                       │
   │          └─ 2nd activity ─► compact + bubble (minimal)       │
   │                                                              │
   └────────────── file dragged near / ⌃⇧ ──► orbit ◄─────────────┘
```

### Priority (highest wins)

1. **Orbit:** a file is being dragged near the notch, or ⌃⇧ was pressed over a file.
2. **Alert:** transient, shown on top of anything else, then the previous state returns.
3. **Incoming call:** opens expanded automatically and can't be dismissed by clicking outside.
4. **Expanded:** whatever the user opened.
5. **Compact:** the newest activity. The second newest becomes the bubble.
6. **Idle:** just the notch.

Pinned cards live outside this stack. A pinned activity is removed from the notch's list.

## Sizes

Width × height × corner radius, on the 1194 × 777 canvas (13-inch M5 Air proportions). Pills are notch (145) + wings.

### Attached to the notch (top corners square, grow sideways)

| State | W | H | R |
| --- | --- | --- | --- |
| Idle | 145 | 26 | 9 |
| Compact: music | 261 | 26 | 12 |
| Compact: timer | 275 | 26 | 12 |
| Compact: call | 287 | 26 | 12 |
| Compact: shelf | 275 | 26 | 12 |
| Alert: focus / timer done (charging 345) | 325 | 26 | 12 |
| Bubble (minimal, detached circle) | 22 | 22 | 11, 7 pt to the right |
| Hover peek (compact only) | +16 | +3 | — |

### Detached cards (all corners round, 10 pt below the notch)

Card height = table height − 20.

| State | W | Card H | R |
| --- | --- | --- | --- |
| Music | 440 | 206 | 38 |
| Timer | 400 | 80 | 30 |
| Call: incoming | 440 | 88 | 32 |
| Call: small | 420 | 88 | 32 |
| Call: medium (default) | 400 | 194 | 36 |
| Call: large | 440 | 314 | 38 |
| Shelf | 420 | 146 | 34 |
| Alert: AirPods / AirDrop / tool result | 344–384 | 72 | 28 |
| Orbit | 210 → 250 | = W | W / 2 (a circle) |

### Why detached?

Attached cards make the notch look like a black tab hanging off the screen. Detaching keeps the hardware notch untouched and gives the card four equal corners, so it reads as an object. Compact states stay attached because they live in the menu bar, beside the camera.

## Compact layout

```
┌──────────┬────────── NOTCH (120) ──────────┬──────────┐
│ lead  ◄──│            (camera)             │──► trail │  26 pt
└──────────┴─────────────────────────────────┴──────────┘
  11 pt padding · lead is left-aligned · trail is right-aligned
```

| Activity | Lead | Trail |
| --- | --- | --- |
| Music | 18 pt artwork, 5 pt radius | Waveform in the colour sampled from the cover |
| Timer | Timer glyph, orange | Countdown digits, orange |
| Call | Provider badge + duration in the provider colour | Waveform in the provider colour |
| Shelf | Stack of up to 2 file icons | `N items` |

## Minimal (two activities)

The newest activity keeps the island. The previous one detaches into a 22 pt circle that **melts out** of the island's right edge. Clicking the bubble swaps the two and expands it. With three or more, only the two newest are shown.

## Alerts

| Alert | Size | Duration | Content |
| --- | --- | --- | --- |
| Charging | compact 300 | 2.3 s | `Charging` · `82%` + filling battery |
| Focus | compact 300 | 2.3 s | Moon + `Focus` · `On`/`Off` |
| Timer done | compact 300 | 2.3 s | Timer glyph · `Done` |
| AirPods | card 344 | 3.0 s | Glyph, name, `Connected`, ring filling to battery % |
| AirDrop | card 384 | 3.4 s | Badge, file, `Sending…` → `Sent`, progress ring → check |
| Tool result | card 384 | 3.4 s | Tool badge, `Working on file…` → result, ring → check |

## Dismissal rules

* Click outside or press `Esc`: expanded → compact. Not available for incoming calls.
* An activity ends → it disappears, and pinned copies close with it.
* Alerts never steal focus and never need dismissing.
