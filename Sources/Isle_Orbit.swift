import Cocoa
import SwiftUI
import PDFKit
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Orbit (05): bring a file to the notch and the island becomes a round tool dial.
// Tools run for real, in the background: Capricorn's engine (capricorn-cli, never its window) for image/PDF work,
// and system tools for the rest. Results land next to the original file, never over it.

struct IsleTool: Equatable {
    var id: String, label: String, glyph: String, color: Color
    static func == (a: IsleTool, b: IsleTool) -> Bool { a.id == b.id && a.label == b.label }
    static let compress = IsleTool(id: "compress", label: "Compress", glyph: "compress", color: IsleTint.hex(0xff9f0a))
    static let upscale = IsleTool(id: "upscale", label: "Upscale 4×", glyph: "sparkle", color: IsleTint.hex(0xbf5af2))
    static let removeBg = IsleTool(id: "removeBg", label: "Remove background", glyph: "wand", color: IsleTint.hex(0x64d2ff))
    static let wallpaper = IsleTool(id: "wallpaper", label: "Make wallpaper", glyph: "photo", color: IsleTint.hex(0x30d158))
    static let toPdf = IsleTool(id: "toPdf", label: "Make PDF", glyph: "doc", color: IsleTint.hex(0xff453a))
    static let merge = IsleTool(id: "merge", label: "Merge PDFs", glyph: "merge", color: IsleTint.hex(0xff375f))
    static let split = IsleTool(id: "split", label: "Split pages", glyph: "scissors", color: IsleTint.hex(0xffd60a))
    static let toImages = IsleTool(id: "toImages", label: "Export images", glyph: "photo", color: IsleTint.hex(0x30d158))
    static let sign = IsleTool(id: "sign", label: "Sign", glyph: "pen", color: IsleTint.hex(0x7d7aff))
    static let extract = IsleTool(id: "extract", label: "Extract", glyph: "extract", color: IsleTint.hex(0xffd60a))
    static let trim = IsleTool(id: "trim", label: "Trim", glyph: "scissors", color: IsleTint.hex(0xffd60a))
    static let transcribe = IsleTool(id: "transcribe", label: "Transcribe", glyph: "message", color: IsleTint.hex(0x64d2ff))
    static let toGif = IsleTool(id: "toGif", label: "Make GIF", glyph: "photo", color: IsleTint.hex(0xbf5af2))
    static let airdrop = IsleTool(id: "airdrop", label: "AirDrop", glyph: "airdrop", color: IsleTint.hex(0x0a84ff))
    static let whatsapp = IsleTool(id: "whatsapp", label: "WhatsApp", glyph: "whatsapp", color: IsleTint.whatsapp)
    static let archive = IsleTool(id: "archive", label: "Make archive", glyph: "compress", color: IsleTint.hex(0xff9f0a))
    static let share = IsleTool(id: "share", label: "Share", glyph: "shareUp", color: IsleTint.hex(0x98989d))

    /// toolSets / toolsFor(): one kind keeps its own set, a mix gets what works for everything.
    static func forFiles(_ files: [IsleFile]) -> [IsleTool] {
        let kinds = Set(files.map(\.kind))
        guard kinds.count == 1, let kind = kinds.first else { return [.archive, .toPdf, .airdrop, .whatsapp, .share] }
        var list: [IsleTool]
        switch kind {
        case .image: list = [.compress, .upscale, .removeBg, .wallpaper, .toPdf, .airdrop, .whatsapp, .share]
        case .pdf: list = [.compress, .merge, .split, .toImages, .sign, .airdrop, .whatsapp, .share]
        case .zip: list = [.extract, .compress, .airdrop, .whatsapp, .share]
        case .doc: list = [.toPdf, .compress, .airdrop, .whatsapp, .share]
        case .audio: list = [.compress, .trim, .transcribe, .airdrop, .whatsapp, .share]
        case .video: list = [.compress, .trim, .toGif, .transcribe, .airdrop, .whatsapp, .share]
        }
        if files.count > 1 && kind == .image { list = list.map { $0.id == "toPdf" ? IsleTool(id: "toPdf", label: "Combine to PDF", glyph: "doc", color: $0.color) : $0 } }
        if files.count == 1 && kind == .pdf { list.removeAll { $0.id == "merge" } }
        return list
    }
}

