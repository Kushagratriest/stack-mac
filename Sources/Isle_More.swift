import Cocoa
import SwiftUI

// MARK: - Isle: the other activities (timer, call, shelf, video, downloads, camera/mic, recording) and the
// remaining pills (screenshot, downloaded, call ended, system levels). Same prototype source as Isle_Cards.

struct IsleProvider {
    var id: String, name: String, color: Color, glyph: String, kind: String, video: Bool, share: Bool
    /// The seven providers (brand colours only, generic glyphs).
    static let all: [String: IsleProvider] = [
        "facetime": .init(id: "facetime", name: "FaceTime", color: IsleTint.hex(0x30d158), glyph: "phone", kind: "FaceTime Audio", video: false, share: false),
        "whatsapp": .init(id: "whatsapp", name: "WhatsApp", color: IsleTint.hex(0x25d366), glyph: "phone", kind: "WhatsApp voice call", video: false, share: false),
        "meet": .init(id: "meet", name: "Google Meet", color: IsleTint.hex(0x00a389), glyph: "video", kind: "Google Meet", video: true, share: true),
        "discord": .init(id: "discord", name: "Discord", color: IsleTint.hex(0x5865f2), glyph: "headset", kind: "Discord", video: false, share: true),
        "zoom": .init(id: "zoom", name: "Zoom", color: IsleTint.hex(0x2d8cff), glyph: "video", kind: "Zoom meeting", video: true, share: true),
        "teams": .init(id: "teams", name: "Teams", color: IsleTint.hex(0x7b83eb), glyph: "video", kind: "Microsoft Teams", video: true, share: true),
        "slack": .init(id: "slack", name: "Slack", color: IsleTint.hex(0xe01e5a), glyph: "headset", kind: "Slack huddle", video: false, share: true),
    ]
}

struct IsleTimerState: Equatable { var left: Double; var total: Double; var paused: Bool; var at = Date()
    func shown(_ now: Date) -> Double { max(0, paused ? left : left - now.timeIntervalSince(at)) }
}
/// A call ringing right now, read from the app's own banner or call window (04 · Incoming).
/// accept/decline are the elements (or banner actions) that answer it in that app.
struct IsleRing: Equatable {
    var provider: String, caller: String, detail: String, video: Bool, key: String
    var owner: AXUIElement? = nil
    var acceptAction: String? = nil, declineAction: String? = nil
    var acceptButton: AXUIElement? = nil, declineButton: AXUIElement? = nil
    static func == (a: IsleRing, b: IsleRing) -> Bool { a.key == b.key && a.caller == b.caller }
}
struct IsleCall: Equatable { var provider: String; var title: String; var started: Date; var muted: Bool; var bundle: String = ""; var web = false }
struct IsleFile: Equatable, Identifiable {
    enum Kind: String { case pdf, image, zip, doc, audio, video }
    var id: String { url.path }
    var url: URL; var kind: Kind; var thumb: NSImage? = nil
    static func == (a: IsleFile, b: IsleFile) -> Bool { a.url == b.url }
    static func kind(of url: URL) -> Kind {
        switch url.pathExtension.lowercased() {
        case "pdf": return .pdf
        case "png", "jpg", "jpeg", "heic", "gif", "webp", "tiff": return .image
        case "zip", "gz", "tar", "rar", "7z", "dmg": return .zip
        case "mp3", "m4a", "wav", "aac", "flac": return .audio
        case "mp4", "mov", "m4v", "mkv", "webm": return .video
        default: return .doc
        }
    }
    static let style: [Kind: (UInt32, String)] = [.pdf: (0xff453a, "PDF"), .zip: (0x8e8e93, "ZIP"), .doc: (0x0a84ff, "DOC"),
                                                  .image: (0x30d158, "PNG"), .audio: (0xff2d55, "MP3"), .video: (0x5e5ce6, "MP4")]
}
struct IsleVideo: Equatable { var title: String; var channel: String; var source: String; var still: NSImage?; var tint: Color
    var position: Double; var length: Double; var playing: Bool; var at = Date()
    /// Where playback is now (updates arrive every 5 s; the seconds in between are counted here).
    func pos(_ now: Date) -> Double { min(length, position + (playing ? now.timeIntervalSince(at) : 0)) }
    static func == (a: IsleVideo, b: IsleVideo) -> Bool { a.title == b.title && a.position == b.position && a.playing == b.playing && a.still === b.still && a.length == b.length }
}
struct IsleDownload: Equatable { var name: String; var progress: Double }
struct IslePrivacy: Equatable { var provider: String; var camera: Bool; var mic: Bool; var bundle: String = ""; var name: String = "" }
struct IsleHud: Equatable { enum Kind: String { case volume, brightness, keyboard }; var kind: Kind; var level: Double }

