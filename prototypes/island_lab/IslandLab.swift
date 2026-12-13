// Island Lab: a live prototype of Stack's new island, drawn at your MacBook's real notch.
// Keys: 1 compact timer · 2 Claude working · 3 three at once · 4 expanded · 5 alert · 6 music · 0 idle
//       D demo (plays all) · Esc or Q quits. Click the island to open/close it; hover to make it swell.
import SwiftUI
import AppKit

// MARK: geometry of your screen's notch
struct Notch {
    static let screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main!
    static var width: CGFloat {
        if let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea { return r.minX - l.maxX }
        return 180
    }
    static var height: CGFloat { max(screen.safeAreaInsets.top, 32) }
}

enum Mode: Equatable { case idle, timer, claude, three, expanded, alert, music }

final class Lab: ObservableObject {
    @Published var mode: Mode = .idle
    @Published var hover = false
    @Published var seconds = 24 * 60 + 13
    var demo: Task<Void, Never>?
    func set(_ m: Mode) {
        withAnimation(.spring(response: m == .idle ? 0.42 : 0.5, dampingFraction: m == .alert ? 0.68 : 0.8)) { mode = m }
        if m == .alert {                                   // an alert opens, then tucks back by itself
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 3_200_000_000)
                if self.mode == .alert { self.set(.claude) }
            }
        }
    }
    func runDemo() {
        demo?.cancel()
        demo = Task { @MainActor in
            for (m, wait) in [(Mode.idle, 0.8), (.timer, 1.6), (.expanded, 2.2), (.timer, 1.2), (.three, 2.0),
                              (.alert, 4.2), (.music, 2.4), (.three, 1.6), (.idle, 1.0)] {
                if Task.isCancelled { return }
                set(m)
                try? await Task.sleep(nanoseconds: UInt64(wait * 1e9))
            }
        }
    }
}

// MARK: the shape: one black body that is the notch, growing with springs; bubbles pull off like ink

/// Everything that moves is animatable, so SwiftUI's springs drive the drawing frame by frame.
struct InkBody: View, Animatable {
    var w: CGFloat, h: CGFloat, r: CGFloat, bubbles: CGFloat, swell: CGFloat
    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>>> {
        get { .init(.init(w, h), .init(r, .init(bubbles, swell))) }
        set { w = newValue.first.first; h = newValue.first.second; r = newValue.second.first
              bubbles = newValue.second.second.first; swell = newValue.second.second.second }
    }
    var body: some View {
        Canvas { ctx, size in
            // the "ink" trick: draw blurred, then keep only what's dense enough -> shapes merge like liquid
            ctx.addFilter(.alphaThreshold(min: 0.5, color: .black))
            ctx.addFilter(.blur(radius: 5))
            ctx.drawLayer { c in
                let cx = size.width / 2
                let W = w + swell * 8, H = h + swell * 3
                let rect = CGRect(x: cx - W / 2, y: -40, width: W, height: H + 40)   // flush with the top of the screen
                c.fill(Path(roundedRect: rect, cornerRadius: min(r, H / 2)), with: .color(.black))
                // shoulders: the body flares into the menu bar like the notch itself
                let s: CGFloat = 7
                c.fill(Path(CGRect(x: cx - W / 2 - s, y: -2, width: W + s * 2, height: s)), with: .color(.black))
                // detached bubbles (minimal): they slide out from inside the body
                let d: CGFloat = 33
                for i in 0..<2 {
                    let t = min(max(bubbles - CGFloat(i), 0), 1)
                    guard t > 0 else { continue }
                    // slides out from inside the body to its own spot: 8 pt clear of the body, 7 pt apart
                    let x = cx + W / 2 - d / 2 + t * (d + 8 + CGFloat(i) * (d + 7))
                    c.fill(Path(ellipseIn: CGRect(x: x - d / 2, y: (37 - d) / 2, width: d, height: d)), with: .color(.black))   // centred on the 37-pt pill
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: content — the Windows island's look (Stack for Windows, island v2), around the Mac notch

let accent = Color(red: 0.04, green: 0.52, blue: 1.0)                      // #0a84ff
let coral = Color(red: 0.85, green: 0.47, blue: 0.34)                       // Claude
let artGradient = LinearGradient(colors: [Color(red: 0.89, green: 0.45, blue: 0.36), Color(red: 0.64, green: 0.18, blue: 0.23),
                                          Color(red: 0.23, green: 0.05, blue: 0.10)], startPoint: .topLeading, endPoint: .bottomTrailing)
let waveTint = Color(red: 1.0, green: 0.54, blue: 0.44)                     // from the cover

struct Ring: View {
    var p: Double; var size: CGFloat; var color: Color = accent
    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.18), lineWidth: size * 0.13)
            Circle().trim(from: 0, to: p).stroke(color, style: StrokeStyle(lineWidth: size * 0.13, lineCap: .round)).rotationEffect(.degrees(-90))
        }.frame(width: size, height: size)
    }
}

/// The equaliser: bars that dance while music plays (tinted to the cover).
struct Wave: View {
    var bars = 4; var height: CGFloat = 16
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24)) { t in
            let s = t.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2) {
                ForEach(0..<bars, id: \.self) { i in
                    let speed = [0.9, 0.7, 1.1, 0.8, 1.0][i % 5]
                    let v = (sin(s * 2 * .pi / speed + Double(i)) + 1) / 2
                    Capsule().fill(waveTint).frame(width: 3, height: 4 + (height - 4) * v)
                }
            }.frame(height: height)
        }
    }
}