struct IsleOrbit: Equatable {
    var files: [IsleFile]
    var pull: Double = 0             // 0 … 1 as the file approaches
    var target: String? = nil        // "shelf" or a tool id
    var spin: Double = 0
    var tools: [IsleTool] { IsleTool.forFiles(files) }
}

struct IsleToolRun: Equatable {
    enum Phase: Equatable { case working, done, failed }
    var tool: IsleTool
    var files: [IsleFile]
    var phase: Phase = .working
    var line = ""
    var metric = ""
    var outputs: [URL] = []
    var started = Date()
    static func == (a: IsleToolRun, b: IsleToolRun) -> Bool { a.tool == b.tool && a.phase == b.phase && a.line == b.line && a.files == b.files }
}

enum IsleOrbitGeo {
    /// Which part of the dial a point is over (orbitPick). Point and centre in the same coordinates, y down.
    static func pick(_ p: CGPoint, center c: CGPoint, k: CGFloat, list: [IsleTool]) -> (inside: Bool, target: String?, spin: Double) {
        let dx = p.x - c.x, dy = p.y - c.y, d = hypot(dx, dy)
        guard d < (125 + 30) * k, !list.isEmpty else { return (false, nil, 0) }
        let angle = (atan2(dy, dx) * 180 / .pi + 90 + 360).truncatingRemainder(dividingBy: 360)
        let spin = sin(angle * .pi / 180) * 22
        if d < 52 * k { return (true, "shelf", spin) }
        let step = 360 / Double(list.count)
        var best = list[0].id, closest = 360.0
        for (i, t) in list.enumerated() {
            let at = (Double(i) * step + spin + 360).truncatingRemainder(dividingBy: 360)
            let gap = min(abs(at - angle), 360 - abs(at - angle))
            if gap < closest { closest = gap; best = t.id }
        }
        return (true, best, spin)
    }
}

// MARK: the dial

