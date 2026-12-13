import AppKit
import SwiftUI

// Offscreen renders of the island (no windows): swiftc everything in Sources except main.swift, plus this file.
// Usage: isle_harness <outdir> [state ...]
let pub = URL(fileURLWithPath: NSHomeDirectory() + "/Stack/prototypes/isle_spec/public")
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp"
let wall = NSImage(contentsOf: pub.appendingPathComponent("wallpaper.webp"))
let art = NSImage(contentsOf: pub.appendingPathComponent("album-art.webp"))

@MainActor func render(_ name: String, _ setup: (IsleModel) -> Void) {
    let m = IsleModel()
    m.geo = .air
    setup(m)
    let spring = IsleSpring()
    spring.go(m.shapeTarget(), animate: false)
    let size = MiniTimer.panelSize(m.geo)
    let t = m.geo.measure(m.view)
    let h = min(size.height, t.y + t.h + 40 * m.geo.k)
    let root = ZStack(alignment: .top) {
        if let wall { Image(nsImage: wall).resizable().aspectRatio(contentMode: .fill).frame(width: size.width, height: h).clipped() }
        Rectangle().fill(Color.black.opacity(0.0)).frame(height: m.geo.bar)
        IsleRoot(m: m, spring: spring, actions: IsleActions(), panel: size)
            .environment(\.isleStatic, true)
            .frame(width: size.width, height: h, alignment: .top).clipped()
    }.frame(width: size.width, height: h, alignment: .top)
    let r = ImageRenderer(content: root)
    r.scale = 2
    guard let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else { print("fail", name); return }
    try? png.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
    print("wrote", name, Int(size.width), Int(h))
}

@MainActor func music(_ m: IsleModel, playing: Bool = true) {
    m.song = IsleSong(name: "Low Tide", artist: "Lumen Coast", playing: playing, artURL: "x", position: 84, duration: 214)
    m.art = art
    if let cg = art?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
        m.artTint = Color(nsColor: IsleArt.tint(cg)); m.artBlur = IsleArt.preBlur(cg)
    }
    m.output = "AirPods Pro"
    m.liked = true
    m.since[.music] = Date(timeIntervalSince1970: 10)
}
@MainActor func session(_ m: IsleModel, mode: String = "focus", left: Double = 18, length: Double = 30, running: Bool = true) {
    m.session = IsleSession(mode: mode, running: running, remaining: left, length: length, countUpStart: nil, finished: false, title: "Physics", next: "", meta: "")
    m.since[.session] = Date(timeIntervalSince1970: 20)
}

