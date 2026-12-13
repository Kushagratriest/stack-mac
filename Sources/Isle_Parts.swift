import Cocoa
import SwiftUI
import CoreImage
import CoreAudio

// MARK: - Isle parts: colours, art sampling, waveform, digits, rings, badges, glass controls, ambient, scrubber
// Values from prototypes/isle_spec (App.tsx / index.css). All sizes are design points; callers pass k.

enum IsleTint {
    static func hex(_ h: UInt32, _ a: Double = 1) -> Color {
        Color(.sRGB, red: Double((h >> 16) & 0xff) / 255, green: Double((h >> 8) & 0xff) / 255, blue: Double(h & 0xff) / 255, opacity: a)
    }
    static let orange = hex(0xff9f0a), green = hex(0x30d158), red = hex(0xff453a), indigo = hex(0x7d7aff)
    static let blue = hex(0x0a84ff), whatsapp = hex(0x25d366), pink = hex(0xff375f), study = hex(0x64d2ff), gray = hex(0x8e8e93)
    static let secondary = Color(.sRGB, red: 235 / 255, green: 235 / 255, blue: 245 / 255, opacity: 0.6)
    static func label(_ a: Double) -> Color { Color(.sRGB, red: 235 / 255, green: 235 / 255, blue: 245 / 255, opacity: a) }

    /// Session modes (sessionModes): focus indigo, study #64d2ff, break green.
    static func session(_ mode: String) -> (label: String, color: Color) {
        switch mode {
        case "break": return ("Break", green)
        case "study": return ("Study", study)
        default: return ("Focus", indigo)
        }
    }
    /// Notification apps (noteApps), plus Stack itself.
    static func app(_ a: IsleNote.App) -> (name: String, color: Color, glyph: String) {
        switch a {
        case .whatsapp: return ("WhatsApp", whatsapp, "whatsapp")
        case .discord: return ("Discord", hex(0x5865f2), "headset")
        case .mail: return ("Mail", hex(0x1a8cff), "mail")
        case .claude: return ("Claude Code", hex(0xd97757), "claude")
        case .antigravity: return ("Antigravity", hex(0x8ab4f8), "orbitGlyph")
        case .stack: return ("Stack", indigo, "check")
        case .chat: return ("Stack Chat", hex(0x30b0c7), "message")
        }
    }
}

/// color-mix(in srgb, c p%, transparent) is just c at p opacity; mixing two colours needs the components.
extension Color {
    func mix(_ other: Color, _ p: Double) -> Color {
        let a = NSColor(self).usingColorSpace(.sRGB) ?? .white, b = NSColor(other).usingColorSpace(.sRGB) ?? .black
        return Color(.sRGB, red: a.redComponent * p + b.redComponent * (1 - p), green: a.greenComponent * p + b.greenComponent * (1 - p),
                     blue: a.blueComponent * p + b.blueComponent * (1 - p), opacity: a.alphaComponent * p + b.alphaComponent * (1 - p))
    }
}

// MARK: art: sampled accent (sampleTint) and a pre-blurred 64 × 64 copy (preBlur)

