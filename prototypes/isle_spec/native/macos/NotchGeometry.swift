import AppKit

/// The prototype draws on a 1194 × 777 canvas with a 145 × 26 notch: a 13-inch M5 MacBook Air
/// (1470 × 956 pt, notch 179 × 32 pt) scaled by 26/32. Real notches differ by model and
/// by the Display scaling setting, and they are wider relative to their height than the prototype's.
/// So nothing is absolute:
///   - Heights, radii, type and gaps scale by `scale` (real notch height / 26).
///   - Compact widths are `notch.width + 2 * wing`, never a fixed number. In the prototype,
///     compact music is 261 = 145 + 2 * 58, so its wing is 58 * scale.
///   - Expanded cards keep their designed width * scale, centred on the notch.
struct NotchGeometry: Equatable {
    /// The camera housing in global screen coordinates (origin bottom-left).
    let notch: CGRect
    /// True on built-in notched displays. False on external monitors: Isle floats a pill instead,
    /// exactly like the Windows design.
    let hasNotch: Bool
    let scale: CGFloat

    static let designNotchHeight: CGFloat = 26
    static let designNotchWidth: CGFloat = 145

    static func read(_ screen: NSScreen) -> NotchGeometry {
        let frame = screen.frame
        let top = screen.safeAreaInsets.top
        if top > 0,
            let left = screen.auxiliaryTopLeftArea,
            let right = screen.auxiliaryTopRightArea
        {
            // The notch is whatever the two menu bar areas don't cover.
            let x = left.maxX
            let width = right.minX - left.maxX
            let rect = CGRect(x: x, y: frame.maxY - top, width: width, height: top)
            var geometry = NotchGeometry(notch: rect, hasNotch: true, scale: top / designNotchHeight)
            geometry.screenWidth = frame.width
            return geometry
        }
        // No notch: a virtual one sized like the menu bar, floating at the top centre.
        let bar = max(24, frame.maxY - screen.visibleFrame.maxY)
        let width = bar * (designNotchWidth / designNotchHeight)
        let rect = CGRect(x: frame.midX - width / 2, y: frame.maxY - bar, width: width, height: bar)
        var geometry = NotchGeometry(notch: rect, hasNotch: false, scale: bar / designNotchHeight)
        geometry.screenWidth = frame.width
        return geometry
    }

    /// Width of a compact pill from its prototype width (e.g. 236 for music).
    func compactWidth(design: CGFloat) -> CGFloat {
        let wing = (design - NotchGeometry.designNotchWidth) / 2
        return notch.width + 2 * wing * scale
    }

    /// Any other prototype measurement (heights, radii, font sizes).
    func pt(_ design: CGFloat) -> CGFloat { (design * scale).rounded(.toNearestOrAwayFromZero) }

    /// Width of the screen the notch sits on, in points (set by `read`).
    var screenWidth: CGFloat = 0

    /// Expanded cards scale with the notch, but never take more than 45% of the screen width,
    /// so a "Larger Text" scaling or a small screen can't produce a card that swamps the display.
    /// Shrinking the width only narrows the card; its height and layout come from the same scale.
    func cardWidth(design: CGFloat) -> CGFloat {
        min(pt(design), (screenWidth * 0.45).rounded())
    }

    /// Text never drops below 11 pt, whatever the scaling.
    func font(_ design: CGFloat) -> CGFloat { max(11, pt(design)) }
}

/// Keeps the island's panel glued to the notch through display changes, Display scaling
/// ("More Space"), clamshell mode and screens being plugged in or out.
final class NotchTracker {
    private(set) var geometry: NotchGeometry
    var onChange: ((NotchGeometry) -> Void)?

    init() {
        geometry = NotchGeometry.read(NotchTracker.builtInScreen())
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            let next = NotchGeometry.read(NotchTracker.builtInScreen())
            if next != self.geometry {
                self.geometry = next
                self.onChange?(next)
            }
        }
    }

    /// Prefer the built-in notched display; fall back to the main screen (clamshell, external only).
    static func builtInScreen() -> NSScreen {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
    }
}

/// The island's window: borderless, above the menu bar, on every Space and over full-screen apps,
/// never stealing focus, and click-through everywhere except the island's own shape.
final class IslandPanel: NSPanel {
    init(geometry: NotchGeometry) {
        let size = CGSize(width: geometry.pt(700), height: geometry.pt(520))
        let origin = CGPoint(x: geometry.notch.midX - size.width / 2, y: geometry.notch.maxY - size.height)
        super.init(
            contentRect: CGRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        level = .statusBar + 1
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { true }  // so the reply field can take typing
    override var canBecomeMain: Bool { false }
}
