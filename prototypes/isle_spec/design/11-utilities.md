# 11 · Utilities: miniplayer, notifications, share, clipboard, downloads

## Miniplayer

Pop the video out of the notch (the picture-in-picture button on the video card, or the Miniplayer chip). The notch hands the video to its own floating window.

* **Size:** 16:9 locked, **280 pt minimum, 70% of the screen width maximum**.
  * Resize from any edge or corner, or pinch on the trackpad (Ctrl + scroll with a mouse).
  * The opposite side stays put; edges resize around the centre line. Past the limits it rubber-bands, then springs back.
  * A `Medium · 480 × 270` readout shows while sizing.
  * On release it settles onto Small 320, Medium 480 or Large 640 if within 24 pt; otherwise it stays exactly where you left it.
  * Double-click steps Small → Medium → Large.
* **Move:** drag anywhere on the picture. On release, within 90 pt of a side or 70 pt of the top or bottom, it settles against that edge (12 pt from the sides, clear of the menu bar and the Dock or taskbar). Spring `0.45 s`.
* **Controls:** appear on hover over a top and bottom scrim. Top: back to notch · title · enlarge · hide controls · close. Middle: back 10 · play · forward 10. Bottom: the scrubber, with frame previews.
* **Clean mode:** the eye button hides everything; hovering then shows only the eye.
* **Back to notch** reopens the video card; **close** stops the video.

### Will Netflix and other apps allow it?

* **Use the system's own picture-in-picture, don't capture the screen.** DRM video (Netflix, Disney+, Prime) shows up black in screen capture, so Isle must never record the screen. Instead, Isle drives the player's own PiP and draws only the frame and controls around it.
* **macOS, native apps and Safari:** `AVPictureInPictureController` and Safari's PiP work with protected video on most services. Isle detects the PiP window (Accessibility API) and re-skins and positions it.
* **Chrome, Edge and Arc:** a small companion extension calls `video.requestPictureInPicture()` (or Document PiP for custom controls) and reports position and duration to Isle over native messaging. Netflix in Chrome allows PiP through the extension route.
* **YouTube, local files and anime sites without DRM:** Isle can play the stream itself (`AVPlayer` / `MediaPlayerElement`) for full control.
* **Windows:** Edge and Chrome PiP work the same way. Native apps use `ApplicationView.TryEnterViewModeAsync(CompactOverlay)` when they support it.
* **Controls:** play, pause and seek go through `MediaRemote` on macOS and `GlobalSystemMediaTransportControlsSession` on Windows, so the buttons work whichever app owns the video.

### The video card in the notch

Drag its left or right edge (both sides move, so it stays centred), its bottom edge, or a bottom corner. Widths run from 380 to 60% of the screen (716 on the 13-inch Air). The frame keeps its shape (`(width − 28) × 160/412`) and the controls stay put. On release it settles onto 440, 560 or 680 if within 20 pt.

## Notifications

Messages, mail and coding agents arrive as a 420 × 98 card under the notch.

