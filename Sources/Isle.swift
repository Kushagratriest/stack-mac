import Cocoa
import SwiftUI
import Combine
import Carbon
import CoreAudio

// MARK: - Isle: Stack's island, a native port of Kush's "Isle" design
//
// Source of truth: ~/Stack/prototypes/isle_spec (App.tsx + index.css, the live board). Every size, radius,
// colour, spring and timing below is the prototype's own value, on its 26-pt menu-bar canvas:
//   - design points × k, where k = real notch height / 26 (179 × 32 pt on the 13-inch Air → k ≈ 1.23)
//   - compact pills are the REAL notch width + 2 × wing × k (wing = (design width − 145) / 2)
//   - detached cards keep design width × k (never over 45% of the screen), 10 pt below the notch.
// Files: Isle.swift (geometry, states, springs, melt layer, window, Stack API) · Isle_Parts.swift (glyphs in use,
// waveform, digits, rings, badges, ambient, glass controls) · Isle_Cards.swift (every compact pill, alert and card)
// · Isle_Glyphs.swift (the prototype's glyph set).

// MARK: geometry

struct IsleGeo: Equatable {
    var screen: CGRect                 // the screen with the notch (or the main one)
    var notch: CGRect                  // the camera housing, screen coordinates (y up)
    var hasNotch: Bool
    var k: CGFloat { notch.height / 26 }
    /// Pills beside the camera: text, icons and wings sized to the menu bar's own text (13 pt for the
    /// design's 12.5), not stretched by the taller real notch. Height still follows the notch.
    var kc: CGFloat { min(k, 13 / 12.5) }
    var bar: CGFloat { notch.height }

    static func read() -> IsleGeo {
        let scr = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
        if scr.safeAreaInsets.top > 0, let l = scr.auxiliaryTopLeftArea, let r = scr.auxiliaryTopRightArea {
            let h = scr.safeAreaInsets.top
            return IsleGeo(screen: scr.frame, notch: CGRect(x: l.maxX, y: scr.frame.maxY - h, width: r.minX - l.maxX, height: h), hasNotch: true)
        }
        // No notch (external display, clamshell): a virtual one sized like the menu bar, at the top centre.
        let barH = max(24, scr.frame.maxY - scr.visibleFrame.maxY)
        let w = barH * 145 / 26
        return IsleGeo(screen: scr.frame, notch: CGRect(x: scr.frame.midX - w / 2, y: scr.frame.maxY - barH, width: w, height: barH), hasNotch: false)
    }
    /// The 13-inch Air, for offscreen renders.
    static let air = IsleGeo(screen: CGRect(x: 0, y: 0, width: 1470, height: 956),
                             notch: CGRect(x: 645.5, y: 924, width: 179, height: 32), hasNotch: true)
}

// MARK: states (prototype `View`, `ActivityId`, `AlertId`)

enum IsleAct: String, CaseIterable { case music, timer, call, shelf, video, download, session, privacy, record }

enum IsleAlertID: String { case airpods, charging, focus, timerDone, airdrop, tool, callEnded, replySent, copied, screenshot, downloaded, toast }

enum IsleView: Equatable {
    case idle
    case compact(IsleAct, bubble: IsleAct?)
    case expanded(IsleAct)
    case alert(IsleAlertID)
    case notify(replying: Bool)
    case command
    case hud
    case orbit
    case clipboard
    case stack
    case share
    case batteries
    case ringing

    /// prototype keyOf()
    var key: String {
        switch self {
        case .idle: return "idle"
        case .compact(let a, _): return "compact-\(a.rawValue)"
        case .expanded(let a): return "expanded-\(a.rawValue)"
        case .alert(let a): return "alert-\(a.rawValue)"
        case .notify(let r): return r ? "notify-reply" : "notify"
        case .command: return "command"
        case .hud: return "hud"
        case .orbit: return "drop"
        case .clipboard: return "clipboard"
        case .stack: return "stack"
        case .share: return "share"
        case .batteries: return "batteries"
        case .ringing: return "ringing"
        }
    }
    var bubble: IsleAct? { if case .compact(_, let b) = self { return b }; return nil }
    var isExpandedCard: Bool { if case .expanded = self { return true }; return false }
    var isCompact: Bool { if case .compact = self { return true }; return false }
}

/// [width, height, bottom radius] while attached to the notch (prototype `shapes`, design points).
enum IsleShapes {
    static let BAR: CGFloat = 26, NOTCH: CGFloat = 145, DETACH_GAP: CGFloat = 10
    static let table: [String: (CGFloat, CGFloat, CGFloat)] = [
        "idle": (NOTCH, BAR, 9),
        "compact-music": (261, BAR, 12), "compact-timer": (275, BAR, 12), "compact-call": (287, BAR, 12),
        "compact-shelf": (275, BAR, 12), "compact-video": (275, BAR, 12), "compact-session": (275, BAR, 12),
        "compact-privacy": (275, BAR, 12), "compact-record": (275, BAR, 12), "compact-download": (275, BAR, 12),
        "expanded-music": (440, 226, 38), "expanded-timer": (400, 100, 30), "expanded-video": (440, 354, 38),
        "expanded-shelf": (420, 166, 34), "expanded-session": (400, 100, 30), "expanded-download": (440, 214, 36),
        "expanded-privacy": (460, 108, 32), "expanded-record": (400, 100, 30), "expanded-call": (400, 214, 36),
        "expanded-call-small": (420, 108, 32), "expanded-call-square": (290, 290, 40), "expanded-call-wide": (620, 150, 34),
        "expanded-call-tall": (290, 450, 40), "expanded-call-large": (440, 334, 38), "expanded-call-theater": (640, 420, 38),
        "alert-callEnded": (325, BAR, 12), "alert-replySent": (325, BAR, 12), "alert-copied": (325, BAR, 12),
        "alert-screenshot": (325, BAR, 12), "alert-downloaded": (345, BAR, 12), "alert-toast": (345, BAR, 12),
        "alert-charging": (345, BAR, 12), "alert-focus": (325, BAR, 12), "alert-timerDone": (325, BAR, 12),
        "alert-airpods": (344, 92, 28), "alert-airdrop": (384, 92, 28), "alert-tool": (384, 92, 28),
        "notify": (420, 118, 34), "notify-reply": (420, 196, 34),
        "command": (480, 128, 34), "clipboard": (480, 200, 36), "share": (460, 152, 34),
        "hud": (345, BAR, 12), "batteries": (460, 136, 34), "ringing": (440, 108, 32), "stack": (460, 290, 36),
    ]
}

/// The spring targets of one state, in real points (prototype measure(), anchor "notch").
struct IsleTarget: Equatable {
    var w: CGFloat, h: CGFloat, r: CGFloat, rt: CGFloat, y: CGFloat, nw: CGFloat
    var detached: Bool { y > 0 }
    /// Content box (laid out at the target size; the growing shape reveals it).
    var inset: CGFloat
}

@MainActor extension IsleGeo {
    /// Notification cards use the menu-bar scale (≈1.04×) instead of the card scale (≈1.23×).
    static func cardScale(_ view: IsleView, k: CGFloat, kc: CGFloat) -> CGFloat {
        if case .notify = view { return kc }
        return k
    }
    static func longClock(_ view: IsleView) -> Bool {
        guard case .compact(let act, _) = view else { return false }
        let x = IsleExtras.shared, now = Date()
        switch act {
        case .call: return (x.call.map { now.timeIntervalSince($0.started) } ?? 0) >= 3600
        case .timer: return (x.timer?.shown(now) ?? 0) >= 3600
        case .record: return (x.record?.seconds ?? 0) >= 3600
        case .video: return ((x.video.map { $0.length - $0.position }) ?? 0) >= 3600
        default: return false
        }
    }
    func measure(_ view: IsleView) -> IsleTarget {
        if case .orbit = view {           // a circle that grows from 210 to 250 as the file approaches
            let d = (210 + 40 * CGFloat(IsleExtras.shared.orbit?.pull ?? 0)) * k
            return IsleTarget(w: d, h: d, r: d / 2, rt: d / 2, y: bar + IsleShapes.DETACH_GAP * k, nw: notch.width, inset: 0)
        }
        var key = view.key
        if case .expanded(.call) = view, IsleExtras.shared.callLayout != "medium" { key += "-" + IsleExtras.shared.callLayout }
        let (dw, dh, dr) = IsleShapes.table[key] ?? IsleShapes.table["idle"]!
        if dh > IsleShapes.BAR {      // detached card: the notch goes back to being hardware
            let s = Self.cardScale(view, k: k, kc: kc)   // notifications are drawn smaller (Kush: "a bit smaller")
            let w = min(dw * s, (screen.width * 0.45).rounded())
            return IsleTarget(w: w, h: (dh - 20) * s, r: dr * s, rt: dr * s, y: bar + IsleShapes.DETACH_GAP * k, nw: notch.width, inset: 16 * s)
        }
        // past an hour the clock reads h:mm:ss: both wings grow by 12 so it never crowds
        let w = notch.width + (dw - IsleShapes.NOTCH + (Self.longClock(view) ? 24 : 0)) * kc
        return IsleTarget(w: w, h: bar, r: dr * k, rt: 0, y: 0, nw: w, inset: bar + 10 * k)
    }
}

// MARK: - springs (prototype useShapeSpring: SwiftUI-style response/damping, unit mass, velocity kept on retarget)

struct IsleSpringParams { var k: Double; var c: Double
    init(_ response: Double, _ damping: Double) { k = pow(2 * .pi / response, 2); c = 4 * .pi * damping / response }
}
enum IsleMotion {
    static let growW = IsleSpringParams(0.50, 0.64), growH = IsleSpringParams(0.55, 0.72)
    static let shrinkW = IsleSpringParams(0.44, 0.78), shrinkH = IsleSpringParams(0.42, 0.82)
    /// The CSS --spring curve (linear(), ~1.7% overshoot) over 600 ms, as a SwiftUI spring.
    static let css = Animation.spring(response: 0.47, dampingFraction: 0.79)
    /// Bubble `left` transition: the same curve over 750 ms.
    static let bubble = IsleSpringParams(0.59, 0.79)
    /// The card follows the pointer sideways over ~160 ms while you tear it off.
    static let followX = IsleSpringParams(0.2, 0.9)
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}

