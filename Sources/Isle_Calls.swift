import Cocoa
import SwiftUI
import CoreAudio
import CoreMediaIO

// MARK: - Calls and camera/mic in use (04 · Calls, 11 · Camera and mic in use)
//
// macOS has no public API for other apps' calls. What it does expose, without any permission prompt:
//   - which processes are capturing from a microphone (Core Audio process objects, macOS 14.2+)
//   - whether any camera is running (Core Media IO)
// So: a known call app (FaceTime, WhatsApp, Zoom, Teams, Discord, Slack) using the mic is a call, with its
// provider colour and layout; any other app using the mic or camera (a browser on Meet, say) shows the
// camera-and-mic activity instead, because Stack can't tell which site it is. Event-driven: no polling.

struct IsleMicUser: Equatable { var pid: pid_t; var bundle: String; var name: String; var provider: String? }

@MainActor
final class IsleCallWatch {
    var onChange: (_ mic: [IsleMicUser], _ camera: Bool) -> Void = { _, _ in }
    private var watched = Set<AudioObjectID>()
    private var cams = Set<CMIOObjectID>()
    private var owners: [pid_t: (bundle: String, name: String)] = [:]
    private let me = Bundle.main.bundleIdentifier ?? "com.user.downloadssorter"

    static let providers: [String: String] = [
        "us.zoom.xos": "zoom", "com.microsoft.teams2": "teams", "com.microsoft.teams": "teams",
        "com.hnc.Discord": "discord", "com.tinyspeck.slackmacgap": "slack",
        "com.apple.FaceTime": "facetime", "com.apple.avconferenced": "facetime",
        "net.whatsapp.WhatsApp": "whatsapp", "desktop.WhatsApp": "whatsapp",
    ]