/// Extra activity state, kept beside IsleModel (set by the activity sources as they arrive).
@MainActor
final class IsleExtras: ObservableObject {
    static let shared = IsleExtras()
    @Published var timer: IsleTimerState?
    @Published var call: IsleCall?
    @Published var ringing: IsleRing?
    @Published var shelf: [IsleFile] = []
    @Published var video: IsleVideo?
    @Published var downloads: [IsleDownload] = []
    @Published var privacy: IslePrivacy?
    @Published var record: (seconds: Double, paused: Bool)? = nil
    @Published var hud: IsleHud?
    @Published var shot: NSImage?
    @Published var lastDownload: IsleFile?
    @Published var ended: (provider: String, seconds: Double, declined: Bool)? = nil
    @Published var orbit: IsleOrbit?
    @Published var shareFiles: [IsleFile] = []
    @Published var devices: [IsleDevice] = []
    @Published var batteriesOpen = false
    /// While resizing a call: the size your hand is asking for (a dashed outline follows it).
    @Published var callDrag: CGSize?
    /// A meeting open in the browser (from the Stack Island extension): provider, tab title, when last heard.
    var callSite: (provider: String, title: String, at: Date)?
    @Published var callLayout = UserDefaults.standard.string(forKey: "isleCallLayout") ?? "medium" {
        didSet { UserDefaults.standard.set(callLayout, forKey: "isleCallLayout") }
    }
    @Published var clips: [IsleClip] = []
    @Published var clipboardOpen = false
    @Published var toolRun: IsleToolRun?
}

// MARK: file icon (FileIcon): a 39 × 50 page with the kind's coloured label, or a white-bordered thumbnail

struct IsleFileIcon: View {
    var file: IsleFile, size: CGFloat
    var body: some View {
        if file.kind == .image, let t = file.thumb {
            Image(nsImage: t).resizable().aspectRatio(contentMode: .fill)
                .frame(width: size, height: size * 0.76).clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.white, lineWidth: 2))
                .shadow(color: .black.opacity(0.4), radius: 1.5, y: 1)
        } else {
            let (c, label) = IsleFile.style[file.kind] ?? (0x8e8e93, "FILE")
            Canvas { ctx, sz in
                let s = sz.height / 50
                var page = Path()
                page.move(to: CGPoint(x: 4 * s, y: 0.5 * s)); page.addLine(to: CGPoint(x: 25.5 * s, y: 0.5 * s))
                page.addLine(to: CGPoint(x: 38.5 * s, y: 13.5 * s)); page.addLine(to: CGPoint(x: 38.5 * s, y: 46 * s))
                page.addQuadCurve(to: CGPoint(x: 35 * s, y: 49.5 * s), control: CGPoint(x: 38.5 * s, y: 49.5 * s))
                page.addLine(to: CGPoint(x: 4 * s, y: 49.5 * s))
                page.addQuadCurve(to: CGPoint(x: 0.5 * s, y: 46 * s), control: CGPoint(x: 0.5 * s, y: 49.5 * s))
                page.addLine(to: CGPoint(x: 0.5 * s, y: 4 * s))
                page.addQuadCurve(to: CGPoint(x: 4 * s, y: 0.5 * s), control: CGPoint(x: 0.5 * s, y: 0.5 * s))
                ctx.fill(page, with: .color(.white))
                var fold = Path()
                fold.move(to: CGPoint(x: 25.5 * s, y: 0.5 * s)); fold.addLine(to: CGPoint(x: 25.5 * s, y: 10 * s))
                fold.addQuadCurve(to: CGPoint(x: 29 * s, y: 13.5 * s), control: CGPoint(x: 25.5 * s, y: 13.5 * s))
                fold.addLine(to: CGPoint(x: 38.5 * s, y: 13.5 * s)); fold.closeSubpath()
                ctx.fill(fold, with: .color(IsleTint.hex(0xd8d8dd)))
                if file.kind == .zip {
                    for (i, y) in [3.0, 6, 9, 12, 15].enumerated() {
                        ctx.fill(Path(CGRect(x: (i % 2 == 0 ? 17 : 19) * s, y: y * s, width: 3 * s, height: 3 * s)), with: .color(IsleTint.hex(0xaeaeb2)))
                    }
                }
                ctx.fill(Path(roundedRect: CGRect(x: 4 * s, y: 29 * s, width: 31 * s, height: 11 * s), cornerRadius: 2.5 * s), with: .color(IsleTint.hex(c)))
                ctx.draw(Text(label).font(.system(size: 7.6 * s, weight: .bold)).foregroundStyle(.white), at: CGPoint(x: 19.5 * s, y: 34.6 * s))
            }
            .frame(width: size * 0.78, height: size)
            .shadow(color: .black.opacity(0.35), radius: 0.75, y: 1)
        }
    }
}

