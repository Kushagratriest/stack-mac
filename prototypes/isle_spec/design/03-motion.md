# 03 · Motion

Motion is the product. Everything here is tuned so the island feels like a physical, slightly elastic object.

## 1. Shape springs

Size and position are driven by **damped springs with velocity**, never by fixed-duration easing. If a new target arrives mid-flight, the spring keeps its current velocity, so rapid clicks stay fluid.

Springs are specified like SwiftUI: `response` (seconds, roughly the period) and `dampingFraction`. With unit mass:

```
stiffness k = (2π / response)²
damping   c = 4π · dampingFraction / response
```

| Axis | Growing | Shrinking |
| --- | --- | --- |
| Width, notch width | response 0.50 · damping 0.64 (≈5% overshoot) | 0.44 · 0.78 |
| Height, card offset, radii, strand | 0.55 · 0.72 (≈4% overshoot) | 0.42 · 0.82 |

* **Growing vs shrinking** is decided by area (`w × h`) against the previous target.
* Width is bouncier than height: the island **stretches out, then drops down**.
* Integrate at 4 sub-steps per frame, `dt ≤ 1/30 s`. Settle when `|x − target| < 0.25 pt` and `|v| < 2 pt/s`.
* Animated axes: `w, h, r (bottom radius), rt (top radius), y (card offset), nw (notch width), dh (tear strand)`.

**CSS fallback** (used for things like the bubble and the Orbit dial): `linear(0, .006, .025 2.8%, .101 6.1%, .539 18.9%, .721 25.3%, .849 31.5%, .937 38.1%, .968 41.8%, .991 45.7%, 1.006 50.1%, 1.015 55%, 1.017 63.9%, 1.001 85.9%, 1)`, otherwise `cubic-bezier(.3, 1.25, .5, 1)`.

## 2. Content transitions

Content is laid out at the **target** size and revealed by the growing shape. It never reflows during the morph.

| Effect | Spec |
| --- | --- |
| **Matched geometry** | Elements present in both states (album art, waveform, time, provider badge, file stack, timer glyph) fly from old to new position: translate + uniform scale (`oldH / newH`), 600 ms, spring easing. |
| **Unmatched shared element** | Fades in from `opacity 0, blur 4, scale 0.6`, 480 ms, 90 ms delay. |
| **New content** (`fx`) | Fades in from `opacity 0, blur 6, scale 0.92`, 420 ms, 100 ms delay, `cubic-bezier(.2,.8,.2,1)`. |
| **Old content** (ghost) | Stays on top and blurs out to `opacity 0, blur 6, scale 0.96`, 200 ms ease-out. |
| **Rolling digits** | Only changed characters animate, from `translateY 55%, scale 0.7, blur 3`, 420 ms, slight overshoot. |
| **Icon swaps** (play ↔ pause, mute) | Pop from `scale 0.4`, 320 ms, overshoot. |

Matched pairs, which morph across all states:

```
music-art   compact 18pt ⇄ expanded 64pt ⇄ bubble 16pt
music-wave  compact ⇄ expanded
timer-time  compact digits ⇄ 36pt readout
timer-icon  compact ⇄ bubble ⇄ "Timer done" alert
call-icon   incoming badge ⇄ compact badge ⇄ live card badge ⇄ bubble
call-time   compact ⇄ live card
shelf-stack compact stack ⇄ expanded file row ⇄ bubble
```

## 3. Melt (metaball)

The island, the notch, the bubble and the tear strand all sit in one layer that is **blurred, then alpha-thresholded**. Shapes closer than ~10 pt fuse, so they melt into and out of each other.

* **Web:** SVG filter `feGaussianBlur stdDeviation=5`, then `feColorMatrix` alpha row `0 0 0 20 −9`.
* **SwiftUI:** `Canvas` with `.addFilter(.alphaThreshold(min: 0.5))` + `.addFilter(.blur(radius: 5))` (see 07).
* Keep text and controls **outside** the filtered layer so they stay crisp.

Melt moments:

* Bubble splitting off and merging back (bubble `left` springs over 750 ms).
* The expanded card detaching from the notch, and re-attaching on close.
* Tearing a card off (strand), see 06.

## 4. Micro-interactions

| Interaction | Spec |
| --- | --- |
| Press | Island `scale 0.96` in 120 ms, springs back over 350 ms |
| Hover (Mac) | Compact grows +16 × +3 pt with the width spring |
| Drop zone pull | Orbit grows from 210 to 250 pt as a file approaches (proximity radius 150 pt) |
| Progress rings | Fill over 0.9–1.6 s, `cubic-bezier(.4,0,.2,1)`; check pops at the end |
| Charging bar | Sweeps from 10% to the level over 0.8 s |

## 5. Reduced motion

When the system asks for reduced motion:

* Springs snap instantly.
* No matched geometry, no blur.
* Alerts still appear but simply cross-fade.

## 6. Don'ts

* No pulsing halos, wobbling or "breathing" avatars.
* No fixed-duration resize animations.
* Never animate the hardware notch itself. It is always the real notch (145 × 26 design points on the M5 Air), black, still.