enum IsleArt {
    /// Weight each pixel by saturation² × brightness^1.5, average, then HSL with saturation clamped 55–95% (×1.25)
    /// and lightness 72%, so it always reads on black.
    static func tint(_ image: CGImage) -> NSColor {
        let n = 24
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let raw = ctx.data else { return .white }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        let px = raw.bindMemory(to: UInt8.self, capacity: n * n * 4)
        var r = 0.0, g = 0.0, b = 0.0, total = 0.0
        for i in stride(from: 0, to: n * n * 4, by: 4) {
            let R = Double(px[i]), G = Double(px[i + 1]), B = Double(px[i + 2])
            let mx = max(R, G, B), mn = min(R, G, B)
            let s = mx > 0 ? (mx - mn) / mx : 0
            let w = s * s * pow(mx / 255, 1.5) + 0.0005
            r += R * w; g += G * w; b += B * w; total += w
        }
        let (h, s, _) = hsl(r / total / 255, g / total / 255, b / total / 255)
        let sat = max(55, min(95, (s * 100 * 1.25).rounded())) / 100
        return fromHSL(h.rounded() / 360, sat, 0.72)
    }
    static func hsl(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let mx = max(r, g, b), mn = min(r, g, b), l = (mx + mn) / 2
        if mx == mn { return (0, 0, l) }
        let d = mx - mn
        let s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn)
        let h = mx == r ? ((g - b) / d + (g < b ? 6 : 0)) * 60 : mx == g ? ((b - r) / d + 2) * 60 : ((r - g) / d + 4) * 60
        return (h, s, l)
    }
    static func fromHSL(_ h: Double, _ s: Double, _ l: Double) -> NSColor {
        func f(_ n: Double) -> Double {
            let k = (n + h * 12).truncatingRemainder(dividingBy: 12), a = s * min(l, 1 - l)
            return l - a * max(-1, min(k - 3, 9 - k, 1))
        }
        return NSColor(srgbRed: f(0), green: f(8), blue: f(4), alpha: 1)
    }
    @MainActor private static var blurs: [ObjectIdentifier: NSImage] = [:]
    @MainActor static func cachedBlur(_ img: NSImage) -> NSImage? {
        if let b = blurs[ObjectIdentifier(img)] { return b }
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil), let b = preBlur(cg) else { return nil }
        if blurs.count > 8 { blurs.removeAll() }
        blurs[ObjectIdentifier(img)] = b
        return b
    }
    /// Blur once into a tiny bitmap (blur 5, saturate 170%, centre square drawn at −8…72). Scaling it up is free.
    static func preBlur(_ image: CGImage) -> NSImage? {
        let side = CGFloat(min(image.width, image.height))
        var ci = CIImage(cgImage: image).cropped(to: CGRect(x: (CGFloat(image.width) - side) / 2, y: (CGFloat(image.height) - side) / 2, width: side, height: side))
        ci = ci.transformed(by: CGAffineTransform(translationX: -ci.extent.minX, y: -ci.extent.minY))
        ci = ci.transformed(by: CGAffineTransform(scaleX: 80 / side, y: 80 / side)).transformed(by: CGAffineTransform(translationX: -8, y: -8))
        ci = ci.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.7])
        ci = ci.clampedToExtent().applyingGaussianBlur(sigma: 5).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64))
        guard let cg = CIContext().createCGImage(ci, from: CGRect(x: 0, y: 0, width: 64, height: 64)) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: 64, height: 64))
    }
}

// MARK: audio output (the music card's output line and button cycle the real output devices)

enum IsleAudio {
    private static func prop<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ value: inout T) -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &value) == noErr
    }
    static func defaultOutput() -> AudioDeviceID {
        var id = AudioDeviceID(0)
        _ = prop(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, &id)
        return id
    }
    static func name(_ id: AudioDeviceID) -> String {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &name) == noErr, let n = name?.takeRetainedValue() else { return "" }
        return n as String
    }
    static func outputName() -> String { name(defaultOutput()) }
    static func outputs() -> [AudioDeviceID] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter { id in
            var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
            var s: UInt32 = 0
            return AudioObjectGetPropertyDataSize(id, &a, 0, nil, &s) == noErr && s > 0
        }
    }
    static func setOutput(_ id: AudioDeviceID) {
        var next = id
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &next)
    }
    /// Switch to the next output device and return its name.
    static func nextOutput() -> String {
        let all = outputs(), cur = defaultOutput()
        guard all.count > 1, let i = all.firstIndex(of: cur) else { return outputName() }
        var next = all[(i + 1) % all.count]
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &next)
        return name(next)
    }
}

// MARK: motion helpers