struct IsleShapeNow: Equatable {
    var w: CGFloat = 0, h: CGFloat = 0, r: CGFloat = 0, rt: CGFloat = 0, y: CGFloat = 0, nw: CGFloat = 0
    var bx: CGFloat = 0            // bubble: offset of its left edge from the body's right edge
    var x: CGFloat = 0             // sideways pull while tearing a card off
    var dh: CGFloat = 0            // the strand joining notch and card while tearing
}

/// Integrates the island's axes with real spring physics on the display's refresh, only while something moves.
@MainActor
final class IsleSpring: ObservableObject {
    @Published private(set) var now = IsleShapeNow()
    private struct Axis { var x: Double; var v: Double = 0; var to: Double; var p: IsleSpringParams }
    private var axes: [Axis] = []
    private var timer: Timer?
    private var last = CACurrentMediaTime()
    private var started = false

    /// Set new targets. Width-like axes get the bouncier width spring; grow vs shrink is decided by area.
    func go(_ t: IsleShapeNow, animate: Bool = true) {
        let vals: [Double] = [t.w, t.h, t.r, t.rt, t.y, t.nw, t.bx, t.x, t.dh].map(Double.init)
        if !started || !animate || IsleMotion.reduced {
            axes = vals.map { Axis(x: $0, to: $0, p: IsleMotion.growH) }
            started = true
            stop(); publish(); return
        }
        let grow = Double(t.w * t.h) > axes[0].to * axes[1].to
        for i in 0..<9 {
            axes[i].to = vals[i]
            axes[i].p = i == 6 ? IsleMotion.bubble : i == 7 ? IsleMotion.followX : (i == 0 || i == 5) ? (grow ? IsleMotion.growW : IsleMotion.shrinkW)
                                                                          : (grow ? IsleMotion.growH : IsleMotion.shrinkH)
        }
        if timer == nil {
            last = CACurrentMediaTime()
            let tm = Timer(timeInterval: 1 / 120, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
            RunLoop.main.add(tm, forMode: .common)
            timer = tm
        }
    }
    private func tick() {
        let t = CACurrentMediaTime()
        let dt = min(1 / 30, t - last); last = t
        var settled = true
        for i in axes.indices {
            var a = axes[i], done = false
            for _ in 0..<4 {                                   // 4 sub-steps per frame
                let f = -a.p.k * (a.x - a.to) - a.p.c * a.v
                a.v += f * dt / 4; a.x += a.v * dt / 4
                done = abs(a.x - a.to) < 0.25 && abs(a.v) < 2
            }
            if !done { settled = false }
            axes[i] = a
        }
        if settled { for i in axes.indices { axes[i].x = axes[i].to; axes[i].v = 0 }; stop() }
        publish()
    }
    private func stop() { timer?.invalidate(); timer = nil }
    private func publish() {
        guard axes.count == 9 else { return }
        let n = IsleShapeNow(w: max(0, axes[0].x), h: max(0, axes[1].x), r: max(0, axes[2].x), rt: max(0, axes[3].x),
                             y: axes[4].x, nw: max(0, axes[5].x), bx: axes[6].x, x: axes[7].x, dh: max(0, axes[8].x))
        if n != now { now = n }
    }
}

// MARK: - model

struct IsleSong: Equatable {
    var name: String, artist: String, playing: Bool, artURL: String
    var position: Double, duration: Double, at = Date()
    func pos(_ now: Date) -> Double { min(duration, position + (playing ? now.timeIntervalSince(at) : 0)) }
}

/// Stack's study timer, shown as the prototype's "session" (Stack section of the board).
struct IsleSession: Equatable {
    var mode: String                   // focus | study | break
    var running: Bool, remaining: Double, length: Double, countUpStart: Date?, finished: Bool
    var title: String, next: String, meta: String
    var at = Date()
    var countUp: Bool { countUpStart != nil }
    func shown(_ now: Date) -> Double {
        if let s = countUpStart { return now.timeIntervalSince(s) }
        return max(0, running ? remaining - now.timeIntervalSince(at) : remaining)
    }
    /// Fraction left (1 = full), for the fill level and the ring.
    func left(_ now: Date) -> Double { countUp || length <= 0 ? 1 : max(0, min(1, shown(now) / length)) }
    var active: Bool { running || countUpStart != nil || (!finished && length > 0 && remaining < length && remaining > 0) }
}

/// A notification under the notch (prototype `Note`). Only real sources: Stack's Claude Code chats and
/// Antigravity hand-offs, and Stack's own messages.
struct IsleNote: Equatable, Identifiable {
    enum App: String { case whatsapp, discord, mail, claude, antigravity, stack, chat }
    var id: String
    var app: App
    var from: String
    var person: IslePerson? = nil
    var title: String? = nil
    var text: String
    var time = Date()
    var replies: [String]? = nil
    var photo: NSImage? = nil
    var target: String? = nil          // Claude session id, hand-off id, or team chat room
    var canReply: Bool { app != .stack && target != nil }
}

struct IslePerson: Equatable { var name: String; var initials: String; var hue: (Color, Color)
    static func == (a: IslePerson, b: IslePerson) -> Bool { a.name == b.name }
    /// Initials and a two-stop gradient picked from the name (the prototype's people palette).
    static func from(_ name: String) -> IslePerson {
        let words = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let ini = (words.prefix(2).compactMap { $0.first.map(String.init) }.joined()).uppercased()
        let hues: [(UInt32, UInt32)] = [(0xffb199, 0xff5e7d), (0x7fd6ff, 0x0a84ff), (0xffe17a, 0xff9f0a), (0xa8f08f, 0x28b463), (0xdcb3ff, 0x8e5cff), (0xff9ec4, 0xe5367a)]
        let h = hues[Int(name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xffff }) % hues.count]
        return IslePerson(name: name, initials: ini.isEmpty ? "?" : ini, hue: (IsleTint.hex(h.0), IsleTint.hex(h.1)))
    }
}

/// What a transient alert shows (prototype Snapshot fields read by AlertContent).
struct IsleAlert: Equatable {
    var id: IsleAlertID
    var uid = UUID()
    var glyph = "check", color = Color.white, text = "", detail = ""     // toast
    var app: IsleNote.App = .claude                                     // replySent
    var on = true                                                       // focus on/off
    var level: Double = 0.82                                            // charging
    var image: NSImage? = nil                                           // screenshot
    var seconds: Double = 2.3
    static func == (a: IsleAlert, b: IsleAlert) -> Bool { a.uid == b.uid }
}

@MainActor
final class IsleModel: ObservableObject {
    @Published var geo = IsleGeo.read()
    @Published var song: IsleSong?
    @Published var art: NSImage?
    @Published var artTint = Color.white
    @Published var artBlur: NSImage?
    @Published var liked = false
    @Published var output = ""
    @Published var session: IsleSession?
    @Published var claudeWorking: [(id: String, title: String, since: Date)] = [] { didSet {} }
    @Published var notes: [IsleNote] = []
    @Published var replying = false
    @Published var replyText = ""
    @Published var alert: IsleAlert?
    @Published var open: IsleAct?
    @Published var commandOpen = false
    @Published var stackOpen = false
    @Published var commandText = ""
    @Published var chips: [String] = []
    @Published var hover = false
    @Published var pressed = false
    @Published var seekPreview: Double? = nil          // board only: freeze a hover preview
    @Published var tear: CGSize?                        // a card being pulled off the notch (pointer offset)
    @Published var pinned: Set<IsleAct> = []            // torn-off cards floating on the desktop
    var since: [IsleAct: Date] = [:]          // when each activity appeared: the newest one keeps the island

    /// Live activities, newest first (pinned ones live in their own window, not on the notch).
    var acts: [IsleAct] { present.filter { !pinned.contains($0) }.sorted { (since[$0] ?? .distantPast) > (since[$1] ?? .distantPast) } }
    var present: [IsleAct] {
        var a: [IsleAct] = []
        if let s = song, s.playing { a.append(.music) }
        if let s = session, s.active { a.append(.session) }
        let x = IsleExtras.shared
        if x.timer != nil { a.append(.timer) }
        if x.call != nil { a.append(.call) }
        if !x.shelf.isEmpty { a.append(.shelf) }
        if x.video != nil { a.append(.video) }
        if !x.downloads.isEmpty { a.append(.download) }
        if x.privacy != nil { a.append(.privacy) }
        if x.record != nil { a.append(.record) }
        return a
    }
    /// The spring targets for the current state (+ hover peek, bubble).
    func shapeTarget() -> IsleShapeNow {
        let v = view, t = geo.measure(v), k = geo.k, bar = geo.bar
        let peek = hover && v.isCompact
        let kc = geo.kc
        if let d = tear, t.y > 0 {                       // tearing: the card follows the pointer, a strand stretches, then snaps
            let y = t.y + max(-t.y + bar, d.height), stretching = d.height < 64 * k && abs(d.width) < 150 * k
            return IsleShapeNow(w: t.w, h: t.h, r: t.r, rt: t.r, y: y, nw: geo.notch.width, bx: -22 * kc, x: d.width,
                                dh: stretching ? max(0, y - 20 * k) : 0)
        }
        let lean: CGFloat = peek ? 16 * kc : 0
        return IsleShapeNow(w: t.w + lean, h: t.h + (peek ? 3 * kc : 0), r: t.r, rt: t.rt, y: t.y,
                            nw: t.y > 0 ? geo.notch.width : t.nw + lean, bx: v.bubble != nil ? 7 * kc : -22 * kc)
    }
    func note(_ a: IsleAct, present: Bool) {
        if present { if since[a] == nil { since[a] = Date() } } else { since[a] = nil }
    }