    func start() {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.scan() }
        }
        var cl = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices), mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                           mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        CMIOObjectAddPropertyListenerBlock(CMIOObjectID(kCMIOObjectSystemObject), &cl, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.scan() }
        }
        scan()
    }

    private func audioProcesses() -> [AudioObjectID] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }
    private func u32(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector) -> UInt32 {
        var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var v: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        _ = AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &v)
        return v
    }
    private func pid(_ id: AudioObjectID) -> pid_t {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyPID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var v: pid_t = 0, size = UInt32(MemoryLayout<pid_t>.size)
        _ = AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &v)
        return v
    }
    private func bundle(_ id: AudioObjectID) -> String {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var s: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &s) == noErr, let v = s?.takeRetainedValue() else { return "" }
        return v as String
    }

    /// The app a helper process belongs to (a browser's helper → the browser).
    static func owner(_ pid: pid_t, bundle: String) -> (bundle: String, name: String) {
        if let app = NSRunningApplication(processIdentifier: pid), let url = app.bundleURL {
            var u = url
            while u.pathComponents.count > 1 {           // walk up to the outermost .app
                let parent = u.deletingLastPathComponent()
                if parent.pathComponents.contains(where: { $0.hasSuffix(".app") }) { u = parent } else { break }
            }
            if let b = Bundle(url: u) {
                let name = (b.object(forInfoDictionaryKey: "CFBundleDisplayName") ?? b.object(forInfoDictionaryKey: "CFBundleName")) as? String
                return (b.bundleIdentifier ?? bundle, name ?? u.deletingPathExtension().lastPathComponent)
            }
        }
        return (bundle, bundle.split(separator: ".").last.map(String.init) ?? bundle)
    }

    func scan() {
        var users: [IsleMicUser] = []
        for p in audioProcesses() {
            if !watched.contains(p) {                     // listen for each process starting/stopping input
                watched.insert(p)
                var a = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyIsRunningInput, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
                AudioObjectAddPropertyListenerBlock(p, &a, .main) { [weak self] _, _ in MainActor.assumeIsolated { self?.scan() } }
            }
            guard u32(p, kAudioProcessPropertyIsRunningInput) != 0 else { continue }
            let b = bundle(p), pd = pid(p)
            let own = owners[pd] ?? Self.owner(pd, bundle: b)          // which app a process belongs to never changes
            owners[pd] = own
            if own.bundle == me || b == me { continue }
            let prov = Self.providers[b] ?? Self.providers[own.bundle]
            // only real apps (Siri's always-on listener and other system daemons capture the mic too)
            if prov == nil {
                let regular = NSRunningApplication.runningApplications(withBundleIdentifier: own.bundle).contains { $0.activationPolicy == .regular }
                if !regular { continue }
            }
            if !users.contains(where: { $0.bundle == own.bundle }) { users.append(IsleMicUser(pid: pd, bundle: own.bundle, name: own.name, provider: prov)) }
        }
        onChange(users, cameraOn())
    }

    private func cameraOn() -> Bool {
        var addr = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices), mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                             mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var size: UInt32 = 0, used: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, &size) == 0, size > 0 else { return false }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, size, &used, &ids) == 0 else { return false }
        var on = false
        for d in ids {
            var a = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                                              mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard), mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard))
            if !cams.contains(d) {
                cams.insert(d)
                CMIOObjectAddPropertyListenerBlock(d, &a, .main) { [weak self] _, _ in MainActor.assumeIsolated { self?.scan() } }
            }
            var v: UInt32 = 0, u: UInt32 = 0
            if CMIOObjectGetPropertyData(d, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &u, &v) == 0, v != 0 { on = true }
        }
        return on
    }

    /// Press the call app's own button (End / Mute) through Accessibility. Returns false if no such button was found.
    static func press(_ bundle: String, end: Bool) -> Bool {
        if pressMenu(bundle, end: end) { return true }
        guard AXIsProcessTrusted(), let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else { return false }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        func attr(_ e: AXUIElement, _ k: String) -> AnyObject? { var v: AnyObject?; return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil }
        // strict: only call controls. Never "Leave group", "Mute chat", "Mute notifications" and the like.
        let exact = end ? ["end", "leave", "end call", "leave call", "hang up", "disconnect", "end meeting", "leave meeting", "decline"]
                        : ["mute", "unmute", "mute microphone", "unmute microphone", "microphone", "turn off microphone", "turn on microphone", "mute mic", "unmute mic"]
        let never = ["group", "chat", "community", "channel", "notification", "conversation", "thread", "server"]
        func matches(_ label: String) -> Bool {
            if never.contains(where: label.contains) { return false }
            return exact.contains(label) || (end && (label.contains("end call") || label.contains("leave call") || label.contains("hang up")))
        }
        var found: AXUIElement?
        func walk(_ e: AXUIElement, _ d: Int) {
            guard found == nil, d < 18 else { return }
            if (attr(e, kAXRoleAttribute) as? String) == (kAXButtonRole as String) {
                let labels = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute]
                    .compactMap { (attr(e, $0) as? String)?.lowercased().trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                if labels.contains(where: matches) { found = e; return }
            }
            for c in (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { walk(c, d + 1) }
        }
        for w in (attr(root, kAXWindowsAttribute) as? [AXUIElement]) ?? [] { walk(w, 0) }
        guard let b = found else { return false }
        return AXUIElementPerformAction(b, kAXPressAction as CFString) == .success
    }

    /// The call app's own menu ("Call › End Call", "Mute Microphone"…), read through Accessibility without opening it.
    static func menuItems(_ bundle: String) -> [(title: String, enabled: Bool, item: AXUIElement)] {
        guard AXIsProcessTrusted(), let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else { return [] }
        func attr(_ e: AXUIElement, _ k: String) -> AnyObject? { var v: AnyObject?; return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil }
        guard let bar = attr(AXUIElementCreateApplication(app.processIdentifier), kAXMenuBarAttribute) else { return [] }
        var out: [(String, Bool, AXUIElement)] = []
        for top in (attr(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
            let t = ((attr(top, kAXTitleAttribute) as? String) ?? "").replacingOccurrences(of: "\u{200E}", with: "")
            guard ["Call", "Meeting", "Calls", "Huddle", "Voice"].contains(t) else { continue }
            for menu in (attr(top, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
                for mi in (attr(menu, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
                    let title = ((attr(mi, kAXTitleAttribute) as? String) ?? "").replacingOccurrences(of: "\u{200E}", with: "")
                    if !title.isEmpty { out.append((title, (attr(mi, kAXEnabledAttribute) as? Bool) ?? false, mi)) }
                }
            }
        }
        return out
    }
    static let endTitles = ["End Call", "Leave Call", "End Meeting", "Leave Meeting", "Leave Huddle", "Hang Up", "Disconnect"]
    /// One read of the app's call menu: is a call on (nil = no such menu), and is the mic muted (nil = unknown).
    static func menuState(_ bundle: String) -> (active: Bool?, muted: Bool?) {
        let items = menuItems(bundle)
        let active = items.first(where: { endTitles.contains($0.title) })?.enabled
        let muted: Bool? = items.contains(where: { $0.title.hasPrefix("Unmute") }) ? true
            : items.contains(where: { $0.title.hasPrefix("Mute Microphone") || $0.title == "Mute" }) ? false : nil
        return (active, muted)
    }
    static func pressMenu(_ bundle: String, end: Bool) -> Bool {
        let items = menuItems(bundle)
        let hit = end ? items.first { endTitles.contains($0.title) && $0.enabled }
                      : items.first { ($0.title.hasPrefix("Mute Microphone") || $0.title.hasPrefix("Unmute Microphone") || $0.title == "Mute" || $0.title == "Unmute") && $0.enabled }
        guard let hit else { return false }
        return AXUIElementPerformAction(hit.item, kAXPressAction as CFString) == .success
    }

    /// Is the app's call window on screen? WhatsApp keeps its mic open after a call ends, so the mic alone isn't proof.
    /// nil when window titles aren't readable (then the mic decides).
    static func callWindowOpen(_ bundle: String) -> Bool? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else { return false }
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        let mine = list.filter { ($0[kCGWindowOwnerPID as String] as? pid_t) == app.processIdentifier }
        let names = mine.compactMap { $0[kCGWindowName as String] as? String }
        let all = (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]]) ?? []
        let readable = all.contains { ($0[kCGWindowOwnerPID as String] as? pid_t) == app.processIdentifier && !(($0[kCGWindowName as String] as? String) ?? "").isEmpty }
        guard readable else { return nil }
        return names.contains { $0.localizedCaseInsensitiveContains("call") || $0.localizedCaseInsensitiveContains("meeting") || $0.localizedCaseInsensitiveContains("huddle") }
    }

    /// Mute / unmute the default input device (the only "cut off" macOS allows from outside the app).
    static func setInputMuted(_ on: Bool) {
        var dev = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev) == noErr else { return }
        var m: UInt32 = on ? 1 : 0
        var ma = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        if AudioObjectSetPropertyData(dev, &ma, 0, nil, UInt32(MemoryLayout<UInt32>.size), &m) != noErr {
            // no mute control on this device: drop its input volume instead
            var vol: Float32 = on ? 0 : 0.75
            var va = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
            AudioObjectSetPropertyData(dev, &va, 0, nil, UInt32(MemoryLayout<Float32>.size), &vol)
        }
    }
}