/// New content blurs in once the shape starts to grow (.fx: from opacity 0, blur 6, scale .92; 420 ms, 100 ms delay).
struct IsleFx: ViewModifier {
    @Environment(\.isleStatic) private var still
    @State private var shown = false
    var blur: CGFloat = 6, scale: CGFloat = 0.92, delay: Double = 0.1, duration: Double = 0.42
    func body(content: Content) -> some View {
        let on = shown || still
        content.opacity(on ? 1 : 0).blur(radius: on ? 0 : blur).scaleEffect(on ? 1 : scale)
            .onAppear { withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: duration).delay(delay)) { shown = true } }
    }
}
extension View {
    func fx() -> some View { modifier(IsleFx()) }
    /// Matched elements fly between states (translate + scale, 600 ms spring).
    func morph(_ id: String, _ ns: Namespace.ID) -> some View { matchedGeometryEffect(id: id, in: ns) }
    /// Icon swaps pop from scale .4 (320 ms, overshoot).
    func swapIn() -> some View { modifier(IsleFx(blur: 0, scale: 0.4, delay: 0, duration: 0.32)) }
}

// MARK: waveform: 5 bars, Core Animation (no SwiftUI loop), flat at 28% when paused

struct IsleWave: View {
    var playing: Bool, color: Color, height: CGFloat, k: CGFloat
    @Environment(\.isleStatic) private var still
    var body: some View {
        let w = 5 * 2.6 * k + 4 * 2 * k
        if still {
            HStack(spacing: 2 * k) {
                ForEach(0..<5, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2 * k).fill(color)
                        .frame(width: 2.6 * k, height: height * k).scaleEffect(y: playing ? [0.55, 0.9, 0.4, 1, 0.7][i] : 0.28)
                }
            }.frame(width: w, height: height * k)
        } else {
            IsleWaveLayer(playing: playing, color: NSColor(color), height: height * k, k: k).frame(width: w, height: height * k)
        }
    }
}

struct IsleWaveLayer: NSViewRepresentable {
    var playing: Bool, color: NSColor, height: CGFloat, k: CGFloat
    static let durations: [Double] = [0.9, 0.7, 1.1, 0.8, 1.0], delays: [Double] = [0, -0.3, -0.5, -0.2, -0.7]
    final class Box: NSView { var playing: Bool? }
    func makeNSView(context: Context) -> Box {
        let v = Box(); v.wantsLayer = true
        for _ in 0..<5 { let l = CALayer(); v.layer?.addSublayer(l) }
        return v
    }
    func updateNSView(_ v: Box, context: Context) {
        guard let ls = v.layer?.sublayers else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (i, l) in ls.enumerated() {
            l.bounds = CGRect(x: 0, y: 0, width: 2.6 * k, height: height)
            l.position = CGPoint(x: CGFloat(i) * 4.6 * k + 1.3 * k, y: height / 2)
            l.cornerRadius = min(2 * k, 1.3 * k)
            l.backgroundColor = color.cgColor
        }
        CATransaction.commit()
        guard v.playing != playing else { return }
        v.playing = playing
        for (i, l) in ls.enumerated() {
            l.removeAnimation(forKey: "wave")
            if playing {
                let a = CABasicAnimation(keyPath: "transform.scale.y")
                a.fromValue = 0.25; a.toValue = 1
                a.duration = Self.durations[i]; a.autoreverses = true; a.repeatCount = .infinity
                a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                a.timeOffset = -Self.delays[i]
                a.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 15, preferred: 12)   // battery: ~12 fps is plenty
                l.add(a, forKey: "wave")
                l.transform = CATransform3DIdentity
            } else {
                let a = CABasicAnimation(keyPath: "transform.scale.y")
                a.fromValue = (l.presentation()?.value(forKeyPath: "transform.scale.y") as? CGFloat) ?? 1
                a.toValue = 0.28; a.duration = 0.3
                l.transform = CATransform3DMakeScale(1, 0.28, 1)
                l.add(a, forKey: "settle")
            }
        }
    }
}

// MARK: digits (rolling, tabular)