* **Layout:** a 46 pt face with a corner app badge (agents get a plate tinted in their colour instead of a face) · name, thread or subject, time · two lines of text · a 46 pt glass reply button. A faint glow of the app colour sits in the top-left corner.
* **Timing:** it stays 6.5 s, longer while you hover it, and indefinitely while you reply. If more are waiting, a `+N more` chip skips to the next.
* **Reply (420 × 176):** the card grows a field (Enter sends, Esc backs out). Agents (Claude Code, Antigravity) also offer their likely answers as one-tap chips. Sending morphs into a `Replied` pill.
* **Sources:** macOS notification database plus app APIs where available (Discord bot / RPC, Gmail and IMAP push, WhatsApp via its desktop app's notifications). For agents, a tiny local HTTP or MCP endpoint lets Claude Code, Antigravity or any CLI post "done" or "needs input" and receive the reply text.

## Share sheet

Orbit's Share opens a 460 × 132 sheet in the island: the file, a Cancel pill, and six 46 pt app icons (AirDrop · Messages · Mail · WhatsApp · Discord · Copy link) that cascade in 40 ms apart. Picking one runs the send card for that destination; Copy link runs the Share result (`Copied`).

## Clipboard

* **Screenshots go to the clipboard, not the desktop.** A white shutter flash plays, then a `Screenshot · In Clipboard` pill appears.
* **⌘⇧V (Ctrl+Shift+V on Windows)** opens a 480 × 180 strip of the last five items: screenshots, links (favicon and domain), code (monospace, warm yellow), colours (a swatch and hex) and text. Each tile shows its source app and age.
* **Click** a tile to copy it again (a `Copied` pill appears, with a snippet). **x** forgets one item; **Clear** forgets everything. Screenshots also get an Orbit button, to upscale or send them straight away.

## Downloads

* **Compact:** a progress ring, the count, and the overall percentage in blue.
* **Expanded (440 × 194):** a row per file with an icon, name, bar, size, speed and time left, plus pause and cancel.
* **Done:** the file moves onto the Shelf, and a `Downloaded · On Shelf` pill appears.

## System

### Volume, brightness, keyboard light

* **Replaces the system box in the middle of the screen.** It's a 345 × 26 pill attached to the notch: the glyph on one side, a 96 × 7 bar on the other (10 pt tall on hover, with a 16 pt hit area).
* **Adjust it:** drag or click the bar, scroll over the pill, or use the arrow keys (1/16 steps, like the keys).
* **Timing:** it stays 1.6 s after the last change, longer while hovered.
* **Volume at 0** switches to the muted speaker.
* **Native:**
  * macOS: hide the system HUD (as other notch apps do, via `NSEvent` media-key monitoring plus `CoreAudio` and `DisplayServices`).
  * Windows: hook the media keys, and suppress the flyout through the `SystemMediaTransportControls` / brightness APIs.

### Camera and mic in use

* **Compact:** the app's badge, plus a green dot for camera and an orange dot for mic (the macOS colours).
* **Open (460 × 88):** "Zoom is using your camera and mic", with two 46 pt buttons that cut each one off. Cutting both closes the activity with a `Cut off` pill.
* **Native:** Core Media IO for camera in use, Core Audio for mic in use. Cutting off asks the app to stop (AppleScript or app integration) or, as a last resort, mutes the input device.

### Device batteries

Hover the idle notch for 0.5 s. A 460 × 116 strip shows AirPods, iPhone, Watch and Mouse as 46 pt rings with the device glyph inside, the percentage below, and a green bolt badge when charging. At 20% or below a level turns red.

### Lyrics

The quote button on the music card swaps the metadata for the current line, in the cover's sampled colour and rolling in with a blur. The track sits above in small type, and the next line waits below at 35% white.

### Command bar (⌘K / Ctrl+K)

A 480 × 108 card with a field and a live result row.

| Type | Result | Enter |
| --- | --- | --- |
| `(1200 - 340) * 18%` | `= 154.8` | Copies |
| `5 km in mi`, `100 f to c`, `2 gb in mb` | `3.107 mi` | Copies |
| `timer 25`, `t 90s` | `Start a 25:00 timer` | Starts it |
| `task read chapter 5` | `Add "read chapter 5"` | Adds to Stack |
| `focus`, `study`, `break` | `Start a 50 min study session` | Starts it |

### Screen recording

* **Compact:** a red dot with `REC`, and the time in red.
* **Open (400 × 80):** stop (red) and pause on one side; "Recording · Full screen" and a 36 pt timer on the other.
* **Stop:** the file lands on the Shelf, with a `Recording saved · On Shelf` pill.
* **Native:** ScreenCaptureKit (`SCStream` with `SCRecordingOutput`) on macOS; `Windows.Graphics.Capture` on Windows.