// MARK: the live call card: seven designed layouts (Round 5). Drag an edge or corner: the card snaps live to the
// nearest layout (normalised distance over 640 × 440). Stack can't see who's on the call, so faces are the app and You.

enum IsleCallLayouts {
    static let all: [(id: String, w: CGFloat, h: CGFloat)] = [("small", 420, 108), ("square", 290, 290), ("medium", 400, 214),
                                                              ("wide", 620, 150), ("tall", 290, 450), ("large", 440, 334), ("theater", 640, 420)]
    static func nearest(_ w: CGFloat, _ h: CGFloat) -> String {
        all.min { pow(($0.w - w) / 640, 2) + pow(($0.h - h) / 440, 2) < pow(($1.w - w) / 640, 2) + pow(($1.h - h) / 440, 2) }!.id
    }
}

struct IsleCallCard: View {
    @ObservedObject var x = IsleExtras.shared
    var k: CGFloat, h: CGFloat, ns: Namespace.ID
    var mute: () -> Void = {}, speaker: () -> Void = {}, openApp: () -> Void = {}, end: () -> Void = {}
    @State private var startSize: CGSize?
    var body: some View {
        if let c = x.call, let p = IsleProvider.all[c.provider] {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let time = isleFmt(ctx.date.timeIntervalSince(c.started))
                Group {
                    switch x.callLayout {
                    case "small": row(c, p, time)
                    case "wide": wide(c, p, time)
                    case "large", "tall", "theater": tiles(c, p, time)
                    case "square": stage(c, p, time, compact: true)
                    default: stage(c, p, time, compact: false)
                    }
                }
                .frame(height: h)
                .overlay { edges }
            }
        }
    }

    // a symmetric group: the app, and You
    private func faces(_ c: IsleCall, _ size: CGFloat) -> some View {
        IsleAppIcon(bundle: c.bundle, provider: c.provider, size: size)
            .overlay(alignment: .bottomTrailing) {
                if c.muted { Glyph(name: "micOff", size: size * 0.3, color: .white).padding(3 * k).background(Circle().fill(IsleTint.red)).offset(x: 4 * k, y: 4 * k) }
            }
    }
    private func capsule(_ p: IsleProvider, _ c: IsleCall, _ time: String) -> some View {
        HStack(spacing: 6 * k) {
            IsleProviderBadge(id: c.provider, size: 14 * k).morph("call-icon", ns)
            Text(p.name)
            IsleDigits(value: time, size: 12.5 * k, weight: .medium, color: p.color, roll: false).morph("call-time", ns)
        }
        .font(.system(size: 12.5 * k, weight: .medium)).foregroundStyle(IsleTint.label(0.78))
        .padding(.leading, 4 * k).padding(.trailing, 10 * k).padding(.vertical, 3 * k)
        .background(Capsule().fill(p.color.mix(Color.white.opacity(0.04), 0.16)))
        .overlay(Capsule().strokeBorder(p.color.opacity(0.4), lineWidth: 0.5))
    }
    private func controls(_ c: IsleCall, _ p: IsleProvider, size: CGFloat, gap: CGFloat, four: Bool = true) -> some View {
        HStack(spacing: gap) {
            Button(action: mute) { Glyph(name: c.muted ? "micOff" : "mic", size: 20 * k, color: c.muted ? .black : .white).id(c.muted).swapIn() }
                .buttonStyle(IsleRound(kind: c.muted ? .white : .gray, size: size)).help(c.muted ? "Unmute" : "Mute")
            if four {
                Button(action: speaker) { Glyph(name: "volume", size: 21 * k, color: .white) }.buttonStyle(IsleRound(kind: .gray, size: size)).help("Output device")
                Button(action: openApp) { Glyph(name: p.share ? "share" : "message", size: 20 * k, color: .white) }.buttonStyle(IsleRound(kind: .gray, size: size)).help("Open \(p.name)")
            }
            Button(action: end) { Glyph(name: "phoneDown", size: 22 * k, color: .white) }.buttonStyle(IsleRound(kind: .red, size: size)).help("Hang up")
        }
    }
    /// Stage (400 × 194) and Square (290 × 270): group, title, capsule, controls; spare height split evenly.
    private func stage(_ c: IsleCall, _ p: IsleProvider, _ time: String, compact: Bool) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(spacing: 0) {
                faces(c, (compact ? 44 : 40) * k).fx()
                Text(c.title).font(.system(size: (compact ? 17 : 16) * k, weight: .semibold)).padding(.top, 6 * k).lineLimit(1).fx()
                capsule(p, c, time).padding(.top, 5 * k).fx()
            }
            Spacer(minLength: 10 * k)
            controls(c, p, size: (compact ? 46 : 48) * k, gap: (compact ? 12 : 18) * k).fx()
        }
        .padding(.vertical, 14 * k).padding(.horizontal, (compact ? 16 : 20) * k)
    }
    /// Row (420 × 88): faces · title + time · mute, end.
    private func row(_ c: IsleCall, _ p: IsleProvider, _ time: String) -> some View {
        HStack(spacing: 12 * k) {
            HStack(spacing: 12 * k) {
                IsleAppIcon(bundle: c.bundle, provider: c.provider, size: 40 * k)
                VStack(alignment: .leading, spacing: 2 * k) {
                    Text(c.title).font(.system(size: 15 * k, weight: .semibold)).lineLimit(1)
                    HStack(spacing: 6 * k) {
                        IsleProviderBadge(id: c.provider, size: 14 * k).morph("call-icon", ns)
                        Text(p.name)
                        IsleDigits(value: time, size: 13 * k, weight: .medium, color: p.color, roll: false).morph("call-time", ns)
                    }.font(.system(size: 13 * k, weight: .medium)).foregroundStyle(IsleTint.secondary)
                }
            }.fx()
            Spacer(minLength: 0)
            controls(c, p, size: 46 * k, gap: 12 * k, four: false).fx()
        }
        .padding(.horizontal, (h - 46 * k) / 2)
    }
    /// Wide (620 × 130): one line, faces · title + capsule · four controls.
    private func wide(_ c: IsleCall, _ p: IsleProvider, _ time: String) -> some View {
        HStack(spacing: 14 * k) {
            faces(c, 46 * k).fx()
            VStack(alignment: .leading, spacing: 4 * k) {
                Text(c.title).font(.system(size: 17 * k, weight: .semibold)).lineLimit(1)
                capsule(p, c, time)
            }.fx()
            Spacer(minLength: 0)
            controls(c, p, size: 46 * k, gap: 12 * k).fx()
        }
        .padding(.horizontal, 22 * k)
    }
    /// Grid (440 × 314), Tall (290 × 430), Theater (640 × 400): video tiles, controls below.
    private func tiles(_ c: IsleCall, _ p: IsleProvider, _ time: String) -> some View {
        let tall = x.callLayout == "tall"
        return VStack(spacing: 10 * k) {
            HStack {
                Text(c.title).font(.system(size: 15 * k, weight: .semibold)).lineLimit(1)
                Spacer()
                HStack(spacing: 6 * k) {
                    IsleProviderBadge(id: c.provider, size: 14 * k).morph("call-icon", ns)
                    Text(p.name)
                    IsleDigits(value: time, size: 13 * k, weight: .medium, color: p.color, roll: false).morph("call-time", ns)
                }.font(.system(size: 13 * k, weight: .medium)).foregroundStyle(IsleTint.secondary)
            }.fx()
            let layout = tall ? AnyLayout(VStackLayout(spacing: 8 * k)) : AnyLayout(HStackLayout(spacing: 8 * k))
            layout {
                tile(LinearGradient(colors: [p.color, p.color.mix(.black, 0.55)], startPoint: .topLeading, endPoint: .bottomTrailing),
                     name: p.name) { IsleAppIcon(bundle: c.bundle, provider: c.provider, size: 46 * k) }
                tile(LinearGradient(colors: [IsleTint.hex(0x636366), IsleTint.hex(0x2c2c2e)], startPoint: .topLeading, endPoint: .bottomTrailing),
                     name: c.muted ? "Muted" : "You") { Text("You").font(.system(size: 26 * k, weight: .semibold)) }
            }.fx()
            controls(c, p, size: 52 * k, gap: 18 * k).frame(height: 52 * k).fx()
        }
        .padding(.top, 16 * k).padding(.horizontal, 18 * k).padding(.bottom, 18 * k)
    }
    private func tile<C: View>(_ bg: LinearGradient, name: String, @ViewBuilder _ center: () -> C) -> some View {
        ZStack(alignment: .bottomLeading) {
            bg.overlay(Color.black.opacity(0.3))
            center().frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(name).font(.system(size: 12 * k, weight: .semibold)).padding(10 * k)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16 * k, style: .circular))
    }
    /// Resize handles: the sides, the bottom and the bottom corners (3-pt bars on hover). The card stays centred.
    private var edges: some View {
        GeometryReader { g in
            let W = g.size.width, H = g.size.height
            let drag = { (dx: CGFloat, dy: CGFloat) -> AnyGesture<DragGesture.Value> in
                AnyGesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onEnded { _ in startSize = nil; x.callDrag = nil }
                    .onChanged { v in
                        if startSize == nil { startSize = CGSize(width: W, height: H) }     // measure from where the drag began
                        let s0 = startSize!
                        let w = s0.width / k + 2 * dx * v.translation.width / k, hh = s0.height / k + 20 + dy * v.translation.height / k
                        let near = IsleCallLayouts.nearest(min(700, max(260, w)), min(480, max(100, hh)))
                        x.callDrag = CGSize(width: max(200, w) * k, height: max(70, hh - 20) * k)
                        if near != x.callLayout { withAnimation(IsleMotion.css) { x.callLayout = near } }
                    })
            }
            ZStack {
                IsleEdgeBar(vertical: true, k: k).frame(width: 16 * k, height: H * 0.6).position(x: 8 * k, y: H / 2).gesture(drag(-1, 0))
                IsleEdgeBar(vertical: true, k: k).frame(width: 16 * k, height: H * 0.6).position(x: W - 8 * k, y: H / 2).gesture(drag(1, 0))
                IsleEdgeBar(vertical: false, k: k).frame(width: W * 0.5, height: 16 * k).position(x: W / 2, y: H - 8 * k).gesture(drag(0, 1))
                Color.clear.frame(width: 18 * k, height: 18 * k).contentShape(Rectangle()).position(x: 9 * k, y: H - 9 * k).gesture(drag(-1, 1))
                Color.clear.frame(width: 18 * k, height: 18 * k).contentShape(Rectangle()).position(x: W - 9 * k, y: H - 9 * k).gesture(drag(1, 1))
            }
        }
    }
}

