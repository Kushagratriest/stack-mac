import Cocoa
import ApplicationServices

// MARK: - WhatsApp, Discord and Mail notes, read from the banners macOS shows (11 · Notifications)
//
// macOS has no API to read other apps' notifications. But while an app is running, its banner is on screen,
// and Accessibility (the permission Stack already uses to type into Claude) can read the banner's text.
// Event-driven: Stack is told when Notification Center creates a window; nothing is polled.
// Only works when that app's notifications are set to Banners or Alerts. Text stays in memory only.

@MainActor
final class IsleBannerWatch {
    struct Banner { var app: IsleNote.App; var title: String; var subtitle: String; var body: String; var element: AXUIElement }
    var onBanner: (Banner) -> Void = { _ in }
    /// An incoming call (from a call banner, or WhatsApp's own ringing window), nil when it stops ringing.
    var onRing: (IsleRing?) -> Void = { _ in }
    private var bannerRing: IsleRing?, windowRing: IsleRing?
    private var callObserver: AXObserver?, callPid: pid_t = 0
    private var observer: AXObserver?
    private var pid: pid_t = 0
    private var seen: [String: Date] = [:]

    /// App names as they appear in banners → the designed note apps.
    static let apps: [(String, IsleNote.App)] = [("WhatsApp", .whatsapp), ("Discord", .discord), ("Mail", .mail)]