struct IsleDigits: View {
    var value: String
    var size: CGFloat
    var weight: Font.Weight = .semibold
    var color: Color = .white
    var tracking: CGFloat = 0
    /// Rolling digits cost a CPU redraw for 0.4 s on every change, so clocks that tick every second
    /// (calls, sessions, recordings) roll only when you're looking at the card, not in the pill.
    var roll = true
    var body: some View {
        Text(value).font(.system(size: size, weight: weight)).monospacedDigit().tracking(tracking)
            .foregroundStyle(color)
            .modifier(IsleRoll(value: value, on: roll))
            .lineLimit(1).fixedSize()
    }
}

struct IsleRoll: ViewModifier {
    var value: String, on: Bool
    func body(content: Content) -> some View {
        if on { content.contentTransition(.numericText(countsDown: true)).animation(.timingCurve(0.2, 0.9, 0.3, 1.15, duration: 0.42), value: value) }
        else { content }
    }
}

func isleFmt(_ seconds: Double) -> String {
    let s = max(0, Int((seconds + 1e-6).rounded(.down)))
    if s >= 3600 { return "\(s / 3600):" + String(format: "%02d:%02d", (s % 3600) / 60, s % 60) }
    return "\(s / 60):" + String(format: "%02d", s % 60)
}

// MARK: rings, badges, avatars, plates

/// ProgressRing: 20-unit viewBox, r 8, stroke 3, track white .18.
struct IsleProgressRing: View {
    var value: Double, size: CGFloat, color: Color
    var body: some View {
        ZStack {
            Circle().inset(by: size * 0.1).stroke(Color.white.opacity(0.18), lineWidth: size * 0.15)
            Circle().inset(by: size * 0.1).trim(from: 0, to: max(0.0001, min(1, value)))
                .stroke(color, style: StrokeStyle(lineWidth: size * 0.15, lineCap: .round)).rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.3), value: value)
        }.frame(width: size, height: size)
    }
}

/// Battery / AirPods ring: 36-unit viewBox, r 15, stroke 3.4, track white .16, label inside.
struct IsleBatteryRing: View {
    var value: Double, color: Color, label: String, size: CGFloat, font: CGFloat
    @Environment(\.isleStatic) private var still
    @State private var on = false
    var body: some View {
        ZStack {
            Circle().inset(by: size * 3 / 36).stroke(Color.white.opacity(0.16), lineWidth: size * 3.4 / 36)
            Circle().inset(by: size * 3 / 36).trim(from: 0, to: (on || still) ? value / 100 : 0)
                .stroke(color, style: StrokeStyle(lineWidth: size * 3.4 / 36, lineCap: .round)).rotationEffect(.degrees(-90))
            Text(label).font(.system(size: font, weight: .bold)).monospacedDigit()
        }
        .frame(width: size, height: size)
        .onAppear { withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.9).delay(0.25)) { on = true } }
    }
}

/// App badge: rounded square (30% radius) in the app colour, white glyph at 62%.
struct IsleAppBadge: View {
    var app: IsleNote.App, size: CGFloat
    var body: some View {
        let info = IsleTint.app(app)
        RoundedRectangle(cornerRadius: size * 0.3, style: .circular).fill(info.color)
            .frame(width: size, height: size)
            .overlay(Glyph(name: info.glyph, size: (size * 0.62).rounded(), color: .white))
    }
}

struct IsleAvatar: View {
    var person: IslePerson, size: CGFloat
    var body: some View {
        Circle().fill(LinearGradient(colors: [person.hue.0, person.hue.1], startPoint: .top, endPoint: .bottom))
            .frame(width: size, height: size)
            .overlay(Text(person.initials).font(.system(size: size * 0.36, weight: .semibold)).foregroundStyle(.white))
    }
}

/// Glass plate behind leading art (46 pt, radius 14).
struct IslePlate<C: View>: View {
    var k: CGFloat
    var fill: Color? = nil
    @ViewBuilder var content: C
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14 * k, style: .circular)
        ZStack {
            if let fill { shape.fill(fill) }
            else { shape.fill(LinearGradient(colors: [.white.opacity(0.15), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom)) }
            shape.strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
            shape.inset(by: 0.5).trim(from: 0, to: 1).stroke(Color.clear)
                .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.14)).frame(height: 1).padding(.horizontal, 10 * k) }
            content
        }
        .frame(width: 46 * k, height: 46 * k)
    }
}

