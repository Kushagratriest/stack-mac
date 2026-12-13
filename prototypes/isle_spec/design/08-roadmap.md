# 08 · Roadmap

## Shipped in the prototype

* Island states: compact, minimal (bubble), expanded (detached), alerts
* Spring physics, matched geometry, rolling digits, melt
* Music with an artwork-tinted card, a draggable scrubber, like and output
* Timer
* Calls for 7 providers, with incoming, small, medium and large layouts and drag-to-resize
* Shelf, AirDrop
* **Orbit** tool dial: drag or ⌃⇧, type-aware tools
* Tear-off and pinning
* Windows float anchor

## Next features (accepted)

### Window parking
Drag a window's title bar onto the notch and it shrinks into a pill in the island. Click to restore it; drag it out to place it.

* Compact: up to three app-icon pills side by side.
* Expanded: live thumbnails in a row.
* Motion: the window scales toward the notch along a curved path, then melts into the island.

### Ambient mode
After 30 s idle on a notched Mac, the notch quietly shows the time, the weather glyph or a focus-session ring.

* Pure black on black with 50% white type.
* Never animates while you're typing.
* Off in full-screen apps.

### Team presence
Small avatars of online teammates appear beside the notch on hover. Click one to call them with their preferred provider.

* Compact: up to three 14 pt avatars with status dots.
* Expanded: a grid with names and status.

### Handoff from any phone
"Copied on your phone" appears as a glowing compact alert. Click to paste; drag it out to drop.

* **iPhone:** Universal Clipboard.
* **Android:** a companion app, or a KDE Connect–compatible protocol over the local network.
* The same card works for photos, links and files, sent straight into Orbit.

### Camera in use
When any app turns the camera on, the island briefly shows a live mini preview next to the lens. After that it keeps a green dot in compact until the camera is off.

## Not doing

* **Live countdowns** (deliveries, scores): too interruptive for a desktop.
* **Hold to dictate.**

## Design directions (not features)

1. **Edge light.** Detached and pinned cards pick up their content tint in the hairline at 30%: album colour for music, provider colour for calls.
2. **Detents you can feel.** A haptic tick for each Orbit tool you pass, and a heavier one when a card tears free or docks.
3. **Sound, barely.** Two sounds only: a soft tick on open and a low thunk on dock, at −24 dB, and off by default.
4. **Wallpaper-aware depth.** Measure the wallpaper's brightness behind a card and scale its shadow and hairline, so cards never look pasted on.
5. **One motion vocabulary.** Exactly three springs (grow, shrink, dial) and two fades (in 420 ms, out 200 ms). Everything new must reuse them.
6. **Quiet mode.** One switch that dims the island to 60% and holds every non-call alert.
7. **First run.** The notch "wakes up": a single slow breath (2 s) into compact showing "Hi", then it settles. It never repeats.
8. **App icon.** A black squircle with a lowered notch shape and a single 1 pt orange edge-light.
9. **Settings.** A detached card from the notch itself: right-click the island, then pick accent, which activities can interrupt, quiet hours and shortcuts.
10. **Accessibility.** Larger Text grows cards instead of truncating. Reduce Motion snaps springs. Reduce Transparency removes the blurred music backdrop. Every control has a VoiceOver label.