struct Cover: View {
    var size: CGFloat; var radius: CGFloat
    var body: some View { RoundedRectangle(cornerRadius: radius, style: .continuous).fill(artGradient).frame(width: size, height: size) }
}

struct RoundButton: View {
    var symbol: String; var white = false
    var body: some View {
        Image(systemName: symbol).font(.system(size: 14, weight: .bold))
            .foregroundStyle(white ? .black : .white)
            .frame(width: 40, height: 40)
            .background(Circle().fill(white ? .white : .white.opacity(0.14)))
    }
}

struct IslandView: View {
    @ObservedObject var lab: Lab
    let nw = Notch.width, nh = Notch.height
    let pillH: CGFloat = 37                                                // the Windows pill's height; hangs 5 pt under the notch

    var dims: (w: CGFloat, h: CGFloat, r: CGFloat, b: CGFloat) {
        switch lab.mode {
        case .idle: return (nw, nh, 10, 0)
        case .timer, .claude: return (nw + 120, pillH, pillH / 2, 0)
        case .three: return (nw + 120, pillH, pillH / 2, 2)
        case .expanded: return (440, nh + 150, 40, 0)
        case .alert: return (440, nh + 78, 36, 0)
        case .music: return (440, nh + 178, 40, 0)
        }
    }
    var time: String { String(format: "%d:%02d", lab.seconds / 60, lab.seconds % 60) }
    var progress: Double { 1 - Double(lab.seconds) / Double(50 * 60) }
    var compact: Bool { [.timer, .claude, .three].contains(lab.mode) }
    var big: Bool { [.expanded, .alert, .music].contains(lab.mode) }