struct IsleOrbitView: View {
    var orbit: IsleOrbit, k: CGFloat, d: CGFloat
    var run: (String) -> Void = { _ in }
    @Environment(\.isleStatic) private var still
    @State private var shown = false
    var body: some View {
        let list = orbit.tools
        let step = 360 / Double(max(1, list.count))
        let active = list.first { $0.id == orbit.target }
        let tint = active?.color ?? .white
        let onShelf = orbit.target == "shelf"
        let lit = orbit.target != nil && orbit.pull > 0.6
        TimelineView(.animation(minimumInterval: 1 / 60, paused: still)) { ctx in
            let t = still ? 0.8 : ctx.date.timeIntervalSinceReferenceDate
            ZStack {
                // comet rim: conic gradient in the active tool's colour, masked to a 2.5-pt ring, spinning every 3 s
                Circle().inset(by: 5 * k + 1.25 * k)
                    .stroke(AngularGradient(stops: [.init(color: .clear, location: 0), .init(color: .clear, location: 0.52),
                                                    .init(color: tint.opacity(0.9), location: 0.76), .init(color: .clear, location: 0.94)],
                                            center: .center), lineWidth: 2.5 * k)
                    .rotationEffect(.degrees((t / 3).truncatingRemainder(dividingBy: 1) * 360))
                    .opacity(lit ? 1 : 0.45)
                    .animation(.easeOut(duration: 0.3), value: lit)
                // tick dial: 60 hairline ticks on a 5-pt ring, turning backwards every 60 s
                Canvas { c, size in
                    let r = size.width / 2, mid = CGPoint(x: r, y: r)
                    for i in 0..<60 {
                        let a0 = Double(i) * 6 * .pi / 180, a1 = a0 + 0.8 * .pi / 180
                        var p = Path()
                        p.addArc(center: mid, radius: r - 2.5 * k, startAngle: .radians(a0), endAngle: .radians(a1), clockwise: false)
                        c.stroke(p, with: .color(.white.opacity(0.16)), lineWidth: 5 * k)
                    }
                }
                .padding(15 * k)
                .rotationEffect(.degrees(-(t / 60).truncatingRemainder(dividingBy: 1) * 360))
                // tools, evenly spaced from the top; the ring sways toward the pointer
                ZStack {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, tool in
                        let on = tool.id == orbit.target
                        Button { run(tool.id) } label: {
                            Glyph(name: tool.glyph, size: 18 * k, color: on ? .white : .white.opacity(0.85))
                                .rotationEffect(.degrees(-Double(i) * step - orbit.spin))
                                .frame(width: 42 * k, height: 42 * k)
                                .background(Circle().fill(on ? tool.color : Color.white.opacity(0.08)))
                                .shadow(color: on ? tool.color.opacity(0.65) : .clear, radius: 11 * k)
                                .scaleEffect(on ? 1.24 : 1)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .opacity(shown || still ? 1 : 0).scaleEffect(shown || still ? 1 : 0.2).blur(radius: shown || still ? 0 : 4)
                        .animation(IsleMotion.css.delay(0.05 + Double(i) * 0.035), value: shown)
                        .animation(IsleMotion.css, value: on)
                        .offset(y: -(d / 2 - 42 * k))
                        .rotationEffect(.degrees(Double(i) * step))
                    }
                }
                .rotationEffect(.degrees(orbit.spin))
                .animation(IsleMotion.css, value: orbit.spin)
                // core: the file, the picked tool's name and the file name
                Button { run("shelf") } label: {
                    VStack(spacing: 2 * k) {
                        if orbit.files.count > 1 {
                            ZStack(alignment: .topTrailing) {
                                ZStack {
                                    ForEach(Array(orbit.files.prefix(3).enumerated()), id: \.offset) { i, f in
                                        IsleFileIcon(file: f, size: 30 * k).offset(x: CGFloat(i - 1) * 7 * k).rotationEffect(.degrees(Double(i - 1) * 11))
                                    }
                                }.frame(width: 46 * k, height: 40 * k)
                                IsleCountBadge(n: orbit.files.count, k: k, small: true).offset(x: 12 * k, y: -6 * k)
                            }
                        } else if let f = orbit.files.first {
                            IsleFileIcon(file: f, size: 34 * k)
                        }
                        Text(active?.label ?? (onShelf ? "Keep on Shelf" : "Pick a tool")).font(.system(size: 12.5 * k, weight: .semibold))
                            .padding(.top, 3 * k).id(orbit.target ?? "none").fx()
                        Text(orbit.files.count > 1 ? "\(orbit.files.count) files" : orbit.files.first?.url.lastPathComponent ?? "Your file")
                            .font(.system(size: 10 * k)).foregroundStyle(IsleTint.label(0.55)).lineLimit(1).truncationMode(.middle).frame(maxWidth: 92 * k)
                    }
                    .frame(width: 116 * k, height: 116 * k)
                    .background(Circle().fill(onShelf ? AnyShapeStyle(Color.white.opacity(0.16))
                                              : AnyShapeStyle(RadialGradient(colors: [.white.opacity(0.09), .white.opacity(0.02)], center: .center, startRadius: 0, endRadius: 58 * k * 0.7))))
                    .scaleEffect(onShelf ? 1.06 : 1)
                    .animation(IsleMotion.css, value: onShelf)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .opacity(shown || still ? 1 : 0).scaleEffect(shown || still ? 1 : 0.2)
                .animation(IsleMotion.css, value: shown)
            }
            .frame(width: d, height: d)
        }
        .onAppear { shown = true }
    }
}

struct IsleCountBadge: View {
    var n: Int, k: CGFloat, small = false
    var body: some View {
        Text("\(n)").font(.system(size: (small ? 10.5 : 11.5) * k, weight: .bold)).monospacedDigit().foregroundStyle(.white)
            .padding(.horizontal, 6 * k).frame(minWidth: (small ? 18 : 21) * k, minHeight: (small ? 18 : 21) * k)
            .background(Capsule().fill(IsleTint.hex(0xff3b30)).shadow(color: .black.opacity(0.45), radius: 2 * k, y: 1 * k))
    }
}

// MARK: the result card (384 × 72): [46-pt picture of the work] [title / result line] [number]

struct IsleToolCard: View {
    var run: IsleToolRun, k: CGFloat, h: CGFloat
    @Environment(\.isleStatic) private var still
    @State private var count = 0.0
    var body: some View {
        let tool = run.tool
        ZStack(alignment: .bottom) {
            IsleToolMotif(tool: tool).allowsHitTesting(false)
            HStack(spacing: 12 * k) {
                HStack(spacing: 12 * k) {
                    IsleToolVisual(run: run, k: k)
                    VStack(alignment: .leading, spacing: 1 * k) {
                        Text(tool.label).font(.system(size: 15 * k, weight: .semibold)).lineLimit(1)
                        ZStack(alignment: .leading) {
                            if run.phase == .working {
                                Text("Working on \(Self.label(run.files))…").transition(.opacity)
                            } else {
                                Text(run.line).foregroundStyle(run.phase == .failed ? IsleTint.red : IsleTint.label(0.72))
                                    .transition(.modifier(active: IsleGhostFx(on: true), identity: IsleGhostFx(on: false)))
                            }
                        }
                        .font(.system(size: 13 * k, weight: .medium)).foregroundStyle(IsleTint.secondary).lineLimit(1).truncationMode(.middle)
                        .animation(.easeOut(duration: 0.35), value: run.phase)
                    }
                }.fx()
                Spacer(minLength: 0)
                ZStack(alignment: .trailing) {
                    if run.phase == .working {
                        Text("\(Int(count))%").font(.system(size: 14 * k, weight: .semibold)).foregroundStyle(IsleTint.label(0.55))
                    } else {
                        Text(run.metric).font(.system(size: 20 * k, weight: .semibold)).foregroundStyle(run.phase == .failed ? IsleTint.red : tool.color)
                            .transition(.modifier(active: IsleFx(blur: 4, scale: 0.7, delay: 0, duration: 0.5), identity: IsleFx(blur: 0, scale: 1, delay: 0, duration: 0.5)))
                    }
                }
                .monospacedDigit().frame(minWidth: 46 * k, alignment: .trailing).fx()
                .animation(IsleMotion.css, value: run.phase)
            }
            .padding(.horizontal, (h - 46 * k) / 2)
            .frame(height: h)
            // 2-pt progress line, centred along the bottom edge
            if run.phase == .working {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.1))
                        Capsule().fill(tool.color).frame(width: g.size.width * count / 100)
                    }
                }
                .frame(width: 0.4 * 384 * k, height: 2 * k).padding(.bottom, 6 * k)
                .transition(.opacity)
            }
        }
        .frame(height: h)
        .contentShape(Rectangle())
        .onTapGesture { if !run.outputs.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(run.outputs) } }    // where did it go? show it
        .help(run.outputs.isEmpty ? "" : "Show in Finder")
        .onAppear {
            // counts toward 92% while working (real tools don't report progress); the result replaces it
            withAnimation(.timingCurve(0.4, 0, 0.2, 1, duration: 1.6).delay(0.25)) { count = 92 }
        }
    }
    static func label(_ files: [IsleFile]) -> String {
        files.count == 1 ? files[0].url.lastPathComponent : "\(files.count) files"
    }
}