/// Round glass controls (.round + glass pass): gray, white, orange, red, green, tinted.
struct IsleRound: ButtonStyle {
    enum Kind { case gray, white, orange, red, green, tint(Color) }
    var kind: Kind, size: CGFloat
    func makeBody(configuration: Configuration) -> some View {
        let fill: AnyShapeStyle, fg: Color
        var glow: Color? = nil
        switch kind {
        case .gray: fill = AnyShapeStyle(LinearGradient(colors: [.white.opacity(0.2), .white.opacity(0.07)], startPoint: .top, endPoint: .bottom)); fg = .white
        case .white: fill = AnyShapeStyle(LinearGradient(colors: [.white, IsleTint.hex(0xdcdce2)], startPoint: .top, endPoint: .bottom)); fg = .black
        case .orange: fill = AnyShapeStyle(LinearGradient(colors: [IsleTint.orange.opacity(0.38), IsleTint.orange.opacity(0.16)], startPoint: .top, endPoint: .bottom)); fg = IsleTint.orange
        case .red: fill = AnyShapeStyle(LinearGradient(colors: [IsleTint.hex(0xff6b61), IsleTint.hex(0xe5352b)], startPoint: .top, endPoint: .bottom)); fg = .white; glow = IsleTint.red
        case .green: fill = AnyShapeStyle(LinearGradient(colors: [IsleTint.hex(0x4ee07a), IsleTint.hex(0x22b14c)], startPoint: .top, endPoint: .bottom)); fg = .white; glow = IsleTint.green
        case .tint(let c): fill = AnyShapeStyle(LinearGradient(colors: [c.opacity(0.40), c.opacity(0.18)], startPoint: .top, endPoint: .bottom)); fg = c
        }
        return configuration.label
            .foregroundStyle(fg)
            .frame(width: size, height: size)
            .background {
                ZStack {
                    Circle().fill(fill)
                    Circle().strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(glow == nil ? 0.16 : 0.35), location: 0), .init(color: .clear, location: 0.12),
                                                                 .init(color: .clear, location: 0.88), .init(color: .black.opacity(0.25), location: 1)],
                                                         startPoint: .top, endPoint: .bottom), lineWidth: 1)
                }
                .shadow(color: (glow ?? .black).opacity(glow == nil ? 0.6 : 0.7), radius: size * 0.16, y: size * 0.15)
            }
            .contentShape(Circle())
            .brightness(configuration.isPressed ? 0 : 0)
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(IsleMotion.css, value: configuration.isPressed)
    }
}

/// Plain 44-pt control (music/video row): hover lightens, press shrinks.
struct IslePlainControl: ButtonStyle {
    var size: CGFloat
    func makeBody(configuration: Configuration) -> some View {
        IslePlainBody(label: configuration.label, pressed: configuration.isPressed, size: size)
    }
}
private struct IslePlainBody<L: View>: View {
    var label: L, pressed: Bool, size: CGFloat
    @State private var hover = false
    var body: some View {
        label.frame(width: size, height: size)
            .background(Circle().fill(Color.white.opacity(hover ? 0.1 : 0)))
            .contentShape(Circle())
            .scaleEffect(pressed ? 0.9 : 1)
            .animation(.easeOut(duration: 0.15), value: pressed)
            .onHover { hover = $0 }
    }
}

// MARK: ambient (09): wash, fill, beam

struct IsleAmbientSpec: Equatable {
    enum Mode { case wash, fill }
    var mode: Mode
    var a: Color
    var b: Color? = nil
    var image: NSImage? = nil
    var level: Double = 1
    var muted = false
}