/// FileStack: the last two files, the second overlapping by 7 and rotated 8°.
struct IsleFileStack: View {
    var files: [IsleFile], size: CGFloat
    var body: some View {
        HStack(spacing: -7 * size / 17) {
            ForEach(Array(files.suffix(2).enumerated()), id: \.offset) { i, f in
                IsleFileIcon(file: f, size: size).rotationEffect(.degrees(i == 1 ? 8 : 0))
            }
        }
    }
}

struct IsleProviderBadge: View {
    var id: String, size: CGFloat
    var body: some View {
        let p = IsleProvider.all[id] ?? IsleProvider.all["facetime"]!
        RoundedRectangle(cornerRadius: size * 0.3, style: .circular).fill(p.color).frame(width: size, height: size)
            .overlay(Glyph(name: p.glyph, size: (size * 0.62).rounded(), color: .white))
    }
}

/// The video frame pans with playback, so every point in the video looks different (background-size 220%).
struct IsleVideoFrame: View {
    var still: NSImage?
    var fraction: Double
    var brand: Color = Color(white: 0.3)
    var body: some View {
        GeometryReader { g in
            if let still {
                let w = g.size.width * 2.2, h = w * still.size.height / max(1, still.size.width)
                Image(nsImage: still).resizable().frame(width: w, height: h)
                    .offset(x: -(w - g.size.width) * fraction, y: (g.size.height - h) / 2)
            } else {
                // protected video has no frame to show: the service's colour instead
                LinearGradient(colors: [brand.opacity(0.55), Color(white: 0.08)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .clipped()
    }
}

// MARK: compact pills of the other activities

struct IsleMoreCompact: View {
    @ObservedObject var x = IsleExtras.shared
    var act: IsleAct, k: CGFloat, w: CGFloat, gap: CGFloat, ns: Namespace.ID
    var body: some View {
        switch act {
        case .timer:
            if let t = x.timer {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    IsleCompactRow(k: k, w: w, gap: gap) {
                        Glyph(name: "timer", size: 16 * k, color: IsleTint.orange).morph("timer-icon", ns)
                    } trail: {
                        IsleDigits(value: isleFmt(t.shown(ctx.date).rounded(.up)), size: 12.5 * k, color: IsleTint.orange, roll: false).morph("timer-time", ns)
                    }
                }
            }
        case .call:
            if let c = x.call, let p = IsleProvider.all[c.provider] {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    IsleCompactRow(k: k, w: w, gap: gap) {
                        IsleProviderBadge(id: c.provider, size: 17 * k).morph("call-icon", ns)
                        IsleDigits(value: isleFmt(ctx.date.timeIntervalSince(c.started)), size: 12.5 * k, color: p.color, roll: false).morph("call-time", ns)
                    } trail: {
                        IsleWave(playing: !c.muted, color: p.color, height: 14, k: k).morph("call-wave", ns)
                    }
                }
            }
        case .shelf:
            IsleCompactRow(k: k, w: w, gap: gap) {
                IsleFileStack(files: x.shelf, size: 17 * k).morph("shelf-stack", ns)
            } trail: {
                HStack(spacing: 3 * k) {
                    IsleDigits(value: "\(x.shelf.count)", size: 12.5 * k, color: IsleTint.label(0.75))
                    Text(x.shelf.count == 1 ? "item" : "items")
                }.foregroundStyle(IsleTint.label(0.75))
            }
        case .video:
            if let v = x.video {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                IsleCompactRow(k: k, w: w, gap: gap) {
                    IsleVideoFrame(still: v.still, fraction: v.pos(ctx.date) / max(1, v.length)).frame(width: 30 * k, height: 17 * k)
                        .clipShape(RoundedRectangle(cornerRadius: 5 * k))
                        .overlay(RoundedRectangle(cornerRadius: 5 * k).strokeBorder(Color.white.opacity(0.2), lineWidth: 0.5))
                        .morph("video-art", ns)
                } trail: {
                    IsleDigits(value: "-" + isleFmt(v.length - v.pos(ctx.date)), size: 12.5 * k, color: v.tint, roll: false).morph("video-time", ns)
                }
                }
            }
        case .download:
            let total = x.downloads.isEmpty ? 0 : x.downloads.map(\.progress).reduce(0, +) / Double(x.downloads.count)
            IsleCompactRow(k: k, w: w, gap: gap) {
                IsleProgressRing(value: total, size: 16 * k, color: IsleTint.blue).morph("dl-ring", ns)
                if x.downloads.count > 1 { Text("\(x.downloads.count)").font(.system(size: 12 * k, weight: .semibold)).foregroundStyle(IsleTint.secondary).monospacedDigit() }
            } trail: {
                IsleDigits(value: "\(Int((total * 100).rounded()))%", size: 12.5 * k, color: IsleTint.blue).morph("dl-pct", ns)
            }
        case .privacy:
            if let p = x.privacy {
                IsleCompactRow(k: k, w: w, gap: gap) {
                    IsleAppIcon(bundle: p.bundle, provider: IsleProvider.all[p.provider] != nil ? p.provider : nil, size: 17 * k).morph("privacy-app", ns)
                } trail: {
                    IslePrivacyDots(camera: p.camera, mic: p.mic, k: k).morph("privacy-dots", ns)
                }
            }
        case .record:
            if let r = x.record {
                IsleCompactRow(k: k, w: w, gap: gap) {
                    IsleRecDot(paused: r.paused, k: k).morph("rec-dot", ns)
                    Text(r.paused ? "Paused" : "REC").foregroundStyle(IsleTint.red).tracking(0.04 * 12.5 * k)
                } trail: {
                    IsleDigits(value: isleFmt(r.seconds), size: 12.5 * k, color: IsleTint.red, roll: false).morph("record-time", ns)
                }
            }
        default: EmptyView()
        }
    }
}

struct IslePrivacyDots: View {
    var camera: Bool, mic: Bool, k: CGFloat
    var body: some View {
        HStack(spacing: 5 * k) {
            if camera { Circle().fill(IsleTint.green).frame(width: 8 * k, height: 8 * k).shadow(color: IsleTint.green.opacity(0.8), radius: 4 * k) }
            if mic { Circle().fill(IsleTint.orange).frame(width: 8 * k, height: 8 * k).shadow(color: IsleTint.orange.opacity(0.8), radius: 4 * k) }
        }
    }
}
struct IsleRecDot: View {
    var paused: Bool, k: CGFloat
    var body: some View {
        Circle().fill(paused ? Color.white.opacity(0.5) : IsleTint.red).frame(width: 9 * k, height: 9 * k)
            .shadow(color: paused ? .clear : IsleTint.red.opacity(0.8), radius: 4 * k)
    }
}

/// minimal() for the other activities.
struct IsleMoreMinimal: View {
    @ObservedObject var x = IsleExtras.shared
    var act: IsleAct, k: CGFloat, ns: Namespace.ID
    var body: some View {
        switch act {
        case .timer: Glyph(name: "timer", size: 14 * k, color: IsleTint.orange).morph("timer-icon", ns)
        case .call: if let c = x.call { IsleProviderBadge(id: c.provider, size: 16 * k).morph("call-icon", ns) }
        case .shelf: IsleFileStack(files: Array(x.shelf.suffix(1)), size: 13 * k).morph("shelf-stack", ns)
        case .video:
            if let v = x.video {
                IsleVideoFrame(still: v.still, fraction: v.position / max(1, v.length)).frame(width: 16 * k, height: 16 * k).clipShape(Circle()).morph("video-art", ns)
            }
        case .download:
            let total = x.downloads.isEmpty ? 0 : x.downloads.map(\.progress).reduce(0, +) / Double(x.downloads.count)
            IsleProgressRing(value: total, size: 15 * k, color: IsleTint.blue).morph("dl-ring", ns)
        case .privacy: if let p = x.privacy { IslePrivacyDots(camera: p.camera, mic: p.mic, k: k).morph("privacy-dots", ns) }
        case .record: if let r = x.record { IsleRecDot(paused: r.paused, k: k).morph("rec-dot", ns) }
        default: EmptyView()
        }
    }
}

// MARK: the other compact alerts (status pills)

struct IsleMoreAlert: View {
    @ObservedObject var x = IsleExtras.shared
    var id: IsleAlertID, k: CGFloat, w: CGFloat, gap: CGFloat, ns: Namespace.ID
    var body: some View {
        switch id {
        case .screenshot:
            IsleCompactRow(k: k, w: w, gap: gap) {
                Group {
                    if let s = x.shot { Image(nsImage: s).resizable().aspectRatio(contentMode: .fill) } else { Color(white: 0.3) }
                }
                .frame(width: 26 * k, height: 17 * k).clipShape(RoundedRectangle(cornerRadius: 4 * k))
                .overlay(RoundedRectangle(cornerRadius: 4 * k).strokeBorder(Color.white.opacity(0.45), lineWidth: 1))
                .morph("clip-shot", ns)
                Text("Screenshot").fx()
            } trail: {
                Text("In Clipboard").font(.system(size: 12 * k, weight: .semibold)).foregroundStyle(IsleTint.secondary).fx()
            }
        case .downloaded:
            IsleCompactRow(k: k, w: w, gap: gap) {
                if let f = x.lastDownload { IsleFileIcon(file: f, size: 18 * k).morph("dl-ring", ns) }
                Text("Downloaded").fx()
            } trail: {
                Text("On Shelf").font(.system(size: 12 * k, weight: .semibold)).foregroundStyle(IsleTint.secondary).fx()
            }
        case .callEnded:
            if let e = x.ended {
                IsleCompactRow(k: k, w: w, gap: gap) {
                    IsleProviderBadge(id: e.provider, size: 17 * k).morph("call-icon", ns)
                    Text(e.declined ? "Declined" : "Call ended").foregroundStyle(IsleTint.label(0.85)).fx()
                } trail: {
                    IsleDigits(value: isleFmt(e.seconds), size: 12.5 * k, color: IsleTint.red).morph("call-time", ns)
                }
            }
        default: EmptyView()
        }
    }
}

/// The volume / brightness / keyboard-light pill (345 × 26): glyph on one side, a 96 × 7 bar on the other.
struct IsleHudPill: View {
    @ObservedObject var x = IsleExtras.shared
    var k: CGFloat, w: CGFloat, gap: CGFloat
    var setLevel: (Double) -> Void = { _ in }
    @State private var hover = false
    var body: some View {
        if let h = x.hud {
            let glyph = h.kind == .volume ? (h.level == 0 ? "speakerOff" : "speaker") : h.kind == .brightness ? "sun" : "keyLight"
            IsleCompactRow(k: k, w: w, gap: gap) {
                Glyph(name: glyph, size: 15 * k, color: .white).id(glyph).swapIn()
            } trail: {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.2))
                        Capsule().fill(.white).frame(width: g.size.width * h.level).animation(.linear(duration: 0.12), value: h.level)
                    }
                    .frame(height: (hover ? 10 : 7) * k).frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { v in setLevel(max(0, min(1, v.location.x / g.size.width))) })
                }
                .frame(width: 96 * k, height: 23 * k)
                .onHover { hover = $0 }
                .animation(IsleMotion.css, value: hover)
            }
        }
    }
}

