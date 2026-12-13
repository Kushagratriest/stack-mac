# 07 · Platforms & code

The prototype (`src/App.tsx`, `src/index.css`) is the visual reference. Native builds should match it frame by frame. Snippets below are starting points, not drop-in code.

---

## macOS (SwiftUI + AppKit)

### 1. Find the notch

```swift
import AppKit

extension NSScreen {
    /// The camera housing in screen coordinates, or nil on displays without one.
    var notchRect: CGRect? {
        guard let left = auxiliaryTopLeftArea, let right = auxiliaryTopRightArea else { return nil }
        let height = safeAreaInsets.top
        return CGRect(x: frame.minX + left.width,
                      y: frame.maxY - height,
                      width: frame.width - left.width - right.width,
                      height: height)
    }
}
```

* On a display **with** a notch, scale the spec by `notchRect.width / 120`.
* On a display **without** one (external monitors), use the float anchor. The island sits 14 pt below the menu bar and hides completely when idle.

### 2. The island window

```swift
final class IslandPanel: NSPanel {
    init() {
        super.init(contentRect: .zero,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
    }
    override var canBecomeKey: Bool { true }   // so buttons work without activating the app
}
```

* Make the panel large enough for the biggest state (440 × 350 plus Orbit's 250 circle) and centre it on the notch.
* Let clicks pass through transparent pixels: set `ignoresMouseEvents` dynamically from the current shape's rect.
* Pinned cards are separate `IslandPanel`s at `.floating` level, with `isMovable = false`; drag them yourself so the springs drive the position.

### 3. Springs

```swift
extension Animation {
    static let islandWidthGrow    = Animation.spring(response: 0.50, dampingFraction: 0.64)
    static let islandHeightGrow   = Animation.spring(response: 0.55, dampingFraction: 0.72)
    static let islandWidthShrink  = Animation.spring(response: 0.44, dampingFraction: 0.78)
    static let islandHeightShrink = Animation.spring(response: 0.42, dampingFraction: 0.82)
}

// Width and height on separate springs, so the island stretches then drops:
IslandShape(...)
    .frame(width: size.width)
    .animation(growing ? .islandWidthGrow : .islandWidthShrink, value: size.width)
    .frame(height: size.height)
    .animation(growing ? .islandHeightGrow : .islandHeightShrink, value: size.height)
```

### 4. Melt layer (metaballs)

```swift
struct MeltLayer: View {
    var shapes: [(CGRect, CGFloat)]   // notch, card, bubble, strand: rect + corner radius

    var body: some View {
        Canvas { context, _ in
            context.addFilter(.alphaThreshold(min: 0.5, color: .black))
            context.addFilter(.blur(radius: 5))
            context.drawLayer { layer in
                for (rect, radius) in shapes {
                    layer.fill(Path(roundedRect: rect, cornerRadius: radius), with: .color(.black))
                }
            }
        }
        .allowsHitTesting(false)
    }
}
```

Draw text and controls in a separate layer on top. Never put them through the threshold filter.

### 5. Matched geometry, digits, content blur

```swift
@Namespace private var island

AlbumArt(image)
    .matchedGeometryEffect(id: "music-art", in: island)       // compact ⇄ expanded ⇄ bubble

Text(timeString)
    .monospacedDigit()
    .contentTransition(.numericText(countsDown: true))        // rolling digits
    .matchedGeometryEffect(id: "timer-time", in: island)

content
    .transition(.asymmetric(
        insertion: .opacity.combined(with: .scale(scale: 0.92)).animation(.easeOut(duration: 0.42).delay(0.1)),
        removal:   .opacity.combined(with: .scale(scale: 0.96)).animation(.easeOut(duration: 0.2))))
    .blur(radius: appearing ? 0 : 6)
```

### 6. Sensing a file drag early (Orbit)

The island must react **before** the file reaches it. Watch global drags and check the drag pasteboard:

```swift
NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged]) { _ in
    let board = NSPasteboard(name: .drag)
    guard board.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) else { return }
    let point = NSEvent.mouseLocation
    island.updateFileProximity(to: point)      // drives Orbit diameter 210 → 250
}
```

Then accept the drop on the panel with `.onDrop(of: [.fileURL], isTargeted:)`, and pick the tool from the pointer angle (see 05).

### 7. ⌃⇧ over a file (Capricorn-style)

* Use `NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged)` to detect Control + Shift.
* Read the item under the pointer in Finder through the Accessibility API, or use Finder's current selection via a Finder Sync / Share extension.
* Open Orbit with that URL.

### 8. Live data sources

| Activity | Source |
| --- | --- |
| Now Playing | AppleScript or the scripting bridge for Music and Spotify. The system-wide MediaRemote framework is private and not App Store-safe. |
| Calls | No public API exposes other apps' calls. Combine:<br>• mic/camera in-use detection (CoreAudio `kAudioDevicePropertyDeviceIsRunningSomewhere`, CoreMediaIO)<br>• the frontmost meeting app<br>• provider SDKs (Zoom Apps, Teams, Slack, Discord RPC)<br>Map each provider to its colour and capabilities. |
| AirPods | IOBluetooth connect notifications, and battery via `IOBluetoothDevice`. |
| Charging | IOKit power sources (`IOPSNotificationCreateRunLoopSource`). |
| Focus | No public API. Show only Isle's own quiet mode. |
| Haptics | `NSHapticFeedbackManager.defaultPerformer.perform(.alignment, ...)` on each Orbit detent and on tear-off snap. |

---

## Windows (WinUI 3 / Windows App SDK)

There's no notch, so the island always uses the **float anchor**: top centre of the active display's work area, hidden when idle.

### 1. Window

```csharp
var appWindow = this.AppWindow;
var presenter = OverlappedPresenter.CreateForContextMenu();   // no border, no title bar
presenter.IsAlwaysOnTop = true;
appWindow.SetPresenter(presenter);
appWindow.IsShownInSwitchers = false;

var area = DisplayArea.GetFromWindowId(appWindow.Id, DisplayAreaFallback.Primary).WorkArea; // excludes taskbar
int w = Scale(260), h = Scale(350);
appWindow.MoveAndResize(new RectInt32(area.X + (area.Width - w) / 2, area.Y + Scale(12), w, h));
```

* Make the window background transparent with `SystemBackdrop = null` and a transparent root, or use a layered window.
* Scale with the display's DPI (`XamlRoot.RasterizationScale`).
* Reposition when the taskbar moves or auto-hides (`WorkArea` changes).

### 2. Springs

```csharp
var spring = compositor.CreateSpringVector2Animation();
spring.DampingRatio = 0.64f;                       // = dampingFraction
spring.Period = TimeSpan.FromMilliseconds(80);     // tune until it matches the prototype's 0.5 s response
spring.FinalValue = new Vector2(width, height);
islandVisual.StartAnimation("Size", spring);
```

Composition natural-motion springs keep their velocity when you retarget them, which is exactly what the island needs.

### 3. Melt

A Win2D effect graph on a `CompositionEffectBrush`: `GaussianBlurEffect` (5 px), then `ColorMatrixEffect` with the alpha row `{0, 0, 0, 20, -9}`, then fill black. Composite the content visuals on top.

### 4. Platform differences

| Topic | macOS | Windows |
| --- | --- | --- |
| Anchor | Notch (attached compact) | Float, top centre of the work area |
| Idle | Hardware notch visible | Fully hidden |
| Corner radius | As spec | As spec (Windows 11 corners are 8 pt; the island keeps its own) |
| Font | SF Pro | Segoe UI Variable |
| Icons | SF Symbols | Fluent System Icons, same metaphors |
| Haptics | Force Touch trackpad | Skip, or use Windows haptic pens/trackpads where available |
| Drop sensing | Global drag monitor | `RegisterDragDrop` on the island, plus a low-level mouse hook for proximity |

---

## Cross-platform alternative

The prototype is plain React with spring physics in TypeScript. It can ship in a transparent, always-on-top **Tauri** window on both platforms, with the native bits (notch rect, drag sensing, media, calls) added as Tauri plugins. Expect higher memory use than native, in exchange for one codebase.

## Where things live in the prototype

| Concern | Location in `src/App.tsx` |
| --- | --- |
| Sizes table | `shapes`, `measure()` |
| Springs | `spring()`, `GROW`, `SHRINK`, `useShapeSpring()` |
| Matched geometry and ghosts | `Island()` layout effect, `measureMorphs()` |
| Melt filter | the `#goo` filter in `App()`, `.island-goo` in CSS |
| Orbit | `tools`, `toolSets`, `orbitPick()`, `Orbit()` |
| Calls | `providers`, `CallPanel()` |
| Tear-off | `grabCard()`, `settleCard()`, `TEAR_Y`, `TEAR_X` |

## Fitting the real notch (any MacBook, including the Air)

**Measured on a 13-inch MacBook Air (M5), default scaling:** screen 1470 × 956 pt (2× pixels), notch **179 × 32 pt**. The prototype is built to exactly this: 1194 × 777 design points, with a 145 × 26 notch (real points × 26/32). Every compact pill is the notch plus fixed wings, so on this Mac compact music is `179 + 2 × 58 × 1.23 = 322 pt` wide.

Never build around a guessed notch size. Measure it at launch and on every display change. The code is in `native/macos/NotchGeometry.swift`.

* **Measure the notch.** Its rect is the gap between `NSScreen.auxiliaryTopLeftArea` and `auxiliaryTopRightArea`, and its height is `safeAreaInsets.top`. This changes with the model and with System Settings → Displays scaling ("More Space" makes it smaller in points).
* **Real notches are wider for their height than an iPhone-style pill (179 × 32 on the M5 Air).** So:
  * Heights, radii, type and gaps scale by `notchHeight / 26`.
  * Compact widths are **notch width + 2 × wing**, never a fixed number. For example, compact music's wing is `(236 − 120) / 2 = 58` design points.
  * Expanded cards keep their designed width × scale, centred on the notch.
* **Limits for unusual scaling:** expanded cards never exceed 45% of the screen width (`cardWidth`), and text never drops below 11 pt (`font`). This covers "Larger Text" scaling, small screens and very large external displays.
* **No notch** (external monitor, clamshell mode, older Mac): fall back to the floating pill from the Windows design, sized from the menu bar height.
* **Window setup:**
  * The island lives in a borderless non-activating `NSPanel` at `.statusBar + 1`, with `.canJoinAllSpaces`, `.stationary` and `.fullScreenAuxiliary`.
  * It's click-through outside the island's shape: toggle `ignoresMouseEvents` from a hit test, or use a tracking area.
  * It can become key only while a reply field or the Stack add field is focused.
* **Re-read on `NSApplication.didChangeScreenParametersNotification`.** That fires on scaling changes, external displays and lid close.
* **Test matrix before shipping:**
  * Every Display scaling option on the Air and on the Pro.
  * Clamshell mode, and an external display only.
  * Full-screen apps, with the menu bar hidden.
  * Stage Manager.
  * Menu bar set to auto-hide.
  * A Mac without a notch.
