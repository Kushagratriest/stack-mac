# 05 · Orbit: the tool dial

Orbit is Isle's take on a radial file menu (inspired by Capricorn). Bring any file to the notch and the island **morphs into a circle** with tools for that file type around its rim. The dial turns as you move around it.

## Opening

| Trigger | Behaviour |
| --- | --- |
| Drag a file toward the notch | The island senses it within 150 pt and grows from 210 to 250 pt in diameter as the file gets closer. Tools light up once it is >60% open. |
| Hover a file and press **⌃⇧** (Control + Shift) | Opens fully, straight away. The pointer picks a tool; click to run it. |
| Drag a real file from Finder or Explorer | Same as dragging. The tool set is chosen from the file's MIME type while it's still in the air. |

**Closing:** drop or click outside the dial, press `Esc`, or drag the file more than 30 pt past the rim.

## Geometry

```
              notch (145 × 26)
                 ─────
           10 pt gap
            ╭──────────────╮      Diameter D = 250 (210 while approaching)
         ╭─ ticks ring (inset 15) ─╮
        ●  tool 1 (42 pt)           ●   tools on radius D/2 − 42
      ●       ╭────────────╮          ●
      ●       │  file icon │          ●  core: 116 pt circle
      ●       │ Tool name  │          ●  Center = "Keep on Shelf"
        ●     │ file.pdf   │        ●
         ╰──  ╰────────────╯   ──╯
            ╰── comet rim (inset 5, 2.5 pt) ──╯
```

* The card is a **circle**: width = height = D, radius = D/2. It detaches 10 pt below the notch like every expanded card.
* Tools are evenly spaced, `360° / n`, with the first at the top. Icons stay upright.
* **Dial sway:** the ring rotates by `sin(pointerAngle) × 22°` with the spring, so it turns toward where you're heading.
* **Picking:**
  * Inside 52 pt of the centre → **Shelf**.
  * Otherwise → the tool nearest to the pointer's angle.
  * More than `D/2 + 30` away → nothing is picked.

## Visual layers (bottom to top)

1. Black disc (the island).
2. **Comet rim:** a conic gradient in the active tool's colour, masked to a 2.5 pt ring, spinning every 3 s. 45% opacity at rest, 100% when a tool is picked.
3. **Tick dial:** 60 hairline ticks (`rgba(255,255,255,.16)`), masked to a 5 pt ring, spinning backwards every 60 s.
4. **Tools:** 42 pt discs at `rgba(255,255,255,.08)`. Active: scale 1.24, filled with the tool colour, glow `0 0 22` at 65%.
5. **Core:** 116 pt disc with a radial white wash. It shows the file icon, the picked tool's name (re-animates on change) and the file name. It brightens and scales 1.06 when Shelf is picked.

Opening animation: tools pop in from `scale 0.2 + blur 4` with 35 ms stagger. The core pops with them.

## Tool sets

| File type | Tools (clockwise from the top) |
| --- | --- |
| Image | Compress · Upscale 4× · Remove background · Make wallpaper · Make PDF · AirDrop · WhatsApp · Share |
| PDF | Compress · Merge PDFs (2+ files) · Split pages · Export images · Sign · AirDrop · WhatsApp · Share |
| Archive | Extract · Compress · AirDrop · WhatsApp · Share |
| Audio | Compress · Trim · Transcribe · AirDrop · WhatsApp · Share |
| Video | Compress · Trim · Make GIF · Transcribe · AirDrop · WhatsApp · Share |
| Other | Make PDF · Compress · AirDrop · WhatsApp · Share |
| Mixed selection | Make archive · Make PDF · AirDrop · WhatsApp · Share |