/// A faint pattern of the tool's own behind the card, faded in from the right.
struct IsleToolMotif: View {
    var tool: IsleTool
    var body: some View {
        let c = tool.color
        Canvas { ctx, size in
            switch tool.id {
            case "compress", "archive":
                var x: CGFloat = 0
                while x < size.width { ctx.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: .color(c.opacity(0.3))); x += 8 }
            case "removeBg":
                let s: CGFloat = 6
                for row in 0..<Int(size.height / s + 1) { for col in 0..<Int(size.width / s + 1) where (row + col) % 2 == 0 {
                    ctx.fill(Path(CGRect(x: CGFloat(col) * s, y: CGFloat(row) * s, width: s, height: s)), with: .color(c.opacity(0.16))) } }
            case "upscale", "toImages", "toGif":
                var x: CGFloat = 0; while x < size.width { ctx.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: .color(c.opacity(0.24))); x += 9 }
                var y: CGFloat = 0; while y < size.height { ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(c.opacity(0.24))); y += 9 }
            case "wallpaper", "extract", "share", "airdrop", "whatsapp":
                IsleAmbient.ellipse(&ctx, center: CGPoint(x: size.width, y: size.height / 2), rx: size.width * 0.6, ry: size.height * 1.4, color: c.opacity(0.3), stop: 0.7, size: size)
            case "trim":
                var x: CGFloat = 0
                while x < size.width { ctx.fill(Path(CGRect(x: x, y: size.height * 0.3, width: 2, height: size.height * 0.4)), with: .color(c.opacity(0.3))); x += 6 }
            default:
                var y: CGFloat = 0; while y < size.height { ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(c.opacity(0.24))); y += 9 }
            }
        }
        .opacity(0.55)
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0.38), .init(color: .black, location: 1)], startPoint: .leading, endPoint: .trailing))
    }
}