// MARK: expanded timer (400 × 80) and video (440 × 334)

struct IsleTimerCard: View {
    @ObservedObject var x = IsleExtras.shared
    var k: CGFloat, h: CGFloat, ns: Namespace.ID
    var toggle: () -> Void = {}, cancel: () -> Void = {}
    var body: some View {
        if let t = x.timer {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                HStack(spacing: 12 * k) {
                    HStack(spacing: 12 * k) {
                        Button(action: toggle) { Glyph(name: t.paused ? "play" : "pause", size: 20 * k, color: IsleTint.orange).id(t.paused).swapIn() }
                            .buttonStyle(IsleRound(kind: .orange, size: 46 * k))
                        Button(action: cancel) { Glyph(name: "xmark", size: 17 * k, color: .white) }.buttonStyle(IsleRound(kind: .gray, size: 46 * k))
                    }.fx()
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 0) {
                        Text("Timer").font(.system(size: 13 * k, weight: .semibold)).fx()
                        IsleDigits(value: isleFmt(t.shown(ctx.date).rounded(.up)), size: 36 * k, weight: .regular, color: IsleTint.orange, tracking: -0.72 * k)
                            .frame(height: 36 * k).morph("timer-time", ns)
                    }.foregroundStyle(IsleTint.orange)
                }
                .padding(.horizontal, (h - 46 * k) / 2).frame(height: h)
            }
        }
    }
}

