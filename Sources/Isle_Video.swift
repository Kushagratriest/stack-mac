import Cocoa
import SwiftUI

// MARK: - Video from the browser (Round 4 · Video): the Stack Island extension in Brave/Chrome reports the page's
// <video> through a native messaging host (isle-extension/host), which posts here. Commands go back the same way.

@MainActor
final class IsleVideoBridge {
    var onChange: () -> Void = {}
    var onCallSite: () -> Void = {}
    private var lastSeen = Date.distantPast
    private var stale: Timer?
    private var thumbPath = ""
    private var artURL = ""
    static var browser = "com.brave.Browser"

    func start() {
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.user.stack.isle.video"), object: nil, queue: .main) { [weak self] n in
            let s = n.object as? String
            MainActor.assumeIsolated { self?.received(s) }
        }
    }

    private func received(_ s: String?) {
        guard let s, let d = s.data(using: .utf8), let m = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return }
        let x = IsleExtras.shared
        if let site = m["callsite"] as? String {                  // a meeting tab opened or closed
            if let b = m["browser"] as? String, !b.isEmpty { Self.browser = b.replacingOccurrences(of: ".helper", with: "") }
            let t = (m["title"] as? String ?? "").replacingOccurrences(of: "Meet - ", with: "").replacingOccurrences(of: " | Microsoft Teams", with: "")
            x.callSite = site.isEmpty ? nil : (provider: site, title: t, at: Date())
            onCallSite()
            return
        }
        if m["gone"] as? Bool == true { x.video = nil; onChange(); return }
        let length = m["length"] as? Double ?? 0
        guard length > 30, length.isFinite else { return }
        lastSeen = Date()
        let site = (m["site"] as? String ?? "").replacingOccurrences(of: "www.", with: "")
        var title = (m["title"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        for sep in [" - YouTube", " | ", " – ", " - "] where title.contains(sep) && sep != " | " { title = String(title.components(separatedBy: sep)[0]) }
        if title.isEmpty { title = site }
        var still = x.video?.still, tint = x.video?.tint ?? .white
        if let p = m["thumb"] as? String, !p.isEmpty, p != thumbPath, let img = NSImage(contentsOfFile: p) {
            thumbPath = p; still = img
            if let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) { tint = Color(nsColor: IsleArt.tint(cg)) }
        }
        if let b = m["browser"] as? String, !b.isEmpty { Self.browser = b.replacingOccurrences(of: ".helper", with: "") }
        // protected video (Netflix, Prime…) reads as black: use the show's artwork instead
        if still == nil || (m["thumb"] as? String ?? "").isEmpty, let art = m["art"] as? String, art.hasPrefix("http"), art != artURL {
            artURL = art
            if let u = URL(string: art) {
                Task {
                    guard let (d, _) = try? await URLSession.shared.data(from: u), let img = NSImage(data: d) else { return }
                    await MainActor.run {
                        x.video?.still = img
                        if let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) { x.video?.tint = Color(nsColor: IsleArt.tint(cg)) }
                    }
                }
            }
        }
        let source = site.contains("youtube") ? "YouTube" : site.contains("netflix") ? "Netflix" : (site.split(separator: ".").dropLast().last.map { String($0).capitalized } ?? site)
        let v = IsleVideo(title: title, channel: site, source: source, still: still, tint: tint,
                          position: m["position"] as? Double ?? 0, length: length, playing: m["playing"] as? Bool ?? false)
        if x.video == nil { onChange() }
        x.video = v
        // no news for a while (tab gone quiet): treat as paused; long pauses leave the island
        stale?.invalidate()
        stale = Timer.scheduledTimer(withTimeInterval: v.playing ? 8 : 600, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if x.video?.playing == true { x.video?.playing = false; self.stale = Timer.scheduledTimer(withTimeInterval: 600, repeats: false) { _ in MainActor.assumeIsolated { x.video = nil } } }
                else { x.video = nil }
            }
        }
    }

    /// Picture in picture: browsers only allow it after a gesture inside the browser, so bring the browser forward
    /// and press the extension's shortcut (⌥⇧P) there.
    static func pictureInPicture() {
        MiniTimer.bringForward(browser)
        // wait (up to 2 s) until the browser is really in front, then press ⌥⇧P there; never into another app
        func attempt(_ tries: Int) {
            guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == browser else {
                if tries > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { attempt(tries - 1) } }
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {           // let its window take focus
                guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == browser else { return }
                let src = CGEventSource(stateID: .hidSystemState)
                for down in [true, false] {
                    let e = CGEvent(keyboardEventSource: src, virtualKey: 35, keyDown: down)      // P
                    e?.flags = [.maskAlternate, .maskShift]
                    e?.post(tap: .cghidEventTap)
                }
            }
        }
        attempt(20)
    }

    static func command(_ m: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: m), let s = String(data: d, encoding: .utf8) else { return }
        DistributedNotificationCenter.default().postNotificationName(Notification.Name("com.user.stack.isle.videocmd"), object: s, userInfo: nil, deliverImmediately: true)
    }
}