    /// Priority: replying > alert > notification > command bar > expanded > compact (+ bubble) > idle.
    var view: IsleView {
        if IsleExtras.shared.ringing != nil { return .ringing }      // incoming call: above everything, not dismissable
        if IsleExtras.shared.orbit != nil { return .orbit }
        if !IsleExtras.shared.shareFiles.isEmpty { return .share }
        if replying, !notes.isEmpty { return .notify(replying: true) }
        if let a = alert { return .alert(a.id) }
        if IsleExtras.shared.hud != nil { return .hud }
        if !notes.isEmpty { return .notify(replying: false) }
        if commandOpen { return .command }
        if IsleExtras.shared.clipboardOpen { return .clipboard }
        if stackOpen { return .stack }
        if IsleExtras.shared.batteriesOpen && acts.isEmpty && open == nil { return .batteries }
        if let o = open { return .expanded(o) }
        let a = acts
        if let p = a.first { return .compact(p, bubble: a.count > 1 ? a[1] : nil) }
        return .idle
    }
}

// MARK: - the island view

struct IsleActions {
    var expand: (IsleAct) -> Void = { _ in }
    var openBubble: (IsleAct) -> Void = { _ in }
    var music: (String) -> Void = { _ in }
    var seek: (Double) -> Void = { _ in }
    var toggleLike: () -> Void = {}
    var toggleOutput: () -> Void = {}
    var toggleSession: () -> Void = {}
    var stopSession: () -> Void = {}
    var replyNote: () -> Void = {}
    var sendReply: (String) -> Void = { _ in }
    var cancelReply: () -> Void = {}
    var dismissNote: () -> Void = {}
    var openNote: () -> Void = {}
    var command: (String) -> Void = { _ in }
    var runCommand: () -> Void = {}
    var closeCommand: () -> Void = {}
    var runTool: (String) -> Void = { _ in }
    var muteCall: () -> Void = {}
    var copyClip: (IsleClip) -> Void = { _ in }
    var clipToOrbit: (IsleClip) -> Void = { _ in }
    var clearShelf: () -> Void = {}
    var openStack: () -> Void = {}
    var shareTo: (String) -> Void = { _ in }
    var toggleTimer: () -> Void = {}
    var cancelTimer: () -> Void = {}
    var closeStack: () -> Void = {}
    var openCallApp: () -> Void = {}
    var endCall: () -> Void = {}
    var acceptCall: () -> Void = {}
    var declineCall: () -> Void = {}
    var tear: (CGSize) -> Void = { _ in }
    var tearEnd: (CGSize) -> Void = { _ in }
    var dropFiles: () -> Bool = { false }
}

/// Offscreen renders (no onAppear animations, settled springs).
private struct IsleStaticKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { var isleStatic: Bool { get { self[IsleStaticKey.self] } set { self[IsleStaticKey.self] = newValue } } }

/// Everything in the panel. Panel coordinates: x = 0 at the panel's left, y = 0 at the top of the screen.
struct IsleRoot: View {
    @ObservedObject var m: IsleModel
    @ObservedObject var spring: IsleSpring
    var actions: IsleActions
    var panel: CGSize
    @Namespace private var ns

    var body: some View {
        let v = m.view, t = m.geo.measure(v), s = spring.now, k = m.geo.k
        let cx = panel.width / 2
        ZStack(alignment: .topLeading) {
            IsleGlow(m: m, view: v, s: s, cx: cx)
            IsleMelt(s: s, k: k, kc: m.geo.kc, bar: m.geo.bar, cx: cx, panel: panel, bubble: v.bubble != nil).equatable()
            IsleShoulders(s: s, k: k, cx: cx).equatable()
            // island-clip: content at the target size, revealed by the springing shape
            ZStack(alignment: .top) {
                IsleContent(m: m, view: v, t: t, actions: actions, ns: ns)
                    .id(v.key)
                    .transition(.isleGhost)
                    .frame(width: t.w, height: t.h, alignment: .top)
            }
            .frame(width: s.w, height: s.h, alignment: .top)
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: min(s.rt, s.h / 2), bottomLeadingRadius: min(s.r, s.h / 2),
                                              bottomTrailingRadius: min(s.r, s.h / 2), topTrailingRadius: min(s.rt, s.h / 2), style: .circular))
            .overlay { if s.y > 0.5 { IsleRim(s: s) } }
            .background { if s.y > 0.5 { IsleCardShadow(s: s, k: k) } }
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
                .onChanged { g in if v.isExpandedCard { actions.tear(g.translation) } }
                .onEnded { g in if v.isExpandedCard { actions.tearEnd(g.translation) } })
            .offset(x: cx - s.w / 2 + s.x, y: s.y)
            // resizing a call: a dashed outline follows your hand; the card snaps to the nearest designed layout
            if let d = IsleExtras.shared.callDrag {
                RoundedRectangle(cornerRadius: 34 * k, style: .circular)
                    .strokeBorder(Color.white.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .background(RoundedRectangle(cornerRadius: 34 * k).fill(Color.white.opacity(0.03)))
                    .frame(width: d.width, height: d.height)
                    .offset(x: cx - d.width / 2 + s.x, y: s.y)
                    .allowsHitTesting(false)
            }
            // the bubble's content (minimal), 7 pt to the right of the body
            if let b = v.bubble {
                Button { actions.openBubble(b) } label: {
                    IsleMinimal(m: m, act: b, ns: ns).frame(width: 22 * m.geo.kc, height: 22 * m.geo.kc)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .offset(x: cx + s.w / 2 + 7 * m.geo.kc, y: (m.geo.bar - 22 * m.geo.kc) / 2)
                .transition(.opacity.animation(.easeOut(duration: 0.2)))
            }
        }
        .frame(width: panel.width, height: panel.height, alignment: .topLeading)
        .modifier(IsleDropTarget(drop: actions.dropFiles))
        .scaleEffect(m.pressed ? 0.96 : 1, anchor: .top)
        .animation(m.pressed ? .easeOut(duration: 0.12) : .spring(response: 0.35, dampingFraction: 0.72), value: m.pressed)
        .animation(IsleMotion.css, value: v.key)
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
    }
}

/// Takes the file dropped on the dial (not in offscreen renders, where drop targets can't draw).
struct IsleDropTarget: ViewModifier {
    var drop: () -> Bool
    @Environment(\.isleStatic) private var still
    func body(content: Content) -> some View {
        if still { content } else { content.onDrop(of: [.fileURL], isTargeted: nil) { _ in drop() } }
    }
}

extension AnyTransition {
    /// The previous state blurs out on top of the morph (island-out: 200 ms ease-out to blur 6, scale .96, origin top).
    static var isleGhost: AnyTransition {
        .asymmetric(insertion: .identity,
                    removal: .modifier(active: IsleGhostFx(on: true), identity: IsleGhostFx(on: false)).animation(.easeOut(duration: 0.2)))
    }
}
struct IsleGhostFx: ViewModifier {
    var on: Bool
    func body(content: Content) -> some View {
        content.opacity(on ? 0 : 1).blur(radius: on ? 6 : 0).scaleEffect(on ? 0.96 : 1, anchor: .top).allowsHitTesting(!on)
    }
}

/// The "goo" layer: notch, body and bubble drawn black, blurred, then alpha-thresholded, so shapes closer
/// than ~10 pt fuse (the card melting off the notch, the bubble splitting from the island).
struct IsleMelt: View, Equatable {
    var s: IsleShapeNow, k: CGFloat, kc: CGFloat, bar: CGFloat, cx: CGFloat, panel: CGSize, bubble: Bool
    var body: some View {
        Canvas { ctx, _ in
            ctx.addFilter(.alphaThreshold(min: 0.5, color: .black))
            ctx.addFilter(.blur(radius: 5 * k))
            ctx.drawLayer { g in
                // the hardware notch (always), from above the screen edge down to the bar
                g.fill(Path(roundedRect: CGRect(x: cx - s.nw / 2, y: -50, width: s.nw, height: 50 + bar),
                            cornerRadii: .init(bottomLeading: 9 * k, bottomTrailing: 9 * k), style: .circular), with: .color(.black))
                // the body
                let hh = s.h / 2
                if s.dh > 1 {                              // the strand: thins as you pull (max(12, 46 − 0.4 × length))
                    let sw = max(12, 46 - 0.4 * s.dh / k) * k
                    g.fill(Path(roundedRect: CGRect(x: cx + s.x / 2 - sw / 2, y: 22 * k, width: sw, height: s.dh), cornerRadius: sw / 2), with: .color(.black))
                }
                g.fill(Path(roundedRect: CGRect(x: cx - s.w / 2 + s.x, y: s.y, width: s.w, height: s.h),
                            cornerRadii: .init(topLeading: min(s.rt, hh), bottomLeading: min(s.r, hh), bottomTrailing: min(s.r, hh), topTrailing: min(s.rt, hh)),
                            style: .circular), with: .color(.black))
                // the bubble: hidden inside the body's right edge until it melts out
                if s.y < 1 {
                    let d = 22 * kc
                    g.fill(Path(ellipseIn: CGRect(x: cx + s.w / 2 + s.bx, y: (bar - d) / 2 + s.y, width: d, height: d)), with: .color(.black))
                }
            }
        }
        .frame(width: panel.width, height: panel.height)
        .allowsHitTesting(false)
    }
}

/// Concave 7-pt shoulders joining the notch's top corners to the bezel (crisp, outside the melt layer).
struct IsleShoulders: View, Equatable {
    var s: IsleShapeNow, k: CGFloat, cx: CGFloat
    var body: some View {
        let r = 7 * k
        Canvas { ctx, _ in
            for side in [-1.0, 1.0] {
                let edge = cx + CGFloat(side) * s.nw / 2          // x of the notch's top corner
                let x0 = side < 0 ? edge - r : edge
                var p = Path()
                p.addRect(CGRect(x: x0, y: 0, width: r, height: r))
                // cut a quarter circle centred on the outer-bottom corner
                let c = CGPoint(x: side < 0 ? edge - r : edge + r, y: r)
                var hole = Path(); hole.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
                ctx.fill(p.subtracting(hole), with: .color(.black))
            }
        }
        .frame(width: cx * 2, height: r)
        .allowsHitTesting(false)
    }
}