struct IsleAmbient: View {
    var spec: IsleAmbientSpec
    var k: CGFloat
    @Environment(\.isleStatic) private var still
    @State private var shown = false
    @State private var levelIn = false
    var body: some View {
        GeometryReader { g in
            let W = g.size.width, H = g.size.height
            ZStack(alignment: .topLeading) {
                switch spec.mode {
                case .wash:
                    Canvas { ctx, size in
                        // radial-gradient(90% 130% at 0% 0%, a 40%, transparent 72%)
                        Self.ellipse(&ctx, center: .zero, rx: size.width * 0.9, ry: size.height * 1.3, color: spec.a.opacity(0.4), stop: 0.72, size: size)
                        // radial-gradient(80% 120% at 100% 100%, b 24%, transparent 70%)
                        Self.ellipse(&ctx, center: CGPoint(x: size.width, y: size.height), rx: size.width * 0.8, ry: size.height * 1.2,
                                     color: (spec.b ?? spec.a).opacity(0.24), stop: 0.70, size: size)
                    }
                    if let img = spec.image {
                        Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                            .frame(width: W * 1.24, height: H * 1.24).offset(x: -W * 0.12, y: -H * 0.12)
                            .frame(width: W, height: H, alignment: .topLeading).clipped()
                            .opacity(0.6)
                            .id(ObjectIdentifier(img))
                            .transition(.opacity.animation(.easeOut(duration: 0.8)))
                    }
                    LinearGradient(colors: [.black.opacity(0.04), .black.opacity(0.46)], startPoint: .top, endPoint: .bottom)
                case .fill:
                    let lw = W * CGFloat(levelIn || still ? spec.level : 0)
                    ZStack(alignment: .trailing) {
                        LinearGradient(colors: [spec.a.opacity(0.06), spec.a.opacity(0.30)], startPoint: .leading, endPoint: .trailing)
                        Rectangle().fill(spec.a).frame(width: 1.5 * k).opacity(0.75)
                            .shadow(color: spec.a.opacity(0.6), radius: 7 * k)
                    }
                    .frame(width: max(0, lw), height: H)
                    .saturation(spec.muted ? 0.1 : 1).opacity(spec.muted ? 0.55 : 1)
                    .animation(.linear(duration: 1), value: spec.level)
                    .animation(.easeOut(duration: 0.4), value: spec.muted)
                    LinearGradient(colors: [.clear, .black.opacity(0.3)], startPoint: .top, endPoint: .bottom)
                }
            }
        }
        .opacity(shown || still ? 1 : 0)
        .allowsHitTesting(false)
        .onAppear {
            withAnimation(.easeOut(duration: 0.6).delay(0.05)) { shown = true }
            withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 1).delay(0.1)) { levelIn = true }
        }
    }
    static func ellipse(_ ctx: inout GraphicsContext, center: CGPoint, rx: CGFloat, ry: CGFloat, color: Color, stop: CGFloat, size: CGSize) {
        var c = ctx
        c.clip(to: Path(CGRect(origin: .zero, size: size)))
        c.translateBy(x: center.x, y: center.y)
        c.scaleBy(x: 1, y: ry / rx)
        c.fill(Path(ellipseIn: CGRect(x: -rx, y: -rx, width: 2 * rx, height: 2 * rx)),
               with: .radialGradient(Gradient(stops: [.init(color: color, location: 0), .init(color: color.opacity(0), location: stop)]),
                                     center: .zero, startRadius: 0, endRadius: rx))
    }
}

// MARK: scrubber (Round 4 seeking): 16-pt hit area around a 6-pt bar (9 while active), ghost fill, knob, time bubble

