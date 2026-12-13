import Cocoa
import SwiftUI

// MARK: - Native sidebar: real Liquid Glass, native rows, counts and status fed by AppCore

final class SidebarRow: NSView {
    let id: String
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    let count = NSTextField(labelWithString: "")
    var onClick: ((String) -> Void)?
    var selected = false { didSet { refresh() } }
    private var hover = false { didSet { refresh() } }
    /// Study mode tints the row's icon; nil = normal.
    var accent: NSColor? { didSet { refresh() } }

    func retitle(_ title: String, symbol: String) {
        label.stringValue = title
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        setAccessibilityLabel(title)
    }

    init(id: String, title: String, symbol: String) {
        self.id = id
        super.init(frame: NSRect(x: 0, y: 0, width: 200, height: 32))
        wantsLayer = true
        layer?.cornerRadius = 9
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        icon.frame = NSRect(x: 10, y: 7, width: 18, height: 18)
        label.stringValue = title
        label.font = .systemFont(ofSize: 13.5, weight: .medium)
        label.lineBreakMode = .byTruncatingTail
        label.frame = NSRect(x: 36, y: 7, width: 120, height: 18)
        count.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        count.alignment = .right
        count.frame = NSRect(x: 140, y: 8, width: 52, height: 16)
        count.autoresizingMask = [.minXMargin]
        [icon, label, count].forEach(addSubview)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The count takes the width it needs at the right; the title gets the rest (truncating, never overlapping).
    override func layout() {
        super.layout()
        let cw = count.stringValue.isEmpty ? 0 : ceil(count.intrinsicContentSize.width) + 2
        count.frame = NSRect(x: bounds.width - 10 - cw, y: 8, width: cw, height: 16)
        let right = cw > 0 ? count.frame.minX - 8 : bounds.width - 10
        label.frame = NSRect(x: 36, y: 7, width: max(0, right - 36), height: 18)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    override func mouseDown(with event: NSEvent) { layer?.opacity = 0.7 }
    override func mouseUp(with event: NSEvent) {
        layer?.opacity = 1
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?(id) }
    }
    override func accessibilityPerformPress() -> Bool { onClick?(id); return true }

    private func refresh() {
        label.textColor = selected ? .labelColor : .secondaryLabelColor
        label.font = .systemFont(ofSize: 13.5, weight: selected ? .semibold : .medium)
        icon.contentTintColor = accent ?? (selected ? .labelColor : .secondaryLabelColor)
        count.textColor = count.stringValue == "!" ? .labelColor : .tertiaryLabelColor
        layer?.backgroundColor = (hover && !selected) ? NSColor.labelColor.withAlphaComponent(0.05).cgColor : NSColor.clear.cgColor
    }
}

final class Sidebar: NSObject {
    let view: NSView
    private let content = NSView()
    private let highlight = NSView()
    private var rows: [SidebarRow] = []
    private let footDot = NSView()
    private let footText = NSTextField(labelWithString: "")
    var onSelect: ((String) -> Void)?
    private(set) var current = "study"

    private static let main: [(String, String, String)] = [
        ("study", "Focus", "timer"), ("todo", "To-do", "checkmark.square"), ("claude", "Claude", "sparkles"), ("chats", "Chats", "bubble.left.and.bubble.right")]
    private static let sorter: [(String, String, String)] = [
        ("organizer", "Organizer", "square.grid.3x1.below.line.grid.1x2"), ("overview", "Summary", "square.grid.2x2"),
        ("review", "Needs Your OK", "tray"), ("tidy", "Tidy Up", "wand.and.sparkles"),
        ("activity", "Activity", "clock"), ("try", "Test a File Name", "magnifyingglass")]