/// Detached cards: hairline + shadow on the clip (0 18 40 −12 rgba(0,0,0,.55)).
struct IsleCardShadow: View {
    var s: IsleShapeNow, k: CGFloat
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(s.r, s.h / 2), style: .circular)
        shape.fill(.black)
            .shadow(color: .black.opacity(0.55), radius: 14 * k, x: 0, y: 18 * k)
            .padding(.horizontal, 12 * k).padding(.bottom, 12 * k)       // −12 spread
    }
}

/// A 1-pt gradient rim, brighter along the top, like light catching glass (detached cards only).
struct IsleRim: View {
    var s: IsleShapeNow
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(s.r, s.h / 2), style: .circular)
        ZStack {
            shape.strokeBorder(Color.white.opacity(0.09), lineWidth: 0.5)
            shape.strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(0.22), location: 0), .init(color: .white.opacity(0.04), location: 0.45),
                                                      .init(color: .white.opacity(0.08), location: 1)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
        }
        .allowsHitTesting(false)
    }
}

/// Edge glow: while something plays, the rim glows softly in its colour (18 pt at 42% + 2 pt at 55%),
/// breathing 60–100% over 3.6 s. Core Animation does the breathing, so it costs the app nothing.
struct IsleGlow: View {
    @ObservedObject var m: IsleModel
    var view: IsleView, s: IsleShapeNow, cx: CGFloat
    @Environment(\.isleStatic) private var still
    var body: some View {
        let color: Color? = {
            switch view {
            case .compact(.music, _), .expanded(.music): return (m.song?.playing ?? false) ? m.artTint : nil
            case .compact(.video, _), .expanded(.video):
                guard let v = IsleExtras.shared.video, v.playing else { return nil }
                return v.tint
            default: return nil
            }
        }()
        if let color, still {
            UnevenRoundedRectangle(topLeadingRadius: min(s.rt, s.h / 2), bottomLeadingRadius: min(s.r, s.h / 2),
                                   bottomTrailingRadius: min(s.r, s.h / 2), topTrailingRadius: min(s.rt, s.h / 2), style: .circular)
                .fill(.black)
                .shadow(color: color.opacity(0.42), radius: 9 * m.geo.k)
                .shadow(color: color.opacity(0.55), radius: 1 * m.geo.k)
                .frame(width: s.w, height: s.h).offset(x: cx - s.w / 2, y: s.y)
        } else if let color {
            IsleGlowLayer(color: NSColor(color), w: s.w, h: s.h, r: min(s.r, s.h / 2), rt: min(s.rt, s.h / 2), k: m.geo.k)
                .frame(width: s.w, height: s.h)
                .offset(x: cx - s.w / 2 + s.x, y: s.y)
                .allowsHitTesting(false)
        }
    }
}

struct IsleGlowLayer: NSViewRepresentable {
    var color: NSColor, w: CGFloat, h: CGFloat, r: CGFloat, rt: CGFloat, k: CGFloat
    func makeNSView(context: Context) -> NSView {
        let v = NSView(); v.wantsLayer = true
        let root = CALayer()
        for _ in 0..<2 { let l = CALayer(); l.shadowOffset = .zero; l.shadowOpacity = 1; root.addSublayer(l) }
        v.layer = root
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 0.6; a.toValue = 1; a.duration = 3.6; a.autoreverses = true; a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 4, maximum: 10, preferred: 8)          // a slow breath needs few frames
        root.add(a, forKey: "breathe")
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {
        guard let ls = v.layer?.sublayers, ls.count == 2 else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let path = Self.path(CGRect(x: 0, y: 0, width: w, height: h), r: r, rt: rt)
        let specs: [(CGFloat, CGFloat, Float)] = [(9 * k, 1 * k, 0.42), (1 * k, 0.5 * k, 0.55)]
        for (l, sp) in zip(ls, specs) {
            l.frame = v.bounds
            l.shadowColor = color.cgColor
            l.shadowRadius = sp.0
            l.shadowOpacity = sp.2
            l.shadowPath = Self.path(CGRect(x: -sp.1, y: -sp.1, width: w + 2 * sp.1, height: h + 2 * sp.1), r: r + sp.1, rt: rt + sp.1)
        }
        _ = path
        CATransaction.commit()
    }
    /// Layer coordinates are y-up: the "bottom" radius is at minY.
    static func path(_ rc: CGRect, r: CGFloat, rt: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: rc.minX + r, y: rc.minY))
        p.addLine(to: CGPoint(x: rc.maxX - r, y: rc.minY))
        p.addArc(tangent1End: CGPoint(x: rc.maxX, y: rc.minY), tangent2End: CGPoint(x: rc.maxX, y: rc.minY + r), radius: r)
        p.addLine(to: CGPoint(x: rc.maxX, y: rc.maxY - rt))
        p.addArc(tangent1End: CGPoint(x: rc.maxX, y: rc.maxY), tangent2End: CGPoint(x: rc.maxX - rt, y: rc.maxY), radius: rt)
        p.addLine(to: CGPoint(x: rc.minX + rt, y: rc.maxY))
        p.addArc(tangent1End: CGPoint(x: rc.minX, y: rc.maxY), tangent2End: CGPoint(x: rc.minX, y: rc.maxY - rt), radius: rt)
        p.addLine(to: CGPoint(x: rc.minX, y: rc.minY + r))
        p.addArc(tangent1End: CGPoint(x: rc.minX, y: rc.minY), tangent2End: CGPoint(x: rc.minX + r, y: rc.minY), radius: r)
        p.closeSubpath()
        return p
    }
}

// MARK: - the window and the public API Stack uses

/// An invisible patch over the island's area. It hears the pointer arrive (a tracking area), so Stack only follows
/// the mouse while it's at the island: watching every movement on screen woke the Mac ~40 times a second while
/// you worked. Nearly transparent (alpha 0.005) so it catches the pointer but never shows.
final class IsleSensor: NSPanel {
    var onEnter: () -> Void = {}
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = NSColor(white: 0, alpha: 0.005)
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
        let v = IsleSensorView()
        v.onEnter = { [weak self] in self?.onEnter() }
        contentView = v
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class IsleSensorView: NSView {
    var onEnter: () -> Void = {}
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { onEnter() }
}

final class IslePanel: NSPanel {
    var keyable = false
    override var canBecomeKey: Bool { keyable }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor
final class MiniTimer: NSObject {
    let model = IsleModel()
    let spring = IsleSpring()
    private var panel: IslePanel!
    private var host: NSHostingView<IsleRoot>!
    private var mouseWatch: [Any] = []
    private let sensor = IsleSensor()
    private var following: Any?                 // the global mouse-moved monitor, only while the pointer is at the island
    private var keyWatch: Any?
    private var alertTimer: Timer?
    private var noteTimer: Timer?
    private var artFor = ""
    private var lastFinished = false
    private var bag = Set<AnyCancellable>()
    private var handoffSeen: [String: String]? = nil
    private var hoveringCard = false

    // Stack wires these (AppDelegate)
    var onToggle: (() -> Void)?
    var onFinish: (() -> Void)?
    var onOpen: (() -> Void)?
    var onOpenChat: ((String) -> Void)?
    var onOpenTeamChat: ((String) -> Void)?
    var onMusic: ((String) -> Void)?
    var onSongChanged: (() -> Void)?
    var onParse: ((String, @escaping ([String]) -> Void) -> Void)?
    var onAdd: ((String, @escaping (Bool) -> Void) -> Void)?
    var countUpStart: Date?

    var enabled: Bool {
        get { !UserDefaults.standard.bool(forKey: "isleHidden") }
        set { UserDefaults.standard.set(!newValue, forKey: "isleHidden"); refreshVisibility() }
    }

    static func panelSize(_ g: IsleGeo) -> CGSize {
        // the biggest state (music/video cards, the reply card) plus room for the bubble, glow and shadow
        CGSize(width: max(g.notch.width + 2 * 160 * g.k, min(g.screen.width * 0.45, 640 * g.k) + 80 * g.k), height: g.bar + 10 * g.k + 400 * g.k + 70)
    }

    override init() {
        super.init()
        let size = Self.panelSize(model.geo)
        panel = IslePanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                          backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        host = NSHostingView(rootView: IsleRoot(m: model, spring: spring, actions: makeActions(), panel: size))
        host.sizingOptions = []
        panel.contentView = host
        place()
        // every model change re-aims the springs
        model.objectWillChange.sink { [weak self] _ in DispatchQueue.main.async { self?.aim() } }.store(in: &bag)
        IsleExtras.shared.objectWillChange.sink { [weak self] _ in self?.model.objectWillChange.send() }.store(in: &bag)
        aim(animate: false)
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            UserDefaults.standard.set(Date(), forKey: "isleCallAlive")
        }
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(songChanged), name: Notification.Name("com.spotify.client.PlaybackStateChanged"), object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(songChanged), name: Notification.Name("com.apple.Music.playerInfo"), object: nil)
        watchMouse()
        watchDrags()
        watchHandoffs()
        callWatch.onChange = { [weak self] users, cam in self?.callsChanged(users, cam) }
        callWatch.start()
        startUtilities()
        banners.onBanner = { [weak self] b in self?.bannerArrived(b) }
        banners.onRing = { r in if IsleExtras.shared.ringing != r { IsleExtras.shared.ringing = r } }
        banners.start()
        video.onChange = { [weak self] in self?.model.since[.video] = Date() }
        video.onCallSite = { [weak self] in self?.callWatch.scan() }
        video.start()
        model.output = IsleAudio.outputName()
        refreshVisibility()
    }