    var body: some View {
        let d = dims
        ZStack(alignment: .top) {
            InkBody(w: d.w, h: d.h, r: d.r, bubbles: d.b, swell: lab.hover && compact ? 1 : 0)
                .shadow(color: .black.opacity(lab.mode == .idle ? 0 : 0.45), radius: 15, y: 10)
            if compact {
                HStack(spacing: 0) {
                    Group {
                        if lab.mode == .claude {
                            Image(systemName: "sparkle").font(.system(size: 14, weight: .bold)).foregroundStyle(coral)
                        } else { Ring(p: progress, size: 19) }
                    }
                    .frame(width: 50, alignment: .trailing).padding(.trailing, 10)
                    Color.clear.frame(width: nw)
                    Group {
                        if lab.mode == .claude {
                            Text("3m").foregroundStyle(coral)
                        } else { Text(time).contentTransition(.numericText(countsDown: true)).foregroundStyle(.white) }
                    }
                    .font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
                    .frame(width: 50, alignment: .leading).padding(.leading, 10)
                }
                .frame(height: pillH)
                .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.6)), removal: .opacity))
            }
            if lab.mode == .three {
                HStack(spacing: 7) {
                    Image(systemName: "sparkle").font(.system(size: 13, weight: .bold)).foregroundStyle(coral).frame(width: 33, height: 33)
                    Cover(size: 25, radius: 12.5).frame(width: 33, height: 33)
                }
                .offset(x: (nw + 120) / 2 + 8 + 33 + 3.5)
                .frame(height: pillH)
                .transition(.opacity.combined(with: .scale(scale: 0.3)))
            }
            if big {
                Group {
                    switch lab.mode {
                    case .expanded: timerCard
                    case .alert: alertCard
                    default: musicCard
                    }
                }
                .frame(width: 440 - 44)
                .padding(.top, nh + 6)
                .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.86, anchor: .top)).animation(.spring(response: 0.45, dampingFraction: 0.82).delay(0.1)),
                                        removal: .opacity.combined(with: .scale(scale: 0.8, anchor: .top)).animation(.easeIn(duration: 0.09))))
            }
        }
        .frame(width: 600, height: 260, alignment: .top)
        .contentShape(Rectangle().size(width: d.w, height: d.h).offset(x: (600 - d.w) / 2))
        .onHover { h in withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { lab.hover = h } }
        .onTapGesture { lab.set(big ? (lab.mode == .music ? .three : .timer) : (lab.mode == .idle ? .timer : .expanded)) }
        .task { while true { try? await Task.sleep(nanoseconds: 1_000_000_000); withAnimation(.snappy) { lab.seconds = max(0, lab.seconds - 1) } } }
    }

    // Focusing / unit / big time · blue progress · white pause, grey finish · what's next
    var timerCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Focusing").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
                    Text("2025 QUES PAPER").font(.system(size: 18, weight: .semibold))
                }
                Spacer()
                Text(time).font(.system(size: 40, weight: .semibold, design: .rounded)).monospacedDigit()
                    .contentTransition(.numericText(countsDown: true))
            }
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.14))
                GeometryReader { g in Capsule().fill(accent).frame(width: g.size.width * progress) }
            }
            .frame(height: 4).padding(.vertical, 14)
            HStack(spacing: 12) {
                RoundButton(symbol: "pause.fill", white: true)
                RoundButton(symbol: "xmark")
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text("Next: 2024 QUES PAPER, 5:55").font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.75))
                    Text("1h today · exam in 16h").font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.45))
                }
            }
        }
        .foregroundStyle(.white)
    }
    // icon tile · what happened · two actions
    var alertCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkle").font(.system(size: 18, weight: .bold)).foregroundStyle(coral)
                .frame(width: 38, height: 38).background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color(white: 0.11)))
            VStack(alignment: .leading, spacing: 1) {
                Text("Claude needs you").font(.system(size: 14, weight: .semibold))
                Text("Delete option on click · allow the build script?").font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }
            Spacer(minLength: 6)
            HStack(spacing: 6) {
                Text("Not now").font(.system(size: 12.5, weight: .semibold)).padding(.horizontal, 13).frame(height: 30)
                    .background(Capsule().fill(.white.opacity(0.14)))
                Text("Open").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.black).padding(.horizontal, 13).frame(height: 30)
                    .background(Capsule().fill(.white))
            }
        }
        .foregroundStyle(.white)
    }
    // big cover · song, artist, source · dancing bars · scrubber · big controls
    var musicCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Cover(size: 60, radius: 14).shadow(color: .black.opacity(0.4), radius: 9, y: 6)
                VStack(alignment: .leading, spacing: 1) {
                    Text("O Re Piya").font(.system(size: 16, weight: .semibold))
                    Text("Salim–Sulaiman").font(.system(size: 13.5)).foregroundStyle(.white.opacity(0.55))
                    Text("Spotify").font(.system(size: 11)).foregroundStyle(.white.opacity(0.4)).padding(.top, 1)
                }
                Spacer()
                Wave(bars: 5, height: 18)
            }
            HStack(spacing: 10) {
                Text("2:04")
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.18))
                    GeometryReader { g in Capsule().fill(.white).frame(width: g.size.width * 0.42) }
                }.frame(height: 5)
                Text("-2:51")
            }
            .font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.white.opacity(0.55))
            .padding(.top, 16).padding(.bottom, 10)
            HStack(spacing: 34) {
                Image(systemName: "backward.fill").font(.system(size: 22))
                Image(systemName: "pause.fill").font(.system(size: 30))
                Image(systemName: "forward.fill").font(.system(size: 22))
            }
        }
        .foregroundStyle(.white)
    }
}

// MARK: window at the notch

final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class App: NSObject, NSApplicationDelegate {
    let lab = Lab()
    var panel: Panel!
    func applicationDidFinishLaunching(_ n: Notification) {
        let s = Notch.screen.frame, w: CGFloat = 600, h: CGFloat = 260
        panel = Panel(contentRect: NSRect(x: s.midX - w / 2, y: s.maxY - h, width: w, height: h),
                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar + 1
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: IslandView(lab: lab))
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            switch e.charactersIgnoringModifiers?.lowercased() {
            case "1": self.lab.set(.timer); case "2": self.lab.set(.claude); case "3": self.lab.set(.three)
            case "4": self.lab.set(.expanded); case "5": self.lab.set(.alert); case "6": self.lab.set(.music)
            case "0": self.lab.set(.idle); case "d": self.lab.runDemo()
            case "q": NSApp.terminate(nil)
            default: if e.keyCode == 53 { NSApp.terminate(nil) } else { return e }
            }
            return nil
        }
        lab.runDemo()
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let d = App()
    app.delegate = d
    app.setActivationPolicy(.accessory)
    app.run()
}