MainActor.assumeIsolated {
    let want = Set(CommandLine.arguments.dropFirst(2))
    @MainActor func r(_ n: String, _ f: (IsleModel) -> Void) { if want.isEmpty || want.contains(n) { render(n, f) } }
    r("idle") { _ in }
    r("compact-music") { music($0) }
    r("compact-session") { session($0) }
    r("minimal") { music($0); session($0) }
    r("hover-music") { music($0); $0.hover = true }
    r("expanded-music") { music($0); $0.open = .music }
    r("music-seeking") { music($0); $0.open = .music; $0.seekPreview = 0.62 }
    r("expanded-session") { session($0); $0.open = .session }
    r("session-paused") { session($0, running: false); $0.open = .session }
    r("alert-timerDone") { $0.alert = IsleAlert(id: .timerDone) }
    r("alert-focus") { $0.alert = IsleAlert(id: .focus) }
    r("alert-charging") { $0.alert = IsleAlert(id: .charging) }
    r("alert-replied") { $0.alert = IsleAlert(id: .replySent, text: "Maya", app: .whatsapp) }
    r("alert-copied") { $0.alert = IsleAlert(id: .copied, text: "github.com/isle/notch") }
    r("alert-toast") { $0.alert = IsleAlert(id: .toast, glyph: "check", color: IsleTint.indigo, text: "Added", detail: "To-do") }
    let claude = IsleNote(id: "1", app: .claude, from: "Claude Code", title: "isle · finished",
                          text: "Refactored the auth flow. 4 files changed, all tests pass. Open a PR?",
                          replies: ["Yes, open the PR", "Show me the diff", "Run lint first"], target: "x")
    r("notify-claude") { $0.notes = [claude] }
    r("notify-agy") { $0.notes = [IsleNote(id: "2", app: .antigravity, from: "Antigravity", title: "Needs your input",
                                          text: "Which database should the sync service use: Postgres or SQLite?", replies: ["Postgres", "SQLite", "You decide"], target: "y")] }
    r("notify-reply") { $0.notes = [claude]; $0.replying = true }
    r("notify-queue") { $0.notes = [claude, claude, claude] }
    r("command") { $0.commandOpen = true; $0.commandText = "read chapter 5"; $0.chips = [] }
    let x = IsleExtras.shared
    @MainActor func clear() { x.timer = nil; x.call = nil; x.shelf = []; x.video = nil; x.downloads = []; x.privacy = nil; x.record = nil; x.hud = nil; x.ended = nil; x.orbit = nil; x.toolRun = nil }
    let still = NSImage(contentsOf: pub.appendingPathComponent("video-still.webp"))
    @MainActor func vid() { x.video = IsleVideo(title: "The Long Coast", channel: "Northbound Films", source: "YouTube", still: still,
                                     tint: still.flatMap { $0.cgImage(forProposedRect: nil, context: nil, hints: nil) }.map { Color(nsColor: IsleArt.tint($0)) } ?? .white,
                                     position: 512, length: 1432, playing: true) }
    let files = [IsleFile(url: URL(fileURLWithPath: "/a/Report.pdf"), kind: .pdf), IsleFile(url: URL(fileURLWithPath: "/a/shot.png"), kind: .image, thumb: art)]
    r("compact-timer") { _ in clear(); x.timer = IsleTimerState(left: 18, total: 30, paused: false) }
    r("expanded-timer") { m in clear(); x.timer = IsleTimerState(left: 18, total: 30, paused: false); m.open = .timer }
    r("compact-call") { _ in clear(); x.call = IsleCall(provider: "meet", title: "Design Review", started: Date().addingTimeInterval(-754), muted: false) }
    r("compact-shelf") { _ in clear(); x.shelf = files + [files[0]] }
    r("compact-video") { _ in clear(); vid() }
    r("expanded-video") { m in clear(); vid(); m.open = .video }
    r("video-seeking") { m in clear(); vid(); m.open = .video; m.seekPreview = 0.6 }
    r("compact-download") { _ in clear(); x.downloads = [IsleDownload(name: "a", progress: 0.4), IsleDownload(name: "b", progress: 0.8)] }
    r("compact-privacy") { _ in clear(); x.privacy = IslePrivacy(provider: "zoom", camera: true, mic: true) }
    r("compact-record") { _ in clear(); x.record = (seconds: 83, paused: false) }
    r("alert-screenshot") { m in clear(); x.shot = still; m.alert = IsleAlert(id: .screenshot) }
    r("alert-downloaded") { m in clear(); x.lastDownload = files[0]; m.alert = IsleAlert(id: .downloaded) }
    r("alert-callEnded") { m in clear(); x.ended = (provider: "meet", seconds: 754, declined: false); m.alert = IsleAlert(id: .callEnded) }
    r("hud-volume") { _ in clear(); x.hud = IsleHud(kind: .volume, level: 0.62) }
    r("minimal-timer-music") { m in clear(); music(m); x.timer = IsleTimerState(left: 18, total: 30, paused: false); m.since[.timer] = Date() }
    let img = IsleTools.file(pub.appendingPathComponent("album-art.webp"))
    let pdfs = [IsleFile(url: URL(fileURLWithPath: "/a/Notes.pdf"), kind: .pdf), IsleFile(url: URL(fileURLWithPath: "/a/Lab.pdf"), kind: .pdf), IsleFile(url: URL(fileURLWithPath: "/a/Ch4.pdf"), kind: .pdf)]
    r("orbit-approach") { _ in clear(); x.orbit = IsleOrbit(files: [img], pull: 0.3, target: nil, spin: 0) }
    r("orbit-upscale") { _ in clear(); x.orbit = IsleOrbit(files: [img], pull: 1, target: "upscale", spin: 8) }
    r("orbit-centre") { _ in clear(); x.orbit = IsleOrbit(files: [img], pull: 1, target: "shelf", spin: 0) }
    r("orbit-merge") { _ in clear(); x.orbit = IsleOrbit(files: pdfs, pull: 1, target: "merge", spin: -10) }
    r("tool-working") { m in clear(); x.toolRun = IsleToolRun(tool: .upscale, files: [img]); m.alert = IsleAlert(id: .tool) }
    r("tool-done") { m in clear(); x.toolRun = IsleToolRun(tool: .upscale, files: [img], phase: .done, line: "1024 × 576 → 4096 × 2304", metric: "4×"); m.alert = IsleAlert(id: .tool) }
    r("tool-compress") { m in clear(); x.toolRun = IsleToolRun(tool: .compress, files: [pdfs[0]], phase: .done, line: "12.4 MB → 4.0 MB", metric: "−68%"); m.alert = IsleAlert(id: .tool) }
    r("expanded-call") { m in clear(); x.call = IsleCall(provider: "zoom", title: "On a call", started: Date().addingTimeInterval(-754), muted: false, bundle: "us.zoom.xos"); m.open = .call }
    r("expanded-privacy") { m in clear(); x.privacy = IslePrivacy(provider: "", camera: true, mic: true, bundle: "com.brave.Browser", name: "Brave Browser"); m.open = .privacy }
    r("expanded-shelf") { m in clear(); x.shelf = [img] + pdfs; m.open = .shelf }
    r("clipboard") { _ in clear(); x.clips = [IsleClip(kind: .image, image: still, source: "Screenshot"), IsleClip(kind: .link, text: "https://github.com/isle/notch", source: "Safari"),
        IsleClip(kind: .code, text: "pnpm exec tsc --noEmit", source: "Terminal"), IsleClip(kind: .color, text: "#ff9f0a", source: "Figma"),
        IsleClip(kind: .text, text: "Library at 5. Bring the lab notes for chapter 4.", source: "Messages")]; x.clipboardOpen = true }
    for l in ["small", "square", "wide", "tall", "large", "theater"] {
        r("call-\(l)") { m in clear(); x.callLayout = l; x.call = IsleCall(provider: "whatsapp", title: "On a call", started: Date().addingTimeInterval(-99), muted: l == "large", bundle: "net.whatsapp.WhatsApp"); m.open = .call }
    }
    x.callLayout = "medium"
    r("stack-tasks") { m in clear(); let d = IsleStackData.shared; d.tab = "tasks"
        d.tasks = [IsleStackItem(id: "1", title: "Finish lab report, section 3", done: false, tag: "Physics"), IsleStackItem(id: "2", title: "Review Claude's auth PR", done: false, tag: "Isle"),
                   IsleStackItem(id: "3", title: "Email Prof. Rao about the deadline", done: true, tag: nil), IsleStackItem(id: "4", title: "Read chapter 4 before Thursday", done: false, tag: "History")]
        m.stackOpen = true }
    r("stack-ideas") { m in clear(); let d = IsleStackData.shared; d.tab = "ideas"
        d.ideas = ["Notch reacts to the beat, very softly", "Pomodoro that pauses when the miniplayer plays", "Drag text onto the notch to save it here"].enumerated().map { IsleStackItem(id: "\($0.offset)", title: $0.element, done: false, tag: nil) }
        m.stackOpen = true }
    r("stack-focus") { m in clear(); IsleStackData.shared.tab = "focus"; m.stackOpen = true }
    r("share") { _ in clear(); x.shareFiles = [img] }
    r("batteries") { _ in clear(); x.shareFiles = []; x.devices = [IsleDevice(name: "AirPods Pro", glyph: "airpods", level: 92, charging: true), IsleDevice(name: "MacBook", glyph: "battery", level: 64, charging: false),
        IsleDevice(name: "Magic Mouse", glyph: "mouse", level: 14, charging: false)]; x.batteriesOpen = true }
    x.batteriesOpen = false; x.shareFiles = []
    clear(); x.clipboardOpen = false; x.clips = []
    r("command-calc") { $0.commandOpen = true; $0.commandText = "(1200 - 340) * 18%" }
}
