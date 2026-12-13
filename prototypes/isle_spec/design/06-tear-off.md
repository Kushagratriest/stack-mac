# 06 · Tear-off & pinning

Any expanded card can be pulled off the notch and left anywhere on the desktop, so a call or a song isn't stuck at the top of the screen.

## Gesture

1. **Grab** the card's background. Buttons, sliders and the resize grip keep their own behaviour.
2. **Pull.** The card follows the pointer: vertically with the height spring, horizontally over 160 ms. The notch stays put. Its top corners round off and it shrinks back to 120 pt.
3. **Stretch.** A black strand (`dh`) connects the notch and the card through the melt layer. Its width is `max(12, 46 − 0.4 × length)` pt, so it thins as you pull.
4. **Snap.** Once the pull passes **64 pt down** or **150 pt sideways**, the strand springs back into the notch. The card is now free.
5. **Release:**
   * **Before the snap:** the card springs back onto the notch.
   * **After the snap:** the card is **pinned** exactly where it is drawn. A pinned copy takes over in the same frame, and the notch instantly shows the next activity, or idles.

## Pinned cards

* Same size and content as the detached card, plus a **34 × 4 pt grab handle** at the top and a deeper shadow.
* Drag anywhere. Positions are clamped to the screen (x 70–890, y ≥ 32).
* **Dock:** drop with the card's top within 74 pt of the top and its centre within 180 pt of the notch. It melts back into the island and opens expanded there.
* Intent is judged from the pointer's target, not the spring-lagged position, so a quick flick toward the notch docks.
* A pinned activity is excluded from the notch's compact and bubble. If the activity ends (call hung up, timer cancelled), the pinned card closes.
* Calls keep resizing while pinned. Drag the bottom grip.

## Implementation notes

* Handing off between the notch card and the pinned card is a **teleport**, not an animation. Both read the same on-screen rectangle at release. A `jumpKey` snaps the spring state, and matched-geometry morphs are skipped for that frame.
* **macOS:** pinned cards are separate borderless `NSPanel`s at `.floating` level. The notch island stays its own panel at `.statusBar + 1`.
* **Windows:** each pinned card is its own top-most, tool-window `AppWindow`.
