# 04 · Activities

Each activity is designed in three presentations: **compact** (beside the camera), **minimal** (bubble) and **expanded** (detached card).

---

## Music

**Compact:** 18 pt artwork · waveform in the colour sampled from the cover (see [09](09-ambient.md)).
**Minimal:** 16 pt circular artwork.

**Expanded (440 × 206, radius 38):**

```
┌──────────────────────────────────────────────┐
│ ┌──────┐  Low Tide                     ||||| │  ← waveform (cover colour)
│ │ art  │  Lumen Coast                        │
│ └──────┘  AirPods Pro                        │  ← current output
│ ==============o----------------------------- │  ← draggable scrubber
│ 0:50                                  −2:43  │
│  like    prev    ( pause )    next   output  │
└──────────────────────────────────────────────┘
```

* **Backdrop:** the ambient `wash` with the cover as its image (blurred 34 pt, saturation 1.7, 55% opacity) and the sampled cover colour as its tint. Every track looks different because every cover is different; see [09-ambient.md](09-ambient.md).
* **Art:** 64 pt, 14 pt radius, shadow `0 8 20 rgba(0,0,0,.45)`.
* **Scrubber:** 6 pt track, `rgba(255,255,255,.22)` with a white fill. It thickens to 1.4× on hover. Click or drag to seek, arrow keys ±5%.
* **Controls:** a symmetrical row of five. Play is a 52 pt white disc with a black glyph; the others are 44 pt. Like turns pink when on. Output cycles through devices and updates the line under the artist.

---

## Timer

**Compact:** orange timer glyph · rolling countdown.
**Expanded (400 × 80):** pause/resume (orange tint disc) and cancel (grey disc) on the left; the `Timer` label and a 36 pt orange readout on the right. Behind it, an orange `fill` level drains with the time left and loses its colour when paused.
**Done:** a 2.3 s compact alert, `Timer · Done`.

---

## Calls

### Providers

| Provider | Colour | Glyph | Video | Screen share | Example |
| --- | --- | --- | --- | --- | --- |
| FaceTime | `#30D158` | phone | — | — | Maya Chen · FaceTime Audio |
| WhatsApp | `#25D366` | phone | — | — | Ravi Patel · voice call |
| Google Meet | `#00A389` | video | Yes | Yes | Design Review · 4 people |
| Discord | `#5865F2` | headset | — | Yes | #late-night · Island Club |
| Zoom | `#2D8CFF` | video | Yes | Yes | Weekly Sync · 3 people |
| Microsoft Teams | `#7B83EB` | video | Yes | Yes | Product Standup · 5 people |
| Slack huddle | `#E01E5A` | headset | — | Yes | #product huddle |

New providers only need a colour, a glyph and the video/share capabilities. Layouts don't change.

### Incoming (440 × 88)

```
┌─────────────────────────────────────────────┐
│ (AS)(LP)#  Google Meet · 4 people  (no)(yes)│
│            Design Review                    │
└─────────────────────────────────────────────┘
```

* 1:1 calls show a single 48 pt avatar. Group calls stack two 40 pt avatars.
* Provider badge (20 pt) on the avatar's corner, on a black 2 pt plate.
* Decline: red 46 pt disc. Accept: green 46 pt disc with a video glyph for video calls.
* Opens automatically and can't be dismissed by clicking outside.
* Answering collapses to compact; the badge flies into the compact lead.

### Live: three sizes (drag the grip to resize)

A 36 × 4 pt grip sits centred at the bottom of every live card.

* **Drag down** to grow, **drag up** to shrink. The card follows with a rubber band, then snaps to the nearest size.
* **Click** the grip to cycle small → medium → large.

**Small (420 × 88):** a single row. Avatars, title, then `badge · provider · time` on the left; mute and end on the right.

**Medium (400 × 194), the default.** Fully centred and symmetrical:

```
┌──────────────────────────────────────┐
│            (AS)(LP)(KI)(+1)          │  44 pt avatars, speaker ringed
│             Design Review            │  17 Semibold
│        # Google Meet · 0:12          │  13 Medium, time in provider colour
│                                      │
│    (mic)  (cam)  (share)  (END)      │  4 × 52 pt, gap 18, END is red
│                 ────                 │  resize grip
└──────────────────────────────────────┘
```

The second and third buttons adapt to what the provider supports, so the row always has four:

| Capability | Button 2 | Button 3 |
| --- | --- | --- |
| Video | Camera on/off (white when off) | — |
| Audio only | Speaker | — |
| Screen share | — | Share (provider colour when active) |
| No sharing | — | Message |

**Large (440 × 314):**

* **Top bar:** title on the left, `badge · provider · time` on the right.
* **Tiles:** a 2 × 2 grid with 8 pt gaps. Each tile is the person's gradient under a 30% black overlay, with 26 pt initials and their first name bottom-left. The speaker's tile gets a 2.5 pt provider-colour inner border.
* **1:1 calls:** two tiles, them and **You**. Your tile reads `Muted` when you're muted.
* **Controls:** the same row as medium.

**Compact:** provider badge + duration (provider colour) · waveform (provider colour, flat when muted).
**Minimal:** provider badge, 16 pt.

**Speaking indicator:** rotates through participants (2.2 s each, with one slot for "you"). A static ring fades in on the speaker. Never scale or pulse avatars.