    func start() {
        // one line, no notification content: whether Accessibility is on (for diagnosing missing banner notes)
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Stack")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? "accessibility: \(AXIsProcessTrusted())\nwindow titles: \(CGPreflightScreenCaptureAccess())\n".write(to: dir.appendingPathComponent("isle-status.txt"), atomically: true, encoding: .utf8)
        attach()
        attachCallApp()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let id = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                if id == "com.apple.notificationcenterui" { self?.attach() }
                if let id, Self.callApps.contains(id) { self?.attachCallApp() }
            }
        }
    }

    private func attach() {
        guard AXIsProcessTrusted(),
              let nc = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first else { return }
        if let o = observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .defaultMode) }
        pid = nc.processIdentifier
        var obs: AXObserver?
        let cb: AXObserverCallback = { _, element, _, ctx in
            guard let ctx else { return }
            let me = Unmanaged<IsleBannerWatch>.fromOpaque(ctx).takeUnretainedValue()
            _ = element
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { MainActor.assumeIsolated { me.readAll() } }
        }
        guard AXObserverCreate(pid, cb, &obs) == .success, let obs else { return }
        let app = AXUIElementCreateApplication(pid)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        for n in [kAXWindowCreatedNotification, kAXCreatedNotification, kAXLayoutChangedNotification, kAXUIElementDestroyedNotification] {
            AXObserverAddNotification(obs, app, n as CFString, ctx)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        observer = obs
    }

    private func attr(_ e: AXUIElement, _ a: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
    }

    /// Banners live inside Notification Center's windows: read them all (a few elements; only on events).
    private var reading = false
    func readAll() {
        guard !reading, pid != 0 else { return }
        reading = true; defer { reading = false }
        read(AXUIElementCreateApplication(pid))
    }

    /// Each banner is an AXGroup (subrole AXNotificationCenterBanner) whose description reads "App, Title, Body"
    /// and whose static texts carry the ids "title", "subtitle" and "body" (seen on this Mac's macOS).
    private func read(_ root: AXUIElement) {
        var banners: [AXUIElement] = []
        var ring: IsleRing? = nil
        func walk(_ e: AXUIElement, _ depth: Int) {
            guard depth < 12 else { return }
            if (attr(e, kAXSubroleAttribute) as? String) == "AXNotificationCenterBanner" { banners.append(e); return }
            if (attr(e, kAXRoleAttribute) as? String) == (kAXMenuBarRole as String) { return }
            for c in (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { walk(c, depth + 1) }
        }
        walk(root, 0)
        if UserDefaults.standard.bool(forKey: "isleBannerDebug") { dump(root) }
        for g in banners {
            let desc = ((attr(g, kAXDescriptionAttribute) as? String) ?? "").replacingOccurrences(of: "\u{200E}", with: "").replacingOccurrences(of: "\u{200F}", with: "")
            let appName = desc.components(separatedBy: ", ").first ?? ""
            if ring == nil, let r = ringFrom(g, appName: appName, desc: desc) { ring = r; logShape(g, "banner \(appName) → ringing"); continue }
            if Self.ringProviders.contains(where: { appName.lowercased().contains($0.0) }) { logShape(g, "banner \(appName) → not a call") }
            guard let app = Self.apps.first(where: { appName.caseInsensitiveCompare($0.0) == .orderedSame })?.1 else { continue }
            var f: [String: String] = [:]
            for k in (attr(g, kAXChildrenAttribute) as? [AXUIElement]) ?? [] where (attr(k, kAXRoleAttribute) as? String) == (kAXStaticTextRole as String) {
                let id = (attr(k, kAXIdentifierAttribute) as? String) ?? "", v = ((attr(k, kAXValueAttribute) as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !v.isEmpty { f[id.isEmpty ? "t\(f.count)" : id] = v }
            }
            let title = f["title"] ?? f["t0"] ?? "", body = f["body"] ?? f["t1"] ?? "", subtitle = f["subtitle"] ?? ""
            guard !title.isEmpty || !body.isEmpty else { continue }
            let key = "\(app)|\(title)|\(body)"
            if let d = seen[key], Date().timeIntervalSince(d) < 20 { continue }
            seen[key] = Date()
            if seen.count > 50 { seen = seen.filter { Date().timeIntervalSince($0.value) < 60 } }
            onBanner(Banner(app: app, title: title, subtitle: subtitle, body: body, element: g))
        }
        bannerRing = ring
        publishRing()
    }

    /// Debug only (defaults write com.user.downloadssorter isleBannerDebug -bool YES): the banner's structure, roles and
    /// descriptions, written to Stack's cache folder so the parsing can be tuned. Off by default.
    private func dump(_ root: AXUIElement) {
        var out = ""
        func walk(_ e: AXUIElement, _ d: Int) {
            guard d < 14 else { return }
            let role = attr(e, kAXRoleAttribute) as? String ?? "?", sub = attr(e, kAXSubroleAttribute) as? String ?? ""
            let desc = attr(e, kAXDescriptionAttribute) as? String ?? "", val = (attr(e, kAXValueAttribute) as? String) ?? ""
            let ident = attr(e, kAXIdentifierAttribute) as? String ?? ""
            var names: CFArray?
            AXUIElementCopyActionNames(e, &names)
            out += String(repeating: "  ", count: d) + "\(role) \(sub) id=\(ident) desc=\(desc) val=\(val) actions=\((names as? [String]) ?? [])\n"
            for c in (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { walk(c, d + 1) }
        }
        walk(root, 0)
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Stack")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? out.write(to: dir.appendingPathComponent("isle-banner.txt"), atomically: true, encoding: .utf8)
    }

    // MARK: incoming calls
    //
    // A ringing call shows up as a banner with Accept/Decline (FaceTime, iPhone calls, WhatsApp, Discord…), or,
    // in WhatsApp, as its own small call window. Both are read only when they appear or go away: no polling.

    static let callApps = ["net.whatsapp.WhatsApp", "desktop.WhatsApp"]
    static let ringProviders: [(String, String)] = [("whatsapp", "whatsapp"), ("facetime", "facetime"), ("phone", "facetime"),
                                                   ("discord", "discord"), ("zoom", "zoom"), ("teams", "teams"), ("slack", "slack"), ("meet", "meet")]
    private static func isAccept(_ s: String) -> Bool { let l = s.lowercased(); return l == "accept" || l == "answer" || l.hasPrefix("accept") || l.hasPrefix("answer") }
    private static func isDecline(_ s: String) -> Bool { let l = s.lowercased(); return l == "decline" || l == "reject" || l.hasPrefix("decline") || l.hasPrefix("reject") }
    /// Custom AX actions read "Name:Accept\nTarget:…": the part a person sees.
    private static func shown(_ action: String) -> String {
        guard let r = action.range(of: "Name:") else { return action }
        return String(action[r.upperBound...].prefix { $0 != "\n" })
    }
    private static let ringText = #/(?i)incoming .*call|is calling|calling you|wants to facetime|(voice|video|audio) call from/#

    private func buttons(_ e: AXUIElement, _ depth: Int, into out: inout [(String, AXUIElement)]) {
        guard depth < 9, out.count < 40 else { return }
        if (attr(e, kAXRoleAttribute) as? String) == (kAXButtonRole as String) {
            let t = (attr(e, kAXTitleAttribute) as? String) ?? (attr(e, kAXDescriptionAttribute) as? String) ?? ""
            if !t.isEmpty { out.append((t, e)) }
        }
        for c in (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { buttons(c, depth + 1, into: &out) }
    }
    private func texts(_ e: AXUIElement, _ depth: Int, into out: inout [String]) {
        guard depth < 9, out.count < 12 else { return }
        if (attr(e, kAXRoleAttribute) as? String) == (kAXStaticTextRole as String),
           let v = (attr(e, kAXValueAttribute) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty { out.append(v) }
        for c in (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { texts(c, depth + 1, into: &out) }
    }

    /// A banner is a call when it offers Accept and Decline, or says it's an incoming call.
    private func ringFrom(_ g: AXUIElement, appName: String, desc: String) -> IsleRing? {
        let low = appName.lowercased()
        guard let provider = Self.ringProviders.first(where: { low.contains($0.0) })?.1 else { return nil }
        var names: CFArray?
        AXUIElementCopyActionNames(g, &names)
        let actions = (names as? [String]) ?? []
        let acceptA = actions.first { Self.isAccept(Self.shown($0)) }, declineA = actions.first { Self.isDecline(Self.shown($0)) }
        var bs: [(String, AXUIElement)] = []; buttons(g, 0, into: &bs)
        let acceptB = bs.first { Self.isAccept($0.0) }?.1, declineB = bs.first { Self.isDecline($0.0) }?.1
        var t: [String] = []; texts(g, 0, into: &t)
        let all = ([desc] + t).joined(separator: " ")
        let offers = (acceptA != nil || acceptB != nil) && (declineA != nil || declineB != nil)
        guard offers || all.contains(Self.ringText) else { return nil }
        let caller = t.first ?? (desc.components(separatedBy: ", ").dropFirst().first ?? IsleProvider.all[provider]?.name ?? "Call")
        let detail = t.dropFirst().first ?? ""
        return IsleRing(provider: provider, caller: caller, detail: detail, video: all.lowercased().contains("video"),
                        key: "\(appName)|\(caller)", owner: g, acceptAction: acceptA, declineAction: declineA,
                        acceptButton: acceptB, declineButton: declineB)
    }

    private func publishRing() {
        let r = bannerRing ?? windowRing
        onRing(r)
        if r != nil {                                                   // a ring never lasts a minute: drop a stuck one
            let key = r?.key
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, (self.bannerRing ?? self.windowRing)?.key == key else { return }
                    self.bannerRing = nil; self.windowRing = nil; self.onRing(nil)
                }
            }
        }
    }

    /// WhatsApp rings in a window of its own: watch its windows appear and go (events only).
    private func attachCallApp() {
        guard AXIsProcessTrusted(),
              let a = Self.callApps.lazy.compactMap({ NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }).first else { return }
        if a.processIdentifier == callPid, callObserver != nil { return }
        if let o = callObserver { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .defaultMode) }
        callPid = a.processIdentifier
        var obs: AXObserver?
        let cb: AXObserverCallback = { _, _, _, ctx in
            guard let ctx else { return }
            let me = Unmanaged<IsleBannerWatch>.fromOpaque(ctx).takeUnretainedValue()
            DispatchQueue.main.async { MainActor.assumeIsolated { me.scheduleCallRead() } }
        }
        guard AXObserverCreate(callPid, cb, &obs) == .success, let obs else { return }
        let el = AXUIElementCreateApplication(callPid), ctx = Unmanaged.passUnretained(self).toOpaque()
        // Only windows appearing (on the app) and those windows closing (on each window): WhatsApp's own UI
        // destroys elements constantly while you use it, and listening to all of that cost real CPU.
        AXObserverAddNotification(obs, el, kAXWindowCreatedNotification as CFString, ctx)
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        callObserver = obs
    }
    /// At most one scan a second, however many events arrive.
    private var callReadPending = false
    private func scheduleCallRead() {
        guard !callReadPending else { return }
        callReadPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            MainActor.assumeIsolated { self?.callReadPending = false; self?.readCallWindows() }
        }
    }
    private var watchedWindows: [AXUIElement] = []
    private var loggedWindows: [AXUIElement] = []

    private func readCallWindows() {
        guard callPid != 0 else { return }
        var found: IsleRing? = nil
        let windows = (attr(AXUIElementCreateApplication(callPid), kAXWindowsAttribute) as? [AXUIElement]) ?? []
        if let obs = callObserver {                                   // hear each window close (once per window)
            let ctx = Unmanaged.passUnretained(self).toOpaque()
            for w in windows where !watchedWindows.contains(where: { CFEqual($0, w) }) {
                AXObserverAddNotification(obs, w, kAXUIElementDestroyedNotification as CFString, ctx)
                watchedWindows.append(w)
            }
            watchedWindows.removeAll { w in !windows.contains { CFEqual($0, w) } }
        }
        for w in windows {
            var bs: [(String, AXUIElement)] = []; buttons(w, 0, into: &bs)
            guard let acc = bs.first(where: { Self.isAccept($0.0) })?.1, let dec = bs.first(where: { Self.isDecline($0.0) })?.1 else { continue }
            var t: [String] = []; texts(w, 0, into: &t)
            let title = (attr(w, kAXTitleAttribute) as? String) ?? ""
            let caller = t.first { !$0.lowercased().contains("call") } ?? (title.isEmpty ? "WhatsApp" : title)
            let detail = t.first { $0.lowercased().contains("call") } ?? ""
            found = IsleRing(provider: "whatsapp", caller: caller, detail: detail, video: (t.joined() + title).lowercased().contains("video"),
                             key: "whatsapp-window|\(caller)", owner: w, acceptButton: acc, declineButton: dec)
            break
        }
        // diagnostics: only small windows (a call window, not the main chat window), once each
        for w in windows where !loggedWindows.contains(where: { CFEqual($0, w) }) {
            loggedWindows.append(w)
            if loggedWindows.count > 20 { loggedWindows.removeFirst() }
            var size = CGSize.zero
            if let v = attr(w, kAXSizeAttribute) { AXValueGetValue(v as! AXValue, .cgSize, &size) }
            if size.width < 700 && size.height < 700 { logShape(w, "WhatsApp window \(Int(size.width))×\(Int(size.height)) → \(found == nil ? "not a call" : "ringing")") }
        }
        windowRing = found
        publishRing()
    }

    /// Call diagnostics, no message text: element roles, button labels and action names only,
    /// to ~/Library/Caches/Stack/isle-calls.txt (last 40 KB). Written only when a call app's banner or window appears.
    private func logShape(_ root: AXUIElement, _ head: String) {
        var out = "\n== \(Date()) \(head)\n"
        func walk(_ e: AXUIElement, _ d: Int) {
            guard d < 10, out.count < 6000 else { return }
            let role = (attr(e, kAXRoleAttribute) as? String) ?? "", sub = (attr(e, kAXSubroleAttribute) as? String) ?? ""
            var line = String(repeating: "  ", count: d) + role + (sub.isEmpty ? "" : "/" + sub)
            if role == (kAXButtonRole as String) {
                line += " title=\((attr(e, kAXTitleAttribute) as? String) ?? "") desc=\((attr(e, kAXDescriptionAttribute) as? String) ?? "") help=\((attr(e, kAXHelpAttribute) as? String) ?? "")"
            }
            if let id = attr(e, kAXIdentifierAttribute) as? String, !id.isEmpty { line += " id=\(id)" }
            var names: CFArray?; AXUIElementCopyActionNames(e, &names)
            let acts = ((names as? [String]) ?? []).map(Self.shown).filter { !$0.hasPrefix("AXScroll") }
            if !acts.isEmpty { line += " actions=\(acts)" }
            out += line + "\n"
            for c in (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { walk(c, d + 1) }
        }
        walk(root, 0)
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Stack/isle-calls.txt")
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try? String((old + out).suffix(40_000)).write(to: url, atomically: true, encoding: .utf8)
    }

    /// Answer or decline in the app itself: its own button, else the banner's action; Accept also brings the app forward.
    static func answer(accept: Bool) {
        guard let r = IsleExtras.shared.ringing else { return }
        IsleExtras.shared.ringing = nil
        var done = false
        if let b = accept ? r.acceptButton : r.declineButton { done = AXUIElementPerformAction(b, kAXPressAction as CFString) == .success }
        if !done, let o = r.owner, let a = accept ? r.acceptAction : r.declineAction { done = AXUIElementPerformAction(o, a as CFString) == .success }
        if !done, accept, let o = r.owner { done = AXUIElementPerformAction(o, kAXPressAction as CFString) == .success }
        if accept, r.provider == "whatsapp" { MiniTimer.bringForward(Self.callApps[0]) }
    }

    /// Open what the banner points at (that chat or that email): press the banner while it's still there,
    /// otherwise bring the app forward.
    static func open(_ el: AXUIElement?, app: IsleNote.App) {
        if let el, AXUIElementPerformAction(el, kAXPressAction as CFString) == .success { return }
        let ids: [IsleNote.App: [String]] = [.whatsapp: ["net.whatsapp.WhatsApp", "desktop.WhatsApp"], .discord: ["com.hnc.Discord"], .mail: ["com.apple.mail"]]
        for id in ids[app] ?? [] {
            if let a = NSRunningApplication.runningApplications(withBundleIdentifier: id).first { a.activate(); return }
            if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { NSWorkspace.shared.openApplication(at: u, configuration: .init()); return }
        }
    }
}