| Tool | Colour | SF Symbol |
| --- | --- | --- |
| Compress | `#FF9F0A` | `arrow.down.right.and.arrow.up.left` |
| Upscale | `#BF5AF2` | `sparkles` |
| Remove background | `#64D2FF` | `wand.and.stars` |
| Make wallpaper / Export images / Make GIF | `#30D158` / `#30D158` / `#BF5AF2` | `photo` |
| Make PDF | `#FF453A` | `doc` |
| Merge | `#FF375F` | `arrow.triangle.merge` |
| Split / Trim | `#FFD60A` | `scissors` |
| Sign | `#7D7AFF` | `signature` |
| Extract | `#FFD60A` | `archivebox` |
| Transcribe | `#64D2FF` | `text.bubble` |
| AirDrop | `#0A84FF` | `antenna.radiowaves.left.and.right` |
| WhatsApp | `#25D366` | WhatsApp brand glyph (bundled asset) |
| Make archive | `#FF9F0A` | `archivebox` |
| Share | `#98989D` | `square.and.arrow.up` |

## After a drop

1. The file's drag image flies into the dial's centre and shrinks to 20% over 300 ms (ease-in).
2. The dial morphs into a **result card** (384 × 72):
   * A live preview of the file being transformed: a scan line wipes the result over the original (see [09](09-ambient.md#tool-preview)).
   * A caption, `Working on Hero Shot.png…`, switching to the result, e.g. `Upscaled to 4096 × 2304`.
   * A progress ring in the tool colour that fills, then pops a check.
3. The card holds for 3.4 s, then the island returns to its previous state.

**Centre drop** → the files move to the Shelf. **AirDrop / WhatsApp** → the send card.

Several files open the same dial with a fanned stack in the centre. See [10-hand-off.md](10-hand-off.md#orbit-with-several-files).

## Engineering notes

* Tools are plug-ins: `{ id, label, symbol, colour, accepts: [UTType], run(urls) async -> Result }`.
* Run tools off the main thread and report progress to the ring. If one takes longer than 3.4 s, keep the result card up and switch the ring to determinate progress.
* Hooking into Capricorn: register Capricorn's actions as Orbit tools so both share one engine. ⌃⇧ then opens the same dial in either app.

## Result cards: one identity per tool

Tool results no longer share a generic progress ring and check. Each card is `[46 pt picture of the work] [title / result line] [result number]`. Behind it sits a faint pattern of the tool's own, faded in from the right, and a 2 pt progress line runs centred along the bottom edge. While working, the number slot counts `0–100%`; at 1.8 s it rolls into the result.

| Tool | Picture | Pattern | Result line | Number |
| --- | --- | --- | --- | --- |
| Compress | Clamps close in, the file shrinks to 62% | Stripes squeeze from 14 to 5 pt | `12.4 MB → 4.0 MB` | `−68%` |
| Make archive | Same squeeze on the stack | Squeeze | `3 files → Name.zip` | `−41%` |
| Upscale | A 9 × 9 blocky copy wiped to sharp by a scan line | Pixel grid | `1024 × 576 → 4096 × 2304` | `4×` |
| Remove background | Subject wiped onto a checkerboard | Checker | `Subject kept, background gone` | `PNG` |
| Make wallpaper | Image drops into a tiny screen with a menu bar | Glow | `Filled on every display` | `Set` |
| Make PDF | Image wiped onto a white page with a folded corner | Ruled | `Name → Name.pdf` | `N pp` |
| Merge PDFs | Three pages fold into one, then pop | Ruled | `3 PDFs → Name merged.pdf` | `3→1` |
| Split pages | One page fans out into three | Ruled | `Name.pdf → 6 files` | `6 pp` |
| Export images | The page fans out into photos | Grid | `6 pages → PNG, 300 dpi` | `6` |
| Sign | A signature draws itself in ink | Ruled | `Signed on page 4 · Name` | `p. 4` |
| Extract | Files pop out of the archive in an arc | Glow | `Name.zip → Name/` | `24` |
| Trim | Handles close on a waveform; the outside dims | Waveform | `3:12 → 0:30` | `0:30` |
| Transcribe | Text lines type in one by one | Ruled | `Name → Name.txt` | `412 w` |
| Make GIF | Three frames flash in sequence, with a GIF tag | Grid | `0:08 · 24 fps → 2.1 MB` | `GIF` |
| Share | Link disc pops | Glow | `isle.link/r8k2` | `Copied` |

Send cards follow the same rule: AirDrop has radar rings and WhatsApp a dot pattern, and the ring counts to 100 then turns into the recipient (Maya's avatar, or the AirDrop mark) instead of a check.