/// A 3-pt bar that appears only while hovered (so there's never a permanent grip).
struct IsleEdgeBar: View {
    var vertical: Bool, k: CGFloat
    @State private var hover = false
    var body: some View {
        ZStack {
            Color.clear.contentShape(Rectangle())
            Capsule().fill(Color.white.opacity(hover ? 0.45 : 0))
                .frame(width: vertical ? 3 * k : nil, height: vertical ? nil : 3 * k)
                .padding(vertical ? .vertical : .horizontal, 6 * k)
        }
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.15), value: hover)
    }
}

/// The app's own icon (for apps outside the provider table), or the provider badge.
struct IsleAppIcon: View {
    var bundle: String, provider: String?, size: CGFloat
    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().interpolation(.high).frame(width: size, height: size)
        } else if let provider {
            IsleProviderBadge(id: provider, size: size)
        } else {
            RoundedRectangle(cornerRadius: size * 0.3).fill(IsleTint.gray).frame(width: size, height: size)
        }
    }
}

// MARK: camera and mic in use, open (460 × 88)

struct IslePrivacyCard: View {
    @ObservedObject var x = IsleExtras.shared
    var k: CGFloat, h: CGFloat
    var cutMic: () -> Void = {}
    var body: some View {
        if let p = x.privacy {
            let using = [p.camera ? "camera" : nil, p.mic ? "mic" : nil].compactMap { $0 }.joined(separator: " and ")
            HStack(spacing: 12 * k) {
                HStack(spacing: 12 * k) {
                    IslePlate(k: k) { IsleAppIcon(bundle: p.bundle, provider: IsleProvider.all[p.provider] != nil ? p.provider : nil, size: 28 * k) }
                    VStack(alignment: .leading, spacing: 1 * k) {
                        Text(using.isEmpty ? "\(p.name) has no access" : "\(p.name) is using your \(using)").font(.system(size: 14 * k, weight: .semibold)).lineLimit(1)
                        Text(p.mic ? "Tap the mic to mute it instantly" : "The camera stops when \(p.name) stops it")
                            .font(.system(size: 12 * k, weight: .medium)).foregroundStyle(IsleTint.secondary).lineLimit(1)
                    }
                }.fx()
                Spacer(minLength: 0)
                HStack(spacing: 12 * k) {
                    Glyph(name: p.camera ? "video" : "videoOff", size: 19 * k, color: p.camera ? IsleTint.green : .white)
                        .frame(width: 46 * k, height: 46 * k)
                        .background(Circle().fill(LinearGradient(colors: p.camera ? [IsleTint.green.opacity(0.4), IsleTint.green.opacity(0.18)] : [.white.opacity(0.2), .white.opacity(0.07)],
                                                                 startPoint: .top, endPoint: .bottom)))
                    Button(action: cutMic) { Glyph(name: p.mic ? "mic" : "micOff", size: 19 * k, color: p.mic ? IsleTint.orange : .white) }
                        .buttonStyle(IsleRound(kind: p.mic ? .tint(IsleTint.orange) : .gray, size: 46 * k))
                }.fx()
            }
            .padding(.horizontal, (h - 46 * k) / 2).frame(height: h)
        }
    }
}