struct IsleScrubber: View {
    var position: Double, length: Double, k: CGFloat
    var hoverAt: Double? = nil
    var onSeek: (Double) -> Void
    @State private var hover: Double?
    @State private var held = false
    var body: some View {
        let progress = length > 0 ? min(1, position / length) : 0
        let h = hover ?? hoverAt
        let shown = held && h != nil ? h! : progress
        let active = h != nil
        VStack(spacing: 0) {
            GeometryReader { g in
                let W = g.size.width
                ZStack(alignment: .leading) {
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.22))
                        if let h { Rectangle().fill(Color.white.opacity(0.2)).frame(width: W * h) }
                        Rectangle().fill(.white).frame(width: W * shown)
                            .animation(held ? nil : .linear(duration: 0.25), value: shown)
                    }
                    .frame(height: (active ? 9 : 6) * k).clipShape(Capsule())
                    .animation(IsleMotion.css, value: active)
                    Circle().fill(.white).frame(width: 14 * k, height: 14 * k)
                        .shadow(color: .black.opacity(0.45), radius: 3 * k, y: 2 * k)
                        .scaleEffect(active ? 1 : 0.001)
                        .offset(x: W * shown - 7 * k)
                        .animation(IsleMotion.css, value: active)
                    if let h {
                        Text(isleFmt(h * length)).font(.system(size: 11.5 * k, weight: .semibold)).monospacedDigit()
                            .padding(.horizontal, 5 * k).padding(4 * k)
                            .background(RoundedRectangle(cornerRadius: 10 * k).fill(Color(.sRGB, red: 28 / 255, green: 28 / 255, blue: 30 / 255, opacity: 0.94))
                                .shadow(color: .black.opacity(0.5), radius: 10 * k, y: 8 * k))
                            .overlay(RoundedRectangle(cornerRadius: 10 * k).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
                            .fixedSize()
                            .position(x: min(max(24 * k, W * h), W - 24 * k), y: -12 * k)
                            .allowsHitTesting(false)
                    }
                }
                .frame(height: 16 * k)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let p): hover = max(0, min(1, p.x / W))
                    case .ended: if !held { hover = nil }
                    }
                }
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in held = true; hover = max(0, min(1, v.location.x / W)) }
                    .onEnded { v in onSeek(max(0, min(1, v.location.x / W))); held = false })      // seek once, where you let go
            }
            .frame(height: 16 * k)
            .padding(.vertical, -5 * k)
            HStack {
                Text(isleFmt(shown * length))
                Spacer()
                Text("-" + isleFmt(length - shown * length))
            }
            .font(.system(size: 11 * k, weight: .medium)).monospacedDigit()
            .foregroundStyle(IsleTint.secondary)
            .padding(.top, 6 * k)
        }
    }
}

// MARK: command bar parsing (prototype parseCommand, plus: anything else is a task for Stack)

