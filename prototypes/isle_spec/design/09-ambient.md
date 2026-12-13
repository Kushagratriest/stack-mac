# 09 · Ambient colour

Every card borrows its colour from whatever it is showing. Nothing is tinted with a fixed token unless the content itself is that colour (a timer is orange, charging is green).

Compact pills **never** get ambient colour. They sit beside the camera and must read as part of the hardware: pure black.

## Layer

One layer, `Ambient`, sits under the content of every expanded card and every transient alert. It belongs to the state, not to the island, so when one state morphs into another the old tint blurs out with the old content and the new one fades in (600 ms, ease-out). Tints cross-fade; they never snap.

```
island-clip (rounded, clips everything)
 ├─ ambient            ← colour field, image, level or beam
 │   └─ ::after        ← legibility gradient, black 4% → 46%, top to bottom
 └─ content
```

## Modes

| Mode | Used by | What it draws |
| --- | --- | --- |
| `wash` | Music, calls, Shelf, Focus, Timer done, AirPods | Two radial fields: colour A at 40% from the top-left corner, colour B at 24% from the bottom-right. Optional image blurred 34 pt at saturation 1.7 and 55% opacity. Optional blobs, one per item. |
| `fill` | Timer, Charging | A liquid level from the leading edge: width = level × card width. Gradient from 6% to 30% of the tint, with a 1.5 pt meniscus in the full tint and a 14 pt glow. The level animates in from 0 over 1 s and tracks changes linearly. |
| `beam` | AirDrop, WhatsApp, tools | A `wash` plus one light sweep (38% tint, 100° angle) crossing the card in 1.6 s, synced to the progress ring. |

## Sources

| Card | Colour A | Colour B | Image / level |
| --- | --- | --- | --- |
| Music | Sampled from the cover | Same | The cover |
| Timer | Orange `#FF9F0A` | | Level = time left. Paused: saturation 0.1, 55% opacity |
| Charging | Green `#30D158` | | Level = battery |
| Call (ringing or live) | Provider colour | Caller's avatar colour | |
| Shelf | Colour of the newest file's kind | Second newest | Newest image thumbnail; one blob per file |
| Focus | Indigo when on, grey when off | | |
| AirDrop | Blue `#0A84FF` | | First image being sent |
| WhatsApp | Green `#25D366` | | First image being sent |
| Tool | Tool colour | | The file being processed |

## Sampling a cover

Never hard-code a track colour. Sample it from the artwork when it changes:

1. Downscale the artwork to 24 × 24.
2. Weight each pixel by `saturation² × brightness^1.5`, so vivid highlights win over murky shadows.
3. Take the weighted average and convert to HSL.
4. Clamp saturation to 55–95% (after a 1.25× boost) and set lightness to 72%, so it always reads on black.
5. Cache by artwork identity.

The sampled colour drives the waveform and the music wash. Before sampling finishes, use white.

```swift
// macOS: CoreImage gives you a fast average, but weight it yourself to avoid mud.
func accent(for image: CGImage) -> NSColor {
    let ctx = CGContext(data: nil, width: 24, height: 24, bitsPerComponent: 8,
                        bytesPerRow: 96, space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: 24, height: 24))
    let px = ctx.data!.bindMemory(to: UInt8.self, capacity: 24 * 24 * 4)
    var r = 0.0, g = 0.0, b = 0.0, total = 0.0
    for i in stride(from: 0, to: 24 * 24 * 4, by: 4) {
        let R = Double(px[i]), G = Double(px[i+1]), B = Double(px[i+2])
        let mx = max(R, G, B), mn = min(R, G, B)
        let s = mx > 0 ? (mx - mn) / mx : 0
        let w = s * s * pow(mx / 255, 1.5) + 0.0005
        r += R * w; g += G * w; b += B * w; total += w
    }
    var h: CGFloat = 0, s: CGFloat = 0, l: CGFloat = 0
    NSColor(red: r / total / 255, green: g / total / 255, blue: b / total / 255, alpha: 1)
        .getHue(&h, saturation: &s, brightness: &l, alpha: nil)
    return NSColor(hue: h, saturation: min(0.95, max(0.55, s * 1.25)), brightness: 0.95, alpha: 1)
}
```

On Windows, `Windows.Graphics.Imaging.BitmapDecoder` with a 24 × 24 `BitmapTransform` gives you the same pixel buffer.

## Tool preview

Tool result cards show the **file itself** being transformed, not just a badge:

* A 58 × 46 tile with an 11 pt radius. The "before" image is underneath and the "after" image sits on top, revealed by a left-to-right wipe (`clip-path`) over 1.6 s.
* A 2 pt white scan line with a glow in the tool colour rides the wipe edge, then fades.
* A 20 pt badge in the tool colour, with the tool glyph, sits on the bottom-right corner with a 2 pt black ring.
* Several files: a second tile peeks out behind, rotated −9°.

| Tool | Before | After |
| --- | --- | --- |
| Upscale | Blurred 2.4 pt, desaturated | Sharp, saturation 1.3, contrast 1.1 |
| Remove background | Original | Subject on a checkerboard |
| Compress | Full tile | Inset tile with a hairline: visibly smaller |
| Make wallpaper | Original | Saturation 1.35, brightness 1.08 |
| Make PDF (image) | Original | Image on a white page |
| Non-image files | Greyscale icon | Icon on a tool-tinted plate |

## Send card

AirDrop and WhatsApp share one card (384 × 72):

* **Art:** the file (or a fan of two) with the recipient badge on its corner: the AirDrop glyph on a blue disc, or the contact's avatar ringed in WhatsApp green.
* **Motion:** at 72% of 1.9 s the files shrink into the badge, then the badge grows 1.55× into the middle. The file has arrived.
* **Caption:** `Sending to Maya’s iPhone…` → `Sent to Maya’s iPhone`, or `Sending to Maya Chen…` → `Delivered to Maya Chen`.
* **Ring:** in the destination colour, then a check.

## Performance

* Never use a live CSS `blur()` on the backdrop. The island resizes every frame and the blur re-renders with it, which is what made the Windows preview stutter. Blur each image once into a 64 × 64 bitmap and scale it up; it looks the same and costs nothing.
* Tints are registered colour properties (`--a1`, `--a2`, `--art`, `--vid`) and transition over 0.8 s. A track change cross-fades the old backdrop out over the new one, so it never blinks to black.
* Natively, use the same approach: on macOS, a downsampled `CIGaussianBlur` result cached as a `CGImage`; on Windows, a pre-blurred `SoftwareBitmap` instead of a live `GaussianBlurEffect`.

## Edge glow

While something is playing (music, video, or a live call shown as a compact pill), the island's rim glows softly in its colour: an 18 pt outer glow at 42% plus a 2 pt hairline at 55%, breathing between 60% and 100% opacity over 3.6 s. It turns off when playback pauses.

## Rim

Detached and floating cards get a 1 pt gradient rim: 22% white at the top, fading to 4% by the middle and 8% at the bottom, like light catching glass. Attached pills never get a rim; they meet the bezel.