// MARK: incoming call (04 · Incoming, 440 × 88): caller + provider badge, Decline (red) and Accept (green, pulsing)

struct IsleRingingCard: View {
    @ObservedObject var x = IsleExtras.shared
    var k: CGFloat, h: CGFloat, ns: Namespace.ID
    var accept: () -> Void = {}, decline: () -> Void = {}
    var body: some View {
        if let r = x.ringing, let p = IsleProvider.all[r.provider] {
            let person = IslePerson.from(r.caller)
            HStack(spacing: 12 * k) {
                HStack(spacing: 12 * k) {
                    ZStack(alignment: .bottomTrailing) {
                        Circle().fill(LinearGradient(colors: [person.hue.0, person.hue.1], startPoint: .top, endPoint: .bottom))
                            .frame(width: 46 * k, height: 46 * k)
                            .overlay(Text(person.initials).font(.system(size: 17 * k, weight: .semibold)).foregroundStyle(.white))
                        IsleProviderBadge(id: r.provider, size: 20 * k)
                            .padding(2 * k).background(RoundedRectangle(cornerRadius: 8 * k).fill(.black))
                            .offset(x: 5 * k, y: 4 * k).morph("call-icon", ns)
                    }.fx()
                    VStack(alignment: .leading, spacing: 1 * k) {
                        Text(r.detail.isEmpty ? p.kind : r.detail).font(.system(size: 12 * k, weight: .medium)).foregroundStyle(IsleTint.secondary).lineLimit(1).fx()
                        Text(r.caller).font(.system(size: 15 * k, weight: .semibold)).lineLimit(1).fx()
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: 12 * k) {
                    Button(action: decline) { Glyph(name: "phoneDown", size: 22 * k, color: .white) }
                        .buttonStyle(IsleRound(kind: .red, size: 46 * k)).help("Decline")
                    Button(action: accept) { Glyph(name: r.video ? "video" : "phone", size: (r.video ? 22 : 20) * k, color: .white) }
                        .buttonStyle(IsleRound(kind: .green, size: 46 * k)).help("Accept")
                }.fx()
            }
            .padding(.horizontal, (h - 46 * k) / 2).frame(height: h)
        }
    }
}