    private func makeActions() -> IsleActions {
        var a = IsleActions()
        a.expand = { [weak self] act in self?.press(); self?.model.open = act }
        a.openBubble = { [weak self] act in
            guard let self else { return }
            self.press()
            self.model.since[act] = Date()                       // swap: the bubble's activity takes the island
            self.model.open = act
        }
        a.music = { [weak self] act in self?.onMusic?(act) }
        a.seek = { [weak self] f in self?.seek(f) }
        a.toggleLike = { [weak self] in self?.toggleLike() }
        a.toggleOutput = { [weak self] in self?.outputMenu() }
        a.toggleSession = { [weak self] in self?.onToggle?() }
        a.stopSession = { [weak self] in self?.onFinish?(); self?.model.open = nil }
        a.replyNote = { [weak self] in self?.startReply() }
        a.sendReply = { [weak self] text in self?.sendReply(text) }
        a.cancelReply = { [weak self] in self?.endReply() }
        a.dismissNote = { [weak self] in self?.nextNote() }
        a.openNote = { [weak self] in self?.openNote() }
        a.command = { [weak self] text in
            guard let self else { return }
            self.model.commandText = text
            self.onParse?(text) { chips in self.model.chips = chips }
        }
        a.runCommand = { [weak self] in self?.runCommand() }
        a.closeCommand = { [weak self] in self?.closeCommand() }
        a.runTool = { [weak self] id in self?.runTool(id) }
        a.muteCall = { [weak self] in self?.toggleMute() }
        a.copyClip = { [weak self] c in self?.utilities.copy(c); IsleExtras.shared.clipboardOpen = false
            self?.showAlert(IsleAlert(id: .copied, text: c.label, seconds: 2.3)) }
        a.clipToOrbit = { [weak self] c in self?.clipToOrbit(c) }
        a.toggleTimer = { [weak self] in self?.toggleTimer() }
        a.cancelTimer = { [weak self] in self?.cancelTimer() }
        a.shareTo = { [weak self] id in self?.shareTo(id) }
        a.openStack = { [weak self] in self?.press(); self?.model.stackOpen = true }
        a.closeStack = { [weak self] in self?.model.stackOpen = false }
        a.clearShelf = { [weak self] in IsleExtras.shared.shelf = []; self?.model.open = nil }
        a.openCallApp = { [weak self] in self?.openCallApp() }
        a.endCall = { [weak self] in self?.endCall() }
        a.acceptCall = { IsleBannerWatch.answer(accept: true) }
        a.declineCall = { IsleBannerWatch.answer(accept: false) }
        a.tear = { [weak self] d in self?.model.tear = d }
        a.tearEnd = { [weak self] d in self?.tearEnd(d) }
        a.dropFiles = { [weak self] in self?.dropFiles() ?? false }
        return a
    }

    /// Re-aim the springs at the current state's shape (+ hover peek, bubble).
    private func aim(animate: Bool = true) {
        let live = Set(model.present)
        for a in model.pinned where !live.contains(a) { unpin(a) }     // the activity ended: its pinned card closes
        spring.go(model.shapeTarget(), animate: animate)
        updateKey()
        placeSensor()
    }

    private func place() {
        model.geo = IsleGeo.read()
        let size = Self.panelSize(model.geo), n = model.geo.notch
        panel.setFrame(NSRect(x: n.midX - size.width / 2, y: n.maxY - size.height, width: size.width, height: size.height), display: true)
        host.rootView = IsleRoot(m: model, spring: spring, actions: makeActions(), panel: size)
    }
    @objc private func screensChanged() { place(); aim(animate: false) }
    @objc private func songChanged() { onSongChanged?() }

    func refreshVisibility() {
        if enabled { panel.orderFrontRegardless(); sensor.orderFrontRegardless() } else { panel.orderOut(nil); sensor.orderOut(nil) }
    }