enum IsleCommand {
    enum Kind { case calc, unit, task, session, timer, none }
    struct Result { var kind: Kind; var title: String; var detail: String; var glyph: String; var color: Color; var value: String }
    static let units: [String: (String, Double)] = [
        "m": ("length", 1), "km": ("length", 1000), "cm": ("length", 0.01), "mm": ("length", 0.001), "mi": ("length", 1609.344),
        "ft": ("length", 0.3048), "in": ("length", 0.0254), "yd": ("length", 0.9144),
        "kg": ("mass", 1), "g": ("mass", 0.001), "lb": ("mass", 0.45359237), "oz": ("mass", 0.028349523125),
        "l": ("volume", 1), "ml": ("volume", 0.001), "gal": ("volume", 3.785411784),
        "b": ("data", 1), "kb": ("data", 1e3), "mb": ("data", 1e6), "gb": ("data", 1e9), "tb": ("data", 1e12),
        "s": ("time", 1), "min": ("time", 60), "h": ("time", 3600), "day": ("time", 86400),
    ]
    static func round(_ v: Double) -> String {
        let p = Double(String(format: "%.6g", v)) ?? v
        let f = NumberFormatter(); f.numberStyle = .decimal; f.maximumFractionDigits = 6; f.locale = Locale(identifier: "en_US")
        return f.string(from: NSNumber(value: p)) ?? "\(p)"
    }
    static func parse(_ raw: String, chips: [String]) -> Result {
        let text = raw.trimmingCharacters(in: .whitespaces).lowercased()
        let none = Result(kind: .none, title: "Type a task for Stack, or “12 * 8”, “5 km in mi”", detail: "", glyph: "search", color: IsleTint.gray, value: "")
        if text.isEmpty { return none }
        if let m = text.wholeMatch(of: #/(?:timer|t)\s+(\d+(?:\.\d+)?)\s*(m|min|mins|minutes|s|sec|secs|seconds)?/#) {
            let secs = (Double(m.1) ?? 0) * ((m.2.map { $0.hasPrefix("s") } ?? false) ? 1 : 60)
            if secs > 0 { return Result(kind: .timer, title: "Start a \(isleFmt(secs)) timer", detail: "↵ to start", glyph: "timer", color: IsleTint.orange, value: "\(Int(secs))") }
        }
        if ["focus", "study", "break"].contains(text) {
            let s = IsleTint.session(text)
            return Result(kind: .session, title: "Start a \(s.label.lowercased()) session", detail: "↵ to start", glyph: "moon", color: s.color, value: text)
        }
        if let m = text.wholeMatch(of: #/(-?[\d.]+)\s*([a-z°]+)\s+(?:in|to|as)\s+([a-z°]+)/#) {
            let amount = Double(m.1) ?? 0
            let from = String(m.2).replacingOccurrences(of: "°", with: ""), to = String(m.3).replacingOccurrences(of: "°", with: "")
            let temps: [String: (Double) -> Double] = ["c>f": { $0 * 9 / 5 + 32 }, "f>c": { ($0 - 32) * 5 / 9 }, "c>k": { $0 + 273.15 }, "k>c": { $0 - 273.15 }]
            if let t = temps["\(from)>\(to)"] {
                let v = round(t(amount))
                return Result(kind: .unit, title: "\(v) °\(to.uppercased())", detail: "\(round(amount)) °\(from.uppercased()) · ↵ to copy", glyph: "sparkle", color: IsleTint.study, value: v)
            }
            if let a = units[from], let b = units[to], a.0 == b.0 {
                let v = round(amount * a.1 / b.1)
                return Result(kind: .unit, title: "\(v) \(to)", detail: "\(round(amount)) \(from) · ↵ to copy", glyph: "sparkle", color: IsleTint.study, value: v)
            }
        }
        if text.wholeMatch(of: #/[\d\s+\-*\/().,%^x×]+/#) != nil, text.contains(where: \.isNumber), text.contains(where: { "+-*/^x×%".contains($0) }) {
            var e = text.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "x", with: "*").replacingOccurrences(of: "×", with: "*")
            e = e.replacing(#/(\d+(?:\.\d+)?)%/#) { "(\($0.1)/100.0)" }
            if !e.contains("^"), let v = IsleCommand.eval(e), v.isFinite {
                let s = round(v)
                return Result(kind: .calc, title: "= \(s)", detail: "↵ to copy", glyph: "sparkle", color: IsleTint.orange, value: s)
            }
        }
        let task = raw.trimmingCharacters(in: .whitespaces).replacing(#/^(?i:task|todo|add)\s+/#, with: "")
        return Result(kind: .task, title: "Add “\(task)”", detail: chips.isEmpty ? "↵ to add to Stack" : chips.joined(separator: " · "),
                      glyph: "check", color: IsleTint.indigo, value: task)
    }
    /// Arithmetic only (digits, + − × ÷, brackets): a small recursive-descent parser (never NSExpression, which throws).
    static func eval(_ e: String) -> Double? {
        let p = Array(e.filter { !$0.isWhitespace }); var i = 0
        func peek() -> Character? { i < p.count ? p[i] : nil }
        func num() -> Double? {
            if peek() == "(" { i += 1; let v = expr(); guard peek() == ")" else { return nil }; i += 1; return v }
            if peek() == "-" { i += 1; return num().map { -$0 } }
            let s = i
            while let c = peek(), c.isNumber || c == "." { i += 1 }
            return Double(String(p[s..<i]))
        }
        func term() -> Double? {
            guard var v = num() else { return nil }
            while let c = peek(), c == "*" || c == "/" { i += 1; guard let r = num() else { return nil }; v = c == "*" ? v * r : v / r }
            return v
        }
        func expr() -> Double? {
            guard var v = term() else { return nil }
            while let c = peek(), c == "+" || c == "-" { i += 1; guard let r = term() else { return nil }; v = c == "+" ? v + r : v - r }
            return v
        }
        let v = expr()
        return i == p.count ? v : nil
    }
}