struct IsleVideoCard: View {
    static func brand(_ source: String) -> Color {
        switch source { case "Netflix": return IsleTint.hex(0xe50914); case "YouTube": return IsleTint.hex(0xff0033)
        case "Prime": return IsleTint.hex(0x00a8e1); default: return Color(white: 0.35) }
    }
    @ObservedObject var x = IsleExtras.shared
    var k: CGFloat, w: CGFloat, h: CGFloat, ns: Namespace.ID, hoverAt: Double? = nil
    var seek: (Double) -> Void = { _ in }, toggle: () -> Void = {}, skip: (Double) -> Void = { _ in }, popOut: () -> Void = {}
    var body: some View {
        if let v = x.video {
            VStack(spacing: 0) {
                IsleVideoFrame(still: v.still, fraction: v.position / max(1, v.length), brand: Self.brand(v.source))
                    .frame(height: (w / k - 28) * 0.3883 * k)
                    .clipShape(RoundedRectangle(cornerRadius: 24 * k))
                    .overlay(RoundedRectangle(cornerRadius: 24 * k).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
                    .overlay(alignment: .topLeading) {
                        Text(v.source).font(.system(size: 11 * k, weight: .bold)).padding(.horizontal, 8 * k).padding(.vertical, 3 * k)
                            .background(RoundedRectangle(cornerRadius: 7 * k).fill(Color.black.opacity(0.45))).padding(12 * k).fx()
                    }
                    .shadow(color: .black.opacity(0.7), radius: 7 * k, y: 10 * k)
                    .morph("video-art", ns)
                VStack(alignment: .leading, spacing: 1 * k) {
                    Text(v.title).font(.system(size: 15 * k, weight: .semibold)).lineLimit(1)
                    Text(v.channel).font(.system(size: 13 * k, weight: .medium)).foregroundStyle(IsleTint.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8 * k).padding(.top, 12 * k).fx()
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    IsleScrubber(position: v.pos(ctx.date), length: v.length, k: k, hoverAt: hoverAt, onSeek: seek)
                }
                    .padding(.horizontal, 8 * k).padding(.top, 10 * k).fx()
                Spacer(minLength: 0)
                HStack {
                    Button {} label: { Glyph(name: "captions", size: 20 * k, color: .white.opacity(0.7)) }.buttonStyle(IslePlainControl(size: 44 * k))
                    Spacer()
                    Button { skip(-10) } label: { Glyph(name: "back10", size: 25 * k, color: .white) }.buttonStyle(IslePlainControl(size: 44 * k))
                    Spacer()
                    Button(action: toggle) { Glyph(name: v.playing ? "pause" : "play", size: 24 * k, color: .black).id(v.playing).swapIn() }
                        .buttonStyle(IslePlay(size: 52 * k, glow: v.tint))
                    Spacer()
                    Button { skip(10) } label: { Glyph(name: "fwd10", size: 25 * k, color: .white) }.buttonStyle(IslePlainControl(size: 44 * k))
                    Spacer()
                    // Picture in Picture: personal extra, on only where `islePiP` is set
                    if UserDefaults.standard.bool(forKey: "islePiP") {
                        Button(action: popOut) { Glyph(name: "pip", size: 20 * k, color: .white.opacity(0.7)) }.buttonStyle(IslePlainControl(size: 44 * k))
                    } else { Color.clear.frame(width: 44 * k, height: 44 * k) }
                }
                .padding(.horizontal, 8 * k).frame(height: 52 * k).fx()
            }
            .padding(.top, 14 * k).padding(.horizontal, 14 * k).padding(.bottom, 12 * k)
            .frame(height: h, alignment: .top)
        }
    }
}