/// The file itself, mid-transformation: before underneath, after wiped on top with a scan line; tool badge in the corner.
struct IsleToolVisual: View {
    var run: IsleToolRun, k: CGFloat
    @Environment(\.isleStatic) private var still
    @State private var wipe: CGFloat = 0
    var body: some View {
        let f = run.files.first
        let tile = RoundedRectangle(cornerRadius: 12 * k, style: .circular)
        ZStack(alignment: .bottomTrailing) {
            ZStack {
                if run.files.count > 1, let second = run.files.dropFirst().first {
                    picture(second).clipShape(tile).opacity(0.5).rotationEffect(.degrees(-9)).offset(x: -5 * k).scaleEffect(0.9)
                }
                ZStack(alignment: .leading) {
                    picture(f).saturation(0).blur(radius: run.tool.id == "upscale" ? 1.2 * k : 0)
                    picture(f).saturation(run.tool.id == "upscale" ? 1.3 : 1)
                        .mask(alignment: .leading) { Rectangle().frame(width: 46 * k * (still ? 0.6 : wipe)) }
                    Rectangle().fill(.white).frame(width: 2 * k).shadow(color: run.tool.color, radius: 4 * k)
                        .offset(x: 46 * k * (still ? 0.6 : wipe) - 1 * k).opacity(run.phase == .working ? 1 : 0)
                }
                .clipShape(tile)
                .overlay(tile.strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5))
            }
            .frame(width: 46 * k, height: 46 * k)
            Glyph(name: run.tool.glyph, size: 12 * k, color: .white)
                .frame(width: 20 * k, height: 20 * k).background(Circle().fill(run.tool.color))
                .padding(2 * k).background(Circle().fill(.black)).offset(x: 5 * k, y: 5 * k)
        }
        .frame(width: 46 * k, height: 46 * k)
        .onAppear { withAnimation(.timingCurve(0.4, 0, 0.2, 1, duration: 1.6).delay(0.25)) { wipe = 1 } }
    }
    @ViewBuilder private func picture(_ f: IsleFile?) -> some View {
        if let f, let t = f.thumb { Image(nsImage: t).resizable().aspectRatio(contentMode: .fill).frame(width: 46 * k, height: 46 * k) }
        else if let f { IsleFileIcon(file: f, size: 28 * k).frame(width: 46 * k, height: 46 * k).background(run.tool.color.mix(IsleTint.hex(0x1c1c1e), 0.22)) }
        else { Color.gray }
    }
}

// MARK: running tools