    init(frame: NSRect) {
        if #available(macOS 26.0, *) {
            let g = NSGlassEffectView(frame: frame)
            g.cornerRadius = 18
            view = g
            g.contentView = content
        } else {
            let v = NSVisualEffectView(frame: frame)
            v.material = .sidebar
            v.blendingMode = .behindWindow
            v.state = .followsWindowActiveState
            v.wantsLayer = true
            v.layer?.cornerRadius = 18
            v.layer?.masksToBounds = true
            view = v
            v.addSubview(content)
        }
        super.init()
        content.frame = NSRect(origin: .zero, size: frame.size)
        content.autoresizingMask = [.width, .height]
        highlight.wantsLayer = true
        highlight.layer?.cornerRadius = 9
        highlight.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.1).cgColor
        content.addSubview(highlight)
        build()
    }

    private func build() {
        let w = content.bounds.width, top = content.bounds.height
        var y = top - 52 - 32           // room for the window buttons
        func add(_ item: (String, String, String), at yy: CGFloat, pinBottom: Bool = false) {
            let r = SidebarRow(id: item.0, title: item.1, symbol: item.2)
            r.frame = NSRect(x: 10, y: yy, width: w - 20, height: 32)
            r.autoresizingMask = pinBottom ? [.width, .maxYMargin] : [.width, .minYMargin]
            r.onClick = { [weak self] id in self?.select(id, notify: true) }
            content.addSubview(r)
            rows.append(r)
        }
        for item in Self.main { add(item, at: y); y -= 34 }
        y -= 14
        let head = NSTextField(labelWithString: "Sorter")
        head.font = .systemFont(ofSize: 11.5, weight: .semibold)
        head.textColor = .tertiaryLabelColor
        head.frame = NSRect(x: 20, y: y + 8, width: 120, height: 16)
        head.autoresizingMask = [.minYMargin]
        content.addSubview(head)
        y -= 22
        for item in Self.sorter { add(item, at: y); y -= 34 }
        add(("settings", "Settings", "slider.horizontal.3"), at: 44, pinBottom: true)
        footDot.wantsLayer = true
        footDot.layer?.cornerRadius = 3.5
        footDot.frame = NSRect(x: 22, y: 20, width: 7, height: 7)
        footDot.autoresizingMask = [.maxYMargin]
        footText.font = .systemFont(ofSize: 12)
        footText.textColor = .secondaryLabelColor
        footText.frame = NSRect(x: 36, y: 15, width: w - 50, height: 16)
        footText.autoresizingMask = [.width, .maxYMargin]
        content.addSubview(footDot)
        content.addSubview(footText)
        select("study", notify: false, animated: false)
    }

    func select(_ id: String, notify: Bool, animated: Bool = true) {
        guard let row = rows.first(where: { $0.id == id }) else { return }
        current = id
        rows.forEach { $0.selected = $0.id == id }
        let apply = { self.highlight.animator().frame = row.frame }
        highlight.autoresizingMask = row.autoresizingMask
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.38
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 1.3, 0.5, 1)
                ctx.allowsImplicitAnimation = true
                apply()
            }
        } else { highlight.frame = row.frame }
        if notify { onSelect?(id) }
    }

    /// Study mode: the Focus row becomes "Study mode".
    func setStudyMode(_ on: Bool) {
        guard let r = rows.first(where: { $0.id == "study" }) else { return }
        r.retitle(on ? "Study mode" : "Focus", symbol: on ? "graduationcap" : "timer")
        r.accent = nil
    }

    /// From AppCore: counts per row, the sorter status line, and which page is open.
    /// One row's count, set by that page's own store (Chats' unread messages).
    func setCount(_ id: String, _ c: String) {
        guard let r = rows.first(where: { $0.id == id }), r.count.stringValue != c else { return }
        r.count.stringValue = c; r.needsLayout = true
        let s = r.selected; r.selected = s
    }

    func update(counts: [String: String], foot: String, footOn: Bool, route: String?) {
        for r in rows {
            let c = r.id == "chats" ? r.count.stringValue : counts[r.id] ?? ""     // chats set their own count
            if r.count.stringValue != c { r.count.stringValue = c; r.needsLayout = true }
            let s = r.selected; r.selected = s
        }
        footText.stringValue = foot
        footDot.layer?.backgroundColor = (footOn ? NSColor.systemGreen : NSColor.tertiaryLabelColor).cgColor
        if let route, route != current { select(route, notify: false) }
    }
}
