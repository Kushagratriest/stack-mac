# 01 · Foundations

## Colour

The island itself has exactly one colour: **`#000000`**. It must match the display bezel so hardware and interface read as one object. Never add a gradient, border or glow to the notch-attached shape.

Detached and pinned cards may carry a hairline and shadow so they read against the desktop:

| Token | Value | Use |
| --- | --- | --- |
| `island.surface` | `#000000` | Every island shape |
| `island.hairline` | `rgba(255,255,255,0.09)` 0.5 pt inset | Detached/pinned card edge |
| `island.shadow` | `0 18 40 -12 rgba(0,0,0,0.55)` | Detached card |
| `island.shadow.pinned` | `0 26 50 -14 rgba(0,0,0,0.6)` | Pinned card |
| `text.primary` | `#FFFFFF` | Titles |
| `text.secondary` | `rgba(235,235,245,0.6)` | Subtitles, times |
| `text.tertiary` | `rgba(235,235,245,0.5)` | Output device, file names |
| `control.fill` | `rgba(118,118,128,0.34)` | Neutral round buttons |
| `control.fill.on` | `#FFFFFF` (glyph `#000`) | Toggled-on state (muted, camera off) |

### Semantic tints (Apple system colours, dark appearance)

| Token | Hex | Used by |
| --- | --- | --- |
| `tint.orange` | `#FF9F0A` | Timer |
| `tint.green` | `#30D158` | Charging, FaceTime, accept |
| `tint.red` | `#FF453A` | Decline, end call |
| `tint.blue` | `#0A84FF` | AirDrop |
| `tint.indigo` | `#7D7AFF` | Focus |
| `tint.pink` | `#FF375F` | Liked song |

**Content tints.** Music uses a colour sampled live from the current cover; no track colour is ever hard-coded (see 09). Calls use the provider's brand colour (see 04). Orbit tools each carry their own colour (see 05). A tint colours glyphs, digits and waveforms. Expanded cards and alerts may also carry a soft ambient field in their tint (see 09), but the compact pill stays pure black.

## Typography

System font only: **SF Pro** on macOS, **Segoe UI Variable** on Windows. Digits always use tabular figures (`font-variant-numeric: tabular-nums` / `.monospacedDigit()`).

| Role | Size / weight | Example |
| --- | --- | --- |
| Compact label | 12.5 / Semibold | `0:29`, `Charging` |
| Card title | 15–17 / Semibold | `Low Tide`, `Design Review` |
| Card subtitle | 13 / Medium | `Lumen Coast` |
| Micro | 10–11 / Medium | Times under the scrubber, output device |
| Timer readout | 36 / Regular, −0.02 em | `0:29` |
| Tile initials | 26 / Semibold | `KI` |

## Geometry

* **Compact** stays exactly `BAR` tall and only grows sideways. Content sits in two columns on either side of a `NOTCH`-wide empty centre.
* **Detached cards** have fully rounded corners: 28–38 pt (exact values in 02), never more than half the card height. Orbit is a full circle.
* **Concave shoulders** (7 pt radius) join the notch's top corners to the bezel.
* **Padding** inside cards is 16–22 pt horizontally and 16–20 pt vertically.
* **Round buttons** are 44 pt (row cards) or 52 pt (centred call controls). The hit target is never under 44 pt.

## Iconography

Glyphs follow SF Symbols. On macOS, use the real symbols:

| Use | SF Symbol |
| --- | --- |
| Play / pause | `play.fill` / `pause.fill` |
| Skip | `backward.fill` / `forward.fill` |
| Timer | `timer` |
| Call / end | `phone.fill` / `phone.down.fill` |
| Video / off | `video.fill` / `video.slash.fill` |
| Mute | `mic.fill` / `mic.slash.fill` |
| Share screen | `rectangle.on.rectangle` |
| AirDrop | `antenna.radiowaves.left.and.right` |
| Shelf | `tray.and.arrow.down` |
| Orbit tools | `arrow.down.right.and.arrow.up.left`, `sparkles`, `wand.and.stars`, `photo`, `doc`, `scissors`, `signature`, `square.and.arrow.up` |

**Provider badges** are a rounded square (radius 30% of size) in the brand colour with a white generic glyph. Use brand colours only. Don't use third-party logos without permission.

## Avatars

* Circle with a two-stop vertical gradient and white initials at 36% of the diameter.
* Stacks overlap by 12 pt, with a 2 pt black separator ring.
* Show at most 3 avatars, then a `+N` chip (`#2C2C2E`).
* **Speaking** = a 2 pt ring in the provider colour that fades in over 0.3 s. No scaling, no pulsing halos.
