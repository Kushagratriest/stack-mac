import Cocoa
import ApplicationServices

/// Sends a message into a chat that's waiting in the Claude app, the only way that keeps one history:
/// the app itself sends it. Stack opens that chat (claude://resume?session=<id>), checks the app's
/// message box has the keyboard focus, pastes your text, presses Return, and then watches the chat for
/// your message. Needs macOS Accessibility permission for Stack (System Settings › Privacy & Security ›
/// Accessibility). Anything unexpected stops it before typing; your text stays in Stack either way.
@MainActor
enum ClaudeTyper {
    enum Outcome { case sent, needsPermission, notFocused, notSeen, noClaude, boxHasText }

    static let bundleID = "com.anthropic.claudefordesktop"

    /// Is Stack allowed to type into other apps? With `ask`, macOS shows its permission prompt once.
    static func allowed(ask: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: ask] as CFDictionary)
    }

    static func send(_ text: String, session sid: String, seen: @escaping () async -> Bool) async -> Outcome {
        guard allowed(ask: true) else { return .needsPermission }
        guard let url = URL(string: "claude://resume?session=\(sid)") else { return .noClaude }
        NSWorkspace.shared.open(url)

        // wait for Claude to come to the front with that chat
        var app: NSRunningApplication?
        for _ in 0..<40 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            if let a = NSWorkspace.shared.frontmostApplication, a.bundleIdentifier == bundleID { app = a; break }
        }
        guard let claude = app else { return .noClaude }
        try? await Task.sleep(nanoseconds: 900_000_000)          // the chat view settles

        // the message box must have the focus, or nothing is typed. Electron builds its accessibility tree
        // only once asked, so ask, wait, then find the box and focus it ourselves.
        let ax = AXUIElementCreateApplication(claude.processIdentifier)
        AXUIElementSetAttributeValue(ax, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(ax, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        var focusedOK = focusIsTextBox(ax)
        for _ in 0..<10 where !focusedOK {
            try? await Task.sleep(nanoseconds: 200_000_000)
            if let box = findMessageBox(ax) {
                AXUIElementSetAttributeValue(box, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
            focusedOK = focusIsTextBox(ax)
        }
        NSLog("Stack ClaudeTyper: focus %@ (role %@)", focusedOK ? "ok" : "missing", focusedRole(ax))
        let pb = NSPasteboard.general
        let saved = pb.string(forType: .string)
        pb.clearContents()
        pb.setString(text, forType: .string)                         // on the clipboard from here on, whatever happens
        guard focusedOK else { return .notFocused }
        // You may be typing there yourself: never add to, send or erase your unsent text.
        if !boxText(ax).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            NSLog("Stack ClaudeTyper: Claude's box has unsent text; left it alone")
            return .boxHasText
        }
        key(9, flags: .maskCommand, pid: claude.processIdentifier)     // ⌘V
        try? await Task.sleep(nanoseconds: 250_000_000)
        guard focusIsTextBox(ax) else { return .notFocused }          // your text stays on the clipboard
        key(36, flags: [], pid: claude.processIdentifier)              // Return

        // did it go? (the hook marks the chat working and the message lands in its transcript)
        var ok = false
        for _ in 0..<20 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if await seen() { ok = true; break }
        }
        NSLog("Stack ClaudeTyper: %@", ok ? "sent" : "not seen in the chat after Return")
        if ok { try? await Task.sleep(nanoseconds: 300_000_000); restore(saved) }   // on failure it stays on the clipboard
        return ok ? .sent : .notSeen
    }

    /// The chat's message box: the lowest editable text area in the window (the composer sits at the bottom).
    private static func findMessageBox(_ app: AXUIElement) -> AXUIElement? {
        var queue: [AXUIElement] = [app], best: (AXUIElement, CGFloat)?, seen = 0
        while !queue.isEmpty && seen < 6000 {
            let el = queue.removeFirst(); seen += 1
            let role = attr(el, kAXRoleAttribute) as? String ?? ""
            if role == "AXTextArea" || (role == "AXTextField" && (attr(el, "AXSubrole") as? String) != "AXSearchField") {
                var settable: DarwinBoolean = false
                AXUIElementIsAttributeSettable(el, kAXValueAttribute as CFString, &settable)
                if settable.boolValue || role == "AXTextArea", let y = position(el)?.y, y >= (best?.1 ?? -1) { best = (el, y) }
            }
            if let kids = attr(el, kAXChildrenAttribute) as? [AXUIElement] { queue.append(contentsOf: kids) }
        }
        return best?.0
    }

    private static func attr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
    }
    private static func position(_ el: AXUIElement) -> CGPoint? {
        guard let v = attr(el, kAXPositionAttribute), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero
        AXValueGetValue(v as! AXValue, .cgPoint, &p)
        return p
    }
    /// What's typed in Claude's message box right now (the focused text area).
    private static func boxText(_ app: AXUIElement) -> String {
        guard let f = attr(app, kAXFocusedUIElementAttribute), CFGetTypeID(f) == AXUIElementGetTypeID() else { return "" }
        let el = f as! AXUIElement
        if let v = attr(el, kAXValueAttribute) as? String { return v }
        // Electron sometimes exposes the text only on child elements
        var out = ""
        for k in (attr(el, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { out += (attr(k, kAXValueAttribute) as? String) ?? "" }
        return out
    }

    private static func focusedRole(_ app: AXUIElement) -> String {
        guard let f = attr(app, kAXFocusedUIElementAttribute), CFGetTypeID(f) == AXUIElementGetTypeID() else { return "none" }
        return attr(f as! AXUIElement, kAXRoleAttribute) as? String ?? "?"
    }

    private static func focusIsTextBox(_ app: AXUIElement) -> Bool {
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let el = focused, CFGetTypeID(el) == AXUIElementGetTypeID() else { return false }
        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(el as! AXUIElement, kAXRoleAttribute as CFString, &role)
        return ["AXTextArea", "AXTextField"].contains(role as? String ?? "")
    }

    private static func key(_ code: CGKeyCode, flags: CGEventFlags, pid: pid_t) {
        let src = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down) else { continue }
            e.flags = flags
            e.postToPid(pid)
        }
    }

    private static func restore(_ saved: String?) {
        guard let s = saved else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}