---

## Shelf

* **Compact:** stack of the last two files (the second rotated 8°) · `N items`.
* **Expanded (420 × 146):** a header (`Drag all` pill with a mini stack · `Shelf` centred · `Clear` pill), then a row of up to four 82 pt tiles. Each tile has an icon or thumbnail and the file name, truncated.
* **Ambient:** one colour blob per file kind, plus the newest image.
* **Clear** returns desktop files to their original positions.
* Files arrive from Orbit's centre, one at a time or as a whole selection.
* **Taking files out:** pull down on the compact Shelf for everything, or drag a single tile out of the expanded card. See [10-hand-off.md](10-hand-off.md).

---

## Alerts

See the table in 02. Rules:

* An alert expands with the growing spring, holds, then morphs back into whatever was there.
* Progress-based alerts (AirDrop, WhatsApp, tools) switch their caption at 1.7 s and pop a check at 1.85 s.
* Tool cards show the file being transformed, and send cards show the file flying into its recipient. See [09-ambient.md](09-ambient.md).
* Charging fills the pill with green to the battery level.

---

## Round 4 changes

### Seeking (music and video)

* The track is a 16 pt hit area around a 6 pt bar (9 pt while hovered).
* **Hover:** a lighter ghost fill runs to the pointer, a 14 pt knob appears, and a bubble above shows the exact time you'd land on. For video, the bubble also shows that frame (112 × 46, 7 pt radius).
* **Click** jumps straight there. **Drag** scrubs: the readouts follow the pointer and playback seeks once, on release.
* **Keyboard:** arrow keys step ±5 s.

### Video (440 × 334, radius 38)

* A 160 pt frame with a 24 pt radius and a source badge (YouTube, Netflix, local), then the title and channel, the scrubber, and five controls: captions · back 10 · play · forward 10 · picture in picture.
* **Compact:** a 30 × 17 frame thumbnail and the remaining time in the colour sampled from the frame.
* **Ambient:** the frame, pre-blurred.

### Calls resize freely

* Drag the left or right edge, the bottom edge, or a bottom corner. The card stays centred, so both sides move together. Limits are 320–640 × 100–440, with a rubber band past them that springs back on release.
* **Layout follows the height:** under 150 pt it's a row; 150–280 pt a centred stage; above that, a tile grid. In the grid, tiles flex from 170 pt, and up to six show once the card is wider than 520 pt.
* **Stage:** a symmetric avatar group. Two people sit side by side; three or more get one 52 pt face in the middle, 36 pt faces either side, and a `+N` chip. Below it: the title, a provider-tinted capsule with the time, and controls whose spacing grows with the width. Spare height is split evenly above and below the group.
* Resize handles appear only on hover (3 pt bars, corner arcs), so there's never a permanent grip.

### Charging

`320 × 26` pill. A glowing green bolt disc and `Charging` on one side; the percentage counting up and the battery on the other. A green level fills behind it to the battery level, and one sheen runs through the level.

### Symmetry rules (apply everywhere)

* Every row card has a 46 pt art box on the leading side and a 46 pt element on the trailing side. The side inset equals the vertical inset: `(height − 46) / 2`.
* Leading art always sits on a 46 pt glass plate (radius 14), or is a 46 pt tile itself (tool previews, radius 12). Badges sit on the bottom-right corner, with a 2 pt black ring.
* Progress rings and battery rings are 46 pt.
* Multi-file previews fan symmetrically: ±9°, ±5 pt.
* **Merge PDFs:** three pages fanned at −14°, 0° and +14° fold into one at 80% of the run, then the result pops 1.14×.

### Controls

Glass: a vertical gradient from 20% to 7% white, a 1 pt top highlight, a bottom shade, and a soft drop shadow. Red and green get a glossy gradient and a coloured glow. The play disc glows faintly in the current art colour.

---

## Round 5 changes

### Calls: seven designed layouts (replaces free resize)

Dragging an edge or corner never leaves a call at an in-between size. The card **snaps live** to whichever designed layout is nearest the size you've dragged to (normalised distance over 640 × 440), while a dashed outline follows your hand. Let go and the outline disappears.

| Layout | Card (pt) | Arrangement |
| --- | --- | --- |
| Row | 420 × 88 | Faces · title + time · mute, end |
| Square | 290 × 270 | Compact stage: group, title, capsule, four controls |
| Stage | 400 × 194 | Default. Symmetric group, title, capsule, controls |
| Wide | 620 × 130 | One line: faces · title + capsule · four controls |
| Tall | 290 × 430 | Portrait: up to three tiles stacked, controls below |
| Grid | 440 × 314 | 2 × 2 video tiles |
| Theater | 640 × 400 | Up to six tiles, 3 × 2 |

### Call ended

Hanging up (or declining) mirrors answering: the provider badge and the time fly out of the card into a 300 × 26 pill (`Call ended` or `Declined`, with the duration in red). It holds for 2.3 s, then the island settles.

### Shelf

No colour wash. Files stand on a 5 pt glass ledge (a 22% to 5% white gradient, a top highlight and a soft shadow), centred, and lift 4 pt on hover. The header reads `Shelf` with a count chip, between `Drag all` and `Clear`.