    /// Keep the sensor over the island's current area (not while following: then the pointer is already there).
    private func placeSensor() {
        guard following == nil else { return }
        let r = hitRects().reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -3, dy: -3)
        guard !r.isNull, r != sensor.frame else { return }
        sensor.setFrame(r, display: false)
    }
    private func startFollowing() {
        guard following == nil else { return }
        sensor.ignoresMouseEvents = true                                  // clicks go to the island underneath
        following = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] e in
            MainActor.assumeIsolated { self?.pointer(e) }
        }
        if let e = NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                      context: nil, eventNumber: 0, clickCount: 0, pressure: 0) { pointer(e) }
    }
    private func stopFollowing() {
        if let f = following { NSEvent.removeMonitor(f) }
        following = nil
        sensor.ignoresMouseEvents = false
        placeSensor()
    }

    // MARK: mouse: click-through outside the island, hover peek, click outside closes

    /// One pointer event: click-through outside the island, hover states inside, click outside closes.
    private func pointer(_ e: NSEvent) {
        let p = NSEvent.mouseLocation
        let inside = hitRects().contains { $0.contains(p) }
        if panel.ignoresMouseEvents == inside && !panel.keyable && model.tear == nil { panel.ignoresMouseEvents = !inside }
        if e.type == .mouseMoved {
            let onCompact = inside && model.view.isCompact
            if model.hover != onCompact { model.hover = onCompact }
            idleHover(inside)
            let onNote = inside && { if case .notify = model.view { return true }; return false }()
            if onNote != hoveringCard { hoveringCard = onNote; if !onNote { scheduleNote(1.5) } else { noteTimer?.invalidate() } }
            // left the island: stop following the mouse until the sensor hears it come back
            if !inside, following != nil, !sensor.frame.insetBy(dx: -4, dy: -4).contains(p) { stopFollowing() }
        } else if e.type == .leftMouseDown, !inside {
            if model.open != nil { model.open = nil }                // click outside: expanded → compact
            if IsleExtras.shared.orbit != nil && dragTimer == nil { closeOrbit() }
            if model.commandOpen { closeCommand() }
            if IsleExtras.shared.clipboardOpen { IsleExtras.shared.clipboardOpen = false }
            if model.stackOpen { model.stackOpen = false }
            if !IsleExtras.shared.shareFiles.isEmpty { IsleExtras.shared.shareFiles = [] }
        }
    }

    private func watchMouse() {
        let handler: (NSEvent) -> Void = { [weak self] e in MainActor.assumeIsolated { self?.pointer(e) } }
        sensor.onEnter = { [weak self] in MainActor.assumeIsolated { self?.startFollowing() } }
        placeSensor()
        // clicks anywhere (rare); mouse movement only while following (see startFollowing)
        if let g = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: handler) { mouseWatch.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown], handler: { e in handler(e); return e }) { mouseWatch.append(l) }
        keyWatch = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            MainActor.assumeIsolated {
                guard let self, e.keyCode == 53 else { return e }                      // Esc
                if IsleExtras.shared.orbit != nil { self.closeOrbit(); return nil }
                if self.model.replying { self.endReply(); return nil }
                if self.model.commandOpen { self.closeCommand(); return nil }
                if IsleExtras.shared.clipboardOpen { IsleExtras.shared.clipboardOpen = false; return nil }
                if self.model.stackOpen { self.model.stackOpen = false; return nil }
                if !IsleExtras.shared.shareFiles.isEmpty { IsleExtras.shared.shareFiles = []; return nil }
                if self.model.open != nil { self.model.open = nil; return nil }
                return e
            }
        }
    }

    /// The island's shapes in screen coordinates (y up), from the targets.
    private func hitRects() -> [CGRect] {
        let v = model.view, t = model.geo.measure(v), n = model.geo.notch, k = model.geo.k
        var r: [CGRect] = []
        if case .idle = v { r.append(n); return r }                     // the resting notch: a click opens the Stack card
        let lean: CGFloat = model.hover && v.isCompact ? 16 * model.geo.kc : 0
        r.append(CGRect(x: n.midX - (t.w + lean) / 2, y: n.maxY - t.y - t.h - (lean > 0 ? 3 * model.geo.kc : 0), width: t.w + lean, height: t.h + (lean > 0 ? 3 * model.geo.kc : 0)))
        if v.bubble != nil { r.append(CGRect(x: n.midX + (t.w + lean) / 2, y: n.maxY - model.geo.bar, width: 7 * k + 22 * k + 4, height: model.geo.bar)) }
        return r
    }

    // hover the resting notch for 0.5 s: the batteries strip (read once, off the main thread)
    private var idleHoverTimer: Timer?
    private func idleHover(_ inside: Bool) {
        let x = IsleExtras.shared
        let v = model.view
        let idle: Bool = { if case .idle = v { return true }; return false }()
        let onStrip: Bool = { if case .batteries = v { return true }; return false }()
        if onStrip { if !inside { x.batteriesOpen = false }; return }
        guard idle, inside else { idleHoverTimer?.invalidate(); idleHoverTimer = nil; return }
        guard idleHoverTimer == nil else { return }
        idleHoverTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.idleHoverTimer = nil
                Task.detached(priority: .utility) {
                    let list = IsleBatteries.read()
                    await MainActor.run { x.devices = list; x.batteriesOpen = true }
                }
            }
        }
    }

    private func press() {
        model.pressed = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { self.model.pressed = false }
    }

    /// The panel takes keys only while a field is in use (reply, command bar).
    private func updateKey() {
        let want = model.replying || model.commandOpen || model.stackOpen
        if want != panel.keyable {
            panel.keyable = want
            if want { panel.ignoresMouseEvents = false; panel.makeKey() } else { panel.resignKey() }
        }
    }

    // MARK: data in (same calls as before)

    func update(running: Bool, remaining: Double, length: Double, finished: Bool, mode: String, title: String,
                next: String, meta: String) {
        let s = IsleSession(mode: mode, running: running, remaining: remaining, length: length, countUpStart: countUpStart,
                            finished: finished, title: title, next: next, meta: meta)
        let was = model.session
        model.session = s
        model.note(.session, present: s.active)
        if finished && !lastFinished && was != nil {                  // "Timer · Done" (2.3 s compact alert)
            showAlert(IsleAlert(id: .timerDone, seconds: 2.3))
        }
        lastFinished = finished
        if model.open == .session && !s.active { model.open = nil }
    }

    func updateMusic(name: String, artist: String, playing: Bool, art: String = "", position: Double = 0, duration: Double = 0) {
        let old = model.song
        model.song = name.isEmpty ? nil : IsleSong(name: name, artist: artist, playing: playing, artURL: art, position: position, duration: duration)
        if old?.name != name { model.liked = false; refreshLiked() }
        model.note(.music, present: playing && !name.isEmpty)
        if art != artFor { artFor = art; loadArt(art) }
        if model.open == .music && model.song == nil { model.open = nil }
        if model.output.isEmpty { model.output = IsleAudio.outputName() }
    }

    /// Claude chats working right now. The Isle design has no "working" pill, so this only feeds notes.
    func updateClaude(_ working: [(id: String, title: String, since: Date)]) {
        model.claudeWorking = working
    }

    /// A Claude Code chat needs you, or finished: a notification card with reply and one-tap answers.
    func showClaude(_ name: String, _ said: String, needsYou: Bool, chat: String?) {
        let store = ClaudeStore.shared
        let sess = chat.flatMap { id in store.sessions.first { $0.id == id } }
        let project = (sess?.project).flatMap { $0 == "No folder" ? nil : $0 } ?? name
        var note = IsleNote(id: "claude-\(chat ?? UUID().uuidString)-\(Date().timeIntervalSince1970)", app: .claude, from: "Claude Code",
                            title: "\(project) · \(needsYou ? "needs you" : "finished")",
                            text: said.isEmpty ? name : said, target: chat)
        push(note)
        // its suggested answers (the next-step buttons Claude left), loaded from the chat
        if let id = chat {
            Task { @MainActor in
                await store.loadChat(id)
                let acts = store.chats[id]?.next_step?.actions ?? []
                if let i = self.model.notes.firstIndex(where: { $0.id == note.id }), !acts.isEmpty {
                    note.replies = Array(acts.prefix(3))
                    self.model.notes[i].replies = note.replies
                }
            }
        }
    }

    /// Anything else Stack wants to say: a toast pill beside the camera, or a Stack note when it's long.
    /// A team chat message (Chats): who wrote it, in which chat; reply from the island.
    func showChat(from: String, room: String, roomTitle: String?, text: String) {
        push(IsleNote(id: "chat-\(UUID().uuidString)", app: .chat, from: from, person: IslePerson.from(from), title: roomTitle, text: text, target: room))
    }

    func showBanner(_ title: String, _ body: String, kind: String = "info", seconds: Double = 7) {
        let study = title.hasPrefix("Study mode")
        let color: Color = kind == "alert" ? IsleTint.orange : kind == "done" ? IsleTint.green : study ? IsleTint.indigo : .white
        let glyph = kind == "alert" ? "bolt" : kind == "done" ? "check" : study ? "moon" : "note"
        if title.count <= 18 && body.count <= 14 {
            showAlert(IsleAlert(id: .toast, glyph: glyph, color: color, text: title, detail: body, seconds: min(seconds, 2.6)))
        } else {
            push(IsleNote(id: "stack-\(UUID().uuidString)", app: .stack, from: "Stack", title: body.isEmpty ? nil : nil,
                          text: body.isEmpty ? title : "\(title). \(body)"))
        }
    }

    private func showAlert(_ a: IsleAlert) {
        guard enabled else { return }
        model.alert = a
        alertTimer?.invalidate()
        alertTimer = Timer.scheduledTimer(withTimeInterval: a.seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismissBanner() }
        }
    }
    @objc func dismissBanner() { model.alert = nil }

    // MARK: notifications: 2.8 s, paused while hovered then 1.5 s more, indefinitely while replying

    private func push(_ n: IsleNote) {
        guard enabled else { return }
        model.notes.append(n)
        if model.notes.count == 1 { scheduleNote(2.8) }
    }
    private func scheduleNote(_ s: Double) {
        noteTimer?.invalidate()
        guard !model.notes.isEmpty else { return }
        noteTimer = Timer.scheduledTimer(withTimeInterval: s, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.model.replying, !self.hoveringCard else { return }
                self.nextNote()
            }
        }
    }
    private func nextNote() {
        guard !model.notes.isEmpty else { return }
        model.notes.removeFirst()
        model.replying = false; model.replyText = ""
        if !model.notes.isEmpty { scheduleNote(2.8) }
    }
    private func startReply() {
        guard let n = model.notes.first, n.canReply else { openNote(); return }
        noteTimer?.invalidate()
        model.replyText = ""
        model.replying = true
    }
    private func endReply() {
        model.replying = false
        scheduleNote(3)
    }
    private func openNote() {
        guard let n = model.notes.first else { return }
        if [.whatsapp, .discord, .mail].contains(n.app) { IsleBannerWatch.open(bannerElements[n.id], app: n.app); nextNote(); return }
        if n.app == .claude, let id = n.target { onOpenChat?(id) }
        else if n.app == .chat, let room = n.target { onOpenTeamChat?(room) } else { onOpen?() }
        nextNote()
    }
    private func sendReply(_ text: String) {
        guard let n = model.notes.first, let target = n.target else { return }
        let first = n.from.split(separator: " ").first.map(String.init) ?? n.from
        let app = n.app
        Task { @MainActor in
            let ok: Bool
            switch app {
            case .claude: ok = await ClaudeStore.shared.reply(target, text, mode: "plan")
            case .antigravity: ok = await ClaudeStore.shared.handoffCall(["id": target, "op": "continue", "message": text])
            case .chat: ok = await ChatStore.shared.send(target, text: text) == nil
            default: ok = false
            }
            self.model.replying = false
            self.nextNote()
            if ok { self.showAlert(IsleAlert(id: .replySent, text: first, app: app, seconds: 2.3)) }
        }
    }

    /// Antigravity hand-offs that ask you something or finish become notes too.
    private func watchHandoffs() {
        let store = ClaudeStore.shared
        store.$handoffs.receive(on: DispatchQueue.main).sink { [weak self] hs in
            MainActor.assumeIsolated {
                guard let self else { return }
                var now: [String: String] = [:]
                for h in hs { now[h.id] = h.status }
                if let seen = self.handoffSeen {
                    for h in hs where seen[h.id] != nil && seen[h.id] != h.status && (h.status == "question" || h.status == "done") {
                        let last = (h.messages ?? []).last { ($0.who ?? "") == h.to }?.text ?? h.what ?? ""
                        self.push(IsleNote(id: "agy-\(h.id)-\(h.status)", app: .antigravity, from: h.to.isEmpty ? "Antigravity" : h.to,
                                           title: h.status == "question" ? "Needs your input" : "\(h.title) · done",
                                           text: last.isEmpty ? h.title : last, target: h.id))
                    }
                }
                self.handoffSeen = now
            }
        }.store(in: &bag)
        // keep hand-offs fresh while Stack runs (the Claude page does this only while it's open)
        Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { _ in
            Task { @MainActor in await store.loadHandoffs() }
        }
    }

    // MARK: ⌥Space: the command bar (quick capture to Stack, maths, units, sessions)

    func openCapture() {
        model.commandText = ""; model.chips = []
        model.open = nil
        model.commandOpen = true
    }
    private func closeCommand() { model.commandOpen = false }
    private func runCommand() {
        let raw = model.commandText
        let r = IsleCommand.parse(raw, chips: model.chips)
        switch r.kind {
        case .calc, .unit:
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(r.value, forType: .string)
            closeCommand()
            showAlert(IsleAlert(id: .copied, text: r.value, seconds: 2.3))
        case .task:
            onAdd?(r.value) { [weak self] ok in
                guard let self else { return }
                self.closeCommand()
                if ok { self.showAlert(IsleAlert(id: .toast, glyph: "check", color: IsleTint.indigo, text: "Added", detail: "To-do", seconds: 2.3)) }
            }
        case .session:
            closeCommand(); onToggle?()
        case .timer:
            closeCommand(); startTimer(Double(r.value) ?? 0)
        case .none: break
        }
    }

    // MARK: Orbit: sense a file drag early, grow the dial as it nears, run the picked tool on drop

    private var dragCount = NSPasteboard(name: .drag).changeCount
    private var dragTimer: Timer?
    private var downPoll: Timer?

    private func watchDrags() {
        let down: (NSEvent) -> Void = { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.enabled else { return }
                self.dragCount = NSPasteboard(name: .drag).changeCount
                // only while the button is held: look for a new drag carrying files (cheap, 10 Hz)
                self.downPoll?.invalidate()
                self.downPoll = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] t in
                    MainActor.assumeIsolated {
                        guard let self else { t.invalidate(); return }
                        if NSEvent.pressedMouseButtons & 1 == 0 { t.invalidate(); self.downPoll = nil; return }
                        let pb = NSPasteboard(name: .drag)
                        guard pb.changeCount != self.dragCount, self.dragTimer == nil else { return }
                        self.dragCount = pb.changeCount
                        let urls = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
                        guard !urls.isEmpty else { return }
                        t.invalidate(); self.downPoll = nil
                        self.startOrbit(urls)
                    }
                }
            }
        }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: down) { mouseWatch.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown, handler: { e in down(e); return e }) { mouseWatch.append(l) }
    }

    private func startOrbit(_ urls: [URL]) {
        let files = urls.prefix(20).map(IsleTools.file)
        let x = IsleExtras.shared
        var lastInside = false
        dragTimer = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { t.invalidate(); return }
                let g = self.model.geo, k = g.k, p = NSEvent.mouseLocation
                let topY = g.screen.maxY                                   // y down from the screen's top edge
                let px = p.x, py = topY - p.y
                let dist = hypot((px - g.notch.midX) / k * 0.7, max(0, py / k - 30))
                let prox = max(0, min(1, 1 - dist / 150))
                let center = CGPoint(x: g.notch.midX, y: (26 + 10 + 125) * k)
                let pick = IsleOrbitGeo.pick(CGPoint(x: px, y: py), center: center, k: k, list: IsleTool.forFiles(files))
                let pull = max(prox, pick.inside ? 1 : 0)
                lastInside = pick.inside
                if NSEvent.pressedMouseButtons & 1 == 0 {                   // let go: a drop on the dial is handled by onDrop
                    t.invalidate(); self.dragTimer = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { if x.orbit != nil && x.toolRun == nil { self.closeOrbit() } }
                    return
                }
                if pull <= 0 { if x.orbit != nil { x.orbit = nil; self.panel.ignoresMouseEvents = true }; return }
                let o = IsleOrbit(files: files, pull: pull, target: pull > 0.6 ? pick.target : nil, spin: pick.spin)
                if o != x.orbit { x.orbit = o }
                self.panel.ignoresMouseEvents = false                     // so the panel can take the drop
            }
        }
        _ = lastInside
    }

    private func closeOrbit() {
        IsleExtras.shared.orbit = nil
        dragTimer?.invalidate(); dragTimer = nil
    }

    /// The file was dropped on the panel: run what's picked (nothing picked = no drop).
    private func dropFiles() -> Bool {
        guard let o = IsleExtras.shared.orbit, let target = o.target else { return false }
        dragTimer?.invalidate(); dragTimer = nil
        runTool(target)
        return true
    }

    func runTool(_ id: String) {
        let x = IsleExtras.shared
        guard let o = x.orbit else { return }
        x.orbit = nil
        let files = o.files
        if id == "shelf" {                                                  // centre: keep on the Shelf
            for f in files where !x.shelf.contains(f) { x.shelf.append(f) }
            model.note(.shelf, present: true); model.since[.shelf] = Date()
            return
        }
        guard let tool = o.tools.first(where: { $0.id == id }) else { return }
        switch id {
        case "airdrop":
            NSSharingService(named: .sendViaAirDrop)?.perform(withItems: files.map(\.url)); return
        case "whatsapp":
            guard let wa = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "net.whatsapp.WhatsApp") ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "desktop.WhatsApp") else {
                showAlert(IsleAlert(id: .toast, glyph: "whatsapp", color: IsleTint.whatsapp, text: "WhatsApp", detail: "Not installed", seconds: 2.3)); return
            }
            // WhatsApp refuses some files (WebP, HEIC, TIFF images, folders): send a JPEG / a .zip copy instead
            Task.detached {
                let ready = (try? IsleTools.forWhatsApp(files)) ?? files.map(\.url)
                await MainActor.run {
                    let c = NSWorkspace.OpenConfiguration(); c.activates = true
                    NSWorkspace.shared.open(ready, withApplicationAt: wa, configuration: c)
                }
            }
            return
        case "share":
            x.shareFiles = files; return                                   // the share sheet opens in the island
        default: break
        }
        x.toolRun = IsleToolRun(tool: tool, files: files)
        showAlert(IsleAlert(id: .tool, seconds: 3600))
        let started = Date()
        Task.detached {
            let result: Result<IsleTools.Out, Error>
            do { result = .success(try await IsleTools.run(tool, files)) } catch { result = .failure(error) }
            let wait = max(0, 1.8 - Date().timeIntervalSince(started))          // the number rolls in at 1.8 s
            try? await Task.sleep(nanoseconds: UInt64(wait * 1e9))
            await MainActor.run {
                switch result {
                case .success(let o):
                    x.toolRun?.phase = .done; x.toolRun?.line = o.line; x.toolRun?.metric = o.metric; x.toolRun?.outputs = o.outputs
                    for u in o.outputs.prefix(8) { let f = IsleTools.file(u); if !x.shelf.contains(f) { x.shelf.append(f) } }   // results wait on the Shelf too
                    if !o.outputs.isEmpty { self.model.since[.shelf] = Date() }
                case .failure(let e): x.toolRun?.phase = .failed; x.toolRun?.line = e.localizedDescription; x.toolRun?.metric = "!"
                }
                self.alertTimer?.invalidate()
                self.alertTimer = Timer.scheduledTimer(withTimeInterval: 3.4, repeats: false) { _ in
                    MainActor.assumeIsolated { self.dismissBanner(); x.toolRun = nil }
                }
            }
        }
    }

    // MARK: tear-off & pinned cards (Isle_Pinned.swift)

    private var pins: [IsleAct: IslePinned] = [:]
    private func tearEnd(_ d: CGSize) {
        let k = model.geo.k
        guard case .expanded(let act) = model.view else { model.tear = nil; return }
        if d.height > 64 * k || abs(d.width) > 150 * k {
            // hand off exactly where the card is drawn: a pinned copy takes over in the same frame
            let s = spring.now, size = Self.panelSize(model.geo), f = panel.frame
            let card = CGRect(x: f.minX + size.width / 2 - s.w / 2 + s.x, y: f.maxY - s.y - s.h, width: s.w, height: s.h)
            let pin = IslePinned(act: act, card: card, model: model, actions: makeActions())
            pin.onDock = { [weak self] a in self?.dock(a) }
            pins[act] = pin
            model.pinned.insert(act)
            model.tear = nil
            model.open = nil
            spring.go(model.shapeTarget(), animate: false)                // the notch teleports to its next state
        } else {
            model.tear = nil                                               // not far enough: it springs back onto the notch
        }
    }
    private func unpin(_ a: IsleAct) {
        pins[a]?.close(); pins[a] = nil
        model.pinned.remove(a)
    }
    private func dock(_ a: IsleAct) {
        unpin(a)
        model.since[a] = Date()
        model.open = a
    }

    // MARK: calls and camera/mic in use (detected; see Isle_Calls.swift)

    private let callWatch = IsleCallWatch()
    private var callAX: AXObserver?
    fileprivate var callScanPending = false
    /// While a call shows, the call app tells Stack when its windows close or its menus change (Accessibility events):
    /// that's when to look again. Nothing runs in between. Plus one re-aim at the 1-hour mark, when the pill widens.
    private func watchCallWindow() {
        if let o = callAX { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .defaultMode); callAX = nil }
        guard let c = IsleExtras.shared.call, !c.web,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: c.bundle).first else { return }
        var obs: AXObserver?
        let cb: AXObserverCallback = { _, _, _, ctx in
            guard let ctx else { return }
            let me = Unmanaged<MiniTimer>.fromOpaque(ctx).takeUnretainedValue()
            MainActor.assumeIsolated {
                guard !me.callScanPending else { return }                    // coalesce: at most one look per 1.5 s
                me.callScanPending = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { MainActor.assumeIsolated { me.callScanPending = false; me.callWatch.scan() } }
            }
        }
        guard AXObserverCreate(app.processIdentifier, cb, &obs) == .success, let obs else { return }
        let el = AXUIElementCreateApplication(app.processIdentifier), ctx = Unmanaged.passUnretained(self).toOpaque()
        for n in [kAXUIElementDestroyedNotification, kAXWindowCreatedNotification, kAXTitleChangedNotification, kAXMenuItemSelectedNotification] {
            AXObserverAddNotification(obs, el, n as CFString, ctx)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        callAX = obs
        let hour = c.started.addingTimeInterval(3600).timeIntervalSinceNow
        if hour > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + hour + 0.5) { [weak self] in self?.aim() } }
    }
    private var callGrace: Timer?
    private var micMuted = false

    private func callsChanged(_ users: [IsleMicUser], _ camera: Bool) {
        let x = IsleExtras.shared
        // a meeting tab in the browser + the browser using the mic = a web call (Meet, Teams, Zoom web…)
        var users = users
        if let site = x.callSite, Date().timeIntervalSince(site.at) < 30,
           let i = users.firstIndex(where: { $0.provider == nil && IsleVideoBridge.browser.hasPrefix($0.bundle) || $0.bundle == IsleVideoBridge.browser }) {
            users[i].provider = site.provider
        }
        // WhatsApp keeps its mic open after you hang up: also require its call window on screen
        // apps that keep the mic open after hanging up (WhatsApp): their own Call menu says whether a call is on
        var menus: [String: (active: Bool?, muted: Bool?)] = [:]
        users.removeAll { u in
            guard let p = u.provider, p != "meet", u.bundle != IsleVideoBridge.browser else { return false }
            let m = IsleCallWatch.menuState(u.bundle); menus[u.bundle] = m
            return (m.active ?? IsleCallWatch.callWindowOpen(u.bundle)) == false
        }
        if let u = users.first(where: { $0.provider != nil }), let prov = u.provider {
            let web = u.bundle == IsleVideoBridge.browser
            let title = web ? (x.callSite?.title.isEmpty == false ? x.callSite!.title : "Meeting") : "On a call"
            callGrace?.invalidate(); callGrace = nil
            if let m = menus[u.bundle]?.muted, x.call?.muted != m { micMuted = m; x.call?.muted = m }   // the app's own mute state
            if x.call?.bundle != u.bundle {
                // a call Stack saw before it restarted keeps its start time
                let d = UserDefaults.standard
                var start = Date()
                if d.string(forKey: "isleCallBundle") == u.bundle, let s = d.object(forKey: "isleCallStart") as? Date,
                   let alive = d.object(forKey: "isleCallAlive") as? Date, Date().timeIntervalSince(alive) < 120 { start = s }
                d.set(u.bundle, forKey: "isleCallBundle"); d.set(start, forKey: "isleCallStart")
                x.call = IsleCall(provider: prov, title: title, started: start, muted: micMuted, bundle: u.bundle, web: web)
                model.since[.call] = Date()
                watchCallWindow()
            }
        } else if x.call != nil, callGrace == nil {
            // apps drop the mic for a moment (device switch, reconnect): wait before calling it ended
            callGrace = Timer.scheduledTimer(withTimeInterval: 6, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let c = x.call else { return }
                    self.callGrace = nil
                    x.call = nil
                    UserDefaults.standard.removeObject(forKey: "isleCallBundle")
                    x.ended = (provider: c.provider, seconds: Date().timeIntervalSince(c.started), declined: false)
                    if self.model.open == .call { self.model.open = nil }
                    self.showAlert(IsleAlert(id: .callEnded, seconds: 2.3))
                    if self.micMuted { IsleCallWatch.setInputMuted(false); self.micMuted = false }
                }
            }
        }
        let other = users.first { $0.provider == nil }
        if let o = other ?? (camera && x.call == nil ? users.first : nil) {
            let p = IslePrivacy(provider: o.provider ?? "", camera: camera, mic: true, bundle: o.bundle, name: o.name)
            if x.privacy != p { if x.privacy == nil { model.since[.privacy] = Date() }; x.privacy = p }
        } else if camera && x.call == nil {
            let p = IslePrivacy(provider: "", camera: true, mic: false, bundle: "", name: "An app")
            if x.privacy != p { x.privacy = p }
        } else if x.privacy != nil {
            x.privacy = nil
            if model.open == .privacy { model.open = nil }
        }
    }
    /// End: press the app's own End/Leave button; if it has none Stack can see, bring the app forward.
    private func endCall() {
        if IsleExtras.shared.call?.web == true { IsleVideoBridge.command(["call": "leave"]); model.open = nil; return }
        guard let b = IsleExtras.shared.call?.bundle else { return }
        if !IsleCallWatch.press(b, end: true) { Self.bringForward(b) }
        model.open = nil
    }
    private func toggleMute() {
        // the app's own mute first (so the other side sees you muted); system mic mute if it has no button Stack can see
        if IsleExtras.shared.call?.web == true {
            IsleVideoBridge.command(["call": "mute"]); micMuted.toggle(); IsleExtras.shared.call?.muted = micMuted; return
        }
        if let b = IsleExtras.shared.call?.bundle, IsleCallWatch.press(b, end: false) {
            micMuted.toggle(); IsleExtras.shared.call?.muted = micMuted; return
        }
        micMuted.toggle()
        IsleCallWatch.setInputMuted(micMuted)
        IsleExtras.shared.call?.muted = micMuted
        if micMuted { IsleExtras.shared.privacy?.mic = false } else { callWatch.scan() }
    }
    /// Brings the call app forward. (macOS ignores activate() from a background app, so go through Launch Services.)
    private func openCallApp() {
        guard let b = IsleExtras.shared.call?.bundle else { return }
        Self.bringForward(b)
        model.open = nil
    }
    static func bringForward(_ bundle: String) {
        guard let url = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.bundleURL
                ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return }
        let c = NSWorkspace.OpenConfiguration(); c.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: c)
    }

    // MARK: utilities: clipboard (⌥⌘V), screenshots, downloads, charging

    private let utilities = IsleUtilities()
    private var clipKey: HotKey?
    private func startUtilities() {
        let x = IsleExtras.shared
        utilities.onScreenshot = { [weak self] img in x.shot = img; self?.showAlert(IsleAlert(id: .screenshot, seconds: 2.3)) }
        utilities.onDownloaded = { [weak self] u in
            guard let self else { return }
            let f = IsleTools.file(u)
            if !x.shelf.contains(f) { x.shelf.append(f) }
            self.model.since[.shelf] = Date()
            x.lastDownload = f
            self.showAlert(IsleAlert(id: .downloaded, seconds: 2.3))
        }
        utilities.onCharging = { [weak self] level in self?.showAlert(IsleAlert(id: .charging, level: level, seconds: 2.3)) }
        utilities.start()
        // ⌥⌘V (not ⌘⇧V: that's Paste and Match Style in every app, and a global shortcut would take it away)
        clipKey = HotKey(keyCode: 9, modifiers: UInt32(cmdKey | optionKey)) {
            MainActor.assumeIsolated { IsleExtras.shared.clipboardOpen.toggle() }
        }
    }
    /// A clipboard image to Orbit: saved as a PNG on the Desktop-free temp folder, then the dial opens on it.
    private func clipToOrbit(_ c: IsleClip) {
        guard let img = c.image, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        let dir = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        let u = IsleTools.unique(dir, "Clipboard \(Int(Date().timeIntervalSince1970)).png")
        guard (try? png.write(to: u)) != nil else { return }
        IsleExtras.shared.clipboardOpen = false
        IsleExtras.shared.orbit = IsleOrbit(files: [IsleTools.file(u)], pull: 1)
    }

    // MARK: WhatsApp / Discord / Mail notes from the banners macOS shows (Isle_Banners.swift)

    private let banners = IsleBannerWatch()
    private let video = IsleVideoBridge()
    private var bannerElements: [String: AXUIElement] = [:]
    private func bannerArrived(_ b: IsleBannerWatch.Banner) {
        let id = "banner-\(UUID().uuidString)"
        bannerElements[id] = b.element
        if bannerElements.count > 20 { bannerElements = bannerElements.filter { k, _ in model.notes.contains { $0.id == k } } }
        let person = IslePerson.from(b.title)
        let title: String? = b.subtitle.isEmpty ? nil : b.subtitle
        push(IsleNote(id: id, app: b.app, from: b.title, person: person, title: title, text: b.body.isEmpty ? b.subtitle : b.body))
    }

    // MARK: share sheet destinations (real ones)

    private func shareTo(_ id: String) {
        let x = IsleExtras.shared, files = x.shareFiles, urls = files.map(\.url)
        x.shareFiles = []
        guard !files.isEmpty else { return }
        switch id {
        case "airdrop": NSSharingService(named: .sendViaAirDrop)?.perform(withItems: urls)
        case "messages": NSSharingService(named: .composeMessage)?.perform(withItems: urls)
        case "mail": NSSharingService(named: .composeEmail)?.perform(withItems: urls)
        case "whatsapp":
            x.orbit = IsleOrbit(files: files, pull: 1); runTool("whatsapp")
        case "discord":                                                 // Discord takes files by paste: copy them, open Discord
            NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects(urls as [NSURL])
            Self.bringForward("com.hnc.Discord")
            showAlert(IsleAlert(id: .toast, glyph: "headset", color: IsleTint.hex(0x5865f2), text: "Copied", detail: "Paste in Discord", seconds: 2.3))
        default:                                                        // Copy: the files themselves, ready to paste anywhere
            NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects(urls as [NSURL])
            showAlert(IsleAlert(id: .copied, text: files.count == 1 ? files[0].url.lastPathComponent : "\(files.count) files", seconds: 2.3))
        }
    }

    // MARK: a plain countdown (⌥Space "timer 25"): one scheduled fire at the end, nothing ticking in between

    private var timerEnd: Timer?
    private func startTimer(_ secs: Double) {
        guard secs > 0 else { return }
        IsleExtras.shared.timer = IsleTimerState(left: secs, total: secs, paused: false)
        model.since[.timer] = Date()
        scheduleTimerEnd()
    }
    private func scheduleTimerEnd() {
        timerEnd?.invalidate()
        guard let t = IsleExtras.shared.timer, !t.paused else { return }
        timerEnd = Timer.scheduledTimer(withTimeInterval: max(0.1, t.shown(Date())), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                IsleExtras.shared.timer = nil
                if self?.model.open == .timer { self?.model.open = nil }
                self?.showAlert(IsleAlert(id: .timerDone, seconds: 2.3))
                NSSound(named: "Glass")?.play()
            }
        }
    }
    private func toggleTimer() {
        guard var t = IsleExtras.shared.timer else { return }
        t.left = t.shown(Date()); t.paused.toggle(); t.at = Date()
        IsleExtras.shared.timer = t
        scheduleTimerEnd()
    }
    private func cancelTimer() {
        timerEnd?.invalidate(); IsleExtras.shared.timer = nil
        if model.open == .timer { model.open = nil }
    }

    // MARK: music

    private func seek(_ f: Double) {
        guard let s = model.song, s.duration > 0 else { return }
        let to = f * s.duration
        model.song?.position = to; model.song?.at = Date()
        onMusic?("seek:\(Int(to))")
    }
    /// The output button: a menu of the real output devices, the current one ticked.
    private func outputMenu() {
        let menu = NSMenu()
        let cur = IsleAudio.defaultOutput()
        for id in IsleAudio.outputs() {
            let item = NSMenuItem(title: IsleAudio.name(id), action: #selector(pickOutput(_:)), keyEquivalent: "")
            item.target = self; item.tag = Int(id); item.state = id == cur ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
    @objc private func pickOutput(_ item: NSMenuItem) {
        IsleAudio.setOutput(AudioDeviceID(item.tag))
        model.output = IsleAudio.outputName()
    }
    /// The heart: likes the song in Spotify itself (Web API). Not connected yet → Spotify's login opens once.
    private func toggleLike() {
        guard model.song != nil else { return }
        let sp = IsleSpotify.shared
        guard sp.clientID != nil else {
            showAlert(IsleAlert(id: .toast, glyph: "heart", color: IsleTint.pink, text: "Spotify", detail: "Not set up yet", seconds: 2.3)); return
        }
        guard sp.connected else { sp.login { [weak self] ok in if ok { self?.toggleLike() } }; return }
        let want = !model.liked
        model.liked = want                                              // shows at once; corrected if Spotify says no
        Task { @MainActor in
            guard let id = await sp.currentID(), await sp.setLiked(id, want) else { self.model.liked = !want; return }
        }
    }
    /// On a song change: is it in Liked Songs? (one request per song, only when connected)
    private func refreshLiked() {
        guard IsleSpotify.shared.connected else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 800_000_000)
            if let id = await IsleSpotify.shared.currentID(), let on = await IsleSpotify.shared.isLiked(id) { self.model.liked = on }
        }
    }

    // MARK: cover art: load once, sample its colour, blur a small copy for the wash (09 · Ambient)

    private func loadArt(_ s: String) {
        guard let url = URL(string: s), !s.isEmpty else { model.art = nil; model.artTint = .white; model.artBlur = nil; return }
        Task.detached {
            guard let (data, _) = try? await URLSession.shared.data(from: url), let img = NSImage(data: data),
                  let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            let tint = IsleArt.tint(cg)
            let blur = IsleArt.preBlur(cg)
            await MainActor.run {
                guard self.artFor == s else { return }
                self.model.art = img
                withAnimation(.easeInOut(duration: 0.8)) { self.model.artTint = Color(nsColor: tint); self.model.artBlur = blur }
            }
        }
    }
}

/// Likes kept by Stack (Spotify's scripting interface can't like a track).
enum IsleLikes {
    static func key(_ n: String, _ a: String) -> String { "\(n)\u{1F}\(a)" }
    static func has(_ n: String, _ a: String) -> Bool { (UserDefaults.standard.stringArray(forKey: "isleLikes") ?? []).contains(key(n, a)) }
    static func set(_ n: String, _ a: String, _ on: Bool) {
        var l = UserDefaults.standard.stringArray(forKey: "isleLikes") ?? []
        l.removeAll { $0 == key(n, a) }
        if on { l.append(key(n, a)) }
        UserDefaults.standard.set(Array(l.suffix(500)), forKey: "isleLikes")
    }
}