enum IsleTools {
    /// Capricorn's engine: inside Capricorn.app if a future build ships it there, else the copy in ~/.local/bin
    /// (next to Stack's engine). It used to point into a temporary build folder that can be cleaned away.
    static let capricorn: String = {
        let fm = FileManager.default
        let candidates = [
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: "local.capricorn.app")?.appendingPathComponent("Contents/MacOS/capricorn-cli").path,
            NSHomeDirectory() + "/.local/bin/capricorn-cli",
        ].compactMap { $0 }
        return candidates.first { fm.isExecutableFile(atPath: $0) } ?? candidates.last!
    }()

    struct Out { var line: String; var metric: String; var outputs: [URL] = [] }
    struct Fail: LocalizedError { var errorDescription: String? }

    /// A file's thumbnail (images only; cheap: ImageIO's thumbnail, at most 160 px).
    static func thumb(_ url: URL) -> NSImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                   kCGImageSourceThumbnailMaxPixelSize: 160,
                                                                   kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
    static func file(_ url: URL) -> IsleFile {
        let kind = IsleFile.kind(of: url)
        return IsleFile(url: url, kind: kind, thumb: kind == .image ? thumb(url) : nil)
    }

    static func size(_ u: URL) -> Int64 { (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0 }
    static func mb(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }
    static func base(_ u: URL) -> String { u.deletingPathExtension().lastPathComponent }
    /// Next to the original, never over anything.
    static func unique(_ dir: URL, _ name: String) -> URL {
        var u = dir.appendingPathComponent(name)
        let stem = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var i = 2
        while FileManager.default.fileExists(atPath: u.path) { u = dir.appendingPathComponent("\(stem) \(i)" + (ext.isEmpty ? "" : ".\(ext)")); i += 1 }
        return u
    }

    @discardableResult
    static func sh(_ exe: String, _ args: [String]) throws -> String {
        let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let out = String(data: data, encoding: .utf8) ?? ""
        if p.terminationStatus != 0 { throw Fail(errorDescription: out.split(separator: "\n").last.map(String.init) ?? "Failed") }
        return out
    }

    /// Capricorn: convert into a temp folder, then move the results next to the original with a suffix.
    static func capricorn(_ inputs: [URL], _ args: [String], suffix: String) throws -> [URL] {
        guard FileManager.default.isExecutableFile(atPath: capricorn) else { throw Fail(errorDescription: "Capricorn's engine isn't there") }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("isle-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try sh(capricorn, inputs.map(\.path) + args + ["--out", tmp.path])
        let made = (try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil)) ?? []
        guard !made.isEmpty else { throw Fail(errorDescription: "Nothing came out") }
        let dir = inputs[0].deletingLastPathComponent()
        return try made.sorted { $0.lastPathComponent < $1.lastPathComponent }.map { m in
            let dest = unique(dir, base(m) + suffix + "." + m.pathExtension)
            try FileManager.default.moveItem(at: m, to: dest)
            return dest
        }
    }

    static func pixelSize(_ u: URL) -> CGSize? {
        guard let s = CGImageSourceCreateWithURL(u as CFURL, nil), let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return CGSize(width: w, height: h)
    }

    /// Runs off the main thread.
    static func run(_ tool: IsleTool, _ files: [IsleFile]) async throws -> Out {
        let urls = files.map(\.url)
        let first = urls[0], dir = first.deletingLastPathComponent()
        switch tool.id {
        case "compress":
            let before = urls.map(size).reduce(0, +)
            var outs: [URL] = []
            for f in files {
                switch f.kind {
                case .image: outs += try capricorn([f.url], ["--to", "jpeg", "--quality", "70"], suffix: " compressed")
                case .pdf: outs += try capricorn([f.url], ["--to", "pdf", "--quality", "60", "--dpi", "150"], suffix: " compressed")
                case .video, .audio: outs.append(try await export(f.url, audio: f.kind == .audio))
                default:
                    let dest = unique(dir, f.url.lastPathComponent + ".zip")
                    try sh("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", f.url.path, dest.path]); outs.append(dest)
                }
            }
            let after = outs.map(size).reduce(0, +)
            let pct = before > 0 ? Int((1 - Double(after) / Double(before)) * 100) : 0
            return Out(line: "\(mb(before)) → \(mb(after))", metric: pct > 0 ? "−\(pct)%" : "+\(-pct)%", outputs: outs)
        case "upscale":
            // Not AI: a 4× Lanczos resample with a light sharpen (Core Image).
            var outs: [URL] = []; var dims = ""
            for u in urls {
                guard let ci = CIImage(contentsOf: u) else { throw Fail(errorDescription: "Can't read the image") }
                let up = ci.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: 4, kCIInputAspectRatioKey: 1])
                    .applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: 0.4])
                let dest = unique(dir, base(u) + " 4x.png")
                try CIContext().writePNGRepresentation(of: up, to: dest, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
                outs.append(dest)
                dims = "\(Int(ci.extent.width)) × \(Int(ci.extent.height)) → \(Int(up.extent.width)) × \(Int(up.extent.height))"
            }
            return Out(line: dims, metric: "4×", outputs: outs)
        case "removeBg":
            let outs = try capricorn(urls, ["--to", "png", "--remove-bg"], suffix: " cutout")
            return Out(line: "Subject kept, background gone", metric: "PNG", outputs: outs)
        case "wallpaper":
            for s in NSScreen.screens { try await MainActor.run { try NSWorkspace.shared.setDesktopImageURL(first, for: s, options: [:]) } }
            return Out(line: "Filled on every display", metric: "Set")
        case "toPdf":
            if files.allSatisfy({ $0.kind == .image }) {
                let outs = try capricorn(urls, ["--to", "pdf", "--page", "fitImage"], suffix: "")
                let pages = outs.first.flatMap { PDFDocument(url: $0)?.pageCount } ?? urls.count
                return Out(line: "\(urls.count > 1 ? "\(urls.count) images" : base(first)) → \(outs.first?.lastPathComponent ?? "")", metric: "\(pages) pp", outputs: outs)
            }
            let dest = unique(dir, base(first) + ".pdf")
            try sh("/usr/sbin/cupsfilter", ["-o", "outputfile=\(dest.path)", first.path])   // text, RTF, images, HTML
            if !FileManager.default.fileExists(atPath: dest.path) { throw Fail(errorDescription: "This kind of file can't become a PDF here") }
            return Out(line: "\(base(first)) → \(dest.lastPathComponent)", metric: "\(PDFDocument(url: dest)?.pageCount ?? 1) pp", outputs: [dest])
        case "merge":
            let doc = PDFDocument()
            for u in urls { guard let d = PDFDocument(url: u) else { continue }; for i in 0..<d.pageCount { if let p = d.page(at: i) { doc.insert(p, at: doc.pageCount) } } }
            let dest = unique(dir, base(first) + " merged.pdf")
            guard doc.write(to: dest) else { throw Fail(errorDescription: "Couldn't write the PDF") }
            return Out(line: "\(urls.count) PDFs → \(dest.lastPathComponent)", metric: "\(urls.count)→1", outputs: [dest])
        case "split":
            guard let d = PDFDocument(url: first), d.pageCount > 0 else { throw Fail(errorDescription: "Can't read the PDF") }
            let folder = unique(dir, base(first) + " pages")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for i in 0..<d.pageCount { let one = PDFDocument(); if let p = d.page(at: i) { one.insert(p, at: 0) }; one.write(to: folder.appendingPathComponent("\(base(first)) p\(i + 1).pdf")) }
            return Out(line: "\(first.lastPathComponent) → \(d.pageCount) files", metric: "\(d.pageCount) pp", outputs: [folder])
        case "toImages":
            let outs = try capricorn([first], ["--to", "png", "--dpi", "300"], suffix: "")
            return Out(line: "\(outs.count) pages → PNG, 300 dpi", metric: "\(outs.count)", outputs: outs)
        case "sign":
            await MainActor.run {
                let preview = URL(fileURLWithPath: "/System/Applications/Preview.app")
                NSWorkspace.shared.open([first], withApplicationAt: preview, configuration: NSWorkspace.OpenConfiguration())
            }
            return Out(line: "Opened in Preview to sign", metric: "✎")
        case "extract":
            let folder = unique(dir, base(first))
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if first.pathExtension.lowercased() == "zip" { try sh("/usr/bin/ditto", ["-x", "-k", first.path, folder.path]) }
            else { try sh("/usr/bin/tar", ["-xf", first.path, "-C", folder.path]) }
            let n = (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects.count) ?? 0
            return Out(line: "\(first.lastPathComponent) → \(folder.lastPathComponent)/", metric: "\(n)", outputs: [folder])
        case "archive":
            let before = urls.map(size).reduce(0, +)
            let dest = unique(dir, (urls.count == 1 ? base(first) : "Archive") + ".zip")
            try sh("/usr/bin/zip", ["-r", "-q", "-j", dest.path] + urls.map(\.path))
            let pct = before > 0 ? Int((1 - Double(size(dest)) / Double(before)) * 100) : 0
            return Out(line: "\(urls.count) files → \(dest.lastPathComponent)", metric: "−\(max(0, pct))%", outputs: [dest])
        case "toGif":
            let dest = try await gif(first)
            return Out(line: "0:08 · 12 fps → \(mb(size(dest)))", metric: "GIF", outputs: [dest])
        default:
            throw Fail(errorDescription: "\(tool.label) isn't available yet")
        }
    }

    /// Copies WhatsApp accepts: JPEG for images it refuses, a .zip for folders. Temporary, never next to the original.
    static func forWhatsApp(_ files: [IsleFile]) throws -> [URL] {
        let ok = ["jpg", "jpeg", "png", "mp4", "mov", "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "zip", "mp3", "m4a", "opus", "ogg", "gif"]
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("isle-wa-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        return try files.map { f in
            let ext = f.url.pathExtension.lowercased()
            var dir: ObjCBool = false
            FileManager.default.fileExists(atPath: f.url.path, isDirectory: &dir)
            if dir.boolValue {
                let z = tmp.appendingPathComponent(f.url.lastPathComponent + ".zip")
                try sh("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", f.url.path, z.path]); return z
            }
            if ok.contains(ext) { return f.url }
            if f.kind == .image {
                try sh(capricorn, [f.url.path, "--to", "jpeg", "--quality", "90", "--out", tmp.path])
                if let j = try FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil).first(where: { base($0) == base(f.url) }) { return j }
            }
            let z = tmp.appendingPathComponent(f.url.lastPathComponent + ".zip")
            try sh("/usr/bin/zip", ["-q", "-j", z.path, f.url.path]); return z
        }
    }

    /// Compress audio/video with AVFoundation (medium quality / AAC).
    static func export(_ u: URL, audio: Bool) async throws -> URL {
        let asset = AVURLAsset(url: u)
        guard let ex = AVAssetExportSession(asset: asset, presetName: audio ? AVAssetExportPresetAppleM4A : AVAssetExportPresetMediumQuality) else {
            throw Fail(errorDescription: "Can't compress this file") }
        let dest = unique(u.deletingLastPathComponent(), base(u) + " compressed." + (audio ? "m4a" : "mp4"))
        try await ex.export(to: dest, as: audio ? .m4a : .mp4)
        return dest
    }

    /// The first 8 s at 12 fps, 480 px wide.
    static func gif(_ u: URL) async throws -> URL {
        let asset = AVURLAsset(url: u)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true; gen.maximumSize = CGSize(width: 480, height: 480)
        gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
        let dur = min(8, try await asset.load(.duration).seconds)
        let dest = unique(u.deletingLastPathComponent(), base(u) + ".gif")
        let n = max(1, Int(dur * 12))
        guard let out = CGImageDestinationCreateWithURL(dest as CFURL, UTType.gif.identifier as CFString, n, nil) else { throw Fail(errorDescription: "Can't write the GIF") }
        CGImageDestinationSetProperties(out, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for i in 0..<n {
            let t = CMTime(seconds: Double(i) / 12, preferredTimescale: 600)
            if let img = try? await gen.image(at: t).image {
                CGImageDestinationAddImage(out, img, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1.0 / 12]] as CFDictionary)
            }
        }
        guard CGImageDestinationFinalize(out) else { throw Fail(errorDescription: "Can't write the GIF") }
        return dest
    }
}
